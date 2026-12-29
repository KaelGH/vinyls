import UIKit

extension UIImage {
    /// Icon of a submenu with a checkmark on its left, where a menu draws those of its other rows:
    /// iOS has no checkmark for submenus. The checkmark is outside of the alignment rectangle, so
    /// that the icon stays in line with the others.
    static func checkedMenuIcon(_ systemName: String) -> UIImage? {
        let font = UIFont.preferredFont(forTextStyle: .body)
        guard let icon = UIImage(systemName: systemName, withConfiguration: SymbolConfiguration(font: font)),
              let check = UIImage(systemName: "checkmark", withConfiguration: SymbolConfiguration(pointSize: font.pointSize * 0.7, weight: .semibold))
        else { return nil }
        // Between the centers of both, as in the other rows.
        let distance = font.pointSize * 28 / 17
        let margin = distance + check.size.width / 2 - icon.size.width / 2
        let size = CGSize(width: margin + icon.size.width, height: icon.size.height)
        return UIGraphicsImageRenderer(size: size).image { _ in
            check.draw(at: CGPoint(x: 0, y: (size.height - check.size.height) / 2))
            icon.draw(at: CGPoint(x: margin, y: 0))
        }
        .withAlignmentRectInsets(UIEdgeInsets(top: 0, left: margin, bottom: 0, right: 0))
        .withRenderingMode(.alwaysTemplate)
    }
}
