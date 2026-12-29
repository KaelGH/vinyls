import SwiftUI

/// Figma "Album": artwork + title / artist / year.
struct AlbumRow: View {
    let album: Album
    /// Namespace of the zoom transition to the album's detail view (source = the artwork).
    var zoomNamespace: Namespace.ID?
    /// Collection this row belongs to; `nil` in the list of all the albums.
    var collectionID: String?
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
            // Not from the search, where the discs stay out: the other list still has its own state to start from.
            .onGeometryChange(for: CGFloat?.self) { [rollViewport, reduceMotion] proxy in
                rollViewport.frame.isEmpty ? nil : reduceMotion ? 0 : AlbumArtwork.scrollRollIn(midY: proxy.frame(in: .global).midY, viewport: rollViewport)
            } action: { rollIn in
                if let rollIn { AlbumArtwork.listRollIn[album.persistentModelID] = rollIn }
            }
            .accessibilityHidden(true)
            .zoomSource(id: AlbumPage.rowID(of: album, in: collectionID), in: zoomNamespace)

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
                if let rating = album.rating {
                    RatingStars(rating: rating)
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

extension EnvironmentValues {
    /// Zoom source of the page last opened over the list (see `AlbumPage.zoomSource`).
    @Entry var openZoomSource: AnyHashable?
    /// Where that page stands.
    @Entry var zoomPhase = ZoomPhase.closed
}

extension View {
    /// Source of a zoom navigation transition, when there is a namespace.
    @ViewBuilder
    func zoomSource(id: some Hashable, in namespace: Namespace.ID?) -> some View {
        if let namespace {
            modifier(ZoomSource(id: AnyHashable(id), namespace: namespace))
        } else {
            self
        }
    }
}

/// iOS hides the source while its page is open with a rendering-only override (the layer itself
/// stays opaque), and on a real iPhone some artworks were still seen in the list behind their open
/// page. So the list hides it too, from outside the source, whose copy the transition animates.
///
/// When the list is scrolled while that copy is still settling into the row, the copy trails behind
/// the list instead of moving with it, and iOS keeps the source hidden until it is done. The row then
/// shows a twin of the artwork that iOS knows nothing about. The twin is laid out, unseen, as soon as
/// the page opens, so that its cover is already loaded when it is needed.
private struct ZoomSource: ViewModifier {
    let id: AnyHashable
    let namespace: Namespace.ID

    @Environment(\.openZoomSource) private var openSource
    @Environment(\.zoomPhase) private var openPhase

    func body(content: Content) -> some View {
        let phase = openSource == id ? openPhase : .closed
        content
            .matchedTransitionSource(id: id, in: namespace)
            // Clipped away rather than transparent: the copy would turn transparent as well.
            .clipShape(ZoomSourceClip(isHidden: phase == .open || phase == .overtaken))
            .overlay {
                if phase != .closed {
                    content
                        .clipShape(ZoomSourceClip(isHidden: phase != .overtaken))
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
            .animation(nil, value: phase)
    }
}

/// Nothing when hidden, otherwise everything, overflow included.
private nonisolated struct ZoomSourceClip: Shape {
    let isHidden: Bool

    func path(in rect: CGRect) -> Path {
        Path(isHidden ? .zero : rect.insetBy(dx: -200, dy: -200))
    }
}
