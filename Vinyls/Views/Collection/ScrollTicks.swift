import SwiftUI

extension View {
    /// Light haptic ticks while this list of albums scrolls, like a picker's: one per album's height
    /// scrolled, so the faster the scroll, the closer the ticks.
    /// `showsTracks`: one per track, whose rows are smaller.
    func scrollTicks(enabled: Bool, showsTracks: Bool = false) -> some View {
        modifier(ScrollTicks(enabled: enabled, showsTracks: showsTracks))
    }
}

/// Apart from the list, so that a tick doesn't redraw it.
struct ScrollTicks: ViewModifier {
    let enabled: Bool
    var showsTracks = false

    /// The user is scrolling, or the list is still gliding: not when the app scrolls by itself, nor
    /// with the section index, which has its own ticks.
    @State private var isScrolling = false
    @State private var count = 0
    /// Same as the cover in `AlbumRow`.
    @ScaledMetric(relativeTo: .body) private var coverSide: CGFloat = 100
    /// Same as `TrackCover`.
    @ScaledMetric(relativeTo: .body) private var trackCoverSide: CGFloat = 48

    func body(content: Content) -> some View {
        content
            .onScrollPhaseChange { _, phase in
                isScrolling = phase == .interacting || phase == .decelerating
            }
            // Cover and spacing of a row.
            .onScrollGeometryChange(for: Int.self) { [step = showsTracks ? min(trackCoverSide, 80) + 20 : min(coverSide, 140) + 32] geometry in
                let insets = geometry.contentInsets
                return Self.steps(
                    scrolled: geometry.contentOffset.y + insets.top,
                    scrollable: geometry.contentSize.height + insets.top + insets.bottom - geometry.containerSize.height,
                    step: step
                )
            } action: { _, steps in
                if enabled, isScrolling { count += 1 }
            }
            .sensoryFeedback(.selection, trigger: count)
    }

    /// Albums scrolled past, changing halfway through each one. Stays the same while the list
    /// bounces beyond its ends.
    nonisolated static func steps(scrolled: CGFloat, scrollable: CGFloat, step: CGFloat) -> Int {
        Int((min(max(scrolled, 0), max(scrollable, 0)) / step).rounded())
    }
}
