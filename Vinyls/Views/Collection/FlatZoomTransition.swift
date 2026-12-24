import SwiftUI
import UIKit

extension View {
    /// Removes the drop shadow around the page and the dimming of the page below that the zoom
    /// navigation transitions of this navigation stack add (SwiftUI exposes no option for them), so
    /// a page just grows out of the list instead of floating over it as a card. Apply it to the
    /// root view of the stack, which is in the window before any transition starts.
    func flatZoomTransition() -> some View {
        background(FlatZoomTransition().accessibilityHidden(true))
    }
}

/// While a navigation transition runs (push, pop, interactive swipe, drag down or pinch), looks
/// through the window right before each frame is committed and flattens:
/// - large shadows on the views UIKit lays over the window to animate the card;
/// - the translucent black (or empty effect) view dimming the page below.
/// It only reads public UIView / CALayer properties, so if iOS draws the transition differently
/// one day, it simply finds nothing to change.
private struct FlatZoomTransition: UIViewRepresentable {
    func makeUIView(context: Context) -> Watcher { Watcher() }
    func updateUIView(_ uiView: Watcher, context: Context) {}

    final class Watcher: UIView {
        private weak var watchedWindow: UIWindow?
        private weak var navigation: UINavigationController?
        private var observer: CFRunLoopObserver?
        /// Last time this stack's navigation was seen transitioning.
        private var lastTransition: CFTimeInterval = 0
        /// UIKit removes its animation containers a moment after the transition coordinator is
        /// gone: keep flattening that long.
        private static let afterTransition: CFTimeInterval = 0.5

        override init(frame: CGRect) {
            super.init(frame: frame)
            isUserInteractionEnabled = false
        }

        required init?(coder: NSCoder) { fatalError() }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            guard let window else { return }
            watchedWindow = window
            navigation = Self.navigationController(of: self)
            if observer == nil { startObserving() }
            flattenIfNeeded(force: true)
        }

        /// Runs at the end of every main run loop pass, just before Core Animation commits the frame
        /// (its own observer has order 2 000 000), so the shadow and dimming UIKit just set up are
        /// removed before they are ever drawn. Outside this stack's transitions it only checks one
        /// property, and leaves sheets, alerts and menus (which have their own shadows and dimming)
        /// alone: nothing is changed while one is presented.
        private func startObserving() {
            let observer = CFRunLoopObserverCreateWithHandler(
                nil, CFRunLoopActivity.beforeWaiting.rawValue, true, 1_999_000
            ) { [weak self] observer, _ in
                MainActor.assumeIsolated {
                    guard let self else {
                        if let observer { CFRunLoopObserverInvalidate(observer) }
                        return
                    }
                    self.flattenIfNeeded()
                }
            }
            CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .commonModes)
            self.observer = observer
        }

        private func flattenIfNeeded(force: Bool = false) {
            guard let window = watchedWindow else { return }
            // A sheet, alert or menu presented over the app has its own shadow and dimming: never
            // touch them (their presentation also has a transition coordinator, seen through the
            // navigation controller, which must not count as a page transition).
            if window.rootViewController?.presentedViewController != nil {
                lastTransition = 0
                return
            }
            let now = CACurrentMediaTime()
            if let navigation, let coordinator = navigation.transitionCoordinator,
               Self.isPageTransition(coordinator, in: navigation) {
                lastTransition = now
            }
            // The window always holds UIKit containers besides the root view: their presence
            // doesn't mean a transition is running, so the coordinator decides.
            guard force || now - lastTransition < Self.afterTransition else { return }
            let root = window.rootViewController?.view
            let overlays = window.subviews.filter { $0 !== root }
            let size = window.bounds.size
            // The card is animated in containers laid directly on the window: any large shadow there
            // belongs to it, whatever its size (it shrinks while dragged down).
            for overlay in overlays { Self.flatten(overlay, size: size, anyShadow: true) }
            if let root { Self.flatten(root, size: size, anyShadow: false) }
        }

        /// A push or pop of this stack: both ends are its own pages (not a presented sheet).
        private static func isPageTransition(
            _ coordinator: UIViewControllerTransitionCoordinator, in navigation: UINavigationController
        ) -> Bool {
            guard let from = coordinator.viewController(forKey: .from),
                  let to = coordinator.viewController(forKey: .to) else { return false }
            return from.navigationController === navigation && to.navigationController === navigation
        }

        private static func flatten(_ view: UIView, size: CGSize, anyShadow: Bool) {
            let isFullScreen = view.bounds.width >= size.width - 1 && view.bounds.height >= size.height - 1
            let layer = view.layer
            let castsShadow = layer.shadowOpacity > 0 || layer.presentation().map { $0.shadowOpacity > 0 } == true
            if castsShadow, isFullScreen || (anyShadow && layer.shadowRadius >= 20) {
                layer.shadowOpacity = 0
                // On device UIKit keeps driving this shadow from outside the layer's model and
                // animations, whatever its opacity, color or path: clipping the card to its own
                // bounds is what stops it from being drawn around the card.
                if anyShadow, !layer.masksToBounds { layer.masksToBounds = true }
            }
            if isFullScreen, !view.isHidden, isDimming(view) {
                // Hidden rather than made transparent, so an alpha / color animation can't bring it back.
                view.isHidden = true
            }
            for subview in view.subviews { flatten(subview, size: size, anyShadow: anyShadow) }
        }

        /// A full-screen view with nothing in it that is either an effect view or plain translucent black.
        private static func isDimming(_ view: UIView) -> Bool {
            if let effectView = view as? UIVisualEffectView {
                return effectView.contentView.subviews.isEmpty
            }
            guard view.subviews.isEmpty, let color = view.backgroundColor else { return false }
            var white: CGFloat = 1, alpha: CGFloat = 0
            guard color.getWhite(&white, alpha: &alpha) else { return false }
            return white < 0.05 && alpha > 0 && alpha < 1
        }

        private static func navigationController(of view: UIView) -> UINavigationController? {
            var responder: UIResponder? = view
            while let current = responder {
                if let controller = current as? UIViewController, let navigation = controller.navigationController {
                    return navigation
                }
                responder = current.next
            }
            return nil
        }
    }
}
