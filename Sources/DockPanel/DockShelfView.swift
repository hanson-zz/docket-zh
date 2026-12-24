import SwiftUI
import AppKit

struct DockShelfView: View {
    @Environment(AppState.self) private var app

    @State private var cursor: CGPoint?
    @State private var drag: DragState?
    /// The dragged tile's own displacement, deliberately *outside* `drag`.
    ///
    /// SwiftUI coalesces writes to one @State within an update cycle, so the
    /// last write carries the transaction - animating `destination` after
    /// setting `translation` on the same value still spring-smooths the
    /// translation, and the tile trails the cursor. Kept apart, the finger's
    /// position can never end up inside an animated transaction.
    @State private var dragTranslation: CGFloat = 0
    /// Bumped per tile to fire one arc of its launch bounce.
    @State private var bounceTick: [UUID: Int] = [:]
    /// Keeps bouncing until the app reports that it started.
    @State private var bounceTask: [UUID: Task<Void, Never>] = [:]
    /// Screen point of the tile under the pointer, for anchoring an open group.
    @State private var hoverAnchor: CGPoint?
    /// The gap an icon leaving a group is currently aimed at.
    @State private var lastIncoming: Int?
    /// Screen centre of the hovered tile's icon, for the removal poof.
    @State private var hoverIconCentre: CGPoint?
    /// Tiles the poof is standing in for, which therefore leave instantly.
    @State private var poofing: Set<UUID> = []
    /// 锁定时试图拖动的格子：每抖一次加一。见 `ShelfLock`。
    @State private var lockShakeTick: [UUID: Int] = [:]
    /// 锁定时试图拖动浮动扩展栏：整条抖一下。
    @State private var shelfShakeTick = 0
    /// 这次拖动已经抖过了，松手前不再抖。
    @State private var lockNudged = false
    /// 这次拖动把小组件拖离了扩展栏，松手就钉在桌面（见 `DesktopPinController`）。
    @State private var pinCarrying = false
    /// Arms `groupTarget` once the dragged tile has rested over another.
    @State private var dwell: Task<Void, Never>?
    /// What that timer is currently counting down for.
    @State private var dwellOver: UUID?
    @State private var scroll: CGFloat = 0
    /// The grip drag's last reported delta, so each event applies only the
    /// step since the previous one. Not an anchor scale: see the grip.
    @State private var lastResizeDelta: Double?
    /// Both axes, so a stale one is impossible.
    ///
    /// This used to cache a single value picked by orientation at the time it
    /// was measured. Moving the shelf to a side then compared its height
    /// against the screen's *width*: it never registered as overflowing, so
    /// nothing clipped and nothing scrolled, and the column simply ran off
    /// the top and bottom of the display.
    @State private var screenSize: CGSize = .zero
    @State private var addHovered = false
    /// The shrunk size, when shrinking to fit is on and needed.
    ///
    /// State rather than computed in `scale`, because finding it measures
    /// the row at several sizes, and `scale` is read for every tile on every
    /// pointer move. It is recomputed only when `FitKey` changes.
    @State private var fitScale: Double?
    @State private var shelfWindow: NSWindow?

    /// Stable across solves: keying it on a fresh UUID would tell SwiftUI the
    /// Trash was removed and re-added on every pointer move.
    private static let trashID = UUID.stable(from: "docket.trash")

    private struct DragState {
        var id: UUID
        /// Index among draggable entries.
        var from: Int
        var destination: Int
        /// The tile being hovered long enough to drop onto, if any.
        var groupTarget: UUID?
    }

    private struct Entry: Identifiable {
        var id: UUID
        var item: DockItem
        var isRunningApp: Bool
        /// The Trash, which is a destination rather than a thing you arrange.
        var isTrash: Bool = false
        /// Resolved once per solve. Deriving it in the tile body meant a
        /// `stat(2)` and a string allocation for every app on every pointer
        /// move, since `FileRef.resolve()` touches the filesystem.
        var label: String

        /// What another tile can be dropped onto to make or join a group.
        var canReceiveDrop: Bool { !isRunningApp && !item.isWidget && !isTrash }

        /// Only pinned, non-widget tiles can go in a group: a running app
        /// that is not on the shelf has no slot to take with it.
        var canBeGrouped: Bool { !isRunningApp && !item.isWidget && item.group == nil && !isTrash }

        /// Whether clicking this tile does anything: unfold a group, open an
        /// app, or - for a widget - show its detail panel, and failing that
        /// open the app it is about.
        ///
        /// Has to agree with `open(_:)`, which tries the panel first and the
        /// app only when there is none. Asking `openTarget` alone left the
        /// tiles that *only* have a panel with no gesture at all.
        var opens: Bool {
            if let widget = item.widget {
                WidgetDetail.exists(for: widget.kind)
                    || WidgetCatalog.openTarget(widget.kind) != nil
            } else { true }
        }

        /// Names the click for assistive tech, matching what `open(_:)` will
        /// actually do - a panel for a widget that has one, otherwise the app.
        var actionLabel: String {
            if let widget = item.widget, WidgetDetail.exists(for: widget.kind) {
                tr("显示详情")
            } else { tr("打开") }
        }
        /// Running-but-unpinned apps have no stored position to move, and
        /// neither does the Trash: it is pinned to the end the way the Dock
        /// pins its own.
        var isDraggable: Bool { !isRunningApp && !isTrash }
    }

    /// One position along the shelf: either an entry or a hairline that
    /// separates the running apps (or the Trash) from their neighbours.
    ///
    /// Modelling the separator as a slot keeps every layout calculation
    /// uniform - otherwise its width silently skews every position after it,
    /// and magnification drifts off the running apps.
    private enum Slot: Identifiable {
        case item(Entry)
        /// The n-th separator in the row, counted from the leading end. A row
        /// can hold up to three (either side of the running apps and before
        /// the Trash), and each needs an identity of its own: `ForEach` with
        /// two equal ids is undefined.
        case separator(Int)
        /// The size grip, which sits where the widgets end and the apps begin.
        case grip

        /// Stable across renders, and *not* the array index.
        ///
        /// Keying the row on its index told SwiftUI that adding or removing an
        /// item was a content change to the view at that position rather than
        /// an insertion or a removal - so no insertion ever happened, no
        /// transition could fire, and every tile after the change swapped its
        /// contents in place. That is why nothing animated.
        var id: UUID {
            switch self {
            case .item(let entry): entry.id
            case .separator(let n): Self.separatorIDs[min(n, Self.separatorIDs.count - 1)]
            case .grip: Self.gripID
            }
        }

        private static let separatorIDs = (0..<4).map { _ in UUID() }
        private static let gripID = UUID()
    }

    /// The whole shelf geometry, solved once.
    ///
    /// Every piece of this used to be a separate computed property, so a
    /// single render rebuilt the entry list six or eight times over - once per
    /// property that happened to touch it. On a pointer move that is the
    /// difference between feeling immediate and feeling sluggish.
    private struct Solved {
        var slots: [Slot] = []
        var lengths: [CGFloat] = []
        var starts: [CGFloat] = []
        var centers: [CGFloat] = []
        var scales: [CGFloat] = []
        var offsets: [CGFloat] = []
        /// Centre of each slot *as rendered*, measured inside the plate.
        ///
        /// Distinct from `centers`, which are rest positions. Once tiles grow
        /// along the shelf everything after them shifts, so anything that has
        /// to point at a tile on screen - the hover label, the hit test - has
        /// to use these instead.
        var viewCenters: [CGFloat] = []
        /// Leading gap before each slot. Not uniform: a widget sits almost
        /// flush against its neighbour, while icons are spaced apart.
        var gaps: [CGFloat] = []
        /// Total growth, i.e. how much wider the plate is than at rest.
        var totalExtra: CGFloat = 0
        var restLength: CGFloat = 0
        var restCross: CGFloat = 0

        var entries: [Entry] {
            slots.compactMap { if case .item(let e) = $0 { e } else { nil } }
        }
    }

    // MARK: Settings

    private var settings: CustomDockSettings { app.state.customDock }
    private var position: DockPosition { app.effectivePosition }
    private var vertical: Bool { position.isVertical }
    /// The size the user chose, by the slider, the grip or the Dock.
    private var baseScale: Double { app.effectiveScale }
    /// The size the shelf is drawn at: the chosen one, or smaller when
    /// "自动缩小" is on and the chosen one does not fit. See `ShelfFit`.
    private var scale: Double {
        guard settings.overflow == .shrink, let fitScale, fitScale < baseScale else { return baseScale }
        return fitScale
    }
    private var magnifies: Bool { app.magnificationEnabled }
    private var chrome: Geometry.Chrome { Geometry.chrome(scale: scale, itemGap: settings.itemGap) }

    private var iconGeometry: Geometry.IconGeometry {
        Geometry.iconGeometry(scale: scale, vertical: vertical, hasWidgets: hasWidgets)
    }

    private var hasWidgets: Bool { app.hasWidgets }
    /// What the visibility rules are judged against.
    private var conditions: WidgetConditions { WidgetConditionMonitor.shared.conditions }

    /// Widgets currently off the shelf, for the menu that brings them back.
    private var hiddenWidgets: [WidgetInstance] {
        WidgetVisibility.hiddenWidgets(app.customProfile?.items ?? [], conditions,
                                       ignoringConditions: app.showsSampleData)
    }
    /// Hairline plus its margins.
    private var separatorExtent: CGFloat { 7 }
    /// The grip's own extent along the shelf, as a slot in the row.
    private var gripSlotExtent: CGFloat { 16 }

    // MARK: Solve

    /// What the row holds, in order, with the separators and the grip.
    /// Independent of size, so the fit can measure it at any scale.
    private func buildSlots() -> [Slot] {
        var slots: [Slot] = []

        // Read once: it is not stored, so each access rebuilds the array.
        //
        // Filtered rather than edited: the apps stay in the profile and come
        // back the moment the setting goes off, so turning it on costs
        // nothing and turning it off loses nothing.
        let shown = settings.widgetsOnly
            ? app.effectiveItems.filter(\.isWidget)
            : app.effectiveItems
        // Widgets whose visibility rule says no are left out of the row
        // entirely, so nothing is laid out, measured or hit-tested for them.
        // They stay in the profile and are listed under "已隐藏的小组件".
        let items = WidgetVisibility.visibleItems(shown, conditions,
                                                  ignoringConditions: app.showsSampleData)
        let pinned = items.map {
            Entry(id: $0.id, item: $0, isRunningApp: false, label: label(for: $0))
        }
        // Running apps are apps. Offering to add them to a shelf that is
        // deliberately showing no apps would be the same control contradicting
        // itself.
        var running: [Entry] = []
        if settings.runningApps != .hidden, !settings.widgetsOnly {
            for app in AppCatalog.shared.unpinned(from: items) {
                guard let url = app.url else { continue }
                let id = UUID.stable(from: app.id)
                running.append(Entry(id: id,
                                     item: .app(id: id, bundleID: app.id, ref: FileRef(url: url)),
                                     isRunningApp: true,
                                     label: app.name))
            }
        }

        // Last, behind its own divider, which is where Apple's Dock keeps it.
        // Not a profile item: it is a setting, so it is appended per solve
        // rather than stored, and it can never be dragged out of place.
        // The Trash is not a widget either.
        var trash: Entry?
        if settings.showTrash, !settings.widgetsOnly, let trashURL = AppCatalog.trashURL {
            trash = Entry(id: Self.trashID,
                          item: .folder(id: Self.trashID,
                                        ref: FileRef(url: trashURL),
                                        icon: FolderIcon()),
                          isRunningApp: false,
                          isTrash: true,
                          label: tr("废纸篓"))
        }

        // The order, the separators and the grip come from `ShelfRow`, which
        // is tested in Core: the running cluster goes where the setting says,
        // with a separator on each side that has a neighbour, and the Trash
        // stays last.
        //
        // The grip goes on the seam after the last widget rather than after
        // everything: that is the edge the drag actually moves, and at the end
        // of the row it sat a long way from the thing it resizes. Modelled as a
        // slot for the same reason the separator is - anything occupying width
        // that the layout does not know about silently skews every position
        // after it.
        let tokens = ShelfRow.tokens(pinnedIsWidget: pinned.map(\.item.isWidget),
                                     runningCount: running.count,
                                     showsTrash: trash != nil,
                                     placement: settings.runningApps)
        var separators = 0
        for token in tokens {
            switch token {
            case .pinned(let index): slots.append(.item(pinned[index]))
            case .running(let index): slots.append(.item(running[index]))
            case .trash: if let trash { slots.append(.item(trash)) }
            case .separator:
                slots.append(.separator(separators))
                separators += 1
            case .grip: slots.append(.grip)
            }
        }
        return slots
    }

    /// The row's length at rest at a given scale, by the same sums as
    /// `solve`: every slot, a gap before each but the first, the padding at
    /// both ends and the add button.
    private func restLength(_ slots: [Slot], at s: Double) -> CGFloat {
        let chromeAt = Geometry.chrome(scale: s, itemGap: settings.itemGap)
        let geo = Geometry.iconGeometry(scale: s, vertical: vertical, hasWidgets: hasWidgets)
        var total: CGFloat = 0
        for (index, slot) in slots.enumerated() {
            if index > 0 { total += chromeAt.itemGap }
            switch slot {
            case .separator: total += separatorExtent
            case .grip: total += gripSlotExtent
            case .item(let entry):
                let size = baseSize(entry.item, scale: s, geometry: geo)
                total += vertical ? size.height : size.width
            }
        }
        return total + chromeAt.padding * 2 + chromeAt.itemGap + (vertical ? geo.height : geo.width)
    }

    /// Everything the fitted size depends on. When none of it changes the
    /// last answer still holds.
    private struct FitKey: Equatable {
        var enabled: Bool
        var base: Double
        var length: CGFloat
        var available: CGFloat
    }

    private func fitKey() -> FitKey {
        guard settings.overflow == .shrink else {
            return FitKey(enabled: false, base: baseScale, length: 0, available: 0)
        }
        return FitKey(enabled: true, base: baseScale,
                      length: restLength(buildSlots(), at: baseScale), available: maxLength)
    }

    private func refit(_ key: FitKey) {
        guard key.enabled, key.length > key.available else {
            if fitScale != nil { fitScale = nil }
            return
        }
        let slots = buildSlots()
        let fitted = ShelfFit.fittedScale(base: key.base, available: Double(key.available)) {
            Double(restLength(slots, at: $0))
        }
        fitScale = fitted < key.base ? fitted : nil
    }

    private func solve() -> Solved {
        var result = Solved()
        result.slots = buildSlots()

        result.lengths = result.slots.map { slot in
            switch slot {
            case .separator: separatorExtent
            case .grip: gripSlotExtent
            case .item(let entry): longLength(entry.item)
            }
        }

        for index in result.slots.indices {
            result.gaps.append(index == 0 ? 0
                               : gap(between: result.slots[index - 1], and: result.slots[index]))
        }

        var cursor: CGFloat = 0
        for (index, length) in result.lengths.enumerated() {
            cursor += result.gaps[index]
            result.starts.append(cursor)
            result.centers.append(cursor + length / 2)
            cursor += length
        }

        let crossExtents = result.slots.map { slot -> CGFloat in
            switch slot {
            case .separator, .grip:
                return 0
            case .item(let entry):
                let size = baseSize(entry.item)
                return vertical ? size.width : size.height
            }
        }
        result.restCross = (crossExtents.max() ?? 0) + chrome.padding * 2
        result.restLength = cursor + chrome.padding * 2 + gripExtent

        let peaks = result.slots.map { slot -> Double in
            switch slot {
            // Neither the separator nor the grip magnifies: they are chrome,
            // and a hairline swelling under the pointer reads as a glitch.
            case .separator, .grip: 0
            // Widgets never magnify. The shipped port is explicit about it
            // ("The custom Dock never magnifies"), and the reason is plain
            // once you try it: magnification exists so you can tell which
            // small icon you are about to hit, while a widget is already
            // large and readable. Worse, a 264pt card swelling even 20%
            // displaces a quarter of the shelf, so brushing past one shoves
            // every icon aside.
            case .item(let entry): entry.item.isWidget ? 0 : app.magnificationPeak
            }
        }

        if magnifies, drag == nil, let pointer {
            let rest = pointer - chrome.padding - scroll
            result.scales = DockMagnification.scales(pointer: rest, centers: result.centers,
                                                     peaks: peaks, radius: app.magnificationRadius)
            result.offsets = Array(repeating: 0, count: result.slots.count)
        } else {
            result.scales = Array(repeating: 1, count: result.slots.count)
            result.offsets = Array(repeating: 0, count: result.slots.count)
        }

        var viewCursor: CGFloat = 0
        for (index, length) in result.lengths.enumerated() {
            let grown = length * result.scales[index]
            viewCursor += result.gaps[index]
            result.viewCenters.append(viewCursor + grown / 2)
            viewCursor += grown
            result.totalExtra += grown - length
        }
        return result
    }

    /// Spacing between two neighbouring slots.
    ///
    /// Uniform. The shipped metrics list a *negative* gap for widget-touching
    /// edges, but that assumes a tile which carries its own outer margin -
    /// ours does not, so applying it crushed neighbouring cards to within a
    /// point of each other and they read as one fused slab. Measured at 0.5pt
    /// apart before this was reverted.
    private func gap(between previous: Slot, and next: Slot) -> CGFloat {
        chrome.itemGap
    }

    private func longLength(_ item: DockItem) -> CGFloat {
        let size = baseSize(item)
        return vertical ? size.height : size.width
    }

    private func baseSize(_ item: DockItem) -> CGSize {
        baseSize(item, scale: scale, geometry: iconGeometry)
    }

    private func baseSize(_ item: DockItem, scale: Double,
                          geometry geo: Geometry.IconGeometry) -> CGSize {
        if let widget = item.widget {
            return WidgetCatalog.tileSize(widget, position: position, scale: scale)
        }
        if case .spacer(_, let size) = item {
            let full = vertical ? geo.height : geo.width
            let length = CGFloat(Geometry.spacerLength(size, tile: Double(full),
                                                       itemGap: Geometry.chrome(scale: scale, itemGap: settings.itemGap).itemGap))
            return vertical ? CGSize(width: geo.width, height: length)
                            : CGSize(width: length, height: geo.height)
        }
        return CGSize(width: geo.width, height: geo.height)
    }

    /// Grip plus the add button, neither of which magnifies.
    /// What the row carries after its last item: the add button alone, now
    /// that the grip has moved onto the widget/app seam.
    ///
    /// The add button's extent along the shelf is its *height* on a side
    /// shelf. Budgeting `width` in both orientations left the model longer
    /// than the row actually rendered, and every length derived from it - the
    /// plate, the scroll limit, the hover label - inherited the error.
    private var gripExtent: CGFloat {
        chrome.itemGap + (vertical ? iconGeometry.height : iconGeometry.width)
    }

    /// Which item the pointer is over, when it is a widget.
    @State private var hoveredID: UUID?
    /// 上下翻页（Pro）时新的一页滑进来的位移和透明度，见 `ShelfPaging.entryOffset`。
    @State private var pageSlide: CGFloat = 0
    @State private var pageFade: Double = 1

    private var pointer: CGFloat? {
        guard let cursor else { return nil }
        return vertical ? cursor.y : cursor.x
    }

    // MARK: Body

    /// 扩展栏背景颜色：六色之一，或跟随 设置 ▸ 通用 ▸ 小组件默认外观 的颜色。读
    /// `WidgetLook.shared.config` 让通用外观改色时底板跟着重画。
    private var shelfPlateColor: Color? {
        let global = WidgetLook.shared.config
        switch ShelfColorChoice(raw: settings.shelfColor).resolved(global: global) {
        case .hex(let hex)?: return Color(hex: hex)
        case .systemAccent?: return Color(nsColor: .controlAccentColor)
        case nil: return nil
        }
    }

    var body: some View {
        let solved = solve()

        ZStack(alignment: edgeAlignment) {
            Color.clear
                .frame(width: vertical ? solved.restCross + crossHeadroom
                                       : plateLength(solved) + longReserve,
                       height: vertical ? plateLength(solved) + longReserve
                                        : solved.restCross + crossHeadroom)
                // Headroom for magnified icons to grow into. It is invisible,
                // so it must not eat clicks aimed at the desktop behind it.
                .allowsHitTesting(false)
                // 桌宠站在扩展栏上要踩玻璃条本身，不是窗口顶上这段留白。
                .onChange(of: crossHeadroom, initial: true) { _, room in
                    ShelfPresence.shared.headroom = room
                }
            shelf(solved)
        }
        // A white or black plate, or glass leaned one way, pins the ink to
        // match, whatever the system appearance is.
        .modifier(ShelfScheme(forced: ShelfLook(settings).forcedAppearance))
        .background { WindowReader { shelfWindow = $0 } }
        .onChange(of: hoverTarget(solved)) { _, new in
            applyHoverLabel(new)
            // Written here rather than read during body, where a state write
            // is not allowed, which is the same reason `centre` is carried on
            // the target itself.
            hoveredID = new?.id
            updateSwipeTarget(new?.id, solved)
        }
        // 两指沿面板弹出方向滑：等同点一下指针下的格子；反方向收起开着的面板。
        .onReceive(NotificationCenter.default.publisher(for: ScrollRelay.panelSwipeRequest)) { note in
            panelSwipe(note, solved)
        }
        .onChange(of: position, initial: true) { _, edge in ScrollRelay.shared.swipeEdge = edge }
        .onDisappear { TooltipWindow.shared.hide() }
        .onAppear { measureScreen() }
        .onReceive(NotificationCenter.default.publisher(
            for: NSApplication.didChangeScreenParametersNotification)) { _ in measureScreen() }
        // AI 助手的小熊猫、“自定义…”和选完 App 回来，都要这条扩展栏来开面板：
        // 锚点在这里。
        .onReceive(NotificationCenter.default.publisher(for: AIPanelState.openRequest)) { note in
            openAIPanel(note, solved)
        }
        // 到点提醒弹出卡片上点了卡片主体（或点了股票、久坐通知）：WidgetPanelOpener
        // 判断卡片就在这条扩展栏上（或收在这里的文件夹里）时，从它的位置长出面板。
        .onReceive(NotificationCenter.default.publisher(for: WidgetPanelOpener.shelfRequest)) { note in
            openWidgetPanel(note, solved)
        }
        // 小组件库「应用分组」刚放下一个空组：从它的格子打开组窗口。
        .onReceive(NotificationCenter.default.publisher(for: GroupWindow.openRequest)) { note in
            openRequestedGroup(note, solved)
        }
        // 组窗口是另一个窗口，锁定扩展栏的设置从这里递过去。
        .onChange(of: settings.locked, initial: true) { _, locked in
            GroupWindow.shared.locked = locked
            lockNudged = false
        }
        .onChange(of: solved.slots.count) { scroll = clampedScroll(scroll, solved) }
        .onChange(of: fitKey(), initial: true) { _, key in refit(key) }
        .onChange(of: WidgetConditionMonitor.conditionalKinds(in: app.customProfile?.items ?? []),
                  initial: true) { _, kinds in
            WidgetConditionMonitor.shared.watch(kinds)
        }
        // 麦克风没人用时停了每秒的读；哪个布局里放上麦克风卡片就重新开始。
        .onChange(of: app.allWidgets.contains { $0.kind == .microphone }, initial: true) { _, has in
            if has { MicrophoneMonitor.shared.start() }
        }
        .onChange(of: WidgetConditionMonitor.musicBrowsersAllowed(in: app.customProfile?.items ?? []),
                  initial: true) { _, allowed in
            if let allowed { BrowserMedia.shared.enabled = allowed }
        }
        // Every GitHub widget's repositories, checked on the service's own
        // clock: a widget hidden until there is new feedback has no tile to
        // drive its refresh.
        .onChange(of: GitHubWatch.plan(app.customProfile?.items.compactMap(\.widget) ?? []),
                  initial: true) { _, plan in
            GitHubService.shared.schedule(plan)
        }
        // 播客 checks for new episodes only while one is placed; see PodcastService.
        .onChange(of: PodcastWatch.plan(app.customProfile?.items.compactMap(\.widget) ?? []),
                  initial: true) { _, plan in
            PodcastService.shared.schedule(active: plan.active, notify: plan.notify)
        }
    }

    private func measureScreen() {
        screenSize = (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame.size ?? .zero
    }

    /// 贴边的一侧，再加上沿边靠哪一头：固定在角上时底板贴着窗口靠角的那头，
    /// 放大的图标往屏幕中间那头长，不会被窗口两端的预留空间隔开一截。
    private var edgeAlignment: Alignment {
        let along = app.effectiveAlignment
        switch position {
        case .bottom: return along == .leading ? .bottomLeading : along == .trailing ? .bottomTrailing : .bottom
        case .top: return along == .leading ? .topLeading : along == .trailing ? .topTrailing : .top
        case .left: return along == .leading ? .topLeading : along == .trailing ? .bottomLeading : .leading
        case .right: return along == .leading ? .topTrailing : along == .trailing ? .bottomTrailing : .trailing
        }
    }

    /// 底板空白处：右键菜单（锁定扩展栏等）；浮动时按住拖动整条扩展栏。只铺在
    /// 底板上、图标和小组件下面，点在格子上照旧是打开和拖动排序。
    private var blankAreaLayer: some View {
        Color.white.opacity(0.001)
            .contentShape(.rect)
            .gesture(
                DragGesture(minimumDistance: 3)
                    .onChanged { _ in
                        guard settings.floating else { return }
                        guard app.shelfAllows(.moveFloatingShelf) else {
                            if ShelfLock.shouldShake(locked: true, alreadyNudged: lockNudged) {
                                lockNudged = true
                                shelfShakeTick += 1
                            }
                            return
                        }
                        FloatingShelfDrag.shared.changed()
                    }
                    .onEnded { _ in
                        let nudged = lockNudged
                        lockNudged = false
                        guard settings.floating, !nudged, app.shelfAllows(.moveFloatingShelf) else { return }
                        FloatingShelfDrag.shared.ended()
                    }
            )
            .contextMenu { blankAreaMenu }
            .accessibilityLabel(settings.floating ? tr("拖动扩展栏") : tr("扩展栏"))
    }

    /// 空白处的右键菜单。
    @ViewBuilder private var blankAreaMenu: some View {
        lockToggle
        Divider()
        hiddenWidgetsMenu
        Button("添加小组件…") { LibraryWindow.shared.show(app: app) }
        Button("程序坞设置…") { SettingsWindow.shared.show(app: app) }
    }

    /// 锁定扩展栏的勾选项：空白处和格子的右键菜单里都有，和菜单栏、设置页是同一个设置。
    private var lockToggle: some View {
        Toggle(tr("锁定扩展栏"), isOn: Binding(
            get: { app.shelfLocked },
            set: { app.setShelfLocked($0) }))
    }

    /// Pins the row to the start of the long axis. Centring splits any overflow
    /// across both ends and silently eats the first and last items.
    private var contentAlignment: Alignment {
        switch position {
        case .left, .right: .top
        case .top: .topLeading
        case .bottom: .bottomLeading
        }
    }

    private var maxLength: CGFloat {
        let along = vertical ? screenSize.height : screenSize.width
        guard along > 0 else { return 1_200 }
        // The window also has to hold the magnification reserve, or it ends up
        // taller than the screen and spills over the menu bar.
        return along - 40 - longReserve
    }
    private func isOverflowing(_ s: Solved) -> Bool { s.restLength > maxLength }
    private func plateLength(_ s: Solved) -> CGFloat { min(s.restLength, maxLength) }

    /// Room for a magnified icon to grow out of the plate - and for a launch
    /// bounce to leave it.
    ///
    /// This used to be zero whenever magnification was off, which sized the
    /// panel window to the plate exactly and clipped the whole bounce away.
    private var crossHeadroom: CGFloat {
        max(magnifies ? iconGeometry.icon * app.magnificationPeak : 0, bouncePeak) + 12
    }

    /// How far a tile rises when its app is launching.
    private var bouncePeak: CGFloat { iconGeometry.icon * Bounce.peak }

    /// How far a magnified icon rises above the plate.
    private var iconGrowth: CGFloat {
        magnifies ? iconGeometry.icon * app.magnificationPeak : 0
    }

    private var longReserve: CGFloat {
        magnifies ? app.magnificationRadius * app.magnificationPeak * 2 : 0
    }

    /// 手势翻页后新的一页滑进来。只在上下翻页（Pro）生效、扩展栏横着时；快捷键、菜单
    /// 切换不滑；系统「减弱动态效果」打开时只淡入。
    private func slideInPage(from old: UUID?, to new: UUID?) {
        let step = ScrollRelay.shared.lastPageStep
        ScrollRelay.shared.lastPageStep = 0
        guard old != new, !vertical, step != 0,
              ProLicenseGate.verticalPagingActive(settings, unlocked: ProAccess.isUnlocked) else { return }
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        var instant = Transaction()
        instant.disablesAnimations = true
        withTransaction(instant) {
            pageSlide = CGFloat(ShelfPaging.entryOffset(step: step, reduceMotion: reduceMotion))
            pageFade = 0.2
        }
        DispatchQueue.main.async {
            withAnimation(.snappy(duration: 0.28)) {
                pageSlide = 0
                pageFade = 1
            }
        }
    }

    private func shelf(_ solved: Solved) -> some View {
        Group {
            if isOverflowing(solved) {
                row(solved)
                    .offset(x: vertical ? 0 : scroll, y: vertical ? scroll : 0)
                    // Frame *then* clip. Clipping first applies the shape to
                    // the row's own bounds, which contain it by definition -
                    // a no-op - and items ran straight off the end of the
                    // plate and off the screen.
                    .frame(width: vertical ? solved.restCross : plateLength(solved),
                           height: vertical ? plateLength(solved) : solved.restCross,
                           alignment: contentAlignment)
                    .clipShape(LongAxisClip(vertical: vertical, headroom: crossHeadroom + 24))
            } else {
                // Let the layout size itself so the plate matches it exactly.
                row(solved)
            }
        }
        // 上下翻页：图标整排从下方（下一页）或上方（上一页）滑进来，底板不动。
        .offset(y: vertical ? 0 : pageSlide)
        .opacity(pageFade)
        .onChange(of: settings.profileID) { old, new in
            slideInPage(from: old, to: new)
        }
        // The panel catches the scroll wheel and pushes it here. Applied
        // straight, with no animation, so the row tracks the fingers 1:1 the
        // way the trackpad expects; the OS already supplies momentum as a
        // tail of ordinary events.
        .onChange(of: ScrollRelay.shared.tick) { _, _ in
            scroll = clampedScroll(scroll + ScrollRelay.shared.delta, solved)
        }
        // The hosting view decides between scrolling and switching layouts
        // before SwiftUI sees the event, so it needs this answer up front.
        .onChange(of: isOverflowing(solved), initial: true) { _, now in
            ScrollRelay.shared.isOverflowing = now
        }
        .background(alignment: edgeAlignment) {
            MaterialBackground(material: settings.material,
                               glass: settings.glass,
                               radius: chrome.radius,
                               tint: settings.glassTint,
                               opaque: settings.reduceTransparency,
                               color: ProAccess.isUnlocked ? shelfPlateColor : nil)
                .overlay { blankAreaLayer }
        }
        .overlay {
            // allowsHitTesting(false) is essential: an overlay takes part in
            // SwiftUI hit testing whatever the underlying NSView's hitTest
            // returns, and without it this pane swallowed every click.
            HoverCatcher { point in
                LayoutLabelWindow.shared.pointerOnShelf(point != nil)
                if point == nil {
                    withAnimation(.easeOut(duration: 0.14)) { cursor = nil }
                } else {
                    // Instant. Springing the entry made icons take ~0.4s to
                    // reach full size, which reads as lag; the Dock tracks the
                    // cursor exactly.
                    cursor = point
                }
            }
            .allowsHitTesting(false)
        }
        // Split to opposite ends: a pair of arrows huddled together at one
        // end says nothing about which way the content runs.
        .overlay(alignment: vertical ? .top : .leading) { overflowChevron(back: true, solved) }
        .overlay(alignment: vertical ? .bottom : .trailing) { overflowChevron(back: false, solved) }
        // 锁定时试图拖动浮动扩展栏：整条轻轻抖一下。
        .lockShake(shelfShakeTick, vertical: vertical)
    }

    private func row(_ solved: Solved) -> some View {
        Group {
            if vertical {
                VStack(spacing: 0) { slots(solved) }
            } else {
                HStack(spacing: 0) { slots(solved) }
            }
        }
        .padding(chrome.padding)
    }

    private func slots(_ solved: Solved) -> some View {
        let incoming = incomingSlot(solved)
        // Enumerated for the per-slot geometry, but identified by the item.
        return Group {
            ForEach(Array(solved.slots.enumerated()), id: \.element.id) { index, slot in
                switch slot {
                case .separator:
                    let shift = passiveShift(slotIndex: index, solved, incoming: incoming)
                    separator
                        .offset(x: vertical ? 0 : shift, y: vertical ? shift : 0)
                        .padding(vertical ? .top : .leading, solved.gaps[index])
                case .grip:
                    let shift = passiveShift(slotIndex: index, solved, incoming: incoming)
                    grip
                        .offset(x: vertical ? 0 : shift, y: vertical ? shift : 0)
                        .padding(vertical ? .top : .leading, solved.gaps[index])
                case .item(let entry):
                    tile(entry,
                         solved: solved,
                         scale: solved.scales[index],
                         shift: solved.offsets[index]
                              + (entry.isDraggable
                                 ? reorderShift(entry, solved) + incomingShift(entry, solved, slot: incoming)
                                 : passiveShift(slotIndex: index, solved, incoming: incoming)))
                        .padding(vertical ? .top : .leading, solved.gaps[index])
                        // The row parts for an icon on its way out of a group.
                        .animation(.snappy(duration: 0.24), value: incoming)
                        // Recorded outside body evaluation, so the drop knows
                        // which gap it was aiming at once the gesture ends.
                        .onChange(of: incoming) { _, new in lastIncoming = new }
                }
            }
            // Padded to match `gripExtent`, which budgets a gap before each.
            // Without them the rendered row was two gaps shorter than every
            // length formula assumed - the plate, the scroll limit and the
            // hover label all measure against `restLength`.
            addButton
                .padding(vertical ? .top : .leading, chrome.itemGap)
        }
    }

    // MARK: Live reordering

    /// How far an item slides to open a gap for the one being dragged.
    ///
    /// This is what makes a drag feel like the Dock rather than like moving a
    /// sticker: the row parts *while* you drag, so the drop position is
    /// visible before you let go.
    /// Where an icon being carried out of a group would land, as a slot index.
    ///
    /// The sheet lives in another window, so the only thing shared is the
    /// pointer - see DragOut. Converting it to a position along the shelf is
    /// enough to know which two tiles it falls between.
    private func incomingSlot(_ solved: Solved) -> Int? {
        guard DragOut.shared.isCarrying, let window = shelfWindow else { return nil }
        let point = DragOut.shared.location
        let frame = window.frame
        // Screen coordinates run up from the bottom; the shelf measures along
        // its own axis from its leading edge.
        let along = vertical ? (frame.maxY - point.y) : (point.x - frame.minX)
        guard along > 0, along < (vertical ? frame.height : frame.width) else { return nil }

        let movable = solved.entries.filter(\.isDraggable)
        let centers = restCenters(of: movable, solved)
        // The exact inverse of what the hover label does on its way out -
        // see `shelfInset`. Without the inset the gap opened a fixed distance
        // from where the pointer actually was.
        return ShelfMetrics.slot(atPanelPosition: Double(along), centres: centers,
                                 padding: chrome.padding, scroll: scroll,
                                 inset: shelfInset(solved))
    }

    /// How far a tile steps aside to open that gap.
    private func incomingShift(_ entry: Entry, _ solved: Solved, slot: Int?) -> CGFloat {
        guard let slot else { return 0 }
        let movable = solved.entries.filter(\.isDraggable)
        guard let index = movable.firstIndex(where: { $0.id == entry.id }), index >= slot
        else { return 0 }
        return iconGeometry.width + chrome.itemGap
    }

    private func reorderShift(_ entry: Entry, _ solved: Solved) -> CGFloat {
        guard let drag else { return 0 }
        let movable = solved.entries.filter(\.isDraggable)
        guard let index = movable.firstIndex(where: { $0.id == entry.id }) else { return 0 }

        if entry.id == drag.id { return dragTranslation }
        return DockMagnification.gapShift(for: index, from: drag.from, to: drag.destination,
                                          gapSize: longLength(movable[drag.from].item) + chrome.itemGap)
    }

    private func reorderGesture(_ entry: Entry, _ solved: Solved) -> some Gesture {
        DragGesture(minimumDistance: 6, coordinateSpace: .named("shelf"))
            .onChanged { value in
                guard entry.isDraggable else { return }
                // 小组件拖离扩展栏够远：变成「钉在桌面」，网格和空位跟着指针走，原卡片
                // 回到栏里原位；拖回来照常排序。
                if let widget = entry.item.widget, app.state.desktopPins.enabled,
                   pinDragAway(value.translation) > Self.pinDragThreshold,
                   DesktopPinController.shared.offers(widget) {
                    if !pinCarrying {
                        pinCarrying = true
                        dwell?.cancel()
                        dwell = nil
                        dwellOver = nil
                        withAnimation(.snappy(duration: 0.2)) {
                            drag = nil
                            dragTranslation = 0
                        }
                    }
                    DesktopPinController.shared.shelfDragChanged(widget)
                    return
                } else if pinCarrying {
                    pinCarrying = false
                    DesktopPinController.shared.shelfDragCancelled()
                }
                // 锁定时不动，只在刚开始拖时轻轻抖一下。
                guard app.shelfAllows(.reorder) else {
                    if ShelfLock.shouldShake(locked: true, alreadyNudged: lockNudged) {
                        lockNudged = true
                        lockShakeTick[entry.id, default: 0] += 1
                    }
                    return
                }
                let movable = solved.entries.filter(\.isDraggable)
                guard let from = movable.firstIndex(where: { $0.id == entry.id }) else { return }

                // Starting a drag is an implicit "I want to arrange these
                // myself", so take ownership of the mirrored Dock apps now
                // rather than at the end - otherwise a widget cannot be put
                // between two icons at all, because mirroring pins every app
                // after every widget.
                if drag == nil, app.isMirroringApps { app.adoptSystemApps() }

                let translation = vertical ? value.translation.height : value.translation.width
                let centers = restCenters(of: movable, solved)
                let destination = Geometry.reorderIndex(
                    centers: centers, from: from,
                    position: Double(centers[from] + Double(translation)),
                    direction: Double(translation)
                )
                // Resting over another tile means "combine", not "move past".
                let carried = Double(centers[from]) + Double(translation)
                let candidate = dropTarget(near: carried, from: from,
                                           movable: movable, centers: centers, solved: solved)
                armDwell(for: candidate)

                let held = drag?.groupTarget
                // While a drop is armed the row stops parting: the gap would
                // say "insert here" and the highlight would say "combine",
                // and only one of those can be true.
                let wanted = held == nil ? destination : from

                // Never animated: the tile must stick to the cursor.
                dragTranslation = translation

                // Only the row's response to it springs.
                if drag?.id != entry.id || drag?.destination != wanted
                    || drag?.groupTarget != held {
                    withAnimation(.snappy(duration: 0.18)) {
                        drag = DragState(id: entry.id, from: from,
                                         destination: wanted, groupTarget: held)
                    }
                }
            }
            .onEnded { _ in
                lockNudged = false
                if pinCarrying {
                    pinCarrying = false
                    if let widget = entry.item.widget {
                        DesktopPinController.shared.shelfDragEnded(widget)
                    }
                    drag = nil
                    dragTranslation = 0
                    return
                }
                guard let current = drag else { return }
                dwell?.cancel()
                dwell = nil
                dwellOver = nil

                if let target = current.groupTarget,
                   let onto = solved.entries.first(where: { $0.id == target }) {
                    // A little overshoot, so the plate settles around the two
                    // icons the way an iOS folder closes rather than simply
                    // arriving. The target is already held at 1.14 by the
                    // drop highlight, so the spring reads as it relaxing.
                    withAnimation(.spring(response: 0.34, dampingFraction: 0.68)) {
                        app.combine(entry.id, into: target, named: onto.label)
                        drag = nil
                    }
                    dragTranslation = 0
                    return
                }

                let movable = solved.entries.filter(\.isDraggable)
                var order = movable.map(\.id)
                if current.from != current.destination,
                   order.indices.contains(current.from),
                   order.indices.contains(current.destination) {
                    order.insert(order.remove(at: current.from), at: current.destination)
                }
                withAnimation(.snappy(duration: 0.22)) {
                    app.reorder(order)
                    drag = nil
                }
                dragTranslation = 0
            }
    }

    /// 拖离扩展栏多远算「钉在桌面」：比一张卡片的厚度再多一截，沿着栏排序时手抖不会误触。
    private static let pinDragThreshold: CGFloat = 90

    /// 指针离开扩展栏、朝屏幕里面走了多远（底部的往上、顶部的往下、两侧的往里）。
    private func pinDragAway(_ translation: CGSize) -> CGFloat {
        switch position {
        case .bottom: -translation.height
        case .top: translation.height
        case .left: translation.width
        case .right: -translation.width
        }
    }

    /// 右键「钉在桌面」：子菜单选小 / 中 / 大，钉到第一个空位。叠了几张的便签列出每一张，
    /// 每张单独钉出来。
    @ViewBuilder
    private func desktopPinMenu(_ widget: WidgetInstance) -> some View {
        let controller = DesktopPinController.shared
        let pile = StickyStack.pile(widget.config)
        if widget.kind == .notes, pile.count > 1 {
            Menu(tr("钉在桌面")) {
                ForEach(pile.sheets.indices, id: \.self) { index in
                    let title = DesktopPinSheet.label(index: index, text: pile.sheets[index].text)
                    Button(controller.isPinned(widget, sheet: index) ? title + " ✓" : title) {
                        controller.pin(widget, sheet: index, size: .medium)
                    }
                }
            }
        } else {
            Menu(tr("钉在桌面")) {
                ForEach(controller.sizes(for: widget), id: \.self) { size in
                    Button(ProFeatures.menuTitle(size.label, isPro: size.isPro && !ProAccess.isUnlocked)) {
                        controller.pin(widget, size: size)
                    }
                }
            }
        }
        if controller.isPinned(widget) {
            Button(tr("取消钉在桌面")) { controller.unpin(widget: widget) }
        }
    }

    /// The tile the dragged one is sitting on top of, if it is far enough on.
    ///
    /// Half a tile is deliberately generous at the edges: dropping *between*
    /// two tiles must stay the easy gesture, so only the middle of a tile
    /// counts as landing on it.
    private func dropTarget(near carried: Double, from: Int, movable: [Entry],
                            centers: [Double], solved: Solved) -> UUID? {
        for (index, candidate) in movable.enumerated() where index != from {
            guard candidate.canReceiveDrop else { continue }
            // 文件夹分组只收文件夹：拖 App 停在它上面不亮、不合。
            guard FolderGroups.canCombine(movable[from].item, into: candidate.item) else { continue }
            let reach = Double(longLength(candidate.item)) * 0.35
            if abs(centers[index] - carried) <= reach { return candidate.id }
        }
        return nil
    }

    /// Starts, restarts or cancels the hold that arms a drop.
    private func armDwell(for candidate: UUID?) {
        guard candidate != dwellOver else { return }
        dwell?.cancel()
        dwellOver = candidate
        guard let candidate else {
            if drag?.groupTarget != nil {
                withAnimation(.snappy(duration: 0.18)) { drag?.groupTarget = nil }
            }
            return
        }
        dwell = Task { @MainActor in
            // Long enough that passing over a tile on the way somewhere else
            // does not arm it, short enough to feel deliberate rather than slow.
            try? await Task.sleep(for: .milliseconds(550))
            guard !Task.isCancelled, dwellOver == candidate, drag != nil else { return }
            withAnimation(.snappy(duration: 0.2)) { drag?.groupTarget = candidate }
        }
    }

    /// Where each movable entry sits at rest, along the row.
    ///
    /// Read off the solved row rather than summed from the movable entries
    /// alone: running apps can sit at the start of the row or between the
    /// widgets and the apps (see `RunningAppsPlacement`), and summing only
    /// the movable ones put every tile after them in the wrong place, so a
    /// drag past them landed a tile or two off.
    private func restCenters(of movable: [Entry], _ solved: Solved) -> [Double] {
        movable.map { entry in
            guard let index = solved.slots.firstIndex(where: { $0.id == entry.id }) else { return 0 }
            return Double(solved.centers[index])
        }
    }

    /// How far a slot that cannot be dragged (a running app, the Trash, a
    /// separator, the grip) steps aside while the row parts around it.
    ///
    /// Movable tiles part by index (`reorderShift`, `incomingShift`). These
    /// have no index among them, so they go by position: during a reorder,
    /// anything between where the tile was and where it is heading slides
    /// with the tiles around it; while an icon is carried in from a group,
    /// anything after the gap moves along to keep it open. Without this a
    /// running app sitting between two pinned ones was overlapped by them.
    private func passiveShift(slotIndex: Int, _ solved: Solved, incoming: Int?) -> CGFloat {
        // Nothing is parting most of the time, and this runs for every slot
        // on every render, so leave before any of the work below.
        guard drag != nil || incoming != nil,
              solved.centers.indices.contains(slotIndex) else { return 0 }
        let movable = solved.entries.filter(\.isDraggable)
        if let drag {
            guard drag.from != drag.destination,
                  movable.indices.contains(drag.from),
                  movable.indices.contains(drag.destination) else { return 0 }
            let centers = restCenters(of: movable, solved)
            let here = Double(solved.centers[slotIndex])
            let from = centers[drag.from]
            let to = centers[drag.destination]
            let size = longLength(movable[drag.from].item) + chrome.itemGap
            if to > from, here > from, here < to { return -size }
            if to < from, here < from, here > to { return size }
            return 0
        }
        guard let incoming else { return 0 }
        let anchorEntry = movable.indices.contains(incoming) ? movable[incoming] : movable.last
        let anchor = anchorEntry.flatMap { entry in
            solved.slots.firstIndex(where: { $0.id == entry.id })
        } ?? -1
        return slotIndex > anchor ? iconGeometry.width + chrome.itemGap : 0
    }

    // MARK: Tiles

    private func tile(_ entry: Entry, solved: Solved,
                      scale magnification: CGFloat, shift: CGFloat) -> some View {
        let size = baseSize(entry.item)
        // Captured as plain values: the keyframe closures are @Sendable and
        // cannot reach back into main-actor view state.
        // Away from the screen edge: up off a bottom shelf, down off a top one.
        let bounceX: CGFloat = vertical ? (position == .left ? 1 : -1) : 0
        let bounceY: CGFloat = vertical ? 0 : (position == .top ? 1 : -1)
        let peak = bouncePeak

        return TileContent(item: entry.item,
                           scale: scale,
                           position: position,
                           isRunning: isRunning(entry.item),
                           now: app.now,
                           isPreview: app.showsSampleData,
                           monochrome: settings.widgetColor == .monochrome,
                           itemGap: settings.itemGap,
                           locked: settings.locked) { menu(for: entry) }
            .equatable()
            // Only widgets read this. An icon already answers the pointer by
            // magnifying, and a second affordance on top would be noise.
            .environment(\.widgetHovered, entry.item.isWidget && hoveredID == entry.id)
            .environment(\.quickControlsAction, quickControlsAction(for: entry))
            // Flies on the built-in Trash, outside the Equatable gate so the
            // swarm follows the Trash's size on its own, and inside the
            // magnification so they grow with the icon.
            .overlay {
                if entry.isTrash, settings.showTrashFlies {
                    ShelfTrashFlies(side: CGFloat(iconGeometry.icon),
                                    threshold: TrashFlies.thresholdBytes(settings.trashFliesThreshold),
                                    hovering: hoveredID == entry.id)
                }
            }
            // The frame grows along the shelf only. That is what Apple's Dock
            // does: the plate gets longer so neighbours are pushed aside, but
            // its thickness never changes and icons simply grow out of it.
            // Growing both axes inflated the whole shelf on hover; holding
            // both fixed forced every item to be nudged by hand, which slid
            // the entire row when the pointer crossed a wide widget.
            .frame(width: size.width, height: size.height)
            // Only non-widgets get a hit shape at all - see TileHitShape.
            .modifier(TileHitShape(filled: !entry.item.isWidget))
            // Armed as a drop target: iOS grows the tile under your finger and
            // puts a plate behind it, which is the whole signal that releasing
            // will combine rather than insert.
            .background {
                if drag?.groupTarget == entry.id {
                    RoundedRectangle(cornerRadius: size.height * 0.26, style: .continuous)
                        .fill(Color.primary.opacity(0.22))
                        .padding(-size.height * 0.06)
                }
            }
            .scaleEffect(drag?.groupTarget == entry.id ? 1.14 : 1)
            .scaleEffect(magnification, anchor: magnificationAnchor)
            .frame(width: vertical ? size.width : size.width * magnification,
                   height: vertical ? size.height * magnification : size.height)
            .offset(x: vertical ? 0 : shift, y: vertical ? shift : 0)
            .keyframeAnimator(initialValue: CGFloat.zero,
                              trigger: bounceTick[entry.id] ?? 0) { view, lift in
                view.offset(x: bounceX * lift, y: bounceY * lift)
            } keyframes: { _ in
                // One arc per tick. Each LinearKeyframe interpolates only
                // between its own endpoints, so there is no cross-keyframe
                // tangent to round the contact off or push the icon below
                // rest - see Bounce.
                KeyframeTrack {
                    LinearKeyframe(peak, duration: Bounce.arc / 2, timingCurve: Bounce.rise)
                    LinearKeyframe(0, duration: Bounce.arc / 2, timingCurve: Bounce.fall)
                }
            }
            .lockShake(lockShakeTick[entry.id] ?? 0, vertical: vertical)
            .zIndex(drag?.id == entry.id ? 2 : 0)
            // Grows out of the plate and shrinks back into it, anchored on the
            // docked edge - the same anchor magnification uses, so a tile
            // arrives the way a magnified one grows rather than fading in from
            // nowhere. Without this an added or removed item simply popped.
            // A poofed tile leaves instantly: the poof *is* the disappearance,
            // and shrinking the icon underneath it plays two animations over
            // each other. Everything else grows out of the plate and shrinks
            // back into it.
            .transition(poofing.contains(entry.id)
                        ? .identity
                        : .scale(scale: 0.32, anchor: magnificationAnchor)
                            .combined(with: .opacity))
            // Widgets take it too now, but only those with somewhere to go -
            // a panel to show or an app to open: a tap gesture whose action is
            // a no-op still *consumes* the tap.
            .modifier(TapToOpen(enabled: entry.opens,
                                 label: entry.actionLabel) { open(entry) })
            // 从访达把 .app 拖到分组格子上就收进组里，像系统程序坞的文件夹。
            .modifier(GroupAppDrop(groupID: entry.item.group?.id,
                                   folders: entry.item.group?.isFolderGroup == true,
                                   enabled: app.shelfAllows(.dropIn),
                                   receive: { urls, id in
                                       if entry.item.group?.isFolderGroup == true {
                                           addFolders(urls, toGroup: id)
                                       } else {
                                           addApps(urls, toGroup: id)
                                       }
                                   }))
            // App 格子：拖文件上去用它打开；按住 Option 拖图片或 App 上去换它的显示图标（Pro）。
            .modifier(DockIconDropTarget(bundleID: DockIconDrop.appBundleID(of: entry.item),
                                         ref: entry.item.fileRef,
                                         place: .shelf,
                                         edge: position))
            .gesture(reorderGesture(entry, solved))
            // Collapsing children puts the label on the tile, but it also
            // hides a widget's own controls from assistive tech, so only do it
            // where the tile really is one button.
            .accessibilityElement(children: entry.item.isWidget ? .contain : .ignore)
            .accessibilityLabel(entry.label)
            .accessibilityAddTraits(entry.item.isWidget ? [] : .isButton)
    }

    /// Items grow away from the screen edge, never into it.
    private var magnificationAnchor: UnitPoint {
        switch position {
        case .bottom: .bottom
        case .top: .top
        case .left: .leading
        case .right: .trailing
        }
    }

    private func quickControlsAction(for entry: Entry) -> (@MainActor () -> Void)? {
        guard entry.item.widget?.kind == .toggles, entry.opens else { return nil }
        return { open(entry) }
    }

    private func open(_ entry: Entry) {
        // The Dock drops its label the moment you click, and here it would
        // otherwise sit over whatever the click just opened.
        TooltipWindow.shared.hide()
        // 点了格子就收起窗口预览，指针离开这个格子前不再弹。
        WindowPreviewWindow.shared.close(suppress: true)

        // Anything other than the open group or panel dismisses it: clicking
        // another tile is a decision to do something else.
        if entry.item.group?.id != GroupWindow.shared.openGroupID {
            GroupWindow.shared.close()
        }
        if entry.item.widget?.id != WidgetDetailWindow.shared.openWidgetID {
            WidgetDetailWindow.shared.close()
        }
        if entry.item.id != FolderBrowserWindow.shared.openFolderID {
            FolderBrowserWindow.shared.close()
        }
        // 文件夹格子：设置里选了小窗浏览（默认）就在扩展栏上方弹出小窗。
        // 废纸篓格子照旧交给访达。
        if case .folder(let id, let ref, _) = entry.item, id != Self.trashID,
           settings.folderClick == .browse, let url = ref.resolve() {
            FolderBrowserWindow.shared.toggle(id: id, folder: url,
                                              anchor: hoverAnchor ?? .zero,
                                              edge: position,
                                              host: shelfWindow?.frame ?? .zero)
            return
        }
        if let group = entry.item.group {
            toggleGroup(group, anchor: hoverAnchor ?? .zero)
            return
        }
        if let widget = entry.item.widget {
            // Controls inside the card win this click; only the card itself
            // reaches here. Verified with a hosting-view harness.
            //
            // A widget with more to say opens its own panel - the whole day's
            // events rather than the next one, every battery rather than the
            // Mac's. The rest open the app they are about.
            if WidgetDetail.exists(for: widget.kind) {
                WidgetDetailWindow.shared.toggle(
                    widget,
                    context: WidgetContext(position: position, now: app.now),
                    anchor: hoverAnchor ?? .zero,
                    edge: position,
                    host: shelfWindow?.frame ?? .zero)
                return
            }
            guard let target = WidgetCatalog.openTarget(widget.kind) else { return }
            AppCatalog.shared.open(target)
            return
        }
        // Only a cold launch bounces. Clicking a running app just brings it
        // forward, which is all AppCatalog.open does for it, and the Dock
        // stays still for that.
        // Bounce first so the click has an answer immediately, then stop the
        // moment the launch settles - whether it succeeded or never started.
        if !isRunning(entry.item) { bounce(entry) }
        AppCatalog.shared.open(entry.item) { _ in stopBounce(entry.id) }
    }

    /// 指针下这一格能不能用两指滑动打开：有详情面板、卡片自己不用滚动的小组件，
    /// 分组，以及设置成小窗浏览的文件夹（废纸篓不算）。和 `open(_:)` 的分支一致。
    private func opensBySwipe(_ entry: Entry) -> Bool {
        if let widget = entry.item.widget {
            return WidgetDetail.exists(for: widget.kind) && !PanelSwipe.contentScrolls(widget.kind)
        }
        if entry.item.group != nil { return true }
        if case .folder = entry.item {
            return !entry.isTrash && settings.folderClick == .browse
        }
        return false
    }

    /// 悬停变了：告诉滚动那边指针下是不是能滑开的格子。
    private func updateSwipeTarget(_ id: UUID?, _ solved: Solved) {
        let relay = ScrollRelay.shared
        relay.swipeEdge = position
        guard let id, let entry = solved.entries.first(where: { $0.id == id }),
              opensBySwipe(entry) else {
            // 只清自己写的：几条扩展栏时别把另一条刚写的抹掉。
            if let current = relay.swipeTargetID,
               solved.entries.contains(where: { $0.id == current }) {
                relay.swipeTargetID = nil
            }
            return
        }
        relay.swipeTargetID = id
    }

    /// 两指滑动的请求。打开等同点一下（已经开着就不动，免得点一下的切换把它关了）；
    /// 收起关掉开着的面板、分组窗口或文件夹小窗。
    private func panelSwipe(_ note: Notification, _ solved: Solved) {
        guard let id = note.userInfo?["id"] as? UUID, let opens = note.userInfo?["open"] as? Bool,
              hoveredID == id,
              let entry = solved.entries.first(where: { $0.id == id }),
              opensBySwipe(entry) else { return }
        guard opens else {
            WidgetDetailWindow.shared.close()
            GroupWindow.shared.close()
            FolderBrowserWindow.shared.close()
            return
        }
        if let widget = entry.item.widget, WidgetDetailWindow.shared.openWidgetID == widget.id,
           WidgetDetailWindow.shared.isOpen { return }
        if let group = entry.item.group,
           GroupWindow.shared.isShowing(group.id) || FolderBrowserWindow.shared.openFolderID == group.id {
            return
        }
        if case .folder(let folderID, _, _) = entry.item, FolderBrowserWindow.shared.openFolderID == folderID {
            return
        }
        open(entry)
    }

    /// 打开（或收起）一个分组的窗口。改名、加 App 都按 id 改扩展栏上的那份，
    /// 窗口手里的旧副本不会把刚加进去的 App 盖掉。
    private func toggleGroup(_ group: DockGroup, anchor: CGPoint) {
        let groupID = group.id
        // 文件夹分组：弹文件夹浏览小窗，顶部一排标签切换。
        if group.isFolderGroup {
            FolderBrowserWindow.shared.toggleGroup(
                group,
                anchor: anchor,
                edge: position,
                host: shelfWindow?.frame ?? .zero,
                actions: FolderGroupActions(
                    select: { id in app.selectFolder(id, inFolderGroup: groupID) },
                    add: { urls in addFolders(urls, toGroup: groupID) },
                    // 从访达拖进小窗：属于组里的事，锁定扩展栏时也收（拖到扩展栏上
                    // 的分组格子仍按锁拦，见 GroupAppDrop）。
                    drop: { urls in
                        guard app.shelfAllows(.dropIntoGroupWindow) else { return }
                        addFolders(urls, toGroup: groupID)
                    },
                    remove: { id in
                        guard app.shelfAllows(.removeInGroup) else { return }
                        withAnimation(.snappy(duration: 0.24)) {
                            app.removeFolder(id, fromFolderGroup: groupID)
                        }
                        refreshFolderGroup(groupID)
                    },
                    move: { id, index in
                        guard app.shelfAllows(.reorderInGroup) else { return }
                        withAnimation(.snappy(duration: 0.2)) {
                            app.moveFolder(id, to: index, inFolderGroup: groupID)
                        }
                        refreshFolderGroup(groupID)
                    }))
            return
        }
        GroupWindow.shared.toggle(
            group,
            anchor: anchor,
            edge: position,
            iconSide: iconGeometry.icon,
            host: shelfWindow?.frame ?? .zero,
            open: { AppCatalog.shared.open($0) },
            remove: { item in
                let landing = lastIncoming
                withAnimation(.snappy(duration: 0.24)) {
                    app.removeFromGroup(item.id, group: groupID, at: landing)
                }
                lastIncoming = nil
            },
            rename: { name in
                app.renameGroup(groupID, to: name)
                if let fresh = app.group(groupID) { GroupWindow.shared.refresh(fresh) }
            },
            add: { urls in addApps(urls, toGroup: groupID) },
            // 显示名和「显示名字」开关只是显示，锁定扩展栏时也能改。
            renameItem: { item, name, original in
                app.renameItem(item.id, inGroup: groupID, to: name, original: original)
                if let fresh = app.group(groupID) { GroupWindow.shared.refresh(fresh) }
            },
            showNames: { shows in
                app.setShowsNames(shows, inGroup: groupID)
                if let fresh = app.group(groupID) { GroupWindow.shared.refresh(fresh) }
            })
    }

    /// 选好的、拖进来的 App 加进组，组窗口开着就原地刷新。
    private func addApps(_ urls: [URL], toGroup groupID: UUID) {
        let items = urls.filter(AppGroups.isAppBundle).map { AppGroups.appItem(for: $0) }
        guard !items.isEmpty else { return }
        withAnimation(.snappy(duration: 0.24)) { app.addToGroup(groupID, items: items) }
        if let fresh = app.group(groupID) { GroupWindow.shared.refresh(fresh) }
    }

    /// 右键「添加到分组」能选的组：文件夹分组只收文件夹。
    private func groupTargets(for entry: Entry) -> [DockGroup] {
        app.groups.filter { FolderGroups.canCombine(entry.item, into: .group($0)) }
    }

    /// 选好的、拖进来的文件夹加进文件夹分组（不是文件夹的跳过），小窗开着就原地刷新。
    private func addFolders(_ urls: [URL], toGroup groupID: UUID) {
        withAnimation(.snappy(duration: 0.24)) { app.addFolders(urls, toFolderGroup: groupID) }
        refreshFolderGroup(groupID)
    }

    private func refreshFolderGroup(_ groupID: UUID) {
        if let fresh = app.group(groupID) { FolderBrowserWindow.shared.refreshGroup(fresh) }
    }

    /// 小组件库新建了一个空组：等它出现在这条扩展栏上，从它的格子长出组窗口。
    /// 几条扩展栏都有它时只开一次。
    private func openRequestedGroup(_ note: Notification, _ solved: Solved) {
        guard let raw = note.userInfo?["id"] as? String, let id = UUID(uuidString: raw),
              !GroupWindow.shared.isShowing(id),
              FolderBrowserWindow.shared.openFolderID != id,
              let window = shelfWindow, window.isVisible,
              let index = solved.slots.indices.first(where: { index in
                  if case .item(let entry) = solved.slots[index] { return entry.item.id == id }
                  return false
              }),
              case .item(let entry) = solved.slots[index],
              let group = entry.item.group else { return }
        var frame = window.frame
        if ShelfPresence.shared.isTuckedAway() {
            ShelfPresence.shared.reveal()
            frame = ShelfPresence.shared.revealedFrame() ?? frame
        }
        let along = plateCentre(of: index, solved) + shelfInset(solved)
        let cross: CGFloat = switch position {
        case .bottom, .right: crossHeadroom
        case .top, .left: solved.restCross
        }
        let anchor: CGPoint = switch position {
        case .bottom, .top: CGPoint(x: frame.minX + along, y: frame.maxY - cross)
        case .left, .right: CGPoint(x: frame.minX + cross, y: frame.maxY - along)
        }
        TooltipWindow.shared.hide()
        WidgetDetailWindow.shared.close()
        GroupWindow.shared.close()
        FolderBrowserWindow.shared.close()
        toggleGroup(group, anchor: anchor)
    }

    /// Opens an AI 助手's panel in the given mode, or switches the open one.
    private func showAIPanel(_ entry: Entry, mode: AIPanelState.Mode) {
        AIPanelState.shared.mode = mode
        if entry.item.widget?.id != WidgetDetailWindow.shared.openWidgetID { open(entry) }
    }

    /// A request from an AI 助手 tile or panel. Only the shelf holding that
    /// widget answers it: the one on the screen the panel was on when the
    /// request carries that (coming back from the app chooser), otherwise the
    /// one on the screen the pointer is on. See `AIPanelReturn`.
    private func openAIPanel(_ note: Notification, _ solved: Solved) {
        guard let raw = note.userInfo?["id"] as? String, let id = UUID(uuidString: raw),
              let entry = solved.entries.first(where: { $0.item.widget?.id == id }) else { return }
        let origin = (note.userInfo?["origin"] as? NSValue)?.pointValue
        guard AIPanelReturn.shouldAnswer(shelfScreen: shelfWindow?.screen?.frame, origin: origin,
                                         pointer: NSEvent.mouseLocation,
                                         screens: NSScreen.screens.map(\.frame)) else { return }
        let toggle = note.userInfo?["toggle"] as? Bool ?? false
        if WidgetDetailWindow.shared.openWidgetID == id {
            if toggle { WidgetDetailWindow.shared.close() }
            return
        }
        // Coming back from the app chooser: the pointer is wherever the open
        // panel left it, so `hoverAnchor` may name another tile. Grow from the
        // tile the panel was last shown from instead.
        if origin != nil, let widget = entry.item.widget,
           let anchor = WidgetDetailWindow.shared.lastAnchor(for: id) {
            TooltipWindow.shared.hide()
            GroupWindow.shared.close()
            FolderBrowserWindow.shared.close()
            WidgetDetailWindow.shared.toggle(
                widget,
                context: WidgetContext(position: position, now: app.now),
                anchor: anchor,
                edge: position,
                host: shelfWindow?.frame ?? .zero)
            return
        }
        open(entry)
    }

    /// 右键 ChatGPT、Codex 图标「查看额度用量」用的临时 AI 用量卡片：id 固定，再点一次是收起。
    private static let quotaPanelWidget = WidgetCatalog.make(.aiUsage)

    private func showQuotaPanel() {
        guard let widget = Self.quotaPanelWidget else { return }
        TooltipWindow.shared.hide()
        GroupWindow.shared.close()
        FolderBrowserWindow.shared.close()
        WidgetDetailWindow.shared.toggle(widget,
                                         context: WidgetContext(position: position, now: app.now),
                                         anchor: hoverAnchor ?? .zero,
                                         edge: position,
                                         host: shelfWindow?.frame ?? .zero)
    }

    /// 按小组件 id 打开它的面板，锚点是那张卡片在扩展栏上的外沿正中（和悬停时
    /// 一样算），不靠指针在不在上面。几条扩展栏都有这张卡片时只开一次。
    private func openWidgetPanel(_ note: Notification, _ solved: Solved) {
        guard let raw = note.userInfo?["id"] as? String, let id = UUID(uuidString: raw) else { return }
        let folder = (note.userInfo?["folder"] as? String).flatMap(UUID.init(uuidString:))
        // 卡片收在文件夹里时挂在文件夹那一格上，面板照样是那张小组件的。
        let target = folder ?? id
        guard let widget = WidgetWriter.current(id), WidgetDetail.exists(for: widget.kind),
              WidgetDetailWindow.shared.openWidgetID != id || !WidgetDetailWindow.shared.isOpen else { return }
        guard let window = shelfWindow, window.isVisible,
              let index = solved.slots.indices.first(where: { index in
                  if case .item(let entry) = solved.slots[index] { return entry.item.id == target }
                  return false
              }) else {
            // 被条件隐藏、这一刻不在扩展栏上：以独立浮动面板打开。
            return WidgetPanelOpener.shared.openFloating(id)
        }
        // 自动隐藏滑在屏幕外：先滑出来，面板按滑出来以后的位置挂。滑出来的动画
        // 还在走，窗口这一刻的位置不能用。面板开着时扩展栏不会再滑走。
        var frame = window.frame
        if ShelfPresence.shared.isTuckedAway() {
            ShelfPresence.shared.reveal()
            frame = ShelfPresence.shared.revealedFrame() ?? frame
        }
        let along = plateCentre(of: index, solved) + shelfInset(solved)
        let cross: CGFloat = switch position {
        case .bottom, .right: crossHeadroom
        case .top, .left: solved.restCross
        }
        let anchor: CGPoint = switch position {
        case .bottom, .top: CGPoint(x: frame.minX + along, y: frame.maxY - cross)
        case .left, .right: CGPoint(x: frame.minX + cross, y: frame.maxY - along)
        }
        TooltipWindow.shared.hide()
        GroupWindow.shared.close()
        FolderBrowserWindow.shared.close()
        WidgetDetailWindow.shared.toggle(widget,
                                         context: WidgetContext(position: position, now: app.now),
                                         anchor: anchor, edge: position, host: frame)
    }

    /// Apple's Dock bounces until the app checks in: the same height every
    /// time, about one a second, never a decaying flourish that stops while
    /// the app is still starting.
    ///
    /// Driven by ticks rather than a repeating keyframe track, because
    /// `repeating: false` snaps the offset home mid-air - this way the arc in
    /// flight is always allowed to land.
    private func bounce(_ entry: Entry) {
        guard case .app = entry.item else { return }
        bounceTask[entry.id]?.cancel()
        bounceTask[entry.id] = Task { @MainActor in
            for _ in 0 ..< Int(Bounce.giveUp / Bounce.period) {
                bounceTick[entry.id, default: 0] += 1
                try? await Task.sleep(for: .seconds(Bounce.period))
                // Fed by NSWorkspace.didLaunchApplication - the Dock's own
                // stop signal. Some apps never post it, hence the bound.
                if Task.isCancelled || isRunning(entry.item) { return }
            }
        }
    }

    /// Ends a launch bounce. The arc in flight still lands: the keyframe
    /// track runs to completion on its own once triggered.
    private func stopBounce(_ id: UUID) {
        bounceTask[id]?.cancel()
        bounceTask[id] = nil
    }

    private func isRunning(_ item: DockItem) -> Bool {
        guard case .app(_, let bundleID, _) = item else { return false }
        return AppCatalog.shared.isRunning(bundleID: bundleID)
    }

    // MARK: Hover label

    /// What the label should say and where it should point, in shelf
    /// coordinates. Equatable so the window is only touched when it changes.
    private struct HoverTarget: Equatable {
        /// Nil for a widget, which shows its own content: a label naming it is
        /// noise. The rest of the target still applies - a widget needs an
        /// anchor for its detail panel just as an app tile needs one for its
        /// group.
        var text: String?
        var along: CGFloat
        var cross: CGFloat
        /// The icon's centre in shelf coordinates, for the removal poof.
        /// Carried here rather than written to state: `hoverTarget` is
        /// evaluated during body, where a state write is not allowed.
        var centre: CGPoint
        /// Which item this is, so a widget under the pointer can be told.
        var id: UUID
        /// 正在运行的 App 格子才有，悬停窗口预览用。
        var runningBundleID: String? = nil
        /// App 格子的 bundle id（不管在不在运行），悬停时给 AI 图标加重置倒计时用。
        var appBundleID: String? = nil
    }

    /// How far the shelf sits inside its own panel, along the long axis.
    ///
    /// The panel is `plateLength + longReserve` long and centres the shelf in
    /// it, so every conversion between a panel position and a position along
    /// the row needs this. It lives here because it is needed in both
    /// directions - the hover label converts outward, the drop target
    /// converts inward - and the two drifting apart is what put the gap the
    /// shelf opens somewhere other than under the pointer.
    ///
    /// An overflowing row is pinned to `plateLength` and does not grow by
    /// `totalExtra` at all.
    private func shelfInset(_ solved: Solved) -> CGFloat {
        ShelfMetrics.inset(plateLength: plateLength(solved),
                           longReserve: longReserve,
                           restLength: solved.restLength,
                           totalExtra: solved.totalExtra,
                           overflowing: isOverflowing(solved))
    }

    /// Where a slot's centre actually sits, measured from the plate's leading
    /// edge, with the shelf's growth taken into account.
    /// A slot's centre as a position in the panel.
    ///
    /// Goes through `ShelfMetrics.panelPosition` rather than spelling the sum
    /// out again: the same arithmetic written twice is how the outward and
    /// inward conversions came to disagree in the first place.
    ///
    /// Deliberately in *rendered* space (`viewCenters`) while `incomingSlot`
    /// works in rest space. A label points at the icon the user can see, which
    /// magnification has moved; a dropped icon lands in a slot, which exists
    /// at rest. They are inverses of each other only with magnification off,
    /// and that is correct rather than an oversight.
    private func plateCentre(of index: Int, _ solved: Solved) -> CGFloat {
        CGFloat(ShelfMetrics.panelPosition(slotCentre: Double(solved.viewCenters[index]),
                                           padding: chrome.padding,
                                           scroll: scroll,
                                           inset: 0))
    }

    private func hoverTarget(_ solved: Solved) -> HoverTarget? {
        guard drag == nil, let pointer else { return nil }
        guard let hit = solved.slots.indices.first(where: { index in
            guard case .item = solved.slots[index] else { return false }
            return abs(pointer - plateCentre(of: index, solved))
                <= solved.lengths[index] * solved.scales[index] / 2
        }), case .item(let entry) = solved.slots[hit] else { return nil }

        let along = plateCentre(of: hit, solved) + shelfInset(solved)
        // Point at the far edge of the magnified tile, which is what the Dock
        // measures its label against. A widget's icon does not grow out of the
        // plate, so its own outer edge is the plate's - anything further out
        // and its panel floats away from the tile it belongs to.
        let growth = entry.item.isWidget ? 0 : iconGrowth
        let cross: CGFloat = switch position {
        case .bottom: crossHeadroom - growth
        // Pinned to the top of its panel with the headroom below, the way a
        // left shelf is pinned to the leading edge.
        case .top: solved.restCross + growth
        case .left: solved.restCross + growth
        case .right: crossHeadroom - growth
        }
        // `cross` above points at the far edge of the magnified tile - where
        // a label belongs - which is most of a tile from the icon's middle.
        //
        // The middle has to be measured from the plate's own near edge, and
        // which side that is depends on the position: a left shelf is pinned
        // to the leading edge with its headroom beyond it, so there is no
        // headroom to skip past. `iconGeometry` also swaps axes - the cross
        // extent is `height` lying down and `width` on a side - and using the
        // wrong one put the removal poof out over the desktop.
        let crossCentre: CGFloat = switch position {
        case .bottom: crossHeadroom + chrome.padding + iconGeometry.height / 2
        case .top: chrome.padding + iconGeometry.height / 2
        case .left: chrome.padding + iconGeometry.width / 2
        case .right: crossHeadroom + chrome.padding + iconGeometry.width / 2
        }
        let centre = CGPoint(x: along, y: crossCentre)
        return HoverTarget(text: entry.item.isWidget ? nil : entry.label,
                           along: along, cross: cross, centre: centre, id: entry.id,
                           runningBundleID: runningBundleID(entry.item), appBundleID: appBundleID(entry.item))
    }

    /// 悬停窗口预览只看正在运行的 App 格子。
    private func runningBundleID(_ item: DockItem) -> String? {
        guard case .app(_, let bundleID, _) = item,
              AppCatalog.shared.isRunning(bundleID: bundleID) else { return nil }
        return bundleID
    }

    private func appBundleID(_ item: DockItem) -> String? {
        guard case .app(_, let bundleID, _) = item else { return nil }
        return bundleID
    }

    private func applyHoverLabel(_ target: HoverTarget?) {
        guard let target, let window = shelfWindow else {
            TooltipWindow.shared.hide()
            WindowPreviewWindow.shared.hoverTile(bundleID: nil, anchor: .zero, edge: position,
                                                 host: shelfWindow?.frame ?? .zero, settings: settings)
            return
        }
        let frame = window.frame
        // SwiftUI measures down from the top of the content; AppKit screen
        // coordinates go up from the bottom.
        let anchor: CGPoint = switch position {
        case .bottom, .top: CGPoint(x: frame.minX + target.along, y: frame.maxY - target.cross)
        case .left: CGPoint(x: frame.minX + target.cross, y: frame.maxY - target.along)
        case .right: CGPoint(x: frame.minX + target.cross, y: frame.maxY - target.along)
        }
        // Kept so an opened group or widget panel can grow from the tile that
        // was clicked: you have to be hovering a tile to click it, so this is
        // the right anchor by the time `open` runs - which is why every tile
        // has to yield one. While widgets were excluded from `hoverTarget`
        // their panels opened from `.zero`, in the corner of the screen, or
        // from whichever app tile was hovered last.
        hoverAnchor = anchor
        hoverIconCentre = switch position {
        case .bottom, .top: CGPoint(x: frame.minX + target.centre.x,
                              y: frame.maxY - target.centre.y)
        case .left, .right: CGPoint(x: frame.minX + target.centre.y,
                                    y: frame.maxY - target.centre.x)
        }
        if let text = target.text {
            // AI 图标开着额度水位时，名称下面加一颗重置倒计时胶囊；读不到重置时间就不加。
            // 日历图标开着动态图标时，名称另一侧加一张今天剩余日程的小卡片；没有日程就不加。
            TooltipWindow.shared.show(text, detail: LiveQuotaHover.resetSentence(bundleID: target.appBundleID),
                                      agenda: LiveCalendarHover.agenda(bundleID: target.appBundleID),
                                      anchor: anchor, edge: position)
        } else {
            // Moving onto a widget has to take the previous tile's label with
            // it, the same way moving off the shelf does.
            TooltipWindow.shared.hide()
        }
        // 正在运行的 App 停够 0.5 秒弹窗口预览（Pro，设置里打开），从格子外缘弹出。
        WindowPreviewWindow.shared.hoverTile(bundleID: target.runningBundleID, anchor: anchor,
                                             edge: position, host: frame, settings: settings)
    }

    // MARK: Overflow

    @ViewBuilder
    private func overflowChevron(back: Bool, _ solved: Solved) -> some View {
        if isOverflowing(solved) {
            chevron(back, solved).padding(3)
        }
    }

    private func chevron(_ back: Bool, _ solved: Solved) -> some View {
        let symbol = vertical ? (back ? "chevron.up" : "chevron.down")
                              : (back ? "chevron.left" : "chevron.right")
        let limit = scrollLimit(solved)
        let disabled = back ? scroll >= 0 : scroll <= -limit
        return Button {
            withAnimation(.easeOut(duration: 0.18)) {
                scroll = clampedScroll(scroll + (back ? 120 : -120), solved)
            }
        } label: {
            Image(systemName: symbol)
                .font(.system(size: 10, weight: .semibold))
                .frame(width: 16, height: 16)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .opacity(disabled ? 0.25 : 0.7)
        .disabled(disabled)
        .accessibilityLabel(back ? tr("向回滚动") : tr("向前滚动"))
    }

    private func scrollLimit(_ s: Solved) -> CGFloat { max(0, s.restLength - maxLength) }

    private func clampedScroll(_ value: CGFloat, _ s: Solved) -> CGFloat {
        min(0, max(-scrollLimit(s), value))
    }

    // MARK: Chrome

    private var separator: some View {
        Group {
            if vertical {
                Rectangle().frame(width: 28 * Geometry.contentScale(scale), height: 1)
            } else {
                Rectangle().frame(width: 1, height: 28 * Geometry.contentScale(scale))
            }
        }
        .foregroundStyle(Color.primary.opacity(0.18))
        .padding(vertical ? .vertical : .horizontal, 3)
    }

    /// Visible way to reach the widget library - adding a widget is the whole
    /// point of the shelf, so it needs an affordance on the shelf itself.
    private var addButton: some View {
        let geo = iconGeometry
        let side = geo.icon * 0.62
        return Button {
            LibraryWindow.shared.show(app: app)
        } label: {
            Image(systemName: "plus")
                .font(.system(size: side * 0.52, weight: .semibold))
                .foregroundStyle(Color.primary.opacity(addHovered ? 0.85 : 0.45))
                .frame(width: side, height: side)
                .background {
                    RoundedRectangle(cornerRadius: side * 0.28, style: .continuous)
                        .fill(Color.primary.opacity(addHovered ? 0.14 : 0.07))
                }
                .frame(width: geo.width, height: geo.height)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { inside in
            withAnimation(.easeOut(duration: 0.14)) { addHovered = inside }
        }
        .help("添加小组件")
        .accessibilityLabel("添加小组件")
    }

    private var grip: some View {
        let capsule = vertical
            ? CGSize(width: chrome.gripLong, height: chrome.gripShort)
            : CGSize(width: chrome.gripShort, height: chrome.gripLong)

        return Capsule()
            .fill(Color.primary.opacity(0.22))
            .frame(width: capsule.width, height: capsule.height)
            .frame(width: vertical ? chrome.gripCross : 24,
                   height: vertical ? 24 : chrome.gripCross)
            .contentShape(.rect)
            .gesture(
                DragGesture(minimumDistance: 1, coordinateSpace: .global)
                    .onChanged { value in
                        // Applied as a step from the size it is *now*, not
                        // recomputed from where the drag began. Anchoring
                        // absolutely lets travel past a limit accumulate
                        // invisibly: overshoot the maximum and dragging back
                        // does nothing until the overshoot has been undone.
                        // From the current size, a clamp simply stops, and the
                        // first movement the other way is felt immediately.
                        let delta = Geometry.resizeDelta(from: value.startLocation,
                                                         to: value.location, position: position)
                        let step = delta - (lastResizeDelta ?? 0)
                        lastResizeDelta = delta
                        ShelfResize.isDragging = true
                        app.setScale(Geometry.resizedScale(baseScale, delta: step,
                                                           position: position,
                                                           hasWidgets: hasWidgets))
                    }
                    .onEnded { _ in
                        ShelfResize.isDragging = false
                        lastResizeDelta = nil
                    }
            )
            .accessibilityLabel("程序坞大小")
            .accessibilityValue(tr("百分之 \(Int((baseScale * 100).rounded()))"))
            .accessibilityAdjustableAction { direction in
                app.setScale(baseScale + (direction == .increment ? 0.05 : -0.05))
            }
    }

    // MARK: Menu

    @ViewBuilder
    /// Shaped like the real Dock's: pinning and file actions tucked into an
    /// Options submenu, then the open/quit action, then our own additions.
    ///
    /// Two of the Dock's own Options entries are missing on purpose. "Open at
    /// Login" writes to the background-task database and "Assign To" sets a
    /// Space, and both are private to Apple - a menu item that silently does
    /// nothing is worse than one that is not there.
    private func menu(for entry: Entry) -> some View {
        if case .spacer = entry.item {
            Button("移除间隔", role: .destructive) { remove(entry) }
                .disabled(!app.shelfAllows(.remove))
            Button("移除所有间隔", role: .destructive) {
                withAnimation(.snappy(duration: 0.24)) { app.removeAllSpacers() }
            }
            .disabled(!app.shelfAllows(.remove))
            Divider()
        }
        Menu("选项") {
            if entry.isRunningApp {
                Button("在程序坞中保留") {
                    withAnimation(.snappy(duration: 0.2)) { app.addItem(entry.item) }
                }
                .disabled(!app.shelfAllows(.keepInDock))
            } else {
                Button("从程序坞中移除", role: .destructive) { remove(entry) }
                    .disabled(!app.shelfAllows(.remove))
            }
            if let group = entry.item.group, group.isFolderGroup {
                Button(tr("添加文件夹…")) {
                    let urls = FolderBrowserWindow.chooseFolders()
                    if !urls.isEmpty { addFolders(urls, toGroup: group.id) }
                }
            }
            if let group = entry.item.group {
                Button("重命名分组…") { rename(group) }
                if !group.isFolderGroup {
                    Toggle(tr("显示名字"), isOn: Binding(
                        get: { group.showsNames },
                        set: { shows in
                            app.setShowsNames(shows, inGroup: group.id)
                            if let fresh = app.group(group.id) { GroupWindow.shared.refresh(fresh) }
                        }))
                }
                Menu("色调") {
                    ForEach(GroupTint.allCases, id: \.self) { tint in
                        Button(tint.title) {
                            var updated = group
                            updated.tint = tint
                            app.replaceItem(group.id, with: .group(updated))
                        }
                    }
                }
                Button("取消分组") {
                    withAnimation(.snappy(duration: 0.22)) { app.ungroup(group.id) }
                }
                .disabled(!app.shelfAllows(.ungroup))
            }
            if entry.item.isWidget {
                Button("小组件设置…") {
                    SettingsWindow.shared.show(app: app, tab: "Widgets")
                }
            }
            if let widget = entry.item.widget {
                visibilityMenu(widget)
                Button(WidgetPlate.isHidden(widget.config) ? tr("显示背景和边框") : tr("隐藏背景和边框")) {
                    withAnimation(.snappy(duration: 0.2)) {
                        app.updateWidget(WidgetPlate.toggled(widget))
                    }
                }
            }
            if let widget = entry.item.widget,
               WidgetCatalog.entry(widget.kind)?.supportsCompact == true {
                Button(widget.expanded ? tr("收起") : tr("展开")) {
                    var updated = widget
                    updated.expanded.toggle()
                    withAnimation(.snappy(duration: 0.22)) { app.updateWidget(updated) }
                }
            }
            // setCity was written and never called from anywhere. It matters
            // more than most settings: macOS will not show an accessory app
            // the location prompt, so typing a city is how the weather widget
            // is made to work at all, and hunting for it in Settings is a poor
            // route to the only thing that fixes an empty tile.
            if let widget = entry.item.widget, widget.kind == .weather {
                Button("设置位置…") { setCity(widget) }
            }
            if let widget = entry.item.widget, widget.kind == .photos {
                Button("选择文件夹…") {
                    let current = FolderFeed.folder(for: .pictures(widget.config.string("folder")))
                    guard let url = FileActions.chooseFolder(title: tr("选择相册要轮播的文件夹"),
                                                             startingAt: current) else { return }
                    var updated = widget
                    updated.config.set("folder", .string(url.path))
                    app.updateWidget(updated)
                }
            }
            if let widget = entry.item.widget, widget.kind == .trash {
                Button("打开废纸篓") { TrashMonitor.shared.open() }
                Button("清空废纸篓…") { TrashMonitor.shared.empty() }
            }
            // 环境音的「我的组合」：右键卡片一点就换过去，正在放的接着放新组合。
            if let widget = entry.item.widget, widget.kind == .ambient, ProAccess.isUnlocked {
                ambientMixItems(widget)
            }
            if entry.item.fileRef != nil {
                Button("在访达中显示") { AppCatalog.shared.reveal(entry.item) }
            }
            if case .app = entry.item {
                // App 换了自定义图标、扩展栏还没跟上时手动刷新。平时会自己发现。
                Button("刷新图标") { AppCatalog.shared.refreshIcons() }
            }
        }
        // ChatGPT、Codex 图标上画着额度水位时，右键直接看完整用量（和 AI 用量小组件同一个面板）。
        // 左键照旧打开 App，不抢它。
        if case .app(_, let bundleID, _) = entry.item,
           let live = LiveIconApp(bundleID: bundleID), live == .chatGPT || live == .codex,
           LiveIconToggles(defaults: .standard).showsQuota(live) {
            Divider()
            Button(tr("查看额度用量")) { showQuotaPanel() }
        }
        if let widget = entry.item.widget, widget.kind == .aiAssistant {
            Divider()
            Button("打开提问面板") { showAIPanel(entry, mode: .ask) }
            // 竖版（状态陪伴卡）只有整块点击一个动作，截图提问放在右键里。
            if AIServices.isSquare(widget.config) {
                Button("截图提问") { ShotEditor.askAIFromScreen(widget: widget.id) }
            }
            Button("管理字牌…") { showAIPanel(entry, mode: .manage) }
        }
        if let widget = entry.item.widget, DesktopPinController.shared.offers(widget) {
            Divider()
            desktopPinMenu(widget)
        }
        // Top level, not tucked under Options: grouping is a primary action
        // here, and Options is where the Dock keeps its pin and file commands.
        // No "New Group" here any more: it could only ever make a group of
        // one, which the shelf now dissolves on sight. Groups are made by
        // dropping one icon onto another.
        // Top level, not nested inside Options. A Menu inside a Menu inside a
        // contextMenu is where SwiftUI's menus stop responding - the submenu
        // opens and its items do nothing.
        if let widget = entry.item.widget,
           let catalog = WidgetCatalog.entry(widget.kind), !catalog.variants.isEmpty {
            Divider()
            Menu("样式") {
                ForEach(catalog.variants.indices, id: \.self) { index in
                    let variant = catalog.variants[index]
                    let locked = !ProLicenseGate.canChoose(widget.kind, variant.overrides, config: widget.config,
                                                           unlocked: ProAccess.isUnlocked)
                    Button(ProFeatures.menuTitle(variant.title,
                                                 isPro: ProFeatures.isProStyle(widget.kind, variant.overrides,
                                                                               config: widget.config))) {
                        if locked { PaywallWindow.shared.show(); return }
                        var updated = widget
                        for (key, value) in variant.overrides { updated.config.set(key, value) }
                        withAnimation(.snappy(duration: 0.26)) { app.updateWidget(updated) }
                    }
                }
            }
        }
        // 换显示图标（Pro）：只改码头里画的图，启动照旧按原 App。锁定扩展栏时也能换，
        // 和分组里的「重命名…」一样只是显示。
        if case .app(_, let bundleID, let ref) = entry.item {
            Divider()
            appIconMenuItems(bundleID: bundleID, ref: ref)
        }
        // 文件夹分组只收文件夹，App 的「添加到分组」里不列它。
        if entry.canBeGrouped, !groupTargets(for: entry).isEmpty {
            Divider()
            Menu("添加到分组") {
                ForEach(groupTargets(for: entry)) { target in
                    Button(target.name) {
                        withAnimation(.snappy(duration: 0.22)) {
                            // Same path as dropping it there by hand.
                            app.combine(entry.id, into: target.id, named: target.name)
                        }
                    }
                }
            }
            .disabled(!app.shelfAllows(.addToGroup))
        }
        if !entry.item.isWidget {
            Divider()
            if case .app(_, let bundleID, _) = entry.item,
               AppCatalog.shared.isRunning(bundleID: bundleID) {
                Button("退出") { AppCatalog.shared.quit(bundleID: bundleID) }
            } else {
                Button("打开") { open(entry) }
            }
        }
        // Spacers were implemented end to end - drawn, sized, labelled, and
        // converted both ways to Apple's own spacer tiles - with no way for
        // anyone to make one. Here rather than in the library because a
        // spacer is about where it goes, so it is inserted next to the tile
        // that was clicked rather than appended to the end.
        Divider()
        Menu("添加间隔") {
            Button("小") { addSpacer(.small, after: entry) }
            Button("常规") { addSpacer(.regular, after: entry) }
        }
        .disabled(!app.shelfAllows(.addSpacer))
        Divider()
        lockToggle
        hiddenWidgetsMenu
        Button("添加小组件…") { LibraryWindow.shared.show(app: app) }
        Button("程序坞设置…") { SettingsWindow.shared.show(app: app) }
    }

    /// 「更换图标…」和「恢复默认图标」。免费用户的「更换图标…」带「（Pro 专属）」，点了弹付费墙；
    /// 恢复默认随时能点（授权过期后也能清掉）。
    @ViewBuilder
    private func appIconMenuItems(bundleID: String, ref: FileRef) -> some View {
        Button(DockAppIconPicker.menuTitle(tr("更换图标…"))) {
            // 等菜单收起再弹面板。
            Task { @MainActor in DockAppIconPicker.choose(bundleID: bundleID, ref: ref) }
        }
        if DockAppIconStore.shared.hasCustomIcon(bundleID) {
            Button(tr("恢复默认图标")) {
                withAnimation(.snappy(duration: 0.2)) { DockAppIconStore.shared.resetIcon(for: bundleID) }
            }
        }
    }

    /// When this widget is on the shelf: always, on its condition, or never.
    @ViewBuilder
    private func visibilityMenu(_ widget: WidgetInstance) -> some View {
        Menu("显示条件") {
            Picker("显示条件", selection: Binding(
                get: { WidgetVisibility.mode(widget.config) },
                set: { mode in
                    var updated = widget
                    updated.config.set(WidgetVisibility.modeKey, .string(mode.rawValue))
                    withAnimation(.snappy(duration: 0.24)) { app.updateWidget(updated) }
                })) {
                ForEach(WidgetVisibility.modes(for: widget.kind), id: \.self) { mode in
                    Text(mode == .conditional
                         ? (WidgetVisibility.conditionTitle(widget.kind, config: widget.config) ?? mode.title)
                         : mode.title)
                        .tag(mode)
                }
            }
            .pickerStyle(.inline)
            if widget.kind == .battery {
                Divider()
                Picker("电量阈值", selection: Binding(
                    get: { WidgetVisibility.batteryThreshold(widget.config) },
                    set: { value in
                        var updated = widget
                        updated.config.set(WidgetVisibility.thresholdKey, .number(Double(value)))
                        app.updateWidget(updated)
                    })) {
                    ForEach(WidgetVisibility.thresholdChoices, id: \.self) { value in
                        Text(value >= 100 ? tr("任意电量") : tr("不高于 \(value)%")).tag(value)
                    }
                }
            }
        }
    }

    /// Everything a rule has taken off the shelf, each a click from coming back.
    @ViewBuilder
    private var hiddenWidgetsMenu: some View {
        let hidden = hiddenWidgets
        if !hidden.isEmpty {
            Menu("已隐藏的小组件") {
                ForEach(hidden) { widget in
                    Button("\(WidgetCatalog.entry(widget.kind)?.name ?? widget.kind.rawValue)（\(WidgetVisibility.hiddenReason(widget))）") {
                        withAnimation(.snappy(duration: 0.24)) {
                            app.updateWidget(WidgetVisibility.restored(widget))
                        }
                    }
                }
            }
        }
    }

    private func addSpacer(_ size: SpacerSize, after entry: Entry) {
        withAnimation(.snappy(duration: 0.24)) {
            app.insertItem(.spacer(id: UUID(), size: size), after: entry.id)
        }
    }

    /// Removes a tile the way the Dock does: the system poof, played where
    /// the icon is, and the row closes the gap behind it.
    ///
    /// `NSAnimationEffect.poof` is the actual animation macOS uses when
    /// something is dragged off the Dock - not an imitation of it - so this is
    /// the one part of the shelf that cannot drift from the real thing.
    private func remove(_ entry: Entry) {
        poofing.insert(entry.id)
        if let centre = hoverIconCentre {
            // The one deliberate deprecation warning in this project.
            //
            // `NSAnimationEffect` is deprecated and its suggested replacement
            // is a *cursor* - Apple withdrew the API without offering another
            // way to play this animation. It is the Dock's own poof rather
            // than an imitation of it, and it still renders on macOS 26
            // (verified: ~53k pixels of the screen change when it fires), so
            // the warning is worth more than a hand-drawn puff of smoke.
            NSAnimationEffect.poof.show(centeredAt: centre, size: .zero)
        }
        // The row still closes the gap smoothly; only the icon is instant.
        withAnimation(.snappy(duration: 0.24)) { app.removeItem(entry.id) }
        let id = entry.id
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(600))
            poofing.remove(id)
        }
    }

    /// Typing a city by hand, for when the location prompt never arrives or
    /// the answer was no. Empty clears it back to "wherever I am".
    private func setCity(_ widget: WidgetInstance) {
        let policy = NSApp.activationPolicy()
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        defer { NSApp.setActivationPolicy(policy) }

        let alert = NSAlert()
        alert.messageText = tr("天气位置")
        alert.informativeText = tr("留空则使用你的当前位置。")
        alert.addButton(withTitle: tr("设置"))
        alert.addButton(withTitle: tr("取消"))
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 220, height: 24))
        field.stringValue = widget.config.string("city")
        field.placeholderString = tr("当前位置")
        alert.accessoryView = field

        guard alert.runModal() == .alertFirstButtonReturn else { return }
        var updated = widget
        updated.config.set("city", .string(field.stringValue.trimmingCharacters(in: .whitespaces)))
        app.updateWidget(updated)
    }

    /// An accessory agent is never frontmost, so a modal sheet needs the same
    /// brief promotion to a regular app that the automation prompt does.
    private func rename(_ group: DockGroup) {
        let policy = NSApp.activationPolicy()
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        defer { NSApp.setActivationPolicy(policy) }

        let alert = NSAlert()
        alert.messageText = tr("重命名分组")
        alert.informativeText = tr("这是指针悬停在分组上时显示的名称。")
        alert.addButton(withTitle: tr("重命名"))
        alert.addButton(withTitle: tr("取消"))
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 220, height: 24))
        field.stringValue = group.name
        alert.accessoryView = field

        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let name = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        var updated = group
        updated.name = name
        app.replaceItem(group.id, with: .group(updated))
    }

    /// Settings lists the same items, so the naming lives on DockItem now.
    @ViewBuilder
    private func ambientMixItems(_ widget: WidgetInstance) -> some View {
        let mixes = AmbientMixes.all(widget.config.strings(AmbientMixes.key, default: []))
        if !mixes.isEmpty {
            let levels = AmbientLevels.parse(widget.config.strings(AmbientLevels.key, default: []))
            let sounds = AmbientSound.parse(widget.config.strings("sounds", default: ["rain"]))
            let current = AmbientMixes.matching(sounds: sounds, levels: levels, in: mixes)
            Divider()
            ForEach(mixes, id: \.name) { mix in
                Button {
                    var updated = widget
                    let next = AmbientMixes.applying(mix, levels: levels)
                    updated.config.set("sounds", .list(next.sounds.map { .string($0.rawValue) }))
                    updated.config.set(AmbientLevels.key, .list(AmbientLevels.encode(next.levels).map { .string($0) }))
                    app.updateWidget(updated)
                    AmbientPlayer.shared.apply(sounds: next.sounds, levels: next.levels,
                                               volume: widget.config.double("volume", default: 50))
                } label: {
                    if mix.name == current?.name {
                        Label(tr("组合：\(mix.name)"), systemImage: "checkmark")
                    } else {
                        Text(tr("组合：\(mix.name)"))
                    }
                }
            }
        }
    }

    private func label(for item: DockItem) -> String { item.displayName }
}

/// The drawn part of a tile, isolated so SwiftUI can skip it.
///
/// Magnification changes only geometry, but a pointer move re-evaluates the
/// shelf's body - and without this the body of every widget (charts, canvases,
/// rings) re-ran on every mouse move.
/// The part of a tile that only changes when its *content* does.
///
/// The context menu lives in here rather than on the magnification chain
/// outside. SwiftUI builds a `contextMenu`'s content eagerly, so out there it
/// rebuilt every tile's whole menu on every pointer move - measured at roughly
/// half the cost of the per-move rebuild. In here the `Equatable` gate skips
/// it entirely when only the pointer moved.
private struct TileContent<Menu: View>: View, Equatable {
    var item: DockItem
    var scale: Double
    var position: DockPosition
    var isRunning: Bool
    var now: Date
    /// Sample values instead of live ones; see `AppState.showsSampleData`.
    var isPreview = false
    /// Widgets drawn in greys only; see `WidgetColorMode`.
    var monochrome = false
    /// 小组件间距；小间隔的长度跟着它，改了要重画。
    var itemGap: Double = Geometry.defaultItemGap
    /// 锁定扩展栏：右键菜单里改布局的项变灰，切换时菜单要重建。
    var locked = false
    /// Deliberately absent from `==`: a closure cannot be compared, and its
    /// captures are either value-stable (the entry) or references that stay
    /// current (AppState).
    @ViewBuilder var menu: () -> Menu

    nonisolated static func == (a: TileContent, b: TileContent) -> Bool {
        // Frozen while a menu is open: rebuilding the tile would take the
        // menu down with it. See MenuTracking.
        if MenuTracking.isOpen { return true }
        guard a.scale == b.scale, a.position == b.position,
              a.isRunning == b.isRunning, a.monochrome == b.monochrome,
              a.itemGap == b.itemGap, a.locked == b.locked, a.item == b.item else { return false }
        // Only time-dependent tiles care about the tick; app icons must not
        // redraw once a second for nothing.
        return a.item.isWidget ? a.now == b.now : true
    }

    var body: some View {
        content.contextMenu { menu() }
    }

    @ViewBuilder
    private var content: some View {
        if let widget = item.widget {
            ScaledWidgetTile(instance: widget,
                             context: WidgetContext(position: position, now: now,
                                                    isPreview: isPreview),
                             scale: scale)
                // Greys only, and only the widgets: an app's icon is its
                // identity and is left alone.
                .saturation(monochrome ? 0 : 1)
                .environment(\.widgetPlateHidden, WidgetPlate.isHidden(widget.config))
                // 没解锁时 Pro 小组件不删除，盖小锁遮罩，点一下弹付费墙。
                .proLocked(widget, isPreview: isPreview)
        } else {
            DockItemView(item: item, scale: scale, position: position,
                         isRunning: isRunning, showRunningDot: true, itemGap: itemGap)
        }
    }
}

/// Pins the shelf's colour scheme when its look calls for one.
private struct ShelfScheme: ViewModifier {
    var forced: AppAppearance?

    func body(content: Content) -> some View {
        switch forced {
        case .light?: content.environment(\.colorScheme, .light)
        case .dark?: content.environment(\.colorScheme, .dark)
        case .system?, nil: content
        }
    }
}

/// Adds a tap action only when it is wanted.
///
/// `.onTapGesture` cannot be conditionally applied inline without changing the
/// view's type, and attaching one with an empty closure is not equivalent -
/// it still swallows the gesture.
private struct TapToOpen: ViewModifier {
    var enabled: Bool
    /// What to call the action in assistive tech.
    var label: String
    var action: () -> Void

    func body(content: Content) -> some View {
        if enabled {
            content
                .onTapGesture(perform: action)
                // A tap gesture is not an action as far as VoiceOver is
                // concerned, and a widget tile is a *container* - it keeps its
                // children so their own controls stay reachable, which rules
                // out the button trait that carries an app tile's activation.
                // Without this a widget's panel is reachable by mouse only.
                .accessibilityAction(named: label, action)
        } else {
            content
        }
    }
}

/// 分组格子收从访达拖来的 .app。不是分组的格子什么都不加。
private struct GroupAppDrop: ViewModifier {
    var groupID: UUID?
    /// 文件夹分组收文件夹，应用分组收 .app。
    var folders = false
    /// 锁定扩展栏时不接。
    var enabled = true
    var receive: ([URL], UUID) -> Void

    @State private var targeted = false

    func body(content: Content) -> some View {
        if let groupID {
            content
                .onDrop(of: FileDropDelegate.types,
                        delegate: FileDropDelegate(enabled: enabled,
                                                   update: { over, _ in targeted = over },
                                                   receive: { urls in
                                                       let kept = urls.filter(folders ? FolderGroups.isFolder
                                                                                       : AppGroups.isAppBundle)
                                                       if !kept.isEmpty { receive(kept, groupID) }
                                                   }))
                .scaleEffect(targeted ? 1.12 : 1)
                .animation(.snappy(duration: 0.18), value: targeted)
        } else {
            content
        }
    }
}
