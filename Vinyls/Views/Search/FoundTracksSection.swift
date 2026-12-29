import SwiftUI

/// Tracks of the collection found by a search, below the albums: a small cover, the title, then the
/// album and the number on the record. Tapping one opens its album.
struct FoundTracksSection: View {
    let tracks: [FoundTrack]
    let query: String
    let zoomNamespace: Namespace.ID
    let onOpen: (FoundTrack) -> Void

    @AppStorage("search.showsTracks") private var isExpanded = true
    /// Search whose tracks are all shown: a common word is in many titles, which would push the
    /// online records far down.
    @State private var expandedQuery: String?
    private static let limit = 5

    var body: some View {
        // One more is shown rather than hidden behind a button.
        let showsAll = expandedQuery == query || tracks.count <= Self.limit + 1
        let shown = !isExpanded ? [] : showsAll ? tracks[...] : tracks.prefix(Self.limit)
        Section {
            ForEach(shown) { found in
                let isLast = showsAll && found.id == shown.last?.id
                Button { onOpen(found) } label: { FoundTrackRow(found: found, zoomNamespace: zoomNamespace) }
                    // List buttons tint their whole label with the accent color: keep text in label colors.
                    .foregroundStyle(.primary)
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets(
                        top: 10, leading: 24, bottom: isLast ? ResultsSectionHeader.bottomInset : 10, trailing: 28
                    ))
            }
            if isExpanded, !showsAll {
                Button("Show All \(tracks.count) Tracks") { withAnimation { expandedQuery = query } }
                    .foregroundStyle(.tint)
                    .listRowSeparator(.hidden, edges: .bottom)
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets(
                        top: 10, leading: 24, bottom: ResultsSectionHeader.bottomInset, trailing: 28
                    ))
            }
        } header: {
            ResultsSectionHeader(title: "Tracks", count: tracks.count, isExpanded: $isExpanded)
        }
    }
}

private struct FoundTrackRow: View {
    let found: FoundTrack
    let zoomNamespace: Namespace.ID

    var body: some View {
        HStack(spacing: 14) {
            TrackCover(found: found, zoomNamespace: zoomNamespace)
            VStack(alignment: .leading, spacing: 2) {
                Text(found.track.title)
                    .font(.body)
                    .lineLimit(2)
                Text(verbatim: found.albumAndNumber)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            // Separators start under the text.
            .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }
        }
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
    }
}

/// Small cover of a track's album, which the page zooms out of.
struct TrackCover: View {
    let found: FoundTrack
    let zoomNamespace: Namespace.ID

    @ScaledMetric(relativeTo: .body) private var side: CGFloat = 48

    var body: some View {
        cover
            .frame(width: min(side, 80), height: min(side, 80))
            .clipShape(.rect(cornerRadius: 4))
            .accessibilityHidden(true)
            .zoomSource(id: found.id, in: zoomNamespace)
    }

    @ViewBuilder
    private var cover: some View {
        if let image = CoverCache.image(for: found.album) {
            Image(uiImage: image).resizable().scaledToFill()
        } else {
            Image(systemName: "music.note")
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(.quaternary)
        }
    }
}
