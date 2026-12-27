import Foundation

// MARK: - API models (subset of https://musicbrainz.org/doc/MusicBrainz_API)

nonisolated struct MBSearchResponse: Decodable, Sendable {
    let releases: [MBRelease]
    /// Number of releases matching the query, of which `releases` is one page.
    var count: Int?
}

/// One page of search results, with the number of releases matching in all.
nonisolated struct ReleasePage: Sendable {
    var releases: [MBRelease]
    var total: Int
}

/// Releases found for a barcode or a typed text, by the first query that found any:
/// the one asked for, then (for a text) without the format filter.
nonisolated struct ReleaseResults: Sendable {
    enum Match: Sendable {
        /// The query as typed.
        case exact
        /// Nothing in the format(s) asked for: editions in any format, or with none recorded.
        case anyFormat
    }

    enum Source: Hashable, Sendable {
        case musicBrainz
        /// The Discogs catalogue, by the search at this address.
        case catalog(URL)
    }

    var releases: [MBRelease]
    var match: Match
    /// Query that found them, for the next pages.
    let luceneQuery: String
    /// Format kept out of the results of a query without format filter.
    let format: MediaFormat?
    let strictFormat: Bool
    /// Releases matching the query in all, and how many of them were already fetched.
    var total: Int
    var fetched: Int
    var source: Source = .musicBrainz

    var hasMore: Bool { fetched < total }

    static let empty = ReleaseResults(
        releases: [], match: .exact, luceneQuery: "", format: nil, strictFormat: false, total: 0, fetched: 0
    )

    /// Keeps the releases of `format`; outside the exact query, also those whose format MusicBrainz
    /// doesn't know (the user then says which one they own).
    func filtered(_ releases: [MBRelease]) -> [MBRelease] {
        guard let format else { return releases }
        return releases.filter { $0.format == format || (!strictFormat && $0.format == nil) }
    }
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
    var releaseGroup: MBReleaseGroup?
    /// Reference printed on the spine and the label (Discogs catalogue only): tells apart the
    /// pressings that share a barcode.
    let catalogNumber: String?

    enum CodingKeys: String, CodingKey {
        case id, title, disambiguation, date, country, barcode, media
        case catalogNumber = "catalog-number"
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
        if let catalogNumber { parts.append(catalogNumber) }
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

nonisolated struct MBReleaseGroupSearch: Decodable, Sendable {
    let releaseGroups: [Group]

    enum CodingKeys: String, CodingKey { case releaseGroups = "release-groups" }

    struct Group: Decodable, Sendable {
        let id: String
        let title: String
        let primaryType: String?
        let artistCredit: [MBArtistCredit]?

        enum CodingKeys: String, CodingKey {
            case id, title
            case primaryType = "primary-type"
            case artistCredit = "artist-credit"
        }

        var name: AlbumName {
            AlbumName(artist: (artistCredit ?? []).map { $0.name + ($0.joinphrase ?? "") }.joined(), title: title)
        }
    }

    /// The group of this album; an album rather than a single of the same name.
    func group(for name: AlbumName) -> MBReleaseGroup? {
        let matching = releaseGroups.filter { $0.name.matches(name) }
        let best = matching.first { $0.primaryType == "Album" } ?? matching.first
        return best.map { MBReleaseGroup(id: $0.id, primaryType: $0.primaryType) }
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
    private var entries: [String: (date: ContinuousClock.Instant, page: ReleasePage)] = [:]

    init(lifetime: Duration = .seconds(15 * 60), capacity: Int = 100) {
        self.lifetime = lifetime
        self.capacity = capacity
    }

    func page(for key: String, now: ContinuousClock.Instant) -> ReleasePage? {
        guard let entry = entries[key], now - entry.date < lifetime else { return nil }
        return entry.page
    }

    mutating func store(_ page: ReleasePage, for key: String, now: ContinuousClock.Instant) {
        entries[key] = (now, page)
        if entries.count > capacity, let oldest = entries.min(by: { $0.value.date < $1.value.date })?.key {
            entries[oldest] = nil
        }
    }
}

/// Minimal MusicBrainz + Cover Art Archive client, built on `URLSession` only.
/// MusicBrainz asks for ≤ 1 request/second and a meaningful User-Agent.
actor MusicBrainzClient {
    static let shared = MusicBrainzClient()

    /// MusicBrainz asks every client to name itself, with a way to contact its developer.
    private static let userAgent: String = {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0"
        return "Vinyls/\(version) ( https://kaelgh.github.io/vinyls/ )"
    }()

    private let session: URLSession
    private var schedule = RequestSchedule(interval: .seconds(1))
    private var cache = SearchCache()
    /// Albums already looked for by name (`nil`: not on MusicBrainz).
    private var groups: [AlbumName: MBReleaseGroup?] = [:]

    init() {
        let configuration = URLSessionConfiguration.default
        configuration.httpAdditionalHeaders = ["User-Agent": Self.userAgent, "Accept": "application/json"]
        configuration.requestCachePolicy = .useProtocolCachePolicy
        configuration.urlCache = URLCache(memoryCapacity: 2_000_000, diskCapacity: 20_000_000)
        session = URLSession(configuration: configuration)
    }

    /// How long a request refused by a busy server is tried again.
    private static let patience = Duration.seconds(18)

    /// Results per page.
    static let pageSize = 25

    /// Releases matching a scanned or typed barcode. A UPC-E (the short code of small packages)
    /// is also looked up in its 12-digit form, the one MusicBrainz usually records.
    func releases(barcode: String) async throws -> ReleaseResults {
        let codes = [barcode] + [ReleaseLookup.upcA(fromUPCE: barcode)].compactMap(\.self)
        let query = "barcode:(\(codes.joined(separator: " OR ")))"
        return try await results(for: query, match: .exact, format: nil, strictFormat: false)
    }

    /// Free text search ("discovery daft punk", or a catalog number), restricted to vinyl and CD
    /// releases, or to one format / the artist name when asked. When that finds nothing, searches
    /// again without the format filter: a format missing on MusicBrainz shouldn't hide a record.
    func releases(matching text: String, format: MediaFormat? = nil, artistOnly: Bool = false) async throws -> ReleaseResults {
        let exact = try await results(
            for: Self.luceneQuery(text, format: format, artistOnly: artistOnly),
            match: .exact, format: format, strictFormat: true
        )
        guard exact.releases.isEmpty else { return exact }
        let anyFormat = try await results(
            for: Self.luceneQuery(text, format: format, artistOnly: artistOnly, anyFormat: true),
            match: .anyFormat, format: format, strictFormat: false
        )
        return anyFormat
    }

    /// The next page of `results`.
    func more(_ results: ReleaseResults) async throws -> ReleaseResults {
        let page = try await search(results.luceneQuery, offset: results.fetched)
        var next = results
        next.releases += results.filtered(page.releases).filter { release in
            !results.releases.contains { $0.id == release.id }
        }
        next.fetched += max(page.releases.count, 1)
        next.total = page.total
        if page.releases.isEmpty { next.fetched = next.total }
        return next
    }

    private func results(
        for query: String, match: ReleaseResults.Match, format: MediaFormat?, strictFormat: Bool
    ) async throws -> ReleaseResults {
        let page = try await search(query)
        var results = ReleaseResults(
            releases: [], match: match, luceneQuery: query, format: format, strictFormat: strictFormat,
            total: page.total, fetched: page.releases.count
        )
        results.releases = results.filtered(page.releases)
        return results
    }

    /// Lucene query for a typed text. Spacing and case are normalized (Lucene ignores case),
    /// so "Daft  Punk " and "daft punk" share one request and one cache entry. Lucene operators
    /// are escaped ("AC/DC" would otherwise be read as a regular expression). Words of 4 letters
    /// or more also match close spellings ("discovry"), ranked below the exact word. Text that
    /// looks like a catalog number ("V 2940") also searches the catalog numbers.
    static func luceneQuery(
        _ text: String, format: MediaFormat? = nil, artistOnly: Bool = false, anyFormat: Bool = false
    ) -> String {
        let words = words(of: text)
        var terms = words.map(term).joined(separator: " ")
        terms = artistOnly ? "artist:(\(terms))" : "(\(terms))"
        if !artistOnly, looksLikeCatalogNumber(words) {
            let phrase = words.joined(separator: " ")
            let compact = words.joined().filter { $0.isLetter || $0.isNumber }
            terms = "(\(terms) OR catno:\"\(phrase)\" OR catno:\(compact))"
        }
        return anyFormat ? terms : "\(terms) AND \(formatFilter(format))"
    }

    /// A word, or the word or a close spelling of it when it has 4 letters or more.
    private static func term(_ word: String) -> String {
        let letters = word.filter { $0.isLetter || $0.isNumber }
        guard letters.count >= 4, !letters.allSatisfy(\.isNumber) else { return escaped(word) }
        return "(\(escaped(word)) OR \(letters)~)"
    }

    private static func words(of text: String) -> [String] {
        text.replacingOccurrences(of: "\"", with: " ")
            .split(whereSeparator: \.isWhitespace)
            .map { $0.lowercased() }
    }

    private static func formatFilter(_ format: MediaFormat?) -> String {
        switch format {
        case .vinyl: vinylFormats
        case .cd: cdFormats
        case nil: vinylOrCDFormats
        }
    }

    /// A short code mixing letters and digits, or digits with a separator: "V 2940", "CDV2867",
    /// "88985-31234". Not a year or a title with a number ("1989", "Volume 2").
    static func looksLikeCatalogNumber(_ words: [String]) -> Bool {
        let joined = words.joined()
        guard words.count <= 3, (3...20).contains(joined.count), joined.contains(where: \.isNumber) else { return false }
        let hasLetters = joined.contains(where: \.isLetter)
        let lettersAndDigitsTouch = words.contains { word in
            word.contains(where: \.isLetter) && word.contains(where: \.isNumber)
        }
        let separated = !hasLetters && (words.count > 1 || joined.contains { "-./".contains($0) })
        let shortPrefix = words.count > 1 && hasLetters && words.allSatisfy { $0.count <= 5 }
            && words.last!.allSatisfy(\.isNumber)
        return lettersAndDigitsTouch || separated || shortPrefix
    }

    /// Lucene's special characters, escaped with a backslash.
    private static func escaped(_ word: String) -> String {
        var result = ""
        for character in word {
            if "+-&|!(){}[]^~*?:\\/".contains(character) { result.append("\\") }
            result.append(character)
        }
        return result
    }

    /// MusicBrainz indexes formats as exact values (`12" Vinyl`), so list the common ones.
    static let vinylFormats = #"(format:"12\" Vinyl" OR format:"10\" Vinyl" OR format:"7\" Vinyl" OR format:Vinyl)"#
    static let cdFormats = #"(format:CD OR format:"Enhanced CD" OR format:"HDCD")"#
    static let vinylOrCDFormats = "(\(vinylFormats) OR \(cdFormats))"

    /// Search results are kept 15 minutes (see `SearchCache`).
    func search(_ luceneQuery: String, offset: Int = 0) async throws -> ReleasePage {
        let key = "\(Self.pageSize)|\(offset)|\(luceneQuery)"
        if let cached = cache.page(for: key, now: .now) { return cached }
        var components = URLComponents(string: "https://musicbrainz.org/ws/2/release")!
        components.queryItems = [
            URLQueryItem(name: "query", value: luceneQuery),
            URLQueryItem(name: "limit", value: String(Self.pageSize)),
            URLQueryItem(name: "offset", value: String(offset)),
            URLQueryItem(name: "fmt", value: "json"),
        ]
        let response = try JSONDecoder().decode(
            MBSearchResponse.self, from: await get(components.url!)
        )
        let page = ReleasePage(releases: response.releases, total: response.count ?? response.releases.count)
        cache.store(page, for: key, now: .now)
        return page
    }

    /// The MusicBrainz albums with these names, in one request (names it doesn't know are left out).
    func releaseGroups(for names: [AlbumName]) async throws -> [AlbumName: MBReleaseGroup] {
        let unknown = Set(names).subtracting(groups.keys)
        if !unknown.isEmpty {
            func phrase(_ text: String) -> String {
                "\"" + text.replacingOccurrences(of: "\\", with: " ").replacingOccurrences(of: "\"", with: " ") + "\""
            }
            let query = unknown.map { "(artist:\(phrase($0.artist)) AND releasegroup:\(phrase($0.title)))" }.joined(separator: " OR ")
            var components = URLComponents(string: "https://musicbrainz.org/ws/2/release-group")!
            components.queryItems = [
                URLQueryItem(name: "query", value: query),
                URLQueryItem(name: "limit", value: "100"),
                URLQueryItem(name: "fmt", value: "json"),
            ]
            let found = try JSONDecoder().decode(MBReleaseGroupSearch.self, from: await get(components.url!))
            if groups.count > 1000 { groups = [:] }
            for name in unknown { groups[name] = .some(found.group(for: name)) }
        }
        return names.reduce(into: [:]) { result, name in
            if let group = groups[name] ?? nil { result[name] = group }
        }
    }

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
    /// is retried for `patience`. At busy times most requests are refused, whatever their pace, and
    /// only a few tries in a row get through; a typed search is cancelled (and stops retrying) as
    /// soon as the text changes.
    private func get(_ url: URL) async throws -> Data {
        let start = ContinuousClock.now
        while true {
            try await waitForSlot()
            let (data, response) = try await session.data(from: url)
            let http = response as? HTTPURLResponse
            let status = http?.statusCode ?? 200
            if (200..<300).contains(status) { return data }
            guard status == 503 else { throw MusicBrainzError.badStatus(status) }
            let delay = http?.value(forHTTPHeaderField: "Retry-After").flatMap(Double.init)
                .map { Duration.seconds(min(max($0, 1), 30)) } ?? .seconds(2)
            schedule.pause(until: .now + delay)
            guard .now - start + delay < Self.patience else { throw MusicBrainzError.badStatus(status) }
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
    func frontCover(releaseID: String?, releaseGroupID: String?) async -> FrontCover {
        var candidates: [String] = []
        if let releaseID { candidates.append("https://coverartarchive.org/release/\(releaseID)/front-500") }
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
        var urls: [URL?] = []
        if !releaseID.hasPrefix(Album.discogsIDPrefix) {
            urls.append(URL(string: "https://coverartarchive.org/release/\(releaseID)/front-250"))
        }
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
