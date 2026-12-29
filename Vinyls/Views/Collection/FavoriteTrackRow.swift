import SwiftUI

/// A liked track in the collection: a small cover, the title, then the artist, the album and its
/// number on the record. Its heart removes it from the list.
struct FavoriteTrackRow: View {
    let found: FoundTrack
    let zoomNamespace: Namespace.ID
    let onRemove: () -> Void

    var body: some View {
        HStack(spacing: 14) {
            TrackCover(found: found, zoomNamespace: zoomNamespace)
            VStack(alignment: .leading, spacing: 2) {
                Text(found.track.title)
                    .font(.body)
                    .lineLimit(2)
                Text(verbatim: "\(found.album.artist) · \(found.albumAndNumber)")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(3)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            // Separators start under the text.
            .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }
            if let duration = found.track.duration {
                Text(duration, format: .time(pattern: .minuteSecond))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
            Image(systemName: "heart.fill")
                .foregroundStyle(.secondary)
                .frame(width: 44, height: 44)
                .contentShape(.rect)
                .onTapGesture(perform: onRemove)
                // 44 pt to touch, without moving the heart off the margin.
                .padding(.horizontal, -11)
                .accessibilityHidden(true)
        }
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
        .accessibilityAction(named: "Remove from Favorites", onRemove)
    }
}
