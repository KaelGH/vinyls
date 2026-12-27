import SwiftUI
import UIKit

extension View {
    /// Lets iOS offer to undo or redo when the iPhone is shaken: it only does so when something on
    /// screen is the first responder, which SwiftUI gives to text fields only. Apply it to the root view.
    func undoResponder() -> some View {
        background(UndoResponder().accessibilityHidden(true))
    }
}

/// Invisible view that is first responder whenever no text field is.
private struct UndoResponder: UIViewRepresentable {
    func makeUIView(context: Context) -> ResponderView { ResponderView() }
    func updateUIView(_ uiView: ResponderView, context: Context) {}

    final class ResponderView: UIView {
        override var canBecomeFirstResponder: Bool { true }

        /// Nothing to undo while a sheet is open: it would change the collection hidden behind it,
        /// or even remove the album being edited. Text fields have their own undo.
        override var undoManager: UndoManager? { isCovered ? nil : super.undoManager }

        private var isCovered: Bool { window?.rootViewController?.presentedViewController != nil }

        override init(frame: CGRect) {
            super.init(frame: frame)
            isUserInteractionEnabled = false
            let center = NotificationCenter.default
            // An action was just registered, or a text field was left.
            center.addObserver(self, selector: #selector(takeOver), name: CollectionHistory.didRegister, object: nil)
            center.addObserver(self, selector: #selector(takeOverAfterKeyboard), name: UIResponder.keyboardDidHideNotification, object: nil)
        }

        required init?(coder: NSCoder) { fatalError() }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            if window != nil { takeOver() }
        }

        /// A sheet keeps its own responder: UIKit gives this one its role back once it is closed.
        @objc private func takeOverAfterKeyboard() {
            if !isCovered { takeOver() }
        }

        /// Never takes the keyboard away from a text field.
        @objc private func takeOver() {
            Task {
                guard let window, window.firstResponder == nil else { return }
                becomeFirstResponder()
            }
        }
    }
}

private extension UIView {
    var firstResponder: UIView? {
        if isFirstResponder { return self }
        for view in subviews {
            if let responder = view.firstResponder { return responder }
        }
        return nil
    }
}
