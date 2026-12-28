import SwiftUI

/// Five stars to rate an album: tapping the current rating removes it. Sliding a finger over the stars
/// makes them follow it until it lifts; before the first star, the rating is removed.
struct RatingControl: View {
    let rating: Int?
    let onRate: (Int?) -> Void

    /// Stars under the finger while it slides, 0 for none.
    @State private var sliding: Int?
    @State private var width: CGFloat = 0

    private var shown: Int { sliding ?? rating ?? 0 }

    var body: some View {
        HStack(spacing: 0) {
            ForEach(1...5, id: \.self) { star in
                StarImage(isFilled: star <= shown)
                    .font(.title2)
                    .frame(minWidth: 44, minHeight: 44)
            }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width.rounded() } action: { width = $0 }
        .contentShape(.rect)
        .onTapGesture { location in
            let star = max(stars(at: location.x), 1)
            onRate(star == rating ? nil : star)
        }
        .gesture(HorizontalSlide { x in
            sliding = stars(at: x)
        } onEnd: { isCancelled in
            // Saved once, when the finger lifts: a single change to undo.
            if let sliding, !isCancelled { onRate(sliding == 0 ? nil : sliding) }
            sliding = nil
        })
        .sensoryFeedback(.selection, trigger: shown)
        // One adjustable value for VoiceOver rather than five buttons.
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Rating")
        .accessibilityValue(rating.map { Text(rating: $0) } ?? Text("Not Rated"))
        .accessibilityAdjustableAction { direction in
            let current = rating ?? 0
            switch direction {
            case .increment: if current < 5 { onRate(current + 1) }
            case .decrement: if current > 0 { onRate(current == 1 ? nil : current - 1) }
            @unknown default: break
            }
        }
    }
}

private extension RatingControl {
    /// Number of stars up to `x`: 0 before the first one, 5 past the last.
    func stars(at x: CGFloat) -> Int {
        guard width > 0 else { return shown }
        return min(max(Int((x / width * 5).rounded(.up)), 0), 5)
    }
}

/// A horizontal pan that wins over the gestures around it (closing the page), and leaves the vertical ones to the scroll view.
private struct HorizontalSlide: UIGestureRecognizerRepresentable {
    let onSlide: (CGFloat) -> Void
    let onEnd: (_ isCancelled: Bool) -> Void

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let pan = UIPanGestureRecognizer()
        pan.maximumNumberOfTouches = 1
        pan.delegate = context.coordinator
        return pan
    }

    func handleUIGestureRecognizerAction(_ pan: UIPanGestureRecognizer, context: Context) {
        switch pan.state {
        case .began, .changed: onSlide(context.converter.localLocation.x)
        case .ended: onEnd(false)
        case .cancelled, .failed: onEnd(true)
        default: break
        }
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
            guard let pan = recognizer as? UIPanGestureRecognizer else { return true }
            let velocity = pan.velocity(in: pan.view)
            return abs(velocity.x) > abs(velocity.y)
        }

        func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
            other is UIPanGestureRecognizer
        }
    }
}

/// The rating of an album in the list.
struct RatingStars: View {
    let rating: Int

    var body: some View {
        HStack(spacing: 2) {
            ForEach(1...5, id: \.self) { StarImage(isFilled: $0 <= rating) }
        }
        .font(.caption)
        .accessibilityElement()
        .accessibilityLabel(Text(rating: rating))
    }
}

private struct StarImage: View {
    let isFilled: Bool

    var body: some View {
        // Two images rather than one that changes: its shape would switch a frame before its color.
        // They swap at once, even in an animated change (undo), but move with what's around them (page opening).
        if isFilled {
            Image(systemName: "star.fill").foregroundStyle(.yellow).transition(.identity)
        } else {
            Image(systemName: "star").foregroundStyle(.secondary).transition(.identity)
        }
    }
}

private extension Text {
    init(rating: Int) {
        self.init("^[\(rating) star](inflect: true) out of 5")
    }
}
