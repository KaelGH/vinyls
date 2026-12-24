import SwiftUI
import UIKit

extension View {
    /// Swiping down from the search field lowers the keyboard, as from the message field in
    /// Messages. The field belongs to the system (`searchable`), so the gesture is watched on the
    /// window: it only acts when a drag starts on the field that is being edited and goes down.
    func keyboardSwipeDownDismiss() -> some View {
        background(KeyboardSwipeDismiss().accessibilityHidden(true))
    }
}

private struct KeyboardSwipeDismiss: UIViewRepresentable {
    func makeUIView(context: Context) -> Watcher { Watcher() }
    func updateUIView(_ uiView: Watcher, context: Context) {}

    final class Watcher: UIView, UIGestureRecognizerDelegate {
        private var pan: UIPanGestureRecognizer?
        /// The field being edited when the drag started on it, if it did.
        private weak var field: UITextField?
        /// How far down the finger must go before the keyboard is lowered.
        private static let threshold: CGFloat = 24
        /// Extra room around the field, which is a thin target for a swipe.
        private static let margin: CGFloat = 16

        override init(frame: CGRect) {
            super.init(frame: frame)
            isUserInteractionEnabled = false
        }

        required init?(coder: NSCoder) { fatalError() }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            if let pan, pan.view !== window { pan.view?.removeGestureRecognizer(pan) }
            guard let window else { return }
            let pan = pan ?? UIPanGestureRecognizer(target: self, action: #selector(handle))
            // Watch only: taps, cursor moves and scrolling go on as usual.
            pan.cancelsTouchesInView = false
            pan.delaysTouchesBegan = false
            pan.delaysTouchesEnded = false
            pan.delegate = self
            window.addGestureRecognizer(pan)
            self.pan = pan
        }

        override func removeFromSuperview() {
            if let pan { pan.view?.removeGestureRecognizer(pan) }
            super.removeFromSuperview()
        }

        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer
        ) -> Bool { true }

        /// Starts only on the search field being edited (or just around its capsule).
        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            guard let window, let field = Self.editedSearchField(in: window) else { return false }
            let target = field.superview ?? field
            let frame = target.convert(target.bounds, to: window).insetBy(dx: -Self.margin, dy: -Self.margin)
            return frame.contains(touch.location(in: window))
        }

        @objc private func handle(_ pan: UIPanGestureRecognizer) {
            guard let window else { return }
            switch pan.state {
            case .began:
                field = Self.editedSearchField(in: window)
            case .changed:
                let translation = pan.translation(in: window)
                guard let field, translation.y > Self.threshold, translation.y > abs(translation.x) else { return }
                self.field = nil
                // Like Return: the keyboard goes, the search and its results stay.
                field.resignFirstResponder()
            default:
                field = nil
            }
        }

        /// The search field (`UISearchTextField`) currently showing the keyboard, if any.
        private static func editedSearchField(in view: UIView) -> UISearchTextField? {
            if let field = view as? UISearchTextField, field.isFirstResponder { return field }
            for subview in view.subviews {
                if let field = editedSearchField(in: subview) { return field }
            }
            return nil
        }
    }
}
