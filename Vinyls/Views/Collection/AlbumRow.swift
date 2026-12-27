import SwiftUI

/// Figma "Album": artwork + title / artist / year.
struct AlbumRow: View {
    let album: Album
    /// Namespace of the zoom transition to the album's detail view (source = the artwork).
    var zoomNamespace: Namespace.ID?
    /// Search results show the barcode, to compare editions with the record in hand.
    var showsBarcode = false

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.rollViewport) private var rollViewport
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ScaledMetric(relativeTo: .body) private var coverSide: CGFloat = 100

    var body: some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12))
            : AnyLayout(HStackLayout(alignment: .top, spacing: 16))

        layout {
            AlbumArtwork(
                cover: CoverCache.image(for: album),
                isLoadingCover: CoverLoading.shared.contains(album),
                format: album.format,
                discs: album.discs,
                labels: CoverCache.labels(for: album),
                labelStyle: album.labelStyle,
                blankLabelColor: album.blankLabelColor,
                side: min(coverSide, 140),
                rollsWithScroll: true
            )
            // Remembered for the zoom transition, so the album page starts from what the list shows.
            .onGeometryChange(for: CGFloat.self) { [rollViewport, reduceMotion] proxy in
                reduceMotion ? 0 : AlbumArtwork.scrollRollIn(midY: proxy.frame(in: .global).midY, viewport: rollViewport)
            } action: { rollIn in
                AlbumArtwork.listRollIn[album.persistentModelID] = rollIn
            }
            .accessibilityHidden(true)
            .zoomSource(id: album.persistentModelID, in: zoomNamespace)

            VStack(alignment: .leading, spacing: 4) {
                Text(album.title)
                    .font(.body)
                    .foregroundStyle(.primary)
                    .lineLimit(2)
                Text(album.artist)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                if let year = album.year {
                    Text(String(year))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                if showsBarcode, let barcode = album.barcode, !barcode.isEmpty {
                    BarcodeText(barcode: barcode)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .combine)
        // The artwork is decorative: VoiceOver says what it shows ("2 vinyls, red splatter").
        .accessibilityValue(Text(album.discsDescription))
    }
}

/// A barcode as small secondary text, spoken as "Barcode 0123…" by VoiceOver.
struct BarcodeText: View {
    let barcode: String

    var body: some View {
        Text(barcode)
            .font(.caption.monospacedDigit())
            // Secondary, not tertiary: tertiary text falls below the 4.5:1 contrast of WCAG AA.
            .foregroundStyle(.secondary)
            .accessibilityLabel(Text("Barcode \(barcode)"))
    }
}

extension View {
    /// Source of a zoom navigation transition, when there is a namespace.
    @ViewBuilder
    func zoomSource(id: some Hashable, in namespace: Namespace.ID?) -> some View {
        if let namespace {
            matchedTransitionSource(id: id, in: namespace)
        } else {
            self
        }
    }
}
