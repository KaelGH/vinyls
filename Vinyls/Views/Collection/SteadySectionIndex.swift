import SwiftUI
import UIKit

extension View {
    /// Keeps the letters of the section index in shape while the keyboard changes the height of the list:
    /// iOS animates the height of the index, and stretches its letters along with it.
    func steadySectionIndex() -> some View {
        background(SteadySectionIndex().accessibilityHidden(true))
    }
}

/// Only reads public UIView properties: if iOS builds the list differently one day, nothing changes.
private struct SteadySectionIndex: UIViewRepresentable {
    func makeUIView(context: Context) -> Watcher { Watcher() }
    func updateUIView(_ uiView: Watcher, context: Context) {}

    final class Watcher: UIView {
        override init(frame: CGRect) {
            super.init(frame: frame)
            isUserInteractionEnabled = false
            // Sent before the list is laid out for the keyboard.
            for name in [UIResponder.keyboardWillShowNotification, UIResponder.keyboardWillHideNotification] {
                NotificationCenter.default.addObserver(self, selector: #selector(steady), name: name, object: nil)
            }
        }

        required init?(coder: NSCoder) { fatalError() }

        @objc private func steady() {
            guard window != nil, let list else { return }
            // The index is the only control the list holds beside its rows.
            for case let index as UIControl in list.subviews where !(index is UIRefreshControl) {
                index.contentMode = .center
            }
        }

        /// The list this view is the background of.
        private var list: UICollectionView? {
            var view = superview
            while let current = view {
                if let list = Self.firstList(in: current) { return list }
                view = current.superview
            }
            return nil
        }

        private static func firstList(in view: UIView) -> UICollectionView? {
            if let list = view as? UICollectionView { return list }
            for subview in view.subviews {
                if let list = firstList(in: subview) { return list }
            }
            return nil
        }
    }
}
