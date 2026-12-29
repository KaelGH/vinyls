import Foundation

/// Search context picked from the suggestions above the search field (as in Photos), shown as a
/// token at the start of the field. Tokens combine, except Vinyl and CD which exclude each other.
nonisolated enum SearchToken: String, CaseIterable, Identifiable, Hashable, Sendable {
    case collection, vinyl, cd, artist

    var id: Self { self }

    var label: LocalizedStringResource {
        switch self {
        case .collection: "My Collection"
        case .vinyl: "Vinyl"
        case .cd: "CD"
        case .artist: "Artist"
        }
    }

    var systemImage: String {
        switch self {
        case .collection: "music.note.square.stack"
        case .vinyl: "record.circle"
        case .cd: "opticaldisc"
        case .artist: "music.mic"
        }
    }

    var format: MediaFormat? {
        switch self {
        case .vinyl: .vinyl
        case .cd: .cd
        case .collection, .artist: nil
        }
    }

    /// Tokens that can still be added next to `tokens`.
    static func suggestions(after tokens: [SearchToken]) -> [SearchToken] {
        allCases.filter { candidate in
            !tokens.contains(candidate)
                && !(candidate.format != nil && tokens.contains { $0.format != nil })
        }
    }
}

/// What a search looks for, from its text and tokens.
nonisolated struct SearchScope: Hashable, Sendable {
    var text: String
    var tokens: [SearchToken] = []

    var query: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
    /// Vinyl or CD only, when a format token is set.
    var format: MediaFormat? { tokens.lazy.compactMap(\.format).first }
    /// Match the artist name only.
    var artistOnly: Bool { tokens.contains(.artist) }
    /// MusicBrainz is searched unless the search is limited to the collection, from 3 characters
    /// (shorter queries are heavy for the server and match nothing useful), and not while a
    /// barcode is still being typed.
    var includesMusicBrainz: Bool {
        !tokens.contains(.collection) && query.count >= 3 && !ReleaseLookup.isPartialBarcode(query)
    }

    /// What the MusicBrainz search depends on: spacing and case don't change the request,
    /// so "daft" → "daft " → "Daft" doesn't search again.
    var onlineKey: OnlineKey {
        OnlineKey(
            query: includesMusicBrainz ? query.split(whereSeparator: \.isWhitespace).joined(separator: " ").lowercased() : "",
            format: format,
            artistOnly: artistOnly
        )
    }

    struct OnlineKey: Hashable, Sendable {
        let query: String
        let format: MediaFormat?
        let artistOnly: Bool
    }
    var isActive: Bool { !query.isEmpty || !tokens.isEmpty }
}

extension Album {
    func matches(_ scope: SearchScope) -> Bool {
        if let format = scope.format, self.format != format { return false }
        let query = scope.query
        guard !query.isEmpty else { return true }
        return scope.artistOnly ? artist.rangeOfSearch(query) != nil : matches(query)
    }

    /// Tracks of this album found by a search.
    func tracks(matching scope: SearchScope) -> [Track] {
        if let format = scope.format, self.format != format { return [] }
        return scope.artistOnly ? [] : tracks(matching: scope.query)
    }
}

/// A track of the collection, found by a search or liked, with the album it is on.
struct FoundTrack: Identifiable {
    /// Album and position among its found tracks (among all of them for a liked one): a title can be there twice.
    nonisolated struct ID: Hashable, Sendable {
        let releaseID: String
        let index: Int
    }

    let id: ID
    let album: Album
    let track: Track

    /// Number as printed on the record ("B2"), with the disc when it doesn't tell it: "2-4".
    var number: String {
        let isMultiDisc = (album.tracks ?? []).contains { $0.disc != 1 }
        return isMultiDisc && track.number.allSatisfy(\.isNumber) ? "\(track.disc)-\(track.number)" : track.number
    }

    /// Album then number: "Homework · A4", or "Moon Safari · #2" when it is only a number, as on a CD.
    /// The number never goes alone to the next line.
    var albumAndNumber: String {
        let mark = number.contains(where: \.isLetter) ? "" : "#"
        return "\(album.title)\u{A0}·\u{A0}\(mark)\(number)"
    }

    /// The liked tracks, in the order of the albums and of their tracks.
    static func liked(in albums: [Album]) -> [FoundTrack] {
        albums.flatMap { album in
            (album.tracks ?? []).enumerated().filter { $0.element.isLiked == true }.map { index, track in
                FoundTrack(id: ID(releaseID: album.releaseID, index: index), album: album, track: track)
            }
        }
    }

    /// Titles starting with the text first, then those with a word starting with it, then the others.
    static func all(in albums: [Album], matching scope: SearchScope) -> [FoundTrack] {
        let found = albums.flatMap { album in
            album.tracks(matching: scope).enumerated().map { index, track in
                (rank: track.title.searchRank(scope.query) ?? .max,
                 found: FoundTrack(id: ID(releaseID: album.releaseID, index: index), album: album, track: track))
            }
        }
        return found.sorted {
            guard $0.rank == $1.rank else { return $0.rank < $1.rank }
            let order = $0.found.track.title.localizedStandardCompare($1.found.track.title)
            guard order == .orderedSame else { return order == .orderedAscending }
            return ($0.found.album.title, $0.found.id.releaseID, $0.found.id.index)
                < ($1.found.album.title, $1.found.id.releaseID, $1.found.id.index)
        }.map(\.found)
    }
}

nonisolated extension String {
    /// Where the searched text is. Case and accents don't count, nor does the apostrophe: databases
    /// write ’ where the keyboard may type '.
    func rangeOfSearch(_ query: String, anchored: Bool = false) -> Range<String.Index>? {
        let options: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive]
        let text = straightApostrophes
        guard let range = text.range(of: query.straightApostrophes, options: anchored ? options.union(.anchored) : options, locale: .current)
        else { return nil }
        // Same characters, one for one.
        let start = index(startIndex, offsetBy: text.distance(from: text.startIndex, to: range.lowerBound))
        return start..<index(start, offsetBy: text.distance(from: range.lowerBound, to: range.upperBound))
    }

    /// 0 when it starts with the text, 1 when one of its words does, 2 when it only contains it.
    func searchRank(_ query: String) -> Int? {
        if rangeOfSearch(query, anchored: true) != nil { return 0 }
        let words = split(whereSeparator: { !$0.isLetter && !$0.isNumber })
        if words.contains(where: { String($0).rangeOfSearch(query, anchored: true) != nil }) { return 1 }
        return rangeOfSearch(query) != nil ? 2 : nil
    }

    private var straightApostrophes: String {
        contains("\u{2019}") ? replacingOccurrences(of: "\u{2019}", with: "'") : self
    }
}

/// Best completion of the typed text among the collection, for the first row of the search menu:
/// an artist, an album title or a track, with how many albums it matches.
nonisolated struct CollectionCompletion: Hashable, Sendable {
    enum Kind: Hashable, Sendable { case artist, title, track }

    let kind: Kind
    let text: String
    let count: Int

    /// Ranking: names starting with the text, then names with a word starting with it, then names
    /// containing it; at equal rank artists, then titles, then tracks, then the one with more albums.
    /// `tracks` are the matching titles of each album.
    static func best(
        for query: String, in albums: [(artist: String, title: String)], tracks: [[String]] = []
    ) -> CollectionCompletion? {
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return nil }

        var candidates: [(rank: Int, completion: CollectionCompletion)] = []
        // A title found twice on an album (a reprise, a remix) is still one album.
        let trackTitles = tracks.flatMap { Set($0) }
        for (order, (kind, values)) in [
            (Kind.artist, albums.map(\.artist)), (Kind.title, albums.map(\.title)), (Kind.track, trackTitles),
        ].enumerated() {
            let counts = Dictionary(values.map { ($0, 1) }, uniquingKeysWith: +)
            for (value, count) in counts {
                guard let rank = value.searchRank(query) else { continue }
                // Artists first at equal rank: "daft" → Daft Punk rather than Daft Club.
                let weighted = rank * 3 + order
                candidates.append((weighted, CollectionCompletion(kind: kind, text: value, count: count)))
            }
        }
        return candidates.min {
            ($0.rank, -$0.completion.count, $0.completion.text) < ($1.rank, -$1.completion.count, $1.completion.text)
        }?.completion
    }
}
