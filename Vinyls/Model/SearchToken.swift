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
        return scope.artistOnly ? artist.localizedStandardContains(query) : matches(query)
    }
}

/// Best completion of the typed text among the collection, for the first row of the search menu:
/// an artist or an album title, with how many albums it matches.
nonisolated struct CollectionCompletion: Hashable, Sendable {
    enum Kind: Hashable, Sendable { case artist, title }

    let kind: Kind
    let text: String
    let count: Int

    /// Ranking: names starting with the text, then names with a word starting with it, then names
    /// containing it; artists before titles at equal rank, then the one with more albums.
    static func best(for query: String, in albums: [(artist: String, title: String)]) -> CollectionCompletion? {
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return nil }

        func rank(_ value: String) -> Int? {
            if value.range(of: query, options: [.caseInsensitive, .diacriticInsensitive, .anchored]) != nil { return 0 }
            let words = value.split(whereSeparator: { !$0.isLetter && !$0.isNumber })
            if words.contains(where: { $0.range(of: query, options: [.caseInsensitive, .diacriticInsensitive, .anchored]) != nil }) {
                return 1
            }
            return value.localizedStandardContains(query) ? 2 : nil
        }

        var candidates: [(rank: Int, completion: CollectionCompletion)] = []
        for (kind, values) in [(Kind.artist, albums.map(\.artist)), (Kind.title, albums.map(\.title))] {
            let counts = Dictionary(values.map { ($0, 1) }, uniquingKeysWith: +)
            for (value, count) in counts {
                guard let rank = rank(value) else { continue }
                // Artists first at equal rank: "daft" → Daft Punk rather than Daft Club.
                let weighted = rank * 2 + (kind == .artist ? 0 : 1)
                candidates.append((weighted, CollectionCompletion(kind: kind, text: value, count: count)))
            }
        }
        return candidates.min {
            ($0.rank, -$0.completion.count, $0.completion.text) < ($1.rank, -$1.completion.count, $1.completion.text)
        }?.completion
    }
}
