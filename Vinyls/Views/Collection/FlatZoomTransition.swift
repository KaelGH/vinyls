import SwiftUI
import UIKit

extension View {
    /// Removes the drop shadow around the page and the dimming of the page below that the zoom
    /// navigation transitions of this navigation stack add (SwiftUI exposes no option for them), so
    /// a page just grows out of the list instead of floating over it as a card. Apply it to the
    /// list, which is in the window before any transition starts.
    /// `onPhase` tells where the page opened over that list stands.
    func flatZoomTransition(onPhase: @escaping (ZoomPhase) -> Void) -> some View {
        background(FlatZoomTransition(onPhase: onPhase).accessibilityHidden(true))
    }
}

/// Where a page zooming out of the list, or back into it, stands.
enum ZoomPhase {
    case closed
    /// On its way, or settling back into its row.
    case moving
    case open
    /// Landed, but the list was scrolled before iOS was done moving the copy of the artwork.
    case overtaken
}

/// While a navigation transition runs (push, pop, interactive swipe, drag down or pinch), looks
/// through the window right before each frame is committed and flattens:
/// - large shadows on the views UIKit lays over the window to animate the card;
/// - the translucent black (or empty effect) view dimming the page below.
/// It only reads public UIView / CALayer properties, so if iOS draws the transition differently
/// one day, it simply finds nothing to change.
private struct FlatZoomTransition: UIViewRepresentable {
    let onPhase: (ZoomPhase) -> Void

    func makeUIView(context: Context) -> Watcher { Watcher() }
    func updateUIView(_ uiView: Watcher, context: Context) { uiView.onPhase = onPhase }

    final class Watcher: UIView {
        var onPhase: (ZoomPhase) -> Void = { _ in }
        private var phase = ZoomPhase.closed
        /// Transition already followed to know where its page stands.
        private weak var followed: AnyObject?
        /// Opening transition already followed because its page is being closed before the end.
        private weak var abandoned: AnyObject?
        /// Closing transition whose page has landed back in the list.
        private weak var landed: AnyObject?
        /// What the window holds outside of transitions; anything else is there to animate one.
        private var restingViews: [UIView] = []
        /// Copies hidden because the list was scrolled before they had settled.
        private var hiddenCopies: [UIView] = []
        private var overtakenAt: CFTimeInterval = 0
        /// Leaves the row the time to draw its own artwork before the copy goes, so it never blinks.
        private static let twinDelay: CFTimeInterval = 0.03
        private weak var watchedWindow: UIWindow?
        private weak var navigation: UINavigationController?
        /// Page of the stack this view is in: the list the other pages open from.
        private weak var base: UIViewController?
        private var observer: CFRunLoopObserver?
        /// Last time this stack's navigation was seen transitioning.
        private var lastTransition: CFTimeInterval = 0
        /// UIKit removes its animation containers a moment after the transition coordinator is
        /// gone: keep flattening that long.
        private static let afterTransition: CFTimeInterval = 0.5
        /// When the page is about to land back in the list. UIKit only ends the transition more than
        /// half a second later, long after it has faded the page out to show the row.
        private static let landing: Duration = .milliseconds(120)

        override init(frame: CGRect) {
            super.init(frame: frame)
            isUserInteractionEnabled = false
        }

        required init?(coder: NSCoder) { fatalError() }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            guard let window else { return }
            watchedWindow = window
            (navigation, base) = Self.navigationController(of: self)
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
            if phase != .closed, let navigation, navigation.topViewController === base, navigation.transitionCoordinator == nil {
                if phase == .open {
                    // A page closed without a transition.
                    setPhase(.closed)
                } else if CACurrentMediaTime() - lastTransition > Self.afterTransition {
                    restoreCopy()
                    setPhase(.closed)
                }
            }
            // A sheet, alert or menu presented over the app has its own shadow and dimming: never
            // touch them (their presentation also has a transition coordinator, seen through the
            // navigation controller, which must not count as a page transition).
            if window.rootViewController?.presentedViewController != nil {
                lastTransition = 0
                return
            }
            let now = CACurrentMediaTime()
            if let navigation, let coordinator = navigation.transitionCoordinator,
               // A popped page leaves the navigation controller long before its transition ends.
               coordinator === followed || Self.isPageTransition(coordinator, in: navigation) {
                lastTransition = now
                follow(coordinator, in: navigation)
                landIfAbandoned(coordinator, in: navigation)
                overtakeCopyIfScrolled(coordinator, in: navigation, window: window)
            } else if now - lastTransition > Self.afterTransition {
                restingViews = window.subviews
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

        /// Open once a page is fully open; moving again when it lands back in the list, a set time
        /// after the back button, or after the finger lifts from a swipe that isn't cancelled.
        private func follow(
            _ coordinator: UIViewControllerTransitionCoordinator, in navigation: UINavigationController
        ) {
            // Not when the list itself is being closed.
            guard followed !== coordinator, let base, navigation.viewControllers.contains(base) else { return }
            followed = coordinator
            landed = nil
            restoreCopy()
            if coordinator.viewController(forKey: .to) !== base {
                setPhase(.moving)
                coordinator.animate(alongsideTransition: nil) { [weak self, weak navigation] context in
                    guard !context.isCancelled, let self, let navigation, navigation.topViewController !== self.base else { return }
                    self.setPhase(.open)
                }
            } else if coordinator.isInteractive {
                coordinator.notifyWhenInteractionChanges { [weak self, weak coordinator] context in
                    if !context.isCancelled, let coordinator { self?.land(coordinator) }
                }
            } else {
                land(coordinator)
            }
        }

        /// A page closed while it is still opening (UIKit takes about a second to end that transition,
        /// well after the page looks open) isn't popped: its push is cancelled, and UIKit lets the
        /// leaving page take every touch until the very end, a second after it is gone from the
        /// screen. Once it has landed, let touches through to the list, as after a regular pop.
        private func landIfAbandoned(
            _ coordinator: UIViewControllerTransitionCoordinator, in navigation: UINavigationController
        ) {
            guard abandoned !== coordinator, coordinator.isCancelled, !coordinator.isInteractive,
                  let page = coordinator.viewController(forKey: .to),
                  page !== base else { return }
            abandoned = coordinator
            let landing = land(coordinator) { [weak page] in page?.view.isUserInteractionEnabled = false }
            coordinator.animate(alongsideTransition: nil) { [weak page] _ in
                landing.cancel()
                page?.view.isUserInteractionEnabled = true
            }
        }

        @discardableResult
        private func land(
            _ coordinator: UIViewControllerTransitionCoordinator, then action: @escaping () -> Void = {}
        ) -> Task<Void, Never> {
            Task { [weak self, weak coordinator] in
                try? await Task.sleep(for: Self.landing)
                // Not when another page was opened meanwhile.
                guard !Task.isCancelled, let self, let coordinator, self.followed === coordinator else { return }
                self.landed = coordinator
                self.setPhase(.moving)
                action()
            }
        }

        /// Scrolling the list right after a page landed: the row takes over from the copy of its
        /// artwork, which UIKit still animates over the window and which would trail behind the list.
        private func overtakeCopyIfScrolled(
            _ coordinator: UIViewControllerTransitionCoordinator, in navigation: UINavigationController, window: UIWindow
        ) {
            guard landed === coordinator else { return }
            if phase == .moving {
                guard let root = base?.viewIfLoaded,
                      let list = Self.list(in: root), list.isDragging else { return }
                overtakenAt = CACurrentMediaTime()
                setPhase(.overtaken)
            } else if phase == .overtaken, hiddenCopies.isEmpty, CACurrentMediaTime() - overtakenAt > Self.twinDelay {
                hiddenCopies = window.subviews.filter { view in !view.isHidden && !restingViews.contains { $0 === view } }
                for copy in hiddenCopies { copy.isHidden = true }
            }
        }

        /// UIKit may use its containers again for the next page.
        private func restoreCopy() {
            for copy in hiddenCopies { copy.isHidden = false }
            hiddenCopies = []
        }

        private func setPhase(_ phase: ZoomPhase) {
            guard self.phase != phase else { return }
            self.phase = phase
            onPhase(phase)
        }

        private static func list(in view: UIView) -> UICollectionView? {
            if let list = view as? UICollectionView { return list }
            for subview in view.subviews {
                if let list = list(in: subview) { return list }
            }
            return nil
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

        private static func navigationController(of view: UIView) -> (UINavigationController?, UIViewController?) {
            var responder: UIResponder? = view
            while let current = responder {
                if let page = current as? UIViewController, let navigation = page.parent as? UINavigationController {
                    return (navigation, page)
                }
                responder = current.next
            }
            return (nil, nil)
        }
    }
}
