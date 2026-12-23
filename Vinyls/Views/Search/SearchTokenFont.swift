import UIKit

/// The search field SwiftUI hosts reports the default text size ("Large") in its traits, while its own
/// font follows the user's setting. Tokens size their text from those traits, so with a smaller (or
/// larger) setting the token text didn't match the text typed next to it, unlike Photos.
/// This gives the field the user's actual text size.
@MainActor
enum SearchTokenFont {
    static func match() {
        DispatchQueue.main.async {
            let category = UIApplication.shared.preferredContentSizeCategory
            for scene in UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }) {
                for window in scene.windows { apply(category, in: window) }
            }
        }
    }

    private static func apply(_ category: UIContentSizeCategory, in view: UIView) {
        if let field = view as? UISearchTextField {
            if field.traitCollection.preferredContentSizeCategory != category {
                field.traitOverrides.preferredContentSizeCategory = category
            }
            return
        }
        view.subviews.forEach { apply(category, in: $0) }
    }
}
