import SwiftUI

enum BarTouchGuard {
    /// Room above the bottom bar where taps are ignored too, so aiming a little high for a bar button
    /// doesn't reach the row just above it. The list ends with the same margin, which keeps its last
    /// row fully tappable.
    static let bottomMargin: CGFloat = 24
}

extension View {
    /// Rows scroll behind the translucent top and bottom bars, where they are still visible but must
    /// not react: a touch that just misses a bar button would open or add an album. Taps are only
    /// let through between the bars; the bars themselves are drawn above and keep working.
    /// - Parameter bottomClearance: extra height to protect above the bottom safe area (more when the
    ///   search field floats over the keyboard).
    func ignoresTapsBehindBars(bottomClearance: CGFloat = BarTouchGuard.bottomMargin) -> some View {
        overlay {
            GeometryReader { proxy in
                // Placed from the edges of the safe area: a stack that ignores it stops short of the bottom
                // of the screen over the keyboard, which raised the shield onto the search menu's last row.
                ZStack(alignment: .top) {
                    TouchShield()
                        .frame(height: proxy.safeAreaInsets.top)
                        .offset(y: -proxy.safeAreaInsets.top)
                    TouchShield()
                        .frame(height: proxy.safeAreaInsets.bottom + bottomClearance)
                        .offset(y: proxy.size.height - bottomClearance)
                }
            }
            .accessibilityHidden(true)
        }
    }
}

/// Invisible area that swallows taps.
private struct TouchShield: View {
    var body: some View {
        Color.clear
            .contentShape(.rect)
            .onTapGesture {}
    }
}
