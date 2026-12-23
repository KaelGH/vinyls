import Foundation

// MARK: - API models (subset of https://musicbrainz.org/doc/MusicBrainz_API)

nonisolated struct MBSearchResponse: Decodable, Sendable {
    let releases: [MBRelease]
}

nonisolated struct MBRelease: Decodable, Identifiable, Hashable, Sendable {
    let id: String
    let title: String
    let disambiguation: String?
    let date: String?
    let country: String?
    let barcode: String?
    let artistCredit: [MBArtistCredit]?
    let media: [MBMedium]?
    let releaseGroup: MBReleaseGroup?

    enum CodingKeys: String, CodingKey {
        case id, title, disambiguation, date, country, barcode, media
        case artistCredit = "artist-credit"
        case releaseGroup = "release-group"
    }

    var artistName: String {
        guard let artistCredit, !artistCredit.isEmpty else { return String(localized: "Unknown artist") }
        return artistCredit.map { $0.name + ($0.joinphrase ?? "") }.joined()
    }

    var artistSortName: String {
        artistCredit?.first?.artist.sortName ?? artistName
    }

    var year: Int? {
        date.flatMap { Int($0.prefix(4)) }
    }

    var format: MediaFormat? {
        let formats = (media ?? []).compactMap { $0.format?.lowercased() }
        if formats.contains(where: { $0.contains("vinyl") || $0.contains("\"") }) { return .vinyl }
        if formats.contains(where: { $0.contains("cd") }) { return .cd }
        return nil
    }

    /// Number of physical discs of the main format.
    var discCount: Int {
        let media = media ?? []
        let matching = media.filter { medium in
            let format = medium.format?.lowercased() ?? ""
            switch self.format {
            case .vinyl: return format.contains("vinyl") || format.contains("\"")
            case .cd: return format.contains("cd")
            case nil: return true
            }
        }
        return max(1, matching.isEmpty ? media.count : matching.count)
    }

    /// Human readable summary: `2×12" Vinyl · FR · 2023`.
    var formatSummary: String {
        var parts: [String] = []
        if let media, let format = media.first?.format {
            parts.append(media.count > 1 ? "\(media.count)×\(format)" : format)
        }
        if let country { parts.append(country) }
        if let year { parts.append(String(year)) }
        return parts.joined(separator: " · ")
    }
}

nonisolated struct MBArtistCredit: Decodable, Hashable, Sendable {
    let name: String
    let joinphrase: String?
    let artist: MBArtist
}

nonisolated struct MBArtist: Decodable, Hashable, Sendable {
    let id: String
    let name: String
    let sortName: String?

    enum CodingKeys: String, CodingKey {
        case id, name
        case sortName = "sort-name"
    }
}

nonisolated struct MBMedium: Decodable, Hashable, Sendable {
    let format: String?
}

nonisolated struct MBReleaseGroup: Decodable, Hashable, Sendable {
    let id: String
    let primaryType: String?

    enum CodingKeys: String, CodingKey {
        case id
        case primaryType = "primary-type"
    }
}

/// `/release/{id}?inc=recordings`: the media of a release with their tracks.
nonisolated struct MBReleaseTracks: Decodable, Sendable {
    let media: [Medium]

    struct Medium: Decodable, Sendable {
        let position: Int?
        let tracks: [MBTrack]?
    }

    struct MBTrack: Decodable, Sendable {
        let number: String?
        let position: Int?
        let title: String
        let length: Int?
    }

    var tracks: [Track] {
        media.enumerated().flatMap { index, medium in
            (medium.tracks ?? []).enumerated().map { trackIndex, track in
                Track(
                    disc: medium.position ?? index + 1,
                    number: track.number ?? String(track.position ?? trackIndex + 1),
                    title: track.title,
                    length: track.length
                )
            }
        }
    }
}

// MARK: - Cover Art Archive

nonisolated struct CAAIndex: Decodable, Sendable {
    let images: [CAAImage]
}

nonisolated struct CAAImage: Decodable, Sendable {
    let types: [String]
    let comment: String?
    let image: String
    let thumbnails: [String: String]

    /// "Medium" = a photo of the disc itself (vinyl side, CD face).
    var isMedium: Bool { types.contains("Medium") }

    var url500: URL? {
        URL(string: (thumbnails["500"] ?? thumbnails["large"] ?? image).replacingOccurrences(of: "http://", with: "https://"))
    }
}

// MARK: - Client

enum MusicBrainzError: LocalizedError {
    case badStatus(Int)

    var errorDescription: String? {
        switch self {
        case .badStatus(503): String(localized: "MusicBrainz is busy, please try again in a moment.")
        case .badStatus(let code): String(localized: "MusicBrainz returned an error (\(code)).")
        }
    }
}

/// Spaces requests at least `interval` apart. A caller reserves its slot *before* waiting, so
/// callers arriving while others wait (actor reentrancy) queue up instead of leaving together.
nonisolated struct RequestSchedule: Sendable {
    let interval: Duration
    private(set) var next: ContinuousClock.Instant

    init(interval: Duration, start: ContinuousClock.Instant = .now) {
        self.interval = interval
        next = start
    }

    /// The instant the caller may send its request.
    mutating func reserve(now: ContinuousClock.Instant) -> ContinuousClock.Instant {
        let slot = max(next, now)
        next = slot + interval
        return slot
    }

    /// Gives back an unused slot (cancelled request) if no one has queued after it.
    mutating func release(_ slot: ContinuousClock.Instant) {
        if next == slot + interval { next = slot }
    }

    /// The server asked to slow down: nothing leaves before `instant`.
    mutating func pause(until instant: ContinuousClock.Instant) {
        next = max(next, instant)
    }
}

/// Recent search results, so retyping a query, toggling a token back or rescanning a barcode
/// doesn't hit MusicBrainz again.
nonisolated struct SearchCache: Sendable {
    var lifetime: Duration = .seconds(15 * 60)
    var capacity = 100
    private var entries: [String: (date: ContinuousClock.Instant, releases: [MBRelease])] = [:]

    init(lifetime: Duration = .seconds(15 * 60), capacity: Int = 100) {
        self.lifetime = lifetime
        self.capacity = capacity
    }

    func releases(for key: String, now: ContinuousClock.Instant) -> [MBRelease]? {
        guard let entry = entries[key], now - entry.date < lifetime else { return nil }
        return entry.releases
    }

    mutating func store(_ releases: [MBRelease], for key: String, now: ContinuousClock.Instant) {
        entries[key] = (now, releases)
        if entries.count > capacity, let oldest = entries.min(by: { $0.value.date < $1.value.date })?.key {
            entries[oldest] = nil
        }
    }
}

/// Minimal MusicBrainz + Cover Art Archive client, built on `URLSession` only.
/// MusicBrainz asks for ≤ 1 request/second and a meaningful User-Agent.
actor MusicBrainzClient {
    static let shared = MusicBrainzClient()

    /// MusicBrainz asks for a way to reach the app's maintainer in the User-Agent.
    /// MusicBrainz asks every client to name itself, with a way to contact its developer.
    private static let userAgent: String = {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0"
        return "Vinyls/\(version) ( https://kaelgh.github.io/vinyls/ )"
    }()

    private let session: URLSession
    private var schedule = RequestSchedule(interval: .seconds(1))
    private var cache = SearchCache()

    init() {
        let configuration = URLSessionConfiguration.default
        configuration.httpAdditionalHeaders = ["User-Agent": Self.userAgent, "Accept": "application/json"]
        configuration.requestCachePolicy = .useProtocolCachePolicy
        configuration.urlCache = URLCache(memoryCapacity: 2_000_000, diskCapacity: 20_000_000)
        session = URLSession(configuration: configuration)
    }

    /// Releases matching a scanned EAN / UPC barcode.
    func releases(barcode: String) async throws -> [MBRelease] {
        try await search("barcode:\(barcode)")
    }

    /// Free text search ("discovery daft punk"), restricted to vinyl and CD releases,
    /// or to one format / the artist name when asked.
    func releases(matching text: String, format: MediaFormat? = nil, artistOnly: Bool = false) async throws -> [MBRelease] {
        try await search(Self.luceneQuery(text, format: format, artistOnly: artistOnly))
    }

    /// Lucene query for a typed text. Spacing and case are normalized (Lucene ignores case),
    /// so "Daft  Punk " and "daft punk" share one request and one cache entry.
    static func luceneQuery(_ text: String, format: MediaFormat? = nil, artistOnly: Bool = false) -> String {
        let escaped = text.replacingOccurrences(of: "\"", with: " ")
            .split(whereSeparator: \.isWhitespace)
            .joined(separator: " ")
            .lowercased()
        let terms = artistOnly ? "artist:(\(escaped))" : "(\(escaped))"
        let formats = switch format {
        case .vinyl: vinylFormats
        case .cd: cdFormats
        case nil: vinylOrCDFormats
        }
        return "\(terms) AND \(formats)"
    }

    /// MusicBrainz indexes formats as exact values (`12" Vinyl`), so list the common ones.
    static let vinylFormats = #"(format:"12\" Vinyl" OR format:"10\" Vinyl" OR format:"7\" Vinyl" OR format:Vinyl)"#
    static let cdFormats = #"(format:CD OR format:"Enhanced CD" OR format:"HDCD")"#
    static let vinylOrCDFormats = "(\(vinylFormats) OR \(cdFormats))"

    /// Search results are kept 15 minutes (see `SearchCache`).
    func search(_ luceneQuery: String, limit: Int = 25, retries: Int = 2) async throws -> [MBRelease] {
        let key = "\(limit)|\(luceneQuery)"
        if let cached = cache.releases(for: key, now: .now) { return cached }
        var components = URLComponents(string: "https://musicbrainz.org/ws/2/release")!
        components.queryItems = [
            URLQueryItem(name: "query", value: luceneQuery),
            URLQueryItem(name: "limit", value: String(limit)),
            URLQueryItem(name: "fmt", value: "json"),
        ]
        let releases = try JSONDecoder().decode(
            MBSearchResponse.self, from: await get(components.url!, retries: retries)
        ).releases
        cache.store(releases, for: key, now: .now)
        return releases
    }

    /// Track list of a release, all media in order.
    func tracks(releaseID: String) async throws -> [Track] {
        var components = URLComponents(string: "https://musicbrainz.org/ws/2/release/\(releaseID)")!
        components.queryItems = [
            URLQueryItem(name: "inc", value: "recordings"),
            URLQueryItem(name: "fmt", value: "json"),
        ]
        return try JSONDecoder().decode(MBReleaseTracks.self, from: await get(components.url!)).tracks
    }

    /// A MusicBrainz web service call. MusicBrainz answers 503 when it is overloaded (or when
    /// the rate limit is exceeded): every request then waits for its `Retry-After`, and this one
    /// is retried up to `retries` times. The search endpoint often answers 503 for a second or
    /// two; a typed search is cancelled (and stops retrying) as soon as the text changes.
    private func get(_ url: URL, retries: Int = 2) async throws -> Data {
        var attempt = 0
        while true {
            try await waitForSlot()
            let (data, response) = try await session.data(from: url)
            let http = response as? HTTPURLResponse
            let status = http?.statusCode ?? 200
            if (200..<300).contains(status) { return data }
            guard status == 503 else { throw MusicBrainzError.badStatus(status) }
            attempt += 1
            let delay = http?.value(forHTTPHeaderField: "Retry-After").flatMap(Double.init)
                .map { Duration.seconds(min(max($0, 1), 30)) } ?? .seconds(2 * attempt)
            schedule.pause(until: .now + delay)
            guard attempt <= retries else { throw MusicBrainzError.badStatus(status) }
        }
    }

    private func waitForSlot() async throws {
        let slot = schedule.reserve(now: .now)
        guard slot > .now else { return }
        do {
            try await Task.sleep(until: slot)
        } catch {
            schedule.release(slot)
            throw error
        }
    }

    enum FrontCover {
        case found(Data)
        /// Neither the release nor its release group has one.
        case missing
        /// The archive couldn't be reached (offline…): worth asking again later.
        case unreachable
    }

    /// Front cover from the Cover Art Archive (release first, then release group).
    func frontCover(releaseID: String, releaseGroupID: String?) async -> FrontCover {
        var candidates = ["https://coverartarchive.org/release/\(releaseID)/front-500"]
        if let releaseGroupID {
            candidates.append("https://coverartarchive.org/release-group/\(releaseGroupID)/front-500")
        }
        for candidate in candidates {
            guard let url = URL(string: candidate) else { continue }
            guard let (data, response) = try? await session.data(from: url),
                  let status = (response as? HTTPURLResponse)?.statusCode
            else { return .unreachable }
            if status == 200 { return .found(data) }
            guard status == 404 else { return .unreachable }
        }
        return .missing
    }

    /// The small front covers shown in search results, release first then release group
    /// (the ones `ThumbnailCache` loads, and keeps on disk).
    nonisolated static func thumbnailURLs(releaseID: String, releaseGroupID: String?) -> [URL] {
        var urls = [URL(string: "https://coverartarchive.org/release/\(releaseID)/front-250")]
        if let releaseGroupID {
            urls.append(URL(string: "https://coverartarchive.org/release-group/\(releaseGroupID)/front-250"))
        }
        return urls.compactMap(\.self)
    }

    /// Images of a release on the Cover Art Archive: empty when it has none (404),
    /// `nil` when the archive couldn't be reached (worth asking again later).
    func coverArtImages(releaseID: String) async -> [CAAImage]? {
        guard let url = URL(string: "https://coverartarchive.org/release/\(releaseID)"),
              let (data, response) = try? await session.data(from: url),
              let status = (response as? HTTPURLResponse)?.statusCode
        else { return nil }
        if status == 404 { return [] }
        guard status == 200 else { return nil }
        return (try? JSONDecoder().decode(CAAIndex.self, from: data))?.images ?? []
    }

    func download(_ url: URL) async -> Data? {
        guard let (data, response) = try? await session.data(from: url),
              (response as? HTTPURLResponse)?.statusCode == 200
        else { return nil }
        return data
    }
}
