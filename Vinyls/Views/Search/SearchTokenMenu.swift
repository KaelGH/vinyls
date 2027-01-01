import SwiftData
import SwiftUI

/// What the search menu proposes for the typed text.
enum SearchSuggestion: Hashable {
    /// Complete the text with an artist or album of the collection, searching only the collection.
    case collection(CollectionCompletion)
    /// Keep the text and narrow the search with a token (Vinyl, CD, Artist).
    case scoped(SearchToken)
}

/// Photos-style menu floating just above the search field, shown once something is typed:
/// the best match in the collection, then "Vinyl: text", "CD: text", "Artist: text".
/// Compact, hugging its content on the leading side.
struct SearchTokenMenu: View {
    let query: String
    let tokens: [SearchToken]
    var onPick: (SearchSuggestion) -> Void

    @Query private var albums: [Album]
    /// Height of the floating search field (≈ 48 pt) plus a clear gap above it.
    @ScaledMetric(relativeTo: .body) private var searchFieldClearance: CGFloat = 76
    /// Long artist / album names are truncated past this width, so the menu stays compact.
    @ScaledMetric(relativeTo: .body) private var maxLabelWidth: CGFloat = 200
    @ScaledMetric(relativeTo: .body) private var minWidth: CGFloat = 180
    @ScaledMetric(relativeTo: .body) private var iconWidth: CGFloat = 24

    private var suggestions: [SearchSuggestion] {
        let format = tokens.lazy.compactMap(\.format).first
        let candidates = albums.filter { format == nil || $0.format == format }
        var result: [SearchSuggestion] = []
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if let best = CollectionCompletion.best(for: query, in: candidates.map { ($0.artist, $0.title) },
            tracks: candidates.map { $0.tracks(matching: text).map(\.title) }) {
            result.append(.collection(best))
        }
        let scoped = SearchToken.suggestions(after: tokens).filter { $0 != .collection }
        result += scoped.map(SearchSuggestion.scoped)
        return result
    }

    var body: some View {
        let suggestions = suggestions
        if !suggestions.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(suggestions, id: \.self) { suggestion in
                    Button { onPick(suggestion) } label: { row(suggestion) }
                        .buttonStyle(.plain)
                }
            }
            .padding(.vertical, 6)
            .frame(minWidth: minWidth, alignment: .leading)
            // Hug the rows: as wide as the longest one.
            .fixedSize(horizontal: true, vertical: false)
            .glassPanel(cornerRadius: 24)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 16)
            // The bottom safe area stops at the keyboard, under the floating search field: clear it.
            .padding(.bottom, isSearchFieldAtBottom ? searchFieldClearance : BarTouchGuard.bottomMargin)
        }
    }

    private func row(_ suggestion: SearchSuggestion) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon(suggestion))
                .foregroundStyle(.secondary)
                .frame(width: iconWidth)
                .accessibilityHidden(true)
            label(suggestion)
                .lineLimit(1)
                // Capped so the menu still fits a small screen at the largest text sizes.
                .frame(maxWidth: min(maxLabelWidth, 240), alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 20)
            if case .collection(let completion) = suggestion {
                Text(completion.count, format: .number)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                    // "3 albums" rather than a bare "3".
                    .accessibilityLabel(Text("^[\(completion.count) album](inflect: true)"))
            }
        }
        .font(.body)
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .contentShape(.rect)
    }

    private func icon(_ suggestion: SearchSuggestion) -> String {
        switch suggestion {
        case .collection(let completion):
            switch completion.kind {
            case .artist: "music.mic"
            case .title: albumsSymbol
            case .track: "music.note"
            }
        case .scoped(let token): token.systemImage
        }
    }

    /// Typed part in primary, completion in secondary (as in Photos); scoped rows read "Vinyl: text".
    private func label(_ suggestion: SearchSuggestion) -> Text {
        switch suggestion {
        case .collection(let completion):
            return Text(completion.text, highlighting: query)
        case .scoped(let token):
            return Text("\(Text("\(token.label):").foregroundStyle(.secondary)) \(query)")
        }
    }
}

extension Text {
    /// The searched part in primary, the rest in secondary (as in Photos).
    init(_ text: String, highlighting query: String) {
        guard let range = text.rangeOfSearch(query.trimmingCharacters(in: .whitespaces)) else {
            self.init(text)
            return
        }
        self.init("\(Text(text[..<range.lowerBound]).foregroundStyle(.secondary))\(Text(text[range]))\(Text(text[range.upperBound...]).foregroundStyle(.secondary))")
    }
}
