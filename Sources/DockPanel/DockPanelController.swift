import AppKit
import SwiftUI

/// Owns the floating shelf window: where it sits, what level it floats at, and
/// hiding it against the screen edge.
///
/// An `NSPanel` rather than an `NSWindow` so it never takes key status -
/// clicking the shelf must not deactivate whatever the user was working in.
@MainActor
final class DockPanelController: NSObject, NSWindowDelegate {
    private var panel: NSPanel?
    private let app: AppState

    private var revealed = true
    private var hideWorkItem: DispatchWorkItem?
    /// 看是否正拖着东西（文件等）。见 FileDragWatch。
    private var fileDrag = FileDragWatch()
    /// True while any menu of ours is open.
    ///
    /// A context menu draws *above* the shelf, so reaching for an item takes
    /// the pointer outside the shelf's own frame - which is exactly what the
    /// hide timer watches for. The shelf then slid away and took the menu
    /// with it, which reads as a menu that will not let you pick anything.
    private var menuIsOpen = false
    private var menuObservers: [any NSObjectProtocol] = []
    private var pollTimer: Timer?
    private var polling = ShelfPolling()

    /// How close to the screen edge the pointer must get to bring the shelf back.
    private let revealZoneDepth: CGFloat = 3
    /// See `revealZones`: the band under the menu bar for a top shelf.
    private let topRevealZoneDepth: CGFloat = 6
    /// Grace before hiding again, so brushing past the edge of the shelf on the
    /// way somewhere else does not make it flicker.
    private let hideDelay: TimeInterval = 0.35

    init(app: AppState) {
        self.app = app
        super.init()
        for (name, opening) in [(NSMenu.didBeginTrackingNotification, true),
                                (NSMenu.didEndTrackingNotification, false)] {
            menuObservers.append(
                NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) {
                    [weak self] _ in
                    MainActor.assumeIsolated {
                        guard let self else { return }
                        self.menuIsOpen = opening
                        MenuTracking.isOpen = opening
                        if opening {
                            self.hideWorkItem?.cancel()
                            self.hideWorkItem = nil
                        }
                    }
                })
        }
        // The island says when it appears, leaves or moves, so a top shelf
        // can step aside for it without anything polling. See IslandOccupancy.
        menuObservers.append(
            NotificationCenter.default.addObserver(forName: IslandOccupancy.didChange, object: nil,
                                                   queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.islandMoved() }
            })
        IslandOccupancy.shared.displaces = { [weak self] footprint in
            self?.wouldMove(for: footprint) ?? false
        }
        FloatingShelfDrag.shared.onChange = { [weak self] in
            guard let self else { return }
            if self.floatDrag == nil { self.beginFloatingDrag() }
            self.moveFloatingDrag()
        }
        FloatingShelfDrag.shared.onEnd = { [weak self] in self?.endFloatingDrag() }
        ShelfPresence.shared.isShown = { [weak self] in self?.panel?.isVisible == true }
        ShelfPresence.shared.isTuckedAway = { [weak self] in self?.revealed == false }
        ShelfPresence.shared.reveal = { [weak self] in
            guard let self, !self.revealed else { return }
            self.setRevealed(true)
        }
        ShelfPresence.shared.revealedFrame = { [weak self] in
            guard let self, self.panel != nil else { return nil }
            return self.shelfFrame
        }
        LayoutLabelWindow.shared.app = app
        LayoutLabelWindow.shared.shelfFrame = { [weak self] in
            guard let self, self.panel != nil else { return nil }
            return self.shelfFrame
        }
        LayoutLabelWindow.shared.edge = { [weak self] in self?.app.effectivePosition ?? .bottom }
    }

    // MARK: Lifecycle

    func show() {
        guard panel == nil else { return refresh() }

        // The view rather than a controller, so it can handle the scroll
        // wheel; it resizes the panel itself in `layout()`.
        let host = ScrollingHostingView(rootView: DockShelfView().environment(app))
        host.sizingOptions = [.intrinsicContentSize]
        host.onWantedSize = { [weak self] size in self?.resize(to: size) }
        ScrollRelay.shared.onLayoutStep = { [weak self] step in self?.stepLayout(step) }
        ScrollRelay.shared.isUnlocked = { ProAccess.isUnlocked }

        let panel = NSPanel(contentRect: .zero,
                            styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: false)
        panel.contentView = host
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false                 // the SwiftUI surface draws its own
        panel.isMovable = false
        panel.hidesOnDeactivate = false
        panel.becomesKeyOnlyIfNeeded = true
        // Borderless panels get no mouse-moved events by default, which means
        // no hover, which means no magnification and no tooltips.
        panel.acceptsMouseMovedEvents = true
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        panel.delegate = self
        panel.level = level

        self.panel = panel
        panel.orderFrontRegardless()
        refresh()
        publishVisibility()
    }

    /// A shelf gesture asked for the next or previous layout.
    ///
    /// Announced with the new name because the shelf changes under the
    /// pointer with nothing else to say which layout it became, and two
    /// layouts can look alike at a glance.
    private func stepLayout(_ step: Int) {
        guard let profile = app.stepCustomLayout(by: step) else {
            // 没换成（只有一个布局）：清掉这一步，免得之后快捷键、菜单换布局时也滑进来。
            ScrollRelay.shared.lastPageStep = 0
            return
        }
        guard let panel else { return }
        // 布局名小标签开着时由它闪现新名字（refresh 里看到布局变了），不再叠一个。
        guard !LayoutLabelWindow.shared.isAvailable else { return }
        LayoutToast.shared.show(profile.name, beside: panel.frame, edge: app.effectivePosition)
    }

    func hide() {
        LayoutLabelWindow.shared.dismiss()
        GroupWindow.shared.close()
        FolderBrowserWindow.shared.close()
        WidgetDetailWindow.shared.closeIfAnchored()
        TooltipWindow.shared.hide()
        panel?.orderOut(nil)
        publishVisibility()
    }

    func close() {
        stopPolling()
        LayoutLabelWindow.shared.dismiss()
        GroupWindow.shared.close()
        FolderBrowserWindow.shared.close()
        WidgetDetailWindow.shared.close()
        TooltipWindow.shared.hide()
        panel?.close()
        panel = nil
        publishVisibility()
    }

    /// Re-read everything that can change: whether there is a shelf at all,
    /// level, placement, auto-hide.
    func refresh() {
        // The setup decides whether there is a shelf, and it used to be read
        // once at launch. Choosing "Apple Dock" in Settings saved the choice
        // and left the shelf on screen, and choosing a shelf from there
        // showed nothing until a relaunch. Every setup change already lands
        // here, so this is where it is honoured.
        guard app.state.setup != .macOSDockOnly else {
            stopPolling()
            hide()
            // Still: leaving "Shelf only" for "Apple Dock" has to hand the
            // Dock's strip back.
            syncDockHiding()
            syncStrut()
            return
        }
        guard let panel else { return show() }
        if !panel.isVisible { panel.orderFrontRegardless() }
        panel.level = level
        ScrollRelay.shared.switchesLayouts = app.state.customDock.switchLayoutsByGesture
        ScrollRelay.shared.swipeOpensPanels = app.state.customDock.swipeOpensPanels
        ScrollRelay.shared.pageDirection = app.state.customDock.pageDirection
        if app.effectiveAutoHide {
            startPolling()
        } else {
            stopPolling()
            revealed = true
        }
        syncDockHiding()
        applyPlacement(animated: false)
        syncStrut()
        publishVisibility()
        LayoutLabelWindow.shared.settingsChanged()
    }

    /// 替换并自动隐藏：进入时让系统程序坞也自动隐藏，离开时还原（见
    /// `SystemDockHiding`）。放在 `syncStrut` 前面并且同步完成：离开这一档
    /// 进入普通替换时，借保留区记下的必须是已经还原的原值。借着保留区时
    /// 这里不动，等 `syncStrut` 还完后的那次 `refresh()` 再来。
    private func syncDockHiding() {
        DockHidingMode.sync(state: app.state,
                            record: { [weak self] value in self?.app.state.hiddenDockAutoHide = value })
    }

    /// Takes or gives back Apple's Dock reserved strip as the setup changes.
    ///
    /// Restarting the Dock takes the best part of a second, so this runs
    /// detached and re-places the shelf when the strip is known. Entering is
    /// also the one place in the app that asks the user a question, which is
    /// another reason it cannot be on the path of an ordinary settings write.
    private func syncStrut() {
        let borrowed = app.state.borrowedDockPrefs != nil
        // Moving a shelf that already borrows the strip to the top hands the
        // strip back, since Apple's Dock cannot follow it there. Asking for
        // the strip while already at the top still goes through `enter`,
        // which explains why it cannot be done and puts the setup back.
        let wanted = StrutMode.wanted(for: app.state)
            && (app.effectivePosition.isSystemDockEdge || !borrowed)
        guard wanted != borrowed else { return }

        Task { @MainActor [weak self] in
            guard let self else { return }
            if wanted {
                let thickness = await StrutMode.enter(
                    edge: app.effectivePosition,
                    wanting: panel?.frame.size.thickness(on: app.effectivePosition) ?? 0,
                    state: app.state,
                    record: { [weak self] prefs in self?.app.state.borrowedDockPrefs = prefs })
                // Declined, so the setup goes back rather than leaving a mode
                // selected that is not in effect.
                if thickness == nil { app.state.setup = .both }
            } else {
                await StrutMode.leave(state: app.state,
                                      clear: { [weak self] in self?.app.state.borrowedDockPrefs = nil })
            }
            // Re-read Apple's Dock before deciding where the shelf goes.
            //
            // Docket has just written those preferences itself and restarted
            // the Dock. The distributed notification that keeps this cache
            // honest is posted for *other* processes changing the Dock;
            // nothing re-reads after our own write. So everything derived
            // from it would be computed from what the Dock looked like
            // before we changed it: `effectivePosition` takes the edge
            // opposite the Dock's, and `effectiveAutoHide` follows its
            // hiding.
            //
            // Both went stale here. Claiming the strip moves the Dock to the
            // shelf's edge, so a stale read put the shelf on the edge
            // opposite the one it was already on, which is how it ended up
            // vertical in the middle of the screen; and the claim turns the
            // Dock's auto-hide off, so a stale read left the shelf parked
            // off-screen believing it still auto-hid. Giving the strip back
            // did the same in reverse.
            //
            // `refresh()` rather than `applyPlacement` because the auto-hide
            // poller has to be started or stopped on the new answer too. It
            // calls `syncStrut` again, which returns at its own guard now
            // that what is wanted and what is borrowed agree.
            SystemDockSettings.shared.refresh()
            refresh()
        }
    }

    func reposition() { applyPlacement(animated: false) }

    /// Above Apple's Dock normally; behind everything when acting as a desktop
    /// widget, where the point is for windows to cover it.
    private var level: NSWindow.Level {
        app.state.customDock.useAsDesktopWidget
            ? NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopIconWindow)) + 1)
            : NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.dockWindow)) + 1)
    }

    // MARK: Placement

    private var targetScreen: NSScreen {
        if let id = app.state.customDock.displayID,
           let match = NSScreen.screens.first(where: { $0.displayID == id }) {
            return match
        }
        // "Active display" means the one the pointer is on, which is what the
        // setting promises. `NSScreen.main` is the screen holding the key
        // window, and an accessory app has none, so it answered with whichever
        // display the frontmost app happened to be on and the shelf stayed put
        // while the pointer moved to another.
        if let pointed = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) }) {
            return pointed
        }
        return NSScreen.main ?? NSScreen.screens[0]
    }

    /// Where the shelf sits when visible.
    private var revealedOrigin: CGPoint { revealedOrigin(for: panel?.frame.size ?? .zero) }

    private func revealedOrigin(for size: CGSize) -> CGPoint {
        revealedOrigin(for: size, island: islandFootprint)
    }

    /// The island's footprint, when it is up. Whether it matters is decided
    /// per screen and edge by Geometry.islandToAvoid.
    private var islandFootprint: CGRect? { IslandOccupancy.shared.frame }

    /// Where the shelf sits when visible, keeping clear of `island`.
    private func revealedOrigin(for size: CGSize, island: CGRect?) -> CGPoint {
        // Borrowing the Dock's strip means sitting *in* it, not above it.
        // `visibleFrame` already excludes the reservation, so placing against
        // it would put the shelf beside its own strut and leave the reserved
        // band showing the Dock underneath.
        // Apple's Dock cannot reserve the top edge, so a top shelf never
        // borrows a strip there and is placed the ordinary way.
        // 浮动不贴边，也不躲灵动提示：它停在用户拖到的地方。
        if app.state.customDock.floating { return floatingOrigin(for: size) }
        if app.state.borrowedDockPrefs != nil, app.effectivePosition.isSystemDockEdge {
            return borrowedOrigin(for: size)
        }

        let settings = app.state.customDock
        let reserve = settings.reserveSystemDockSpace
        let visible = targetScreen.visibleFrame
        let full = targetScreen.frame
        // The top comes from `visibleFrame` whatever else happens, because
        // the menu bar owns that edge. A top shelf hangs from the menu bar's
        // underside, kept clear even while the menu bar hides itself.
        let ceiling = app.effectivePosition == .top ? topCeiling(of: targetScreen) : visible.maxY
        // Without the reservation the shelf measures from the bezel, so a
        // Dock that is not auto-hidden stops pushing it up.
        let floor = reserve ? visible.minY : full.minY
        let sides = reserve ? (visible.minX, visible.maxX) : (full.minX, full.maxX)
        let bounds = CGRect(x: sides.0, y: floor,
                            width: sides.1 - sides.0, height: max(0, ceiling - floor))
        let gap = CGFloat(min(max(settings.edgeGap, 0), 60))
        let inset: CGFloat = gap + (reserve ? systemDockClearance : 0)

        // Never lets the shelf hang off-screen at large scales on small
        // displays; see Geometry.shelfOrigin.
        // 沿边靠左、居中或靠右（菜单栏 ▸ 位置 ▸ 固定，或设置里的对齐）。
        let origin = ShelfPlacement.alignedOrigin(edge: app.effectivePosition,
                                                  alignment: app.effectiveAlignment,
                                                  size: size, bounds: bounds, inset: inset)
        // A top shelf steps down under 灵动提示 while the capsule is up on
        // the same display; every other edge comes back unchanged.
        return Geometry.avoidingIsland(edge: app.effectivePosition, origin: origin, size: size,
                                       island: island, screen: full, floor: bounds.minY)
    }

    /// Whether the island at `footprint` would push the shelf aside right
    /// now, which is when the capsule waits for it before drawing.
    private func wouldMove(for footprint: CGRect) -> Bool {
        guard let panel, panel.isVisible, revealed, app.effectivePosition == .top,
              !app.state.customDock.floating else { return false }
        let size = panel.frame.size
        let ordinary = CGRect(origin: revealedOrigin(for: size, island: nil), size: size)
        return Geometry.islandDisplaces(edge: .top, shelf: ordinary, island: footprint,
                                        screen: targetScreen.frame)
    }

    /// The island appeared, left or moved: put a top shelf where it now
    /// belongs, and take anything opened from it along.
    ///
    /// The group sheet, the widget panel and the layout name were placed
    /// against the shelf when they opened, so they move by the same amount
    /// rather than being left where the capsule or the old shelf position
    /// is. The hover label is simply hidden; the next hover places it again.
    private func islandMoved() {
        guard let panel, app.effectivePosition == .top, !swiping, swipe == nil,
              !app.state.customDock.floating else { return }
        guard panel.frame.width > 1, panel.frame.height > 1 else { return }
        guard revealed else { return }
        let target = revealedOrigin
        let dy = target.y - panel.frame.origin.y
        guard dy != 0 else { return }
        TooltipWindow.shared.hide()
        NSAnimationContext.runAnimationGroup { context in
            context.duration = Motion.pointer.duration
            context.timingFunction = CAMediaTimingFunction(name: Motion.pointer.timing)
            panel.animator().setFrame(CGRect(origin: target, size: panel.frame.size), display: true)
            GroupWindow.shared.shift(by: dy)
            FolderBrowserWindow.shared.shift(by: dy)
            WidgetDetailWindow.shared.shift(by: dy)
            LayoutToast.shared.shift(by: dy)
            LayoutLabelWindow.shared.shift(by: dy)
        }
    }

    /// The underside of the menu bar on `screen`, which is as high as a top
    /// shelf (and its reveal strip) ever goes. See Geometry.topCeiling.
    ///
    /// The notch is covered by the same number: on a notched display the
    /// menu bar is drawn as tall as the notch, and `safeAreaInsets.top`
    /// reports that height, so the larger of the two is kept clear.
    private func topCeiling(of screen: NSScreen) -> CGFloat {
        let menuBar = max(NSStatusBar.system.thickness, screen.safeAreaInsets.top)
        return Geometry.topCeiling(frameMaxY: screen.frame.maxY,
                                   visibleMaxY: screen.visibleFrame.maxY,
                                   menuBarHeight: menuBar)
    }

    /// Centred in the strip Apple's Dock is reserving on the shelf's behalf.
    ///
    /// Measured from the screen's own frame rather than `visibleFrame`, since
    /// the reservation is precisely what was taken out of the latter. Centred
    /// rather than flush so a shelf thinner than the strip does not leave the
    /// Dock visible along one edge of it.
    private func borrowedOrigin(for size: CGSize) -> CGPoint {
        let frame = targetScreen.frame
        let strip = DockStrut.thickness(on: app.effectivePosition)
        let shelf = size.thickness(on: app.effectivePosition)
        let slack = max(0, strip - shelf) / 2

        return switch app.effectivePosition {
        case .bottom: CGPoint(x: frame.midX - size.width / 2, y: frame.minY + slack)
        // Unreachable: the caller only borrows on an edge Apple's Dock can
        // take. Kept as the ordinary top placement rather than a trap.
        case .top: CGPoint(x: frame.midX - size.width / 2,
                           y: topCeiling(of: targetScreen) - size.height - slack)
        case .left: CGPoint(x: frame.minX + slack, y: frame.midY - size.height / 2)
        case .right: CGPoint(x: frame.maxX - size.width - slack, y: frame.midY - size.height / 2)
        }
    }

    /// Clearance for Apple's Dock if the user has put us on its edge anyway.
    ///
    /// Normally zero: while following we pick a free edge, and a Dock that is
    /// not auto-hidden has already been excluded from `visibleFrame`.
    private var systemDockClearance: CGFloat {
        let system = SystemDockSettings.shared
        guard app.effectivePosition == system.position, system.autoHide else { return 0 }
        // 替换并自动隐藏：程序坞是码头让它藏的，扩展栏就站在它的位置上。
        if SystemDockHiding.shelfIgnoresSystemDock(setup: app.state.setup,
                                                   settings: app.state.customDock) { return 0 }
        return system.tileSize + 22
    }

    /// Fully off the edge it is docked to, like Apple's Dock.
    private var hiddenOrigin: CGPoint { hiddenOrigin(for: panel?.frame.size ?? .zero) }

    private func hiddenOrigin(for size: CGSize) -> CGPoint {
        Geometry.hiddenShelfOrigin(edge: app.effectivePosition,
                                   shown: revealedOrigin(for: size), size: size,
                                   screen: targetScreen.frame, peek: handlePeek)
    }

    /// How much of the shelf stays on screen while hidden.
    ///
    /// "Show handle when hidden" was read by nothing: hiding moved the panel
    /// entirely off the edge, so there was never a handle to show and the
    /// toggle had no effect in either position.
    ///
    /// Three points, which is enough to see and to aim at without being a
    /// stripe along the edge of the screen. The reveal still happens on
    /// approach rather than on hitting it, so this is a marker of where the
    /// shelf is rather than the only way to bring it back.
    private var handlePeek: CGFloat {
        app.state.customDock.showHandleWhenHidden ? 3 : 0
    }

    /// Why the shelf is moving, which decides how it moves.
    ///
    /// A pointer at the screen edge wants the shelf *now*, so that motion is
    /// short and decisive. Mission Control is a slow heavy transition of the
    /// whole screen, and a shelf that snaps into place in a fifth of a second
    /// beside it looks like a separate event rather than part of the same
    /// one.
    enum Motion {
        case pointer
        case missionControl
        /// The rest of a swipe after the fingers let go. It is already moving,
        /// so it starts at speed and slows, rather than easing in from rest
        /// the way a slide that begins from nothing does.
        case swipeRelease

        var duration: TimeInterval {
            switch self {
            case .pointer: 0.22
            case .missionControl: 0.35
            case .swipeRelease: 0.25
            }
        }

        var timing: CAMediaTimingFunctionName {
            switch self {
            // Eased at both ends, because it is accompanying something that
            // starts and stops rather than answering a flick.
            case .pointer: .easeOut
            case .missionControl: .easeInEaseOut
            case .swipeRelease: .easeOut
            }
        }
    }

    private func applyPlacement(animated: Bool, motion: Motion = .pointer) {
        guard let panel, panel.frame.width > 1, panel.frame.height > 1 else { return }
        let origin = revealed ? revealedOrigin : hiddenOrigin
        updateFloatingFacing(origin: origin, size: panel.frame.size)
        guard panel.frame.origin != origin else { return }
        if animated {
            // NSWindow's animator proxy only animates `setFrame(_:display:)`.
            // `setFrameOrigin` through the proxy silently does nothing, which
            // left the shelf parked off-screen while it believed it was shown.
            NSAnimationContext.runAnimationGroup { context in
                context.duration = motion.duration
                context.timingFunction = CAMediaTimingFunction(name: motion.timing)
                panel.animator().setFrame(CGRect(origin: origin, size: panel.frame.size),
                                          display: true)
            }
        } else {
            panel.setFrameOrigin(origin)
        }
    }

    /// Takes the shelf to a new size and the position that size belongs at,
    /// in one move.
    ///
    /// The hosting view used to set the window's size itself, which kept the
    /// old origin - so the shelf stretched out of one corner, and only then
    /// did `windowDidResize` snap it back to centre. Two instant steps, and
    /// the jump between them is what made resizing look broken.
    func resize(to size: CGSize) {
        guard let panel, size.width > 1, size.height > 1 else { return }
        let origin = revealed ? revealedOrigin(for: size) : hiddenOrigin(for: size)
        let frame = CGRect(origin: origin, size: size)
        updateFloatingFacing(origin: origin, size: size)
        guard panel.frame != frame else { return }

        // The very first layout has nothing to animate from, and a grip drag
        // must not be eased at all - see ShelfResize.
        guard panel.frame.width > 1, panel.frame.height > 1,
              !ShelfResize.isDragging else {
            // `display: false`. Forcing a synchronous redraw on every event of
            // a grip drag is the largest single cost in the resize - measured
            // heavier than the layout solve it triggers - and it buys nothing:
            // the content changed, so the window redraws on the next cycle
            // regardless. The same mistake the hover label made.
            return panel.setFrame(frame, display: false)
        }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.22
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            panel.animator().setFrame(frame, display: false)
        }
    }

    // MARK: Floating

    /// 拖动中：窗口跟着指针走，摆放计算不来抢位置。
    private var floatDrag: (mouse: CGPoint, origin: CGPoint)?
    /// 拖动期间看鼠标的拖动和松开。窗口跟着指针走，手势在窗口里的坐标几乎
    /// 不变，SwiftUI 不一定每步都报，所以移动和松手以这里为准。
    private var floatDragMonitor: Any?

    /// 浮动扩展栏所在的屏幕：上次拖到的那块，拔掉了退回设置里的显示器或指针
    /// 所在的那块。见 ShelfPlacement.floatingDisplay。
    private var floatingScreen: NSScreen {
        let screens = NSScreen.screens
        let id = ShelfPlacement.floatingDisplay(last: app.state.customDock.floatingDisplayID,
                                                connected: screens.compactMap(\.displayID),
                                                fallback: targetScreen.displayID)
        return screens.first { $0.displayID == id && id != nil } ?? targetScreen
    }

    private func floatingOrigin(for size: CGSize) -> CGPoint {
        if floatDrag != nil, let panel { return panel.frame.origin }
        let screen = floatingScreen
        let spot = screen.displayID.flatMap {
            app.state.customDock.floatingSpots[ShelfPlacement.spotKey($0)]
        }
        return ShelfPlacement.floatingOrigin(saved: spot, size: size, visible: screen.visibleFrame)
    }

    /// 浮动时按扩展栏在屏幕上半还是下半决定弹出方向。拖动中不改，免得经过
    /// 中线时整条扩展栏来回翻。
    private func updateFloatingFacing(origin: CGPoint, size: CGSize) {
        guard app.state.customDock.floating, floatDrag == nil else { return }
        let down = ShelfPlacement.floatingFacesDown(origin: origin, size: size,
                                                    visible: floatingScreen.visibleFrame)
        guard app.floatingFacesDown != down else { return }
        // 下一轮再写：这里常在扩展栏布局途中被调用，当场改会让视图在这一轮
        // 布局里又要重排。
        DispatchQueue.main.async { [weak self] in
            MainActor.assumeIsolated { self?.app.floatingFacesDown = down }
        }
    }

    private func beginFloatingDrag() {
        guard let panel, app.state.customDock.floating else { return }
        LayoutLabelWindow.shared.dismiss()
        GroupWindow.shared.close()
        FolderBrowserWindow.shared.close()
        WidgetDetailWindow.shared.closeIfAnchored()
        TooltipWindow.shared.hide()
        floatDrag = (NSEvent.mouseLocation, panel.frame.origin)
        floatDragMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDragged, .leftMouseUp]) {
            [weak self] event in
            if event.type == .leftMouseUp { self?.endFloatingDrag() } else { self?.moveFloatingDrag() }
            return event
        }
    }

    private func moveFloatingDrag() {
        guard let panel, let floatDrag else { return }
        let mouse = NSEvent.mouseLocation
        let wanted = CGPoint(x: floatDrag.origin.x + mouse.x - floatDrag.mouse.x,
                             y: floatDrag.origin.y + mouse.y - floatDrag.mouse.y)
        // 夹在指针所在那块屏幕的可见区里：可以拖到另一块屏幕，但不会拖进
        // 菜单栏或挂出屏幕。
        let screen = NSScreen.screens.first { $0.frame.contains(mouse) } ?? floatingScreen
        panel.setFrameOrigin(ShelfPlacement.clamped(wanted, size: panel.frame.size,
                                                    in: screen.visibleFrame))
    }

    /// 松手：记下停在哪块屏幕、在那块屏幕上的哪里。
    private func endFloatingDrag() {
        if let monitor = floatDragMonitor {
            NSEvent.removeMonitor(monitor)
            floatDragMonitor = nil
        }
        guard let panel, floatDrag != nil else { return }
        floatDrag = nil
        let frame = panel.frame
        let center = CGPoint(x: frame.midX, y: frame.midY)
        let screen = NSScreen.screens.first { $0.frame.contains(center) } ?? floatingScreen
        guard let id = screen.displayID else { return applyPlacement(animated: false) }
        var dock = app.state.customDock
        dock.floatingSpots[ShelfPlacement.spotKey(id)] =
            ShelfPlacement.floatingSpot(origin: frame.origin, size: frame.size,
                                        visible: screen.visibleFrame)
        dock.floatingDisplayID = id
        app.state.customDock = dock
        applyPlacement(animated: false)
    }

    // MARK: Auto-hide

    /// 保留现有轮询方式，不新增全局事件监听或权限。
    private func startPolling() {
        guard pollTimer == nil else { return }
        polling = ShelfPolling()
        schedulePoll()
        revealed = false
        gesture.start { [weak self] in self?.follow($0) }
    }

    private func schedulePoll() {
        pollTimer?.invalidate()
        let timer = Timer(timeInterval: polling.slow ? 0.1 : 1.0 / 30, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.poll() }
        }
        VisualTimers.shared.add(timer)
        pollTimer = timer
    }

    private func stopPolling() {
        pollTimer?.invalidate()
        pollTimer = nil
        hideWorkItem?.cancel()
        hideWorkItem = nil
        gesture.stop()
        swiping = false
        swipe = nil
    }

    /// Cached behind its own throttle; see MissionControlProbe.
    private var missionControl = MissionControlProbe()

    /// Whether the shelf is out because Mission Control is, so that its
    /// closing can take the shelf with it.
    private var heldForMissionControl = false

    /// Only while auto-hiding, like the poller: a shelf that never leaves has
    /// nothing to bring out.
    private let gesture = MissionControlGesture()

    /// Whether a swipe is under the fingers, and which way it carries the
    /// shelf - nil for one it is leaving alone. Decided on the first event
    /// and kept to the end, so a swipe that started ignored stays ignored.
    private var swiping = false
    private var swipe: MissionControlSwipe?

    /// When the last followed swipe let go. Mission Control finishes on its
    /// own after that, and its backdrop lingers through a spring-back, so
    /// the probe is not listened to until it has settled.
    private var swipeEndedAt = Date.distantPast
    private let swipeSettle: TimeInterval = 0.5

    private func poll() {
        guard panel != nil, pollTimer != nil else { return }
        let mouse = NSEvent.mouseLocation
        let wasSlow = polling.slow
        polling.update(point: mouse, now: ProcessInfo.processInfo.systemUptime,
                       interacting: revealed || swiping || menuIsOpen || NSEvent.pressedMouseButtons != 0)
        if wasSlow != polling.slow { schedulePoll() }

        // 扩展栏自动隐藏时（只有这时才轮询指针），分组窗口和文件夹小窗在指针
        // 离开它们和扩展栏 0.5 秒后收起；按着鼠标拖东西、快速查看、菜单、
        // 提示框、输入法组字时不算。放在菜单判断前面，菜单开着也照样喂，
        // 计时才不会在菜单关上那一刻接着旧的算。见 PopupDismisser.pointerTick。
        if GroupWindow.shared.isOpen || FolderBrowserWindow.shared.isOpen {
            let overShelf = withinShelf(mouse)
            GroupWindow.shared.pointerTick(mouse, overShelf: overShelf, holding: menuIsOpen)
            FolderBrowserWindow.shared.pointerTick(mouse, overShelf: overShelf, holding: menuIsOpen)
        }

        // Never while a menu of ours is up - see `menuIsOpen`.
        if menuIsOpen {
            hideWorkItem?.cancel()
            hideWorkItem = nil
            return
        }

        // 从访达等处拖着文件过来时扩展栏不收：指针经过系统程序坞的弹出区或
        // 稍微出界，原来都会让扩展栏缩回去，文件就放不进暂存。松手后照常。
        // 每轮都读，左键松开时才记得住新的基准。
        let draggingFile = fileDrag.isActive()
        if revealed, draggingFile {
            hideWorkItem?.cancel()
            hideWorkItem = nil
            return
        }

        // An opened group pins the shelf. The sheet is anchored to one of the
        // tiles, so sliding the shelf out from under it would leave it
        // floating over the desktop - and the group is exactly when the user
        // is *using* the shelf. It closes on its own once the pointer has
        // left both, and hiding resumes from the next tick.
        // An open detail panel pins the shelf for the same reason an open
        // group does: the panel is anchored to a tile, and it is precisely
        // when the user is using the shelf.
        // The panel closes itself on a click outside, on Escape and on
        // Command-W - it does not close because the pointer wandered off, any
        // more than a popover does. So there is nothing to schedule here; the
        // shelf just stays put while the panel is up.
        // The widget library pins it for the same reason: what is picked
        // there lands on the shelf, and it should be in view when it does.
        // 文件夹小窗、分组窗口也一样：开着时扩展栏不收。它们点窗口外面、按
        // Esc，或（上面）指针离开 0.5 秒时关，见 PopupDismisser。
        if WidgetDetailWindow.shared.isAnchoredOpen || LibraryWindow.shared.isOpen
            || FolderBrowserWindow.shared.isOpen || GroupWindow.shared.isOpen {
            hideWorkItem?.cancel()
            hideWorkItem = nil
            if !revealed { setRevealed(true) }
            return
        }

        // A swipe is carrying the shelf, or has just let go of it. The
        // fingers are the authority until Mission Control has settled.
        if swipe != nil { return }
        if Date().timeIntervalSince(swipeEndedAt) < swipeSettle { return }

        // Mission Control is up, so the shelf belongs on screen with it.
        //
        // It was never hidden *by* Mission Control. The shelf sits at CG
        // layer 21 and Mission Control composites at 18 and 20, so it already
        // draws above it; what actually happens is that an auto-hidden shelf
        // is parked off the edge and nothing about a three finger swipe puts
        // the pointer in the reveal strip. Measured: across a full open and
        // close the shelf never moved from 97 of its 100 points below the
        // screen. So it needs telling, not raising.
        //
        // Ahead of the Dock-yield below on purpose. Mission Control *is*
        // Dock.app, and it reveals Apple's Dock as part of itself, which the
        // next branch would otherwise read as "the Dock is coming, get out of
        // the way" and use to hide the shelf at exactly the moment it was
        // asked for.
        if missionControl.isShowing() {
            hideWorkItem?.cancel()
            hideWorkItem = nil
            if !revealed { setRevealed(true, motion: .missionControl) }
            heldForMissionControl = true
            return
        }

        // Mission Control has just closed, so leave with it.
        //
        // Falling through to the ordinary path would schedule a hide behind
        // `hideDelay`, which exists so that brushing past the shelf on the
        // way somewhere else does not make it flicker. That has nothing to do
        // with this, and a third of a second of the shelf sitting alone on
        // the desktop after the thumbnails have gone is the exit half of the
        // same seam the entrance had.
        if heldForMissionControl {
            heldForMissionControl = false
            if revealed, !withinShelf(mouse) {
                hideWorkItem?.cancel()
                hideWorkItem = nil
                setRevealed(false, motion: .missionControl)
                return
            }
        }

        // Apple's Dock is sliding in over the same edge. Two surfaces stacked
        // on one edge fight: they share a reveal trigger, so reaching for one
        // uncovers the other and the shelf sits on top of the Dock the user
        // was actually going for. Yielding is the only way either is usable.
        if app.state.customDock.hideWhenMacOSDockAppears, systemDockIsShowing(mouse) {
            hideWorkItem?.cancel()
            hideWorkItem = nil
            if revealed { setRevealed(false) }
            return
        }

        if revealed {
            // A generous margin: the shelf must not vanish the instant the
            // pointer crosses its border on the way to a tile at the far end.
            // 指针挪到布局名小标签上去点它，也算还在扩展栏上。
            if withinShelf(mouse) || LayoutLabelWindow.shared.contains(mouse) {
                hideWorkItem?.cancel()
                hideWorkItem = nil
            } else if hideWorkItem == nil {
                scheduleHide()
            }
        } else if revealZones.contains(where: { $0.contains(mouse) }) {
            setRevealed(true)
        }
    }

    /// Whether Apple's Dock is on screen, or about to be, on the shelf's edge.
    ///
    /// Only its own edge matters: a Dock on the left and a shelf on the bottom
    /// never contend for the same pixels, so the setting does nothing there.
    ///
    /// The two cases need different signals, and getting that wrong is easy.
    /// A Dock that does not auto-hide is simply always out, which the rect it
    /// publishes says plainly. An auto-hidden Dock is the case this setting
    /// actually exists for, and **the rect does not move when it slides in**:
    /// measured, it stays collapsed the whole time, because `visibleFrame` is
    /// not supposed to change when the Dock temporarily reveals. Nothing
    /// public reports that it is out.
    ///
    /// So the second case is inferred from the pointer, which is the same
    /// thing that causes it: within the Dock's own reveal strip on the shared
    /// edge, the Dock is coming out whether or not it has arrived yet. The
    /// shelf yields on the way rather than after the collision, which is also
    /// the right moment for it.
    private func systemDockIsShowing(_ mouse: CGPoint) -> Bool {
        let system = SystemDockSettings.shared
        let edge = app.effectivePosition
        guard edge == system.position else { return false }
        // 替换并自动隐藏：扩展栏顶替程序坞，碰到边时出来的是扩展栏，不让位。
        if SystemDockHiding.shelfIgnoresSystemDock(setup: app.state.setup,
                                                   settings: app.state.customDock) { return false }

        if !system.autoHide { return DockStrut.thickness(on: edge) > 0 }

        guard let screen = targetScreen as NSScreen? else { return false }
        let frame = screen.frame
        // Matches the depth the Dock itself treats as its trigger.
        let strip: CGFloat = 4
        return switch edge {
        case .bottom: mouse.y <= frame.minY + strip
        // Apple's Dock never sits at the top; the guard above already left.
        case .top: false
        case .left: mouse.x <= frame.minX + strip
        case .right: mouse.x >= frame.maxX - strip
        }
    }

    /// A generous margin: the shelf must not vanish the instant the pointer
    /// crosses its border on the way to a tile at the far end.
    private func withinShelf(_ point: CGPoint) -> Bool {
        shelfFrame.insetBy(dx: -12, dy: -12).contains(point)
    }

    private var shelfFrame: CGRect {
        guard let panel else { return .zero }
        return CGRect(origin: revealedOrigin, size: panel.frame.size)
    }

    /// A thin strip along the docked edge, spanning the shelf's extent.
    ///
    /// On the top edge it is a band just under the menu bar instead, so
    /// reaching for the menu bar (or bringing an auto-hidden one down) does
    /// not also pull the shelf out. A little deeper there, because nothing
    /// stops the pointer at that line the way the bezel does: it crosses the
    /// band on its way up, and at 30Hz a 3pt band is easy to skip.
    ///
    /// While 灵动提示 is up on the same display the top band steps around
    /// it, see Geometry.revealZones, so hovering the capsule never brings
    /// the shelf out as well.
    private var revealZones: [CGRect] {
        let screen = targetScreen
        let edge = app.effectivePosition
        return Geometry.revealZones(edge: edge, shelf: shelfFrame, screen: screen.frame,
                                    ceiling: topCeiling(of: screen),
                                    depth: edge == .top ? topRevealZoneDepth : revealZoneDepth,
                                    island: islandFootprint)
    }

    private func scheduleHide() {
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.app.effectiveAutoHide else { return }
                self.setRevealed(false)
            }
        }
        hideWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + hideDelay, execute: work)
    }

    /// Moves the shelf with a three finger swipe, the way Apple's Dock moves
    /// with Mission Control. See MissionControlGesture.
    private func follow(_ event: MissionControlGesture.Event) {
        guard let panel else { return }
        if !swiping {
            swiping = true
            swipe = swipeDirection()
        }
        if case .ended = event { swiping = false }
        guard let direction = swipe else { return }

        switch event {
        case .moved(let progress):
            let amount = CGFloat(direction.revealed(at: progress))
            let hidden = hiddenOrigin, shown = revealedOrigin
            panel.setFrameOrigin(CGPoint(x: hidden.x + (shown.x - hidden.x) * amount,
                                         y: hidden.y + (shown.y - hidden.y) * amount))
        case .ended(let progress, let velocity):
            swipe = nil
            swipeEndedAt = Date()
            let commits = direction.commits(at: progress, velocity: velocity)
            let target = direction == .opening ? commits : !commits
            heldForMissionControl = target
            // `setRevealed` does nothing when the state already matches, and
            // a spring-back is exactly that: the shelf is mid-way but still
            // believes it is where it started.
            if revealed == target {
                applyPlacement(animated: true, motion: .swipeRelease)
            } else {
                setRevealed(target, motion: .swipeRelease)
            }
        }
    }

    /// Whether this swipe is one to follow, and which way. Nil to leave it.
    private func swipeDirection() -> MissionControlSwipe? {
        // Anything that pins the shelf out pins it through a swipe too.
        if menuIsOpen || GroupWindow.shared.isOpen || WidgetDetailWindow.shared.isAnchoredOpen
            || LibraryWindow.shared.isOpen || FolderBrowserWindow.shared.isOpen {
            return nil
        }
        if !revealed, !heldForMissionControl { return .opening }
        // Out for Mission Control, and not being reached for.
        if revealed, heldForMissionControl, !withinShelf(NSEvent.mouseLocation) {
            return .closing
        }
        // Out because the pointer brought it out: Mission Control opening
        // does not change that, and the probe keeps it there.
        return nil
    }

    private func setRevealed(_ value: Bool, motion: Motion = .pointer) {
        guard revealed != value else { return }
        // Everything anchored to a tile has to go with it. Hiding is a window
        // *move*, not an orderOut - the shelf slides to `hiddenOrigin` and its
        // view never disappears - so nothing here tears itself down on its
        // own. The hover label is the one that showed it: the tracking area
        // only reports an exit when the pointer leaves, and when the shelf
        // slides out from under a pointer that never moved, it does not. The
        // label was left sitting over the desktop pointing at nothing.
        if !value {
            GroupWindow.shared.close()
            FolderBrowserWindow.shared.close()
            // 独立浮动的面板（弹出卡片打开的、不挂在扩展栏上的）不跟着收。
            WidgetDetailWindow.shared.closeIfAnchored()
            TooltipWindow.shared.hide()
            LayoutLabelWindow.shared.dismiss()
        }
        revealed = value
        hideWorkItem?.cancel()
        hideWorkItem = nil
        applyPlacement(animated: true, motion: motion)
        publishVisibility()
    }

    /// Tells animated cards whether anyone can see them: ordered in, not
    /// slid off the edge, and not fully covered.
    private func publishVisibility() {
        guard let panel else { return ShelfVisibility.shared.update(false) }
        ShelfVisibility.shared.update(panel.isVisible && revealed && panel.occlusionState.contains(.visible))
    }

    // MARK: NSWindowDelegate

    func windowDidChangeOcclusionState(_ notification: Notification) {
        publishVisibility()
    }

    func windowDidResize(_ notification: Notification) {
        // `resize(to:)` already places the frame it animates to. Re-placing on
        // every intermediate step of that animation would fight it.
        guard !NSAnimationContext.current.allowsImplicitAnimation else { return }
        applyPlacement(animated: false)
    }
}

extension NSScreen {
    var displayID: UInt32? {
        deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? UInt32
    }
}

/// 浮动扩展栏的拖动：扩展栏空白处的手势报开始、移动、结束，扩展栏控制器
/// 按指针的屏幕位置移窗口。用屏幕坐标而不是手势自己的坐标，因为窗口在动，
/// 手势坐标跟着窗口一起变。
@MainActor
final class FloatingShelfDrag {
    static let shared = FloatingShelfDrag()
    var onChange: (() -> Void)?
    var onEnd: (() -> Void)?

    func changed() { onChange?() }
    func ended() { onEnd?() }
}
