import SwiftUI
import UIKit

@available(iOS 26, *)
extension View {
    /// Adds a barcode button between the search field and its close button. The bar belongs to the
    /// system (`searchable` in a search tab) and takes no other item, so the button joins it in UIKit.
    func searchBarcodeButton(isSearching: Bool, isEmpty: Bool, isCovered: Bool, action: @escaping () -> Void) -> some View {
        background(SearchBarcodeButton(isSearching: isSearching, isEmpty: isEmpty, isCovered: isCovered, action: action).accessibilityHidden(true))
    }
}

/// Finds the bar once the field is edited: the button then comes out of the close button. It goes back
/// into it while there is something in the field being edited, to leave it the room. It only reads
/// public UIView properties: if iOS builds the bar differently one day, there is simply no button.
@available(iOS 26, *)
private struct SearchBarcodeButton: UIViewRepresentable {
    let isSearching: Bool
    let isEmpty: Bool
    /// A page is open over the search, where the tabs replace the bar.
    let isCovered: Bool
    let action: () -> Void

    func makeUIView(context: Context) -> Watcher { Watcher() }
    func updateUIView(_ uiView: Watcher, context: Context) {
        uiView.action = action
        uiView.isEmpty = isEmpty
        uiView.isCovered = isCovered
        uiView.isSearching = isSearching
    }

    final class Watcher: UIView {
        var action: () -> Void = {}
        var isSearching = false {
            didSet {
                guard oldValue, !isSearching else { return }
                stopWatching()
                leave()
            }
        }
        var isCovered = false {
            didSet {
                guard isCovered != oldValue else { return }
                if isCovered {
                    leave()
                    watchReturn()
                } else {
                    stopWatching()
                    takeOver()
                }
            }
        }
        /// Nothing in the field, neither text nor token.
        var isEmpty = true {
            didSet {
                guard isEmpty != oldValue else { return }
                update()
            }
        }
        /// Capsules of the bar around the field and the close button.
        private weak var field: UIView?
        private weak var close: UIView?
        private weak var text: UISearchTextField?
        /// Reduced to the button of the last tab, beside the lowered bar. The close button goes back there too:
        /// the tabs hide while searching, and leave their room to the field.
        private weak var tabBar: UITabBar?
        private var observations: [NSKeyValueObservation] = []
        private var isLayingOut = false
        /// Between the field and the close button; else behind the close button, unseen.
        private var isOut = false
        /// Where the close button is while the field is edited: iOS brings it closer to lower the bar.
        private var openX: CGFloat?
        /// Once iOS has opened the bar, in an animation that nothing can join.
        private var isOpen = false
        private var opening: Task<Void, Never>?
        private let spacing: CGFloat = 8
        /// Holds the tabs and the bar.
        private weak var barHost: UIView?
        /// Before each frame while a page covers the search.
        private var returnObserver: CFRunLoopObserver?
        /// The page being closed stays after all: the bar on its way is about to go.
        private var isReturnCancelled = false

        /// Only glass shapes in a same container melt into each other, when they move or under the finger, and
        /// iOS keeps the one of its bar to itself. So the three shapes are ours while the bar is open: they
        /// stand in for iOS's, unseen behind, with its text field inside.
        private lazy var container: GlassContainer = {
            let effect = UIGlassContainerEffect()
            effect.spacing = spacing
            let view = GlassContainer(effect: effect)
            for shape in [fieldGlass, capsule, closeGlass] { view.contentView.addSubview(Seat(around: shape)) }
            return view
        }()
        /// Where the container goes.
        private lazy var seat = Seat(around: container)
        private lazy var fieldGlass = Self.glass()
        private lazy var capsule = Self.glass(around: button)
        private lazy var closeGlass = Self.glass(around: closeButton)
        /// The lowered field is too small to aim at its text, between its tokens and its clear button: until it
        /// is edited, a tap anywhere on it only edits it, after its text. VoiceOver reaches each part by itself.
        private lazy var fieldCover: FieldCover = {
            let cover = FieldCover()
            cover.isNeeded = { [weak self] in self?.text?.isFirstResponder == false && !UIAccessibility.isVoiceOverRunning }
            cover.addAction(UIAction { [weak self] _ in self?.editText() }, for: .touchUpInside)
            return cover
        }()
        /// Stands in for the clear button of the text field, which still takes the taps, unseen: the field lays
        /// it out by itself, in jumps, while this one moves along with the glass.
        private let clearIcon = UIImageView()
        private var clearIconFrame = CGRect.zero
        /// From the trailing edge of the field.
        private var clearIconInset: CGFloat = 0
        /// Stands in for the magnifying glass of the text field, which iOS hides until its own bar has settled.
        private let searchIcon = UIImageView()
        /// Where the text field was.
        private weak var textHome: UIView?
        /// How it followed the size of that view: in our glass, only `layOutText` resizes it.
        private var textResizing: UIView.AutoresizingMask = []

        private static func glass(around view: UIView? = nil) -> UIVisualEffectView {
            let effect = UIGlassEffect(style: .regular)
            effect.isInteractive = true
            let glass = UIVisualEffectView(effect: effect)
            glass.cornerConfiguration = .capsule()
            if let view { glass.contentView.addSubview(view) }
            return glass
        }

        private lazy var closeButton: UIButton = {
            let button = UIButton(type: .custom, primaryAction: UIAction { [weak self] _ in self?.closeSearch() })
            button.addSubview(cross)
            button.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            return button
        }()
        private let cross = UIImageView()

        private lazy var button: UIButton = {
            var configuration = UIButton.Configuration.plain()
            configuration.image = UIImage(systemName: "barcode.viewfinder")
            configuration.preferredSymbolConfigurationForImage = UIImage.SymbolConfiguration(textStyle: .title3)
            configuration.baseForegroundColor = .label
            configuration.contentInsets = .zero
            let button = UIButton(configuration: configuration, primaryAction: UIAction { [weak self] _ in self?.action() })
            button.accessibilityLabel = String(localized: "Scan a Barcode")
            button.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            return button
        }()

        override init(frame: CGRect) {
            super.init(frame: frame)
            isUserInteractionEnabled = false
            let center = NotificationCenter.default
            for name in [UITextField.textDidBeginEditingNotification, UIResponder.keyboardWillShowNotification] {
                center.addObserver(self, selector: #selector(join), name: name, object: nil)
            }
            center.addObserver(self, selector: #selector(keyboardShown), name: UIResponder.keyboardDidShowNotification, object: nil)
            center.addObserver(self, selector: #selector(textChanged), name: UITextField.textDidChangeNotification, object: nil)
            center.addObserver(self, selector: #selector(textChanged), name: UITextField.textDidEndEditingNotification, object: nil)
        }

        required init?(coder: NSCoder) { fatalError() }

        @objc private func join() {
            // Its field is in our glass already.
            guard !isOpen else { return update() }
            guard let window, let text = Self.searchField(in: window, where: \.isFirstResponder) else { return }
            joinBar(of: text, in: window)
        }

        private func joinBar(of text: UISearchTextField, in window: UIWindow) {
            self.text = text
            // Up to the bar: the first view that holds something beside the field.
            var capsule: UIView = text
            while let bar = capsule.superview, bar !== window {
                if let close = bar.subviews.first(where: { Self.isCloseButton($0, beside: capsule, in: bar) }) {
                    attach(field: capsule, close: close)
                    return
                }
                capsule = bar
            }
        }

        @objc private func keyboardShown() {
            join()
            opened()
        }

        @objc private func textChanged(_ notification: Notification) {
            guard let text, notification.object as? UITextField === text else { return }
            if isOpen, notification.name == UITextField.textDidEndEditingNotification {
                fitText()
            }
            update()
        }

        /// At the end of the bar. At first iOS hides it, with the field over it.
        private static func isCloseButton(_ view: UIView, beside field: UIView, in bar: UIView) -> Bool {
            view !== field && !(view is UIVisualEffectView) && view.frame.minX > field.frame.minX
                && view.frame.maxX >= field.frame.maxX - 1
                && abs(view.frame.width - view.frame.height) < 1 && abs(view.frame.midY - field.frame.midY) < 1
        }

        private func attach(field: UIView, close: UIView) {
            if self.field !== field || self.close !== close {
                // Not at first: `takeOver` is waiting for this one.
                if self.field != nil { leave() }
                self.field = field
                self.close = close
                observations = [field, close, close.superview].compactMap(\.self).flatMap { view in
                    [
                        view.layer.observe(\.bounds) { [weak self] _, _ in MainActor.assumeIsolated { self?.layOut() } },
                        view.layer.observe(\.position) { [weak self] _, _ in MainActor.assumeIsolated { self?.layOut() } },
                    ]
                }
            }
            guard opening == nil, text?.isFirstResponder == true else { return }
            // With a hardware keyboard, none is shown.
            opening = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(800))
                guard !Task.isCancelled else { return }
                self?.opened()
            }
        }

        private func opened() {
            opening?.cancel()
            opening = nil
            guard let close, text?.isFirstResponder == true else { return }
            openX = close.frame.minX
            open()
        }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            if window != nil, !isCovered { takeOver() }
        }

        /// iOS opens its bar in several steps, with the tabs beside it, whether the search starts or a page
        /// closes: ours takes its place as soon as it is there, and opens out of the search button.
        private func takeOver() {
            guard !isOpen else { return }
            opening?.cancel()
            opening = Task { [weak self] in
                for _ in 0..<250 {
                    guard !Task.isCancelled, let self, let window else { return }
                    if let text = Self.searchField(in: window, where: { _ in true }) {
                        joinBar(of: text, in: window)
                        if field != nil {
                            opening = nil
                            open(isAppearing: true)
                            return
                        }
                    }
                    try? await Task.sleep(for: .milliseconds(8))
                }
                self?.opening = nil
            }
        }

        /// iOS brings its bar back as soon as the page starts to close, even under the finger.
        private func watchReturn() {
            stopWatching()
            let observer = CFRunLoopObserverCreateWithHandler(nil, CFRunLoopActivity.beforeWaiting.rawValue, true, 0) { [weak self] _, _ in
                MainActor.assumeIsolated { self?.checkReturn() }
            }
            returnObserver = observer
            CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .commonModes)
        }

        private func stopWatching() {
            if let returnObserver { CFRunLoopObserverInvalidate(returnObserver) }
            returnObserver = nil
            isReturnCancelled = false
        }

        private func checkReturn() {
            if isOpen {
                if close?.window == nil { leave() }
                return
            }
            guard let window, let barHost, barHost.window != nil,
                  let text = Self.searchField(in: barHost, where: { _ in true }) else { return isReturnCancelled = false }
            guard !isReturnCancelled else { return }
            // Not the bar that leaves as the page opens.
            guard let transition = Self.closingPage(in: window.rootViewController) else { return }
            joinBar(of: text, in: window)
            guard field != nil else { return }
            open(isAppearing: true)
            transition.notifyWhenInteractionChanges { [weak self] context in
                guard context.isCancelled else { return }
                MainActor.assumeIsolated {
                    guard let self, self.returnObserver != nil else { return }
                    self.isReturnCancelled = true
                    self.leave()
                }
            }
        }

        private static func closingPage(in controller: UIViewController?) -> UIViewControllerTransitionCoordinator? {
            guard let controller else { return nil }
            if let navigation = controller as? UINavigationController, let transition = navigation.transitionCoordinator,
               let page = transition.viewController(forKey: .from), !navigation.viewControllers.contains(page) { return transition }
            for child in controller.children {
                if let transition = closingPage(in: child) { return transition }
            }
            return nil
        }

        private func open(isAppearing: Bool = false) {
            guard !isOpen, field != nil, let close, let text, let bar = close.superview, let host = bar.superview else { return update() }
            isOpen = true
            barHost = host
            tabBar = host.subviews.lazy.compactMap { $0 as? UITabBar }.first
            UIView.performWithoutAnimation {
                copyCloseButton()
                button.alpha = 0
                capsule.isUserInteractionEnabled = false
                host.addSubview(seat)
                textHome = text.superview
                textResizing = text.autoresizingMask
                text.autoresizingMask = []
                fieldGlass.contentView.addSubview(text)
                fieldGlass.contentView.addSubview(searchIcon)
                fieldGlass.contentView.addSubview(clearIcon)
                fieldGlass.contentView.addSubview(fieldCover)
                layOut()
                copySearchIcon()
                if isAppearing {
                    updateClearIcon(movingGlass: false)
                    Self.place(fieldGlass, at: closeGlass.superview?.frame ?? .zero)
                    layOutClearIcon()
                    fieldGlass.contentView.alpha = 0
                }
                container.layoutIfNeeded()
            }
            UIView.animate(withDuration: isAppearing ? 0.15 : 0) {
                bar.alpha = 0
                self.tabBar?.alpha = 0
            }
            guard isAppearing else { return update() }
            UIView.animate(springDuration: 0.45, bounce: 0.15) {
                self.fieldGlass.contentView.alpha = 1
                self.layOut(toggling: true)
            }
            // The keyboard may take a while to load right after: do not wait for it to show the bar.
            CATransaction.flush()
        }

        private var isLowered: Bool {
            guard let openX, let close else { return false }
            return close.frame.minX < openX - 1
        }

        /// Out while the field is empty, or not being edited.
        private var shouldBeOut: Bool {
            guard isOpen else { return false }
            // The field knows of a key before SwiftUI does, and before iOS lays the bar out for it: the button
            // has to go then, or the field would be given its room back twice.
            return (isEmpty && text?.hasText != true) || isLowered || text?.isFirstResponder != true
        }

        private func update() {
            if isOpen { UIView.performWithoutAnimation { updateClearIcon() } }
            guard field != nil, shouldBeOut != isOut else { return }
            UIView.performWithoutAnimation {
                layOut()
                // The letter just typed takes its place now, not in the animation.
                text?.layoutIfNeeded()
            }
            UIView.animate(springDuration: 0.45, bounce: 0.15) {
                self.layOut(toggling: true)
            }
        }

        /// Called in an animation.
        private func toggle() {
            isOut.toggle()
            button.alpha = isOut ? 1 : 0
            capsule.isUserInteractionEnabled = isOut
        }

        private func editText() {
            guard let text, text.becomeFirstResponder() else { return }
            let end = text.endOfDocument
            text.selectedTextRange = text.textRange(from: end, to: end)
        }

        private func copyCloseButton() {
            guard let close else { return }
            closeButton.accessibilityLabel = Self.firstView(UIButton.self, in: close)?.accessibilityLabel
            guard let image = Self.firstView(UIImageView.self, in: close) else { return }
            cross.image = image.image
            cross.preferredSymbolConfiguration = image.preferredSymbolConfiguration
            cross.tintColor = image.tintColor
            cross.contentMode = image.contentMode
            cross.frame = image.convert(image.bounds, to: close)
        }

        private func copySearchIcon() {
            text?.layoutIfNeeded()
            let icon = text?.leftView
            let image = icon as? UIImageView ?? icon.flatMap { Self.firstView(UIImageView.self, in: $0) }
            searchIcon.isHidden = image == nil
            guard let text, let icon, let image else { return }
            icon.layer.mask = CALayer()
            searchIcon.image = image.image
            searchIcon.preferredSymbolConfiguration = image.preferredSymbolConfiguration
            searchIcon.tintColor = image.tintColor
            searchIcon.contentMode = image.contentMode
            searchIcon.frame = image.convert(image.bounds, to: text)
        }

        /// iOS closes the search, with its own bar.
        private func closeSearch() {
            guard let close, let button = Self.firstView(UIButton.self, in: close) else { return }
            leave()
            button.sendActions(for: .primaryActionTriggered)
        }

        private static func firstView<View: UIView>(_ type: View.Type, in view: UIView) -> View? {
            for subview in view.subviews {
                if let found = subview as? View ?? firstView(type, in: subview) { return found }
            }
            return nil
        }

        /// The search closes: the field is iOS's again, and the button goes before the bar moves.
        func leave() {
            opening?.cancel()
            opening = nil
            guard field != nil else { return }
            isOut = false
            isOpen = false
            openX = nil
            observations = []
            UIView.performWithoutAnimation {
                if let text, let textHome {
                    textHome.addSubview(text)
                    text.frame = textHome.bounds
                    text.autoresizingMask = textResizing
                    Self.clearButton(in: text)?.layer.mask = nil
                    text.leftView?.layer.mask = nil
                }
                close?.superview?.alpha = 1
                tabBar?.alpha = 1
                seat.removeFromSuperview()
            }
            textHome = nil
            tabBar = nil
            field = nil
            close = nil
        }

        private func layOut(toggling: Bool = false) {
            guard !isLayingOut, let close, let bar = close.superview, let host = seat.superview else { return }
            // iOS moves its bar, resizes it, then moves the close button to its end: in between, the shapes would
            // head for places far off the screen.
            guard toggling || abs(close.frame.maxX - bar.bounds.width) <= 1 else { return }
            isLayingOut = true
            defer { isLayingOut = false }
            // iOS lowers or raises the bar before it says that editing ended or began: join its animation.
            if toggling || UIView.inheritedAnimationDuration > 0, shouldBeOut != isOut { toggle() }
            let shape = close.frame.offsetBy(dx: bar.frame.minX, dy: 0), side = shape.height
            // As far from the leading edge as the close button is from the other, over the hidden tabs.
            let leading = host.bounds.width - shape.maxX
            let frame = CGRect(x: 0, y: bar.frame.minY, width: host.bounds.width, height: bar.frame.height)
            if seat.frame != frame { Self.place(container, at: frame) }
            Self.place(closeGlass, at: shape)
            closeButton.frame = closeGlass.bounds
            let capsuleFrame = isOut ? shape.offsetBy(dx: -spacing - side, dy: 0) : shape
            Self.place(capsule, at: capsuleFrame)
            Self.place(fieldGlass, at: CGRect(x: leading, y: shape.minY, width: max(side, capsuleFrame.minX - spacing - leading), height: side))
            fieldCover.frame = fieldGlass.bounds
            layOutClearIcon()
            layOutText()
        }

        private static func place(_ glass: UIView, at frame: CGRect) {
            glass.superview?.frame = frame
            glass.frame = CGRect(origin: .zero, size: frame.size)
        }

        private func layOutClearIcon() {
            clearIcon.frame = clearIconFrame.offsetBy(dx: fieldGlass.bounds.width - clearIconInset - clearIconFrame.minX, dy: 0)
        }

        private func layOutText() {
            guard let text else { return }
            // About to end editing: made smaller now, the field would scroll to its cursor, then back.
            if isLowered, text.isFirstResponder { return }
            if UIView.inheritedAnimationDuration > 0 { fitText() } else { text.frame = fieldGlass.bounds }
        }

        /// Not animated: when editing ends, iOS hands the text over from one view to another, and an animation
        /// under way would hold it where it was in the first one.
        private func fitText() {
            UIView.performWithoutAnimation {
                text?.frame = fieldGlass.bounds
                text?.layoutIfNeeded()
            }
        }

        /// There as soon as the field holds something, as iOS's.
        private func updateClearIcon(movingGlass: Bool = true) {
            guard let text else { return }
            text.layoutIfNeeded()
            let clear = Self.clearButton(in: text)
            clearIcon.isHidden = clear == nil || (!text.hasText && text.tokens.isEmpty)
            guard let clear, let image = Self.firstView(UIImageView.self, in: clear) else { return }
            // An empty mask hides it, whatever iOS does of its opacity.
            if clear.layer.mask == nil { clear.layer.mask = CALayer() }
            clearIcon.image = image.image
            clearIcon.preferredSymbolConfiguration = image.preferredSymbolConfiguration
            clearIcon.tintColor = image.tintColor
            clearIcon.contentMode = image.contentMode
            clearIconFrame = image.convert(image.bounds, to: text)
            clearIconInset = text.bounds.width - clearIconFrame.minX
            if movingGlass { layOut() }
        }

        private static func clearButton(in text: UISearchTextField) -> UIView? {
            text.subviews.last { $0 is UIButton }
        }

        private static func searchField(in view: UIView, where condition: (UISearchTextField) -> Bool) -> UISearchTextField? {
            if let field = view as? UISearchTextField, condition(field) { return field }
            for subview in view.subviews {
                if let field = searchField(in: subview, where: condition) { return field }
            }
            return nil
        }
    }
}

/// Lets the touches beside its shapes through.
@available(iOS 26, *)
private final class GlassContainer: UIVisualEffectView {
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        let view = super.hitTest(point, with: event)
        return view === self || view === contentView ? nil : view
    }
}

/// Carries the position of a glass view, which stays at its origin: when a touch ends, iOS puts interactive
/// glass back at the origin of its superview for a moment.
private final class Seat: UIView {
    init(around glass: UIView) {
        super.init(frame: .zero)
        addSubview(glass)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        let view = super.hitTest(point, with: event)
        return view === self ? nil : view
    }
}

/// Takes the touches over the field while it is needed.
private final class FieldCover: UIControl {
    var isNeeded: () -> Bool = { false }

    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        isNeeded() && super.point(inside: point, with: event)
    }
}
