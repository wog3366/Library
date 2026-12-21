import SwiftUI
import UIKit

/// An item under the finger (a photo, a folder): its ID, the frame of its picture (window
/// coordinates) and the image shown there.
struct GridItemHit {
    let id: UUID
    let frame: CGRect
    let image: UIImage?
}

#if DEBUG
/// What the grid interactions did lately (milliseconds after the last touch down), read by the UI
/// tests (`debug.grid`) when a drag does not do what they expect.
@MainActor
enum GridDebugLog {
    private static var events: [(event: String, ms: Int)] = []
    private static var touchDown: TimeInterval = 0

    static func note(_ event: String, touchDown isTouchDown: Bool = false) {
        guard DebugSeeder.isRequested else { return }
        let now = ProcessInfo.processInfo.systemUptime
        if isTouchDown { touchDown = now }
        guard events.last?.event != event else { return }
        events.append((event, Int((now - touchDown) * 1000)))
        if events.count > 80 { events.removeFirst(events.count - 80) }
    }

    static var text: String {
        events.isEmpty ? "no events" : events.map { "\($0.event)@\($0.ms)" }.joined(separator: " ")
    }
}

/// A tiny element whose label is the log above, read when a test asks for it. It sits on the
/// window, outside the grids, so that it does not take part in them.
final class GridDebugView: UIView {
    static func install(in window: UIWindow?) {
        guard DebugSeeder.isRequested, let window,
              !window.subviews.contains(where: { $0 is GridDebugView }) else { return }
        window.addSubview(GridDebugView(frame: CGRect(x: 0, y: 0, width: 2, height: 2)))
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        isAccessibilityElement = true
        accessibilityIdentifier = "debug.grid"
    }

    required init?(coder: NSCoder) {
        return nil
    }

    override var accessibilityLabel: String? {
        get { GridDebugLog.text }
        set {}
    }
}
#endif

/// One choice of a grid's long-press menu.
struct GridMenuItem {
    let title: String
    let systemImage: String
    var isDestructive = false
    let action: () -> Void
}

/// The long-press menu and dragging of a grid (the photos of a folder, the folders on the home screen).
///
/// SwiftUI's `.contextMenu` and `.onDrag` on the same cell did not hand over from the menu to a drag
/// (iOS 26), so both are UIKit interactions on the grid's UIScrollView, which UIKit coordinates as in
/// the Photos app: a long press shows the menu, and moving the finger then lifts the item and drags it.
/// Moving the finger after a short press (0.3 s) starts the drag at once, without waiting for the menu.
/// The grid decides what a drag does (`onReorderMove`): rearrange, or only follow the finger and fly
/// back when let go.
struct ScrollViewGridInteractions: UIViewRepresentable {
    var menuEnabled: Bool
    var dragEnabled: Bool
    /// Corner radius of the item's picture, for the lifted copies.
    var cornerRadius: CGFloat = 6
    /// The item at a point in window coordinates.
    var itemAt: (CGPoint) -> GridItemHit?
    /// Where an item's picture is now (window coordinates), for the drop animation.
    var frameOf: (UUID) -> CGRect?
    /// The menu's choices for an item; with none, no menu opens.
    var menuItems: (UUID) -> [GridMenuItem]
    /// The item whose menu is shown (nil once it has closed), so its cell can step aside for the preview.
    var onMenuItemChange: (UUID?) -> Void
    var onReorderBegin: (UUID) -> Void
    /// The dragged item is over this point (window coordinates).
    var onReorderMove: (UUID, CGPoint) -> Void
    var onReorderEnd: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeUIView(context: Context) -> FinderView {
        let view = FinderView()
        view.isUserInteractionEnabled = false
        view.accessibilityElementsHidden = true
        context.coordinator.parent = self
        view.coordinator = context.coordinator
        return view
    }

    func updateUIView(_ view: FinderView, context: Context) {
        context.coordinator.parent = self
        context.coordinator.updateEnabled()
    }

    static func dismantleUIView(_ view: FinderView, coordinator: Coordinator) {
        coordinator.detach()
    }

    /// Finds the nearest UIScrollView above it whenever it enters a window.
    final class FinderView: UIView {
        weak var coordinator: Coordinator?

        override func didMoveToWindow() {
            super.didMoveToWindow()
            guard window != nil else {
                coordinator?.detach()
                return
            }
            var ancestor = superview
            while let view = ancestor, !(view is UIScrollView) {
                ancestor = view.superview
            }
            coordinator?.attach(to: ancestor as? UIScrollView)
        }
    }

    @MainActor
    final class Coordinator: NSObject, UIContextMenuInteractionDelegate, UIDragInteractionDelegate,
                             UIDropInteractionDelegate, UIGestureRecognizerDelegate {
        var parent: ScrollViewGridInteractions?
        private weak var scrollView: UIScrollView?
        private lazy var menuInteraction = UIContextMenuInteraction(delegate: self)
        private lazy var dragInteraction = UIDragInteraction(delegate: self)
        private lazy var dropInteraction = UIDropInteraction(delegate: self)
        /// Starts a rearranging drag as soon as the finger moves after a short press, without waiting
        /// for the menu. UIKit's own long press gives up when the finger drifts; this one allows more.
        private lazy var pressRecognizer: UILongPressGestureRecognizer = {
            let recognizer = UILongPressGestureRecognizer(target: self, action: #selector(handlePress(_:)))
            recognizer.minimumPressDuration = 0.3
            recognizer.allowableMovement = 14
            recognizer.delegate = self
            return recognizer
        }()
        private var menuAttached = false
        /// The items menus were asked for, by the menu's identifier. The previews look the item up here:
        /// with no preview, UIKit lifts the whole grid, which happened when a menu that was closing
        /// forgot its item after the next one had been asked for.
        private var menuHits: [String: GridItemHit] = [:]
        /// Where the last menu was asked for (scroll view coordinates), for a preview without an item.
        private var menuLocation: CGPoint = .zero
        /// The item of the menu on screen, which a drag from the menu moves.
        private var menuHit: GridItemHit?
        private var openMenus = 0
        private var menuIsOpen: Bool { openMenus > 0 }
        /// A menu choice waits until the menu has gone, so that a sheet or dialog can be presented.
        private var pendingAction: (() -> Void)?
        private var draggedHit: GridItemHit?
        /// The system drag has begun (the item follows the finger), so the order is being changed.
        private var systemDragStarted = false
        private var pressHit: GridItemHit?
        private var pressStart: CGPoint = .zero
        /// The item moved by the press above (not by a system drag), and the copy that follows the finger.
        private var quickHit: GridItemHit?
        private var liftedView: UIView?
        private var liftOffset: CGSize = .zero
        private var dropLocation: CGPoint?
        private var displayLink: CADisplayLink?
        private var lastTimestamp: CFTimeInterval = 0

        private let edgeZone: CGFloat = 50
        private let maxSpeed: CGFloat = 800

        func attach(to scrollView: UIScrollView?) {
            guard scrollView !== self.scrollView else { return }
            detach()
            guard let scrollView else { return }
            scrollView.addInteraction(dragInteraction)
            scrollView.addInteraction(dropInteraction)
            scrollView.addGestureRecognizer(pressRecognizer)
            self.scrollView = scrollView
            updateEnabled()
            note("attach")
            #if DEBUG
            GridDebugView.install(in: scrollView.window)
            #endif
        }

        func detach() {
            stopAutoScroll()
            endQuickDrag(animated: false)
            if let scrollView {
                note("detach")
                if menuAttached { scrollView.removeInteraction(menuInteraction) }
                scrollView.removeInteraction(dragInteraction)
                scrollView.removeInteraction(dropInteraction)
                scrollView.removeGestureRecognizer(pressRecognizer)
            }
            menuAttached = false
            scrollView = nil
        }

        func updateEnabled() {
            guard let scrollView, let parent else { return }
            if parent.menuEnabled != menuAttached {
                if parent.menuEnabled {
                    scrollView.addInteraction(menuInteraction)
                } else {
                    scrollView.removeInteraction(menuInteraction)
                }
                menuAttached = parent.menuEnabled
            }
            // Dragging is off by default on iPhone. Set it only when it changes: the grid redraws
            // while the menu opens, and touching the setting then could cancel a lift in progress.
            if dragInteraction.isEnabled != parent.dragEnabled {
                dragInteraction.isEnabled = parent.dragEnabled
            }
            if pressRecognizer.isEnabled != parent.dragEnabled {
                pressRecognizer.isEnabled = parent.dragEnabled
            }
        }

        private func note(_ event: @autoclosure () -> String, touchDown: Bool = false) {
            #if DEBUG
            GridDebugLog.note(event(), touchDown: touchDown)
            #endif
        }

        private func windowPoint(_ location: CGPoint) -> CGPoint? {
            scrollView?.convert(location, to: nil)
        }

        /// The item with this ID where it is now, when nothing was kept for it.
        private func currentHit(for id: UUID) -> GridItemHit? {
            guard let parent, let frame = parent.frameOf(id),
                  let hit = parent.itemAt(CGPoint(x: frame.midX, y: frame.midY)), hit.id == id else { return nil }
            return hit
        }

        /// A copy of the item's picture placed over it, for the menu and drag previews.
        private func snapshot(of hit: GridItemHit) -> (view: UIView, path: UIBezierPath, center: CGPoint)? {
            guard let scrollView else { return nil }
            let frame = scrollView.convert(hit.frame, from: nil)
            let imageView = UIImageView(image: hit.image)
            imageView.backgroundColor = .secondarySystemFill
            imageView.contentMode = .scaleAspectFill
            imageView.clipsToBounds = true
            imageView.frame = CGRect(origin: .zero, size: frame.size)
            return (imageView, UIBezierPath(roundedRect: imageView.bounds, cornerRadius: parent?.cornerRadius ?? 6),
                    CGPoint(x: frame.midX, y: frame.midY))
        }

        // MARK: - Menu

        func contextMenuInteraction(_ interaction: UIContextMenuInteraction,
                                    configurationForMenuAtLocation location: CGPoint) -> UIContextMenuConfiguration? {
            guard let parent, parent.menuEnabled, let point = windowPoint(location),
                  let hit = parent.itemAt(point) else {
                note("cfg(none)")
                return nil
            }
            note("cfg")
            let items = parent.menuItems(hit.id)
            guard !items.isEmpty else { return nil }
            let key = hit.id.uuidString
            if menuHits.count >= 8 { menuHits.removeAll() }
            menuHits[key] = hit
            menuLocation = location
            return UIContextMenuConfiguration(identifier: key as NSString, previewProvider: nil) { [weak self] _ in
                UIMenu(children: items.map { item in
                    UIAction(title: item.title, image: UIImage(systemName: item.systemImage),
                             attributes: item.isDestructive ? .destructive : []) { _ in
                        self?.runAfterMenu(item.action)
                    }
                })
            }
        }

        private func runAfterMenu(_ action: @escaping () -> Void) {
            if menuIsOpen { pendingAction = action } else { action() }
        }

        private func menuHit(for identifier: any NSCopying) -> GridItemHit? {
            guard let key = (identifier as? NSString).map({ $0 as String }) else { return nil }
            return menuHits[key] ?? UUID(uuidString: key).flatMap(currentHit(for:))
        }

        /// The item's picture, or an empty point where the finger is: never nil, which would lift the
        /// whole grid.
        private func menuPreview(for identifier: any NSCopying) -> UITargetedPreview? {
            guard let scrollView else { return nil }
            if let hit = menuHit(for: identifier), let shot = snapshot(of: hit) {
                let parameters = UIPreviewParameters()
                parameters.visiblePath = shot.path
                return UITargetedPreview(view: shot.view, parameters: parameters,
                                         target: UIPreviewTarget(container: scrollView, center: shot.center))
            }
            note("preview(none)")
            let parameters = UIPreviewParameters()
            parameters.backgroundColor = .clear
            return UITargetedPreview(view: UIView(frame: CGRect(x: 0, y: 0, width: 1, height: 1)), parameters: parameters,
                                     target: UIPreviewTarget(container: scrollView, center: menuLocation))
        }

        func contextMenuInteraction(_ interaction: UIContextMenuInteraction, configuration: UIContextMenuConfiguration,
                                    highlightPreviewForItemWithIdentifier identifier: any NSCopying) -> UITargetedPreview? {
            menuPreview(for: identifier)
        }

        func contextMenuInteraction(_ interaction: UIContextMenuInteraction, configuration: UIContextMenuConfiguration,
                                    dismissalPreviewForItemWithIdentifier identifier: any NSCopying) -> UITargetedPreview? {
            menuPreview(for: identifier)
        }

        func contextMenuInteraction(_ interaction: UIContextMenuInteraction,
                                    willDisplayMenuFor configuration: UIContextMenuConfiguration,
                                    animator: (any UIContextMenuInteractionAnimating)?) {
            note("menu")
            openMenus += 1
            menuHit = menuHit(for: configuration.identifier)
            parent?.onMenuItemChange(menuHit?.id)
            // Held still long enough for the menu: from here a system drag takes over if the finger moves.
            if pressHit != nil, quickHit == nil {
                pressRecognizer.isEnabled = false
                pressRecognizer.isEnabled = parent?.dragEnabled ?? false
            }
        }

        func contextMenuInteraction(_ interaction: UIContextMenuInteraction,
                                    willEndFor configuration: UIContextMenuConfiguration,
                                    animator: (any UIContextMenuInteractionAnimating)?) {
            note("menuEnd")
            let finish = { [weak self] in
                guard let self else { return }
                openMenus = max(0, openMenus - 1)
                // Another menu that opened meanwhile keeps its item.
                if openMenus == 0 {
                    parent?.onMenuItemChange(nil)
                    if draggedHit == nil { menuHit = nil }
                }
                let action = pendingAction
                pendingAction = nil
                action?()
            }
            if let animator {
                animator.addCompletion(finish)
            } else {
                finish()
            }
        }

        // MARK: - Drag

        func dragInteraction(_ interaction: UIDragInteraction, itemsForBeginning session: any UIDragSession) -> [UIDragItem] {
            // One at a time: a second finger must not take over the item being dragged.
            guard let parent, parent.dragEnabled, let scrollView, quickHit == nil, !systemDragStarted else {
                note("items(off)")
                return []
            }
            // From an open menu, the item is the one the menu is for.
            let opened = menuIsOpen ? menuHit : nil
            guard let hit = opened ?? windowPoint(session.location(in: scrollView)).flatMap(parent.itemAt) else {
                note("items(none)")
                return []
            }
            note(menuIsOpen ? "items(menu)" : "items")
            draggedHit = hit
            let item = UIDragItem(itemProvider: NSItemProvider())
            item.localObject = hit.id
            return [item]
        }

        /// A lift that went back to the start was given up before the item moved (the finger moved on
        /// too soon, or let go): nothing was rearranged.
        func dragInteraction(_ interaction: UIDragInteraction, willAnimateLiftWith animator: any UIDragAnimating,
                             session: any UIDragSession) {
            animator.addCompletion { [weak self] position in
                self?.note(position == .start ? "liftBack" : "lifted")
                guard position == .start, let self, !self.systemDragStarted else { return }
                self.draggedHit = nil
            }
        }

        /// Only once the item really follows the finger does rearranging begin; a lift given up
        /// before then never reports an end.
        func dragInteraction(_ interaction: UIDragInteraction, sessionWillBegin session: any UIDragSession) {
            note(draggedHit == nil ? "sys(none)" : "sys")
            guard let hit = draggedHit else { return }
            systemDragStarted = true
            parent?.onReorderBegin(hit.id)
        }

        /// The item's picture, or an empty point where the finger is: never nil, which would lift the
        /// whole grid.
        func dragInteraction(_ interaction: UIDragInteraction, previewForLifting item: UIDragItem,
                             session: any UIDragSession) -> UITargetedDragPreview? {
            guard let scrollView else { return nil }
            let id = item.localObject as? UUID
            let hit = draggedHit.flatMap { $0.id == id ? $0 : nil } ?? id.flatMap(currentHit(for:))
            if let hit, let shot = snapshot(of: hit) {
                let parameters = UIDragPreviewParameters()
                parameters.visiblePath = shot.path
                return UITargetedDragPreview(view: shot.view, parameters: parameters,
                                             target: UIDragPreviewTarget(container: scrollView, center: shot.center))
            }
            note("lift(none)")
            let parameters = UIDragPreviewParameters()
            parameters.backgroundColor = .clear
            return UITargetedDragPreview(view: UIView(frame: CGRect(x: 0, y: 0, width: 1, height: 1)), parameters: parameters,
                                         target: UIDragPreviewTarget(container: scrollView, center: session.location(in: scrollView)))
        }

        /// Rearranging stays inside Library.
        func dragInteraction(_ interaction: UIDragInteraction,
                             sessionIsRestrictedToDraggingApplication session: any UIDragSession) -> Bool {
            true
        }

        /// An item let go outside the grid still flies to its new place.
        func dragInteraction(_ interaction: UIDragInteraction, previewForCancelling item: UIDragItem,
                             withDefault defaultPreview: UITargetedDragPreview) -> UITargetedDragPreview? {
            retargeted(defaultPreview)
        }

        func dragInteraction(_ interaction: UIDragInteraction, session: any UIDragSession,
                             didEndWith operation: UIDropOperation) {
            note("sysEnd")
            stopAutoScroll()
            draggedHit = nil
            menuHit = nil
            dropLocation = nil
            guard systemDragStarted else { return }
            systemDragStarted = false
            parent?.onReorderEnd()
        }

        private func retargeted(_ preview: UITargetedDragPreview) -> UITargetedDragPreview? {
            guard let scrollView, let id = draggedHit?.id, let frame = parent?.frameOf(id) else { return nil }
            let local = scrollView.convert(frame, from: nil)
            return preview.retargetedPreview(with: UIDragPreviewTarget(container: scrollView,
                                                                       center: CGPoint(x: local.midX, y: local.midY)))
        }

        // MARK: - Drop

        func dropInteraction(_ interaction: UIDropInteraction, canHandle session: any UIDropSession) -> Bool {
            session.localDragSession != nil && draggedHit != nil
        }

        func dropInteraction(_ interaction: UIDropInteraction, sessionDidUpdate session: any UIDropSession) -> UIDropProposal {
            guard let scrollView, let id = draggedHit?.id, let point = windowPoint(session.location(in: scrollView)) else {
                return UIDropProposal(operation: .cancel)
            }
            note("over")
            dropLocation = point
            parent?.onReorderMove(id, point)
            startAutoScroll()
            return UIDropProposal(operation: .move)
        }

        func dropInteraction(_ interaction: UIDropInteraction, performDrop session: any UIDropSession) {
            // The order was already put in place while dragging; `didEndWith` saves it.
        }

        func dropInteraction(_ interaction: UIDropInteraction, previewForDropping item: UIDragItem,
                             withDefault defaultPreview: UITargetedDragPreview) -> UITargetedDragPreview? {
            retargeted(defaultPreview)
        }

        func dropInteraction(_ interaction: UIDropInteraction, sessionDidExit session: any UIDropSession) {
            stopAutoScroll()
        }

        func dropInteraction(_ interaction: UIDropInteraction, sessionDidEnd session: any UIDropSession) {
            stopAutoScroll()
        }

        // MARK: - Rearranging without waiting for the menu

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            guard gestureRecognizer === pressRecognizer else { return true }
            let lag = Int((ProcessInfo.processInfo.systemUptime - touch.timestamp) * 1000)
            guard let parent, parent.dragEnabled, !menuIsOpen, !systemDragStarted, quickHit == nil else {
                note("rx(off, lag \(lag))", touchDown: true)
                return false
            }
            // The item under the finger when it touched down, in case it drifts onto the next one.
            pressHit = parent.itemAt(touch.location(in: nil))
            note("rx(\(pressHit == nil ? "none" : "hit"), lag \(lag))", touchDown: true)
            return pressHit != nil
        }

        /// The press runs alongside the menu and the system drag (they act when the finger stays
        /// still), but not alongside scrolling or pinching.
        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                               shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
            guard gestureRecognizer === pressRecognizer else { return false }
            return other !== scrollView?.panGestureRecognizer && !(other is UIPinchGestureRecognizer)
        }

        /// Scrolling waits while a press on an item can still become a drag, so a slight drift of
        /// the finger does not turn it into a scroll.
        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                               shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
            gestureRecognizer === pressRecognizer && other === scrollView?.panGestureRecognizer
        }

        @objc private func handlePress(_ recognizer: UILongPressGestureRecognizer) {
            let point = recognizer.location(in: nil)
            switch recognizer.state {
            case .began:
                note("began")
                pressStart = point
            case .changed:
                if quickHit == nil {
                    // A system lift that has not turned into a drag yet gives way (beginQuickDrag cancels it).
                    guard !menuIsOpen, !systemDragStarted, let hit = pressHit else {
                        note(menuIsOpen ? "chg(menu)" : systemDragStarted ? "chg(sys)" : "chg(none)")
                        return
                    }
                    guard hypot(point.x - pressStart.x, point.y - pressStart.y) >= 6 else { return }
                    note("quick")
                    draggedHit = nil
                    beginQuickDrag(hit, at: point)
                }
                moveQuickDrag(to: point)
            default:
                note("end(\(recognizer.state.rawValue))")
                pressHit = nil
                endQuickDrag(animated: true)
            }
        }

        private func beginQuickDrag(_ hit: GridItemHit, at point: CGPoint) {
            guard let scrollView, let window = scrollView.window, let parent else { return }
            // The menu and the system drag wait for the finger to stay still; this item is already
            // moving, so stop them for this touch (taking an interaction off cancels it). They go back
            // in the order they were first added, the drag first.
            if menuAttached { scrollView.removeInteraction(menuInteraction) }
            scrollView.removeInteraction(dragInteraction)
            scrollView.addInteraction(dragInteraction)
            if menuAttached { scrollView.addInteraction(menuInteraction) }

            let lifted = UIView(frame: hit.frame)
            lifted.layer.shadowColor = UIColor.black.cgColor
            lifted.layer.shadowOpacity = 0.25
            lifted.layer.shadowRadius = 10
            lifted.layer.shadowOffset = CGSize(width: 0, height: 4)
            let imageView = UIImageView(image: hit.image)
            imageView.frame = lifted.bounds
            imageView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            imageView.backgroundColor = .secondarySystemFill
            imageView.contentMode = .scaleAspectFill
            imageView.clipsToBounds = true
            imageView.layer.cornerRadius = parent.cornerRadius
            lifted.addSubview(imageView)
            window.addSubview(lifted)

            quickHit = hit
            liftedView = lifted
            liftOffset = CGSize(width: hit.frame.midX - point.x, height: hit.frame.midY - point.y)
            UIView.animate(withDuration: 0.2, delay: 0, options: [.curveEaseOut, .beginFromCurrentState]) {
                lifted.transform = CGAffineTransform(scaleX: 1.08, y: 1.08)
            }
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            parent.onReorderBegin(hit.id)
        }

        private func moveQuickDrag(to point: CGPoint) {
            guard let hit = quickHit, let lifted = liftedView else { return }
            lifted.center = CGPoint(x: point.x + liftOffset.width, y: point.y + liftOffset.height)
            dropLocation = point
            parent?.onReorderMove(hit.id, point)
            startAutoScroll()
        }

        /// Puts the item down in its new place; the order shown is then saved.
        private func endQuickDrag(animated: Bool) {
            guard let hit = quickHit, let lifted = liftedView else { return }
            note("put")
            stopAutoScroll()
            quickHit = nil
            liftedView = nil
            dropLocation = nil
            let target = parent?.frameOf(hit.id) ?? hit.frame
            // Held here, so that the end is reported even if the grid goes away while the item lands.
            let parent = parent
            let finish = {
                lifted.removeFromSuperview()
                parent?.onReorderEnd()
            }
            guard animated else {
                finish()
                return
            }
            UIView.animate(withDuration: 0.25, delay: 0, options: [.curveEaseOut, .beginFromCurrentState]) {
                lifted.transform = .identity
                lifted.frame = target
            } completion: { _ in
                finish()
            }
        }

        // MARK: - Scrolling near the top and bottom while dragging

        private func startAutoScroll() {
            guard displayLink == nil else { return }
            lastTimestamp = 0
            let link = CADisplayLink(target: self, selector: #selector(step(_:)))
            link.add(to: .main, forMode: .common)
            displayLink = link
        }

        private func stopAutoScroll() {
            displayLink?.invalidate()
            displayLink = nil
        }

        @objc private func step(_ link: CADisplayLink) {
            defer { lastTimestamp = link.timestamp }
            guard let scrollView, let location = dropLocation, let id = (draggedHit ?? quickHit)?.id,
                  lastTimestamp > 0 else { return }
            let elapsed = CGFloat(link.timestamp - lastTimestamp)
            let point = scrollView.convert(location, from: nil)
            let insets = scrollView.adjustedContentInset
            let top = scrollView.bounds.minY + insets.top
            let bottom = scrollView.bounds.maxY - insets.bottom
            var speed: CGFloat = 0
            if point.y < top + edgeZone {
                speed = -min(1, (top + edgeZone - point.y) / edgeZone)
            } else if point.y > bottom - edgeZone {
                speed = min(1, (point.y - (bottom - edgeZone)) / edgeZone)
            }
            guard speed != 0 else { return }
            let minY = -insets.top
            let maxY = max(minY, scrollView.contentSize.height - scrollView.bounds.height + insets.bottom)
            let target = min(max(scrollView.contentOffset.y + speed * maxSpeed * elapsed, minY), maxY)
            guard abs(target - scrollView.contentOffset.y) > 0.1 else { return }
            scrollView.contentOffset.y = target
            parent?.onReorderMove(id, location)
        }
    }
}
