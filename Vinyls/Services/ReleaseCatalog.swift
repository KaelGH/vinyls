import Foundation

/// Client of the record catalogue made from the Discogs monthly export (see `catalog/`). It answers
/// in the shape of MusicBrainz's search, with IDs starting with `Album.discogsIDPrefix`.
actor CatalogClient {
    static let shared = CatalogClient()

    /// Host of the catalogue (`CATALOG_HOST` build setting); `nil` leaves the app on MusicBrainz alone.
    /// A computer of the local network answers in plain HTTP, a real server in HTTPS.
    nonisolated static let baseURL: URL? = {
        guard let host = Bundle.main.object(forInfoDictionaryKey: "CatalogHost") as? String, !host.isEmpty else { return nil }
        let name = host.split(separator: ":").first.map(String.init) ?? host
        return URL(string: "\(name == "localhost" || name.hasSuffix(".local") ? "http" : "https")://\(host)")
    }()

    private let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 6
        return URLSession(configuration: configuration)
    }()
    /// After a failure, searches go straight to MusicBrainz for a while instead of waiting each time.
    private var unavailableUntil: ContinuousClock.Instant?

    /// `nil` when the catalogue can't be reached.
    func releases(barcode: String) async throws -> ReleaseResults? {
        guard let results = try await search([URLQueryItem(name: "barcode", value: barcode)]) else { return nil }
        if results.releases.isEmpty, let upcA = ReleaseLookup.upcA(fromUPCE: barcode) {
            return try await search([URLQueryItem(name: "barcode", value: upcA)])
        }
        return results
    }

    func releases(matching text: String, format: MediaFormat?, artistOnly: Bool) async throws -> ReleaseResults? {
        var items = [URLQueryItem(name: "q", value: text)]
        if let format { items.append(URLQueryItem(name: "format", value: format.rawValue)) }
        if artistOnly { items.append(URLQueryItem(name: "artist", value: "1")) }
        return try await search(items)
    }

    /// The next page of `results`, found by the search at `url`.
    func more(_ results: ReleaseResults, from url: URL) async throws -> ReleaseResults {
        let next = url.appending(queryItems: [URLQueryItem(name: "offset", value: String(results.fetched))])
        guard let data = try await get(next) else { throw CatalogError.unavailable }
        let page = try JSONDecoder().decode(MBSearchResponse.self, from: data)
        var all = results
        all.releases += page.releases.filter { release in !results.releases.contains { $0.id == release.id } }
        all.fetched = page.releases.isEmpty ? all.total : all.fetched + page.releases.count
        return all
    }

    func tracks(discogsID: String) async throws -> [Track]? {
        guard let url = Self.baseURL?.appending(path: "releases/\(discogsID)/tracks"),
              let data = try await get(url)
        else { return nil }
        return try JSONDecoder().decode([Track].self, from: data)
    }

    private func search(_ items: [URLQueryItem]) async throws -> ReleaseResults? {
        guard let url = Self.baseURL?.appending(path: "releases").appending(queryItems: items),
              let data = try await get(url),
              let response = try? JSONDecoder().decode(MBSearchResponse.self, from: data)
        else { return nil }
        return ReleaseResults(
            releases: response.releases, match: .exact, luceneQuery: url.absoluteString, format: nil, strictFormat: false,
            total: response.count ?? response.releases.count, fetched: response.releases.count, source: .catalog(url)
        )
    }

    private func get(_ url: URL) async throws -> Data? {
        if let unavailableUntil, unavailableUntil > .now { return nil }
        do {
            let (data, response) = try await session.data(from: url)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
            unavailableUntil = nil
            return data
        } catch {
            // A search cancelled because the text changed says nothing about the server.
            try Task.checkCancellation()
            unavailableUntil = .now + .seconds(30)
            return nil
        }
    }
}

enum CatalogError: LocalizedError {
    case unavailable

    var errorDescription: String? {
        String(localized: "The record catalog can't be reached, please try again later.")
    }
}

/// Where releases are looked up: the Discogs catalogue first, which knows many more pressings,
/// then MusicBrainz when it finds nothing (it forgives typos) or can't be reached.
enum ReleaseSearch {
    static func releases(barcode: String) async throws -> ReleaseResults {
        if let found = try await CatalogClient.shared.releases(barcode: barcode), !found.releases.isEmpty { return found }
        return try await MusicBrainzClient.shared.releases(barcode: barcode)
    }

    static func releases(
        matching text: String, format: MediaFormat? = nil, artistOnly: Bool = false
    ) async throws -> ReleaseResults {
        if let found = try await CatalogClient.shared.releases(matching: text, format: format, artistOnly: artistOnly),
           !found.releases.isEmpty { return found }
        return try await MusicBrainzClient.shared.releases(matching: text, format: format, artistOnly: artistOnly)
    }

    static func more(_ results: ReleaseResults) async throws -> ReleaseResults {
        switch results.source {
        case .musicBrainz: try await MusicBrainzClient.shared.more(results)
        case .catalog(let url): try await CatalogClient.shared.more(results, from: url)
        }
    }

    /// Catalogue releases have no picture: finds their albums on MusicBrainz (in one request), whose
    /// covers the Cover Art Archive has. `nil` when there is nothing to add.
    static func addingAlbums(to results: ReleaseResults) async -> ReleaseResults? {
        guard case .catalog = results.source else { return nil }
        let missing = results.releases.filter { $0.releaseGroup == nil }.map(AlbumName.init)
        guard !missing.isEmpty, let groups = try? await MusicBrainzClient.shared.releaseGroups(for: missing) else { return nil }
        var updated = results
        for index in updated.releases.indices where updated.releases[index].releaseGroup == nil {
            updated.releases[index].releaseGroup = groups[AlbumName(updated.releases[index])]
        }
        return updated
    }

    private static var prefetches: [AlbumName: Task<Void, Never>] = [:]

    /// Finds the small covers of catalogue releases while the user reads the list: it takes several
    /// seconds, and goes on once the list is closed, for `prefetchedCover(of:)`.
    static func prefetchCovers(of results: ReleaseResults) {
        guard case .catalog = results.source else { return }
        let task = Task {
            guard let covered = await addingAlbums(to: results) else { return }
            // A barcode is nearly always one album; a text can match many.
            var groups: [String] = []
            for case let group? in covered.releases.map(\.releaseGroup?.id) where !groups.contains(group) { groups.append(group) }
            for group in groups.prefix(3) {
                _ = await ThumbnailCache.image(from: MusicBrainzClient.thumbnailURLs(releaseID: Album.discogsIDPrefix, releaseGroupID: group))
            }
        }
        prefetches = Dictionary(results.releases.map { (AlbumName($0), task) }) { first, _ in first }
    }

    /// Waits for the prefetch of this album, if any, rather than asking for the same things twice.
    static func prefetchedCover(of name: AlbumName) async {
        await prefetches[name]?.value
    }

    static func tracks(for album: Album) async throws -> [Track] {
        if let discogsID = album.discogsID {
            if let tracks = try await CatalogClient.shared.tracks(discogsID: discogsID) { return tracks }
            guard album.musicBrainzID != nil else { throw CatalogError.unavailable }
        }
        guard let releaseID = album.musicBrainzID else { return [] }
        return try await MusicBrainzClient.shared.tracks(releaseID: releaseID)
    }
}

/// An album by its artist and title, to recognize it from one database to the other:
/// case, accents and punctuation don't count.
nonisolated struct AlbumName: Hashable, Sendable {
    let artist: String
    let title: String

    init(artist: String, title: String) {
        self.artist = artist == "Various" ? "Various Artists" : artist
        self.title = title
    }

    init(_ release: MBRelease) {
        self.init(artist: release.artistName, title: release.title)
    }

    private static func key(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
            .replacingOccurrences(of: "&", with: "and")
            .filter { $0.isLetter || $0.isNumber }
    }

    private var keys: [String] { [Self.key(artist), Self.key(title)] }

    static func == (lhs: AlbumName, rhs: AlbumName) -> Bool { lhs.keys == rhs.keys }
    func hash(into hasher: inout Hasher) { hasher.combine(keys) }

    /// Same title, by the same artist or a credit that includes them ("C418" / "C418 feat. Laura Shigihara").
    func matches(_ other: AlbumName) -> Bool {
        let (mine, theirs) = (keys, other.keys)
        guard mine[1] == theirs[1], !mine[0].isEmpty, !theirs[0].isEmpty else { return false }
        return mine[0] == theirs[0] || mine[0].hasPrefix(theirs[0]) || theirs[0].hasPrefix(mine[0])
    }
}
