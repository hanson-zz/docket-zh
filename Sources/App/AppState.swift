import SwiftUI
import AppKit
import Observation

/// The single source of truth.
///
/// Owns the persisted state, the 1s tick that drives time-based widgets, and
/// the one path through which Apple's Dock is ever written.
@MainActor
@Observable
public final class AppState {

    public var state: PersistedState {
        didSet {
            scheduleSave()
            // Saving is not applying. Settings wrote straight into this and
            // nothing told the shelf, so auto-hide, the display pin and the
            // desktop-widget level all sat in the file doing nothing until
            // some unrelated event happened to refresh the shelf: a screen
            // change, a menu bar action, or a relaunch.
            //
            // Skipped while the grip is dragging. That writes a new scale on
            // every pointer event, and re-placing the window under each one
            // fights the resize it is reporting.
            guard !ShelfResize.isDragging else { return }
            if state.setup != oldValue.setup || state.customDock.needsShelfRefresh(comparedTo: oldValue.customDock) {
                onShelfSettingsChanged?()
            }
            // The label names the active layouts, and a hotkey, a Focus or a
            // shelf gesture can now change them without the menu being open.
            if state.menuBar != oldValue.menuBar || state.setup != oldValue.setup
                || state.customDock.profileID != oldValue.customDock.profileID
                || state.macOSDock.profileID != oldValue.macOSDock.profileID {
                onMenuBarSettingsChanged?()
            }
            if state.shortcutBindings != oldValue.shortcutBindings {
                onShortcutsChanged?(state.shortcutBindings)
            }
            if state.appearance != oldValue.appearance {
                onAppearanceChanged?()
            }
            if state.timer != oldValue.timer {
                onTimerChanged?(state.timer)
            }
            if state.island != oldValue.island {
                onIslandChanged?(state.island)
            }
            if state.widgetSounds != oldValue.widgetSounds || state.reminderSounds != oldValue.reminderSounds {
                ReminderSoundPlayer.shared.configure(master: state.widgetSounds, reminders: state.reminderSounds)
            }
            if state.reminderPopups != oldValue.reminderPopups {
                ReminderPopupCenter.shared.configure(state.reminderPopups)
            }
            if state.aiNotch != oldValue.aiNotch {
                onAINotchChanged?(state.aiNotch)
            }
            if state.quickTodoHotKey != oldValue.quickTodoHotKey {
                onQuickTodoHotKeyChanged?(state.quickTodoHotKey)
            }
            if state.shotHotKeys != oldValue.shotHotKeys {
                ShotHotKey.shared.apply(state.shotHotKeys)
            }
            if state.windowSwitcher != oldValue.windowSwitcher {
                WindowSwitcherController.shared.apply(state.windowSwitcher)
            }
            if state.notchMessage != oldValue.notchMessage {
                NotchMessageController.shared.apply(state.notchMessage)
            }
            if state.notchIsland != oldValue.notchIsland {
                NotchIslandController.shared.apply(state.notchIsland)
            }
            if state.inputSource != oldValue.inputSource {
                InputSourceController.shared.apply(state.inputSource)
            }
            if state.typingSounds != oldValue.typingSounds {
                TypingSoundController.shared.apply(state.typingSounds)
            }
            if state.desktopPet != oldValue.desktopPet {
                DesktopPetController.shared.apply(state.desktopPet)
            }
            // 钉在桌面：设置或卡片变了重摆窗口；布局里的小组件变了也看一眼，删掉的小组件
            // （撕掉的便签那张）跟着取消钉。
            if state.desktopPins != oldValue.desktopPins
                || (!state.desktopPins.pins.isEmpty && state.profiles != oldValue.profiles) {
                DesktopPinController.shared.apply(state.desktopPins)
            }
            // A panel open on a widget that has just left the shelf. Removing
            // one goes through the shelf's menu, the Settings list, a drag
            // off the shelf or a change of layout, and every one of them
            // lands here, so this is the one place that sees them all. The
            // panel used to stay up pointing at nothing, still answering
            // clicks for a widget that no longer existed.
            // 收在文件夹里的也算在扩展栏上（弹出卡片打开的面板挂在文件夹那一格）；
            // 独立浮动的面板只要小组件还在某个布局里就留着。
            //
            // 还在的话把新配置交给面板：设置窗口改样式、外观这些是直接改模型，
            // 不经过 `WidgetWriter`，以前开着的面板要关了重开才跟上（Codex 用量
            // 换了小 / 中卡，面板还是原来那套）。配置没变时 `follow` 什么也不做。
            if let open = WidgetDetailWindow.shared.openWidgetID {
                let current = WidgetDetailWindow.shared.isFloating
                    ? widgetAnywhere(open)
                    : DockItemTree.widget(open, in: effectiveItems)
                if let current {
                    WidgetDetailWindow.shared.follow(current)
                } else {
                    WidgetDetailWindow.shared.close()
                }
            }
        }
    }

    /// Called when a setting the shelf draws from changes.
    @ObservationIgnored public var onShelfSettingsChanged: (@MainActor () -> Void)?
    /// The same for the status item, whose icon and label both used to wait
    /// for a relaunch, and for the app's appearance.
    @ObservationIgnored public var onMenuBarSettingsChanged: (@MainActor () -> Void)?
    @ObservationIgnored public var onAppearanceChanged: (@MainActor () -> Void)?
    /// The Focus Timer settings, which the widgets read through their own
    /// shared provider rather than from here.
    @ObservationIgnored public var onTimerChanged: (@MainActor (TimerState) -> Void)?
    /// 灵动提示, for the controller that owns the floating capsule.
    @ObservationIgnored public var onIslandChanged: (@MainActor (IslandSettings) -> Void)?
    /// AI 助手的刘海入口和快捷键。
    @ObservationIgnored public var onAINotchChanged: (@MainActor (AINotchSettings) -> Void)?
    /// 快速待办小输入框的快捷键。
    @ObservationIgnored public var onQuickTodoHotKeyChanged: (@MainActor (KeyCombo?) -> Void)?
    /// Layout hotkeys, for the service that registers them with the system.
    @ObservationIgnored public var onShortcutsChanged: (@MainActor ([ShortcutBinding]) -> Void)?

    /// Ticks once a second. Widgets read this rather than each starting a
    /// timer of their own - one timer for the whole shelf.
    public private(set) var now: Date = .now

    /// Draws every widget from its own sample values, the ones the widget
    /// library shows. Never persisted and never set by the app: it exists so
    /// the screenshot tool can photograph a real shelf without it reading
    /// whoever runs it, their calendar, their music or their files.
    @ObservationIgnored public var showsSampleData = false

    /// Set when applying a macOS Dock layout fails, for the menu bar to surface.
    public private(set) var lastError: String?
    public private(set) var isApplying = false

    private let store: Store
    private let nativeDock = NativeDockAdapter()
    private var saveTask: Task<Void, Never>?
    /// Holds `self` weakly and exits on its own once AppState goes away, so
    /// there is nothing for a deinit to tear down (and Swift 6 would not let
    /// a deinit touch these anyway).
    private var tickTask: Task<Void, Never>?

    public init() {
        self.store = Store()
        self.state = store.load()
        startTicking()
    }

    /// Reads and writes somewhere other than the user's own setup.
    ///
    /// For the shot renderer, which needs a shelf full of widgets to
    /// photograph and must not build it out of, or on top of, whatever the
    /// person running it actually has.
    public init(store: Store) {
        self.store = store
        self.state = store.load()
        startTicking()
    }

    // MARK: Lifecycle

    private func startTicking() {
        // 两个 init 都从这里过：提醒音效从一开始就用存下来的设置。
        ReminderSoundPlayer.shared.configure(master: state.widgetSounds, reminders: state.reminderSounds)
        ReminderPopupCenter.shared.configure(state.reminderPopups)
        tickTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard let self else { return }
                self.now = .now
            }
        }
    }

    /// Coalesces the writes that a slider drag would otherwise produce sixty
    /// times a second.
    private func scheduleSave() {
        saveTask?.cancel()
        // Snapshotted *after* the wait, not before it. Copying the whole model
        // up front costs a deep copy of every profile, item and config on each
        // mutation - and a grip drag mutates dozens of times a second, so the
        // resize paid for a full copy per event and dropped frames for it.
        saveTask = Task { [store, weak self] in
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled, let self else { return }
            try? store.save(self.state)
        }
    }

    public func saveNow() {
        saveTask?.cancel()
        try? store.save(state)
    }

    // MARK: Profiles

    public var customProfile: DockProfile? { state.activeCustomProfile }
    public var macOSProfile: DockProfile? { state.activeMacOSProfile }

    public func profiles(of kind: ProfileKind) -> [DockProfile] { state.profiles(of: kind) }

    @discardableResult
    public func addProfile(kind: ProfileKind, name: String, color: PaletteColor = .blue) -> DockProfile {
        let profile = DockProfile(kind: kind, name: name, color: color)
        state.profiles.append(profile)
        if kind == .customDock, state.customDock.profileID == nil {
            select(profile)
        }
        return profile
    }

    public func rename(_ id: UUID, to name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let index = index(of: id) else { return }
        state.profiles[index].name = trimmed
    }

    public func delete(_ id: UUID) {
        state.profiles.removeAll { $0.id == id }
        if state.customDock.profileID == id { state.customDock.profileID = nil }
        if state.macOSDock.profileID == id { state.macOSDock.profileID = nil }
    }

    public func duplicate(_ id: UUID) {
        guard let source = state.profile(id) else { return }
        var copy = source
        copy.id = UUID()
        copy.name = tr("\(source.name) 副本")
        copy.shortcut = nil          // two profiles must never claim one hotkey
        state.profiles.append(copy)
    }

    /// Selecting a Custom Dock profile adopts its scale - size travels with
    /// the profile, which is what makes a "big shelf for work, small for
    /// everything else" setup possible.
    public func select(_ profile: DockProfile) {
        switch profile.kind {
        case .customDock:
            state.customDock.profileID = profile.id
            state.customDock.scale = profile.scale
        case .macOSDock:
            state.macOSDock.profileID = profile.id
        }
    }

    private func index(of id: UUID) -> Int? {
        state.profiles.firstIndex { $0.id == id }
    }

    // MARK: Switching

    /// Makes a profile the live one for its surface, the way the menu does.
    ///
    /// For Apple's Dock that also means writing it, or a hotkey or Focus would
    /// tick the layout in Settings while the Dock itself stayed as it was.
    public func activate(_ profile: DockProfile) {
        select(profile)
        if profile.kind == .macOSDock {
            Task { await applyMacOSProfile() }
        }
    }

    /// Moves the shelf to the next or previous layout, wrapping.
    ///
    /// Returns the layout it moved to, or nil when there was nowhere to go,
    /// so a caller only announces a change that happened.
    @discardableResult
    public func stepCustomLayout(by step: Int) -> DockProfile? {
        let ids = state.profiles(of: .customDock).map(\.id)
        let current = state.customDock.profileID
        guard let next = LayoutCycle.neighbour(of: current, in: ids, step: step),
              next != current, let profile = state.profile(next) else { return nil }
        activate(profile)
        return profile
    }

    /// A Focus filter reported its layout, or nil when the Focus ended.
    ///
    /// Entering records what each surface showed before, once; ending puts
    /// back only the surfaces a Focus actually switched. A remembered layout
    /// that has since been deleted is skipped rather than replaced with a
    /// guess, except that Apple's Dock may honestly go back to "no layout".
    public func focusChanged(to layoutID: UUID?) {
        if let layoutID {
            guard let profile = state.profile(layoutID) else { return }
            var revert = state.focusRevert ?? FocusRevert()
            let current = profile.kind == .customDock
                ? state.customDock.profileID : state.macOSDock.profileID
            revert.remember(profile.kind, current: current)
            state.focusRevert = revert
            activate(profile)
            return
        }

        guard let revert = state.focusRevert else { return }
        state.focusRevert = nil
        if let saved = revert.customDock, let profile = state.profile(saved.profileID) {
            activate(profile)
        }
        if let saved = revert.macOSDock {
            if let profile = state.profile(saved.profileID) {
                activate(profile)
            } else {
                // Leaves the Dock showing what the Focus wrote: "no layout"
                // means Docket stops managing it, not that it undoes a write.
                state.macOSDock.profileID = nil
            }
        }
    }

    // MARK: Items

    /// Editing the list takes ownership of it first.
    ///
    /// While mirroring, `effectiveItems` drops every app the profile holds and
    /// substitutes the real Dock's - so appending an app to the profile was
    /// filtered straight back out and removing one touched an array the shelf
    /// was not reading. Both looked like the buttons did nothing.
    public func addItem(_ item: DockItem, to profileID: UUID? = nil) {
        if profileID == nil, mirroringApps { adoptSystemApps() }
        let target = profileID ?? state.customDock.profileID
        guard let target, let index = index(of: target) else { return }
        let before = state.profiles[index].items
        state.profiles[index].items.append(item)
        WidgetSoundEffects.shared.shelfChanged(from: before, to: state.profiles[index].items,
                                               settings: state.widgetSounds)
    }

    // MARK: Profiles

    /// Adds an empty profile and makes it the active one for its surface.
    ///
    /// Profiles are the app's central idea and none of this was reachable:
    /// the model could create, rename and delete them, and no control
    /// anywhere did. The only way to get a second one was to capture Apple's
    /// Dock, which always made another called "Current Dock".
    @discardableResult
    public func createProfile(kind: ProfileKind, named name: String) -> DockProfile {
        let profile = DockProfile(kind: kind, name: uniqueName(name))
        state.profiles.append(profile)
        switch kind {
        case .customDock: state.customDock.profileID = profile.id
        case .macOSDock: state.macOSDock.profileID = profile.id
        }
        return profile
    }

    public func renameProfile(_ id: UUID, to name: String) {
        guard let index = index(of: id) else { return }
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return }
        state.profiles[index].name = uniqueName(trimmed, excluding: id)
    }

    /// Copies a profile, including everything on it.
    @discardableResult
    public func duplicateProfile(_ id: UUID) -> DockProfile? {
        guard let index = index(of: id) else { return nil }
        var copy = state.profiles[index]
        copy.id = UUID()
        copy.name = uniqueName(tr("\(copy.name) 副本"))
        copy.shortcut = nil          // two profiles must never claim one hotkey
        // Fresh identities throughout, or the copy and the original would
        // share item ids and editing one would move things on the other.
        copy.items = copy.items.map(Self.reidentified)
        state.profiles.insert(copy, at: index + 1)
        return copy
    }

    /// Deletes a profile, moving whichever surface was using it to another.
    ///
    /// The last custom profile cannot go: the shelf has to point at
    /// something, and deleting it would leave an empty shelf with no way to
    /// get a profile back.
    public func deleteProfile(_ id: UUID) {
        guard let index = index(of: id) else { return }
        let kind = state.profiles[index].kind
        let siblings = state.profiles.filter { $0.kind == kind && $0.id != id }
        guard kind == .macOSDock || !siblings.isEmpty else { return }

        state.profiles.remove(at: index)
        if state.customDock.profileID == id { state.customDock.profileID = siblings.first?.id }
        // A macOS Dock profile may go to nothing, which is the documented
        // "leave the live Dock completely alone" state.
        if state.macOSDock.profileID == id { state.macOSDock.profileID = nil }
    }

    /// Whether deleting this one is allowed, for a control to grey itself out.
    public func canDeleteProfile(_ id: UUID) -> Bool {
        guard let profile = state.profile(id) else { return false }
        if profile.kind == .macOSDock { return true }
        return state.profiles.contains { $0.kind == .customDock && $0.id != id }
    }

    /// "Current Dock", then "Current Dock 2", and so on.
    ///
    /// Capture used to make another profile with the identical name every
    /// time, silently, and nothing could rename or remove the duplicates.
    private func uniqueName(_ wanted: String, excluding: UUID? = nil) -> String {
        let taken = Set(state.profiles.filter { $0.id != excluding }.map(\.name))
        guard taken.contains(wanted) else { return wanted }
        var n = 2
        while taken.contains("\(wanted) \(n)") { n += 1 }
        return "\(wanted) \(n)"
    }

    private static func reidentified(_ item: DockItem) -> DockItem {
        switch item {
        case .app(_, let bundleID, let ref):
            return .app(id: UUID(), bundleID: bundleID, ref: ref)
        case .folder(_, let ref, let icon):
            return .folder(id: UUID(), ref: ref, icon: icon)
        case .file(_, let ref):
            return .file(id: UUID(), ref: ref)
        case .link(_, let url, let title):
            return .link(id: UUID(), url: url, title: title)
        case .spacer(_, let size):
            return .spacer(id: UUID(), size: size)
        case .widget(let widget):
            var copy = widget
            copy.id = UUID()
            return .widget(copy)
        case .group(let group):
            var copy = group
            copy.id = UUID()
            copy.items = copy.items.map(reidentified)
            return .group(copy)
        }
    }

    /// Puts an item directly after another one.
    ///
    /// Appending is wrong for a spacer, whose entire purpose is to sit between
    /// two particular things. Falls back to appending when the anchor is not
    /// in the profile, which happens for a running app that was never pinned.
    public func insertItem(_ item: DockItem, after anchorID: UUID) {
        if mirroringApps { adoptSystemApps() }
        guard let target = state.customDock.profileID, let index = index(of: target) else { return }
        if let slot = state.profiles[index].items.firstIndex(where: { $0.id == anchorID }) {
            state.profiles[index].items.insert(item, at: slot + 1)
        } else {
            state.profiles[index].items.append(item)
        }
    }

    /// Replaces an item in place, keeping its position on the shelf.
    public func replaceItem(_ itemID: UUID, with item: DockItem) {
        if mirroringApps { adoptSystemApps() }
        guard let target = state.customDock.profileID, let index = index(of: target),
              let slot = state.profiles[index].items.firstIndex(where: { $0.id == itemID })
        else { return }
        state.profiles[index].items[slot] = item
    }

    /// Drops one item onto another. See `ShelfItems.combining`.
    public func combine(_ itemID: UUID, into targetID: UUID, named name: String) {
        mutateItems { ShelfItems.combining(itemID, into: targetID, named: name, in: $0) }
    }

    /// Takes an item out of a group. See `ShelfItems.removingFromGroup`.
    public func removeFromGroup(_ itemID: UUID, group groupID: UUID, at destination: Int? = nil) {
        mutateItems {
            ShelfItems.removingFromGroup(itemID, group: groupID, in: $0, at: destination)
        }
    }

    /// 小组件库「应用分组」：在扩展栏末尾放一个空组，名字避开重名（「分组 2」），
    /// 少于两个也不解散。返回新组的 id，没有扩展栏配置时为 nil。
    @discardableResult
    public func addEmptyGroup(named base: String) -> UUID? {
        guard state.customDock.profileID.flatMap({ index(of: $0) }) != nil else { return nil }
        var made: UUID?
        mutateItems { items in
            let result = AppGroups.addingEmptyGroup(named: base, in: items)
            made = result.id
            return result.items
        }
        return made
    }

    /// 往组里加 App（组窗口的「＋」、从访达拖到组上），已在组里的跳过。
    public func addToGroup(_ groupID: UUID, items: [DockItem]) {
        guard !items.isEmpty else { return }
        mutateItems { AppGroups.adding(items, toGroup: groupID, in: $0) }
    }

    /// 按 id 改分组名字，不用组窗口手里可能已经旧了的那份。
    public func renameGroup(_ groupID: UUID, to name: String) {
        mutateItems { AppGroups.renaming(groupID, to: name, in: $0) }
    }

    /// 分组窗口里给一项起显示名，nil 或空就是恢复原名。只是显示名，锁定扩展栏时也能改。
    public func renameItem(_ itemID: UUID, inGroup groupID: UUID, to name: String?,
                           original: String? = nil) {
        mutateItems { AppGroups.renamingItem(itemID, inGroup: groupID, to: name,
                                             original: original, in: $0) }
    }

    /// 分组窗口里显示还是隐藏名字。
    public func setShowsNames(_ shows: Bool, inGroup groupID: UUID) {
        mutateItems { AppGroups.settingShowsNames(shows, inGroup: groupID, in: $0) }
    }

    /// 小组件库「文件夹分组」：在扩展栏末尾放一个空的文件夹分组，名字避开重名。
    /// 返回新组的 id，没有扩展栏配置时为 nil。
    @discardableResult
    public func addEmptyFolderGroup(named base: String) -> UUID? {
        guard state.customDock.profileID.flatMap({ index(of: $0) }) != nil else { return nil }
        var made: UUID?
        mutateItems { items in
            let result = FolderGroups.addingEmptyGroup(named: base, in: items)
            made = result.id
            return result.items
        }
        return made
    }

    /// 往文件夹分组里加文件夹（标签栏的「＋」、从访达拖到格子或标签栏上），重复跳过。
    public func addFolders(_ urls: [URL], toFolderGroup groupID: UUID) {
        let items = urls.filter(FolderGroups.isFolder).map { FolderGroups.folderItem(for: $0) }
        guard !items.isEmpty else { return }
        mutateItems { FolderGroups.adding(items, toGroup: groupID, in: $0) }
    }

    /// 从文件夹分组里移除一个文件夹，组空了也留着。
    public func removeFolder(_ folderID: UUID, fromFolderGroup groupID: UUID) {
        mutateItems { FolderGroups.removing(folderID, fromGroup: groupID, in: $0) }
    }

    /// 把文件夹分组里的一个文件夹挪到 `index`。
    public func moveFolder(_ folderID: UUID, to index: Int, inFolderGroup groupID: UUID) {
        mutateItems { FolderGroups.moving(folderID, to: index, inGroup: groupID, in: $0) }
    }

    /// 记下文件夹分组现在看的是哪个文件夹。只改这个组自己（组只存在扩展栏配置里），
    /// 不像其他编辑那样先接管镜像的程序坞 App：切个标签不该改变扩展栏跟随程序坞的方式。
    public func selectFolder(_ folderID: UUID, inFolderGroup groupID: UUID) {
        guard let profile = state.customDock.profileID, let index = index(of: profile) else { return }
        let before = state.profiles[index].items
        let after = FolderGroups.selecting(folderID, inGroup: groupID, in: before)
        if after != before { state.profiles[index].items = after }
    }

    /// 扩展栏上当前的这个组（组窗口加了东西以后拿新的来重画）。
    public func group(_ groupID: UUID) -> DockGroup? {
        effectiveItems.first { $0.id == groupID }?.group
    }

    /// Editing the shelf's own list always takes ownership of it first.
    private func mutateItems(_ transform: ([DockItem]) -> [DockItem]) {
        if mirroringApps { adoptSystemApps() }
        guard let profile = state.customDock.profileID, let index = index(of: profile)
        else { return }
        state.profiles[index].items = transform(state.profiles[index].items)
    }

    /// Spills a group's contents back onto the shelf, in its place.
    public func ungroup(_ groupID: UUID) {
        if mirroringApps { adoptSystemApps() }
        guard let target = state.customDock.profileID, let index = index(of: target),
              let slot = state.profiles[index].items.firstIndex(where: { $0.id == groupID }),
              let group = state.profiles[index].items[slot].group
        else { return }
        state.profiles[index].items.replaceSubrange(slot...slot, with: group.items)
    }

    /// Every group on the shelf, for "Add to Group".
    public var groups: [DockGroup] { effectiveItems.compactMap(\.group) }

    public func removeItem(_ itemID: UUID, from profileID: UUID? = nil) {
        if profileID == nil, mirroringApps { adoptSystemApps() }
        let target = profileID ?? state.customDock.profileID
        guard let target, let index = index(of: target) else { return }
        let before = state.profiles[index].items
        state.profiles[index].items.removeAll { $0.id == itemID }
        WidgetSoundEffects.shared.shelfChanged(from: before, to: state.profiles[index].items,
                                               settings: state.widgetSounds)
    }

    /// 一次移除程序坞上所有间隔（不进分组里找，分组里放不进间隔）。
    public func removeAllSpacers(from profileID: UUID? = nil) {
        if profileID == nil, mirroringApps { adoptSystemApps() }
        let target = profileID ?? state.customDock.profileID
        guard let target, let index = index(of: target) else { return }
        let before = state.profiles[index].items
        state.profiles[index].items.removeAll {
            if case .spacer = $0 { return true }
            return false
        }
        WidgetSoundEffects.shared.shelfChanged(from: before, to: state.profiles[index].items,
                                               settings: state.widgetSounds)
    }

    public func moveItem(from source: Int, to destination: Int, in profileID: UUID? = nil) {
        let target = profileID ?? state.customDock.profileID
        guard let target, let index = index(of: target) else { return }
        var items = state.profiles[index].items
        guard items.indices.contains(source) else { return }
        let clamped = min(max(destination, 0), items.count - 1)
        guard clamped != source else { return }
        let moved = items.remove(at: source)
        items.insert(moved, at: clamped)
        state.profiles[index].items = items
    }

    /// 设置里「扩展栏上的项目」列表拖动排序：把 `id` 挪到 `target` 所在的位置
    /// （往下拖落在它后面，往上拖落在它前面）。镜像程序坞 App 时先接管，和在扩展栏上拖一样。
    public func moveItem(_ id: UUID, onto target: UUID) {
        guard id != target else { return }
        if mirroringApps { adoptSystemApps() }
        guard let profile = state.customDock.profileID, let index = index(of: profile) else { return }
        let items = state.profiles[index].items
        guard let from = items.firstIndex(where: { $0.id == id }),
              let to = items.firstIndex(where: { $0.id == target }) else { return }
        moveItem(from: from, to: to, in: profile)
    }

    /// 同上，按步数挪（-1 上移、+1 下移），或挪到最前、最后。
    public func moveItem(_ id: UUID, toEdge first: Bool) {
        if mirroringApps { adoptSystemApps() }
        guard let profile = state.customDock.profileID, let index = index(of: profile) else { return }
        let items = state.profiles[index].items
        guard let from = items.firstIndex(where: { $0.id == id }) else { return }
        moveItem(from: from, to: first ? 0 : items.count - 1, in: profile)
    }

    public func moveItem(_ id: UUID, by step: Int) {
        if mirroringApps { adoptSystemApps() }
        guard let profile = state.customDock.profileID, let index = index(of: profile) else { return }
        let items = state.profiles[index].items
        guard let from = items.firstIndex(where: { $0.id == id }) else { return }
        moveItem(from: from, to: from + step, in: profile)
    }

    public func updateWidget(_ instance: WidgetInstance, in profileID: UUID? = nil) {
        let target = profileID ?? state.customDock.profileID
        // 分组里的小组件也要找得到，不然它写下的东西（分组里的快速待办记的一条）会丢。
        guard let target, let pIndex = index(of: target),
              let items = ShelfItems.replacingWidget(instance, in: state.profiles[pIndex].items)
        else { return }
        state.profiles[pIndex].items = items
    }

    // MARK: Effective appearance

    /// These read through to the real Dock while `followSystemDock` is on,
    /// rather than copying its values into our state. One source of truth
    /// means there is no sync to get wrong when the user drags the Dock size
    /// slider in System Settings.
    private var system: SystemDockSettings { .shared }
    private var following: Bool { state.customDock.followSystemDock }
    /// Whether the shelf's *apps* come from the real Dock. Settings can keep
    /// following after the user has taken the list over.
    private var mirroringApps: Bool { following && (state.customDock.mirrorSystemApps ?? true) }

    public var isFollowingDock: Bool { following }
    public var isMirroringApps: Bool { mirroringApps }

    /// Which edge the shelf sits on.
    ///
    /// While following, it takes a *free* edge rather than the Dock's own.
    /// Two shelves on one edge share a reveal trigger and an auto-hide timer,
    /// so they uncover each other and stack - the shelf is far more useful
    /// beside the Dock than on top of it. Everything else about the look
    /// (size, magnification, material, apps) is still mirrored.
    /// 浮动扩展栏的中心在屏幕上半时为真。扩展栏控制器摆完位置写进来；浮动时
    /// `effectivePosition` 据此当作顶部或底部扩展栏，组窗口、面板和标签就朝
    /// 屏幕中间弹出。不存盘，每次摆放都重新算。
    public var floatingFacesDown = false

    public var effectivePosition: DockPosition {
        // 浮动不贴边，按在屏幕上半还是下半当作顶部或底部的横条。
        if state.customDock.floating { return floatingFacesDown ? .top : .bottom }
        // Following means taking the edge Apple's Dock is *not* on, so the
        // two surfaces do not stack. That is right while both are on screen
        // and exactly wrong once the shelf has replaced the Dock.
        //
        // In `customReplacement` the shelf covers the Dock rather than
        // avoiding it, and the Dock is moved to the shelf's edge to reserve
        // the strip: `syncStrut` claims at this very property. So following
        // here is the shelf chasing a move it caused. Claiming put the Dock
        // at the bottom, this read the Dock at the bottom and sent the shelf
        // to the left, off the strip it had just claimed, which is how the
        // shelf ended up standing on its end away from the Dock it was
        // supposed to be covering.
        //
        // Size, magnification and hiding still follow; it is only the edge
        // that cannot, because the edge is the thing being dictated.
        guard following, state.setup != .customReplacement else {
            return state.customDock.position
        }
        return system.position == .bottom ? .left : .bottom
    }

    public var effectiveScale: Double {
        DockFollowing.scale(overridden: state.customDock.scaleOverridden == true,
                            custom: state.customDock.scale,
                            system: system.matchedScale,
                            following: following)
    }

    public var effectiveAutoHide: Bool {
        ShelfPlacement.autoHides(setup: state.setup, settings: state.customDock,
                                 systemAutoHide: system.autoHide)
    }

    /// 扩展栏在边上靠哪一头。浮动没有边；借了系统程序坞保留区时扩展栏盖在
    /// 程序坞正上方，程序坞是居中的，所以也居中。
    public var effectiveAlignment: ShelfAlignment {
        ShelfPlacement.effectiveAlignment(
            setup: state.setup, settings: state.customDock,
            borrowingStrut: state.borrowedDockPrefs != nil && effectivePosition.isSystemDockEdge)
    }

    public var magnificationEnabled: Bool {
        following ? system.magnification : state.customDock.magnification
    }

    public var magnificationPeak: Double {
        following ? system.magnificationPeak : Geometry.magnificationPeak
    }

    public var magnificationRadius: Double {
        following ? system.magnificationRadius : Geometry.magnificationRadius
    }

    /// What the shelf actually shows.
    ///
    /// While following, the apps come straight from the real Dock and the
    /// profile contributes everything the Dock cannot hold - widgets, folders,
    /// files and links. That way the shelf is the user's Dock *plus* the
    /// things they came to Docket for, with nothing to keep in sync by hand.
    public var effectiveItems: [DockItem] {
        guard mirroringApps, let profile = customProfile else {
            return customProfile?.items ?? []
        }
        return ShelfItems.displayed(profile: profile.items,
                                    mirrored: system.pinnedApps,
                                    mirroring: true)
    }

    /// Whether the shelf holds any widget.
    ///
    /// Asked once per tile per render, through `iconGeometry` - so it must not
    /// build `effectiveItems`, which allocates two fresh arrays every call and
    /// turned the layout solve into O(n²) on every pointer move. Widgets only
    /// ever come from the profile; the mirrored list is apps by construction.
    public var hasWidgets: Bool {
        customProfile?.items.contains(where: \.isWidget) ?? false
    }

    /// True when this item came from the real Dock rather than the profile.
    public func isMirrored(_ item: DockItem) -> Bool {
        guard mirroringApps, case .app = item else { return false }
        return system.pinnedApps.contains { $0.id == item.id }
    }

    /// Take ownership of the mirrored Dock apps so they can be rearranged.
    ///
    /// Freezes exactly what is on screen rather than rebuilding the order, so
    /// nothing jumps at the moment the user starts dragging.
    public func adoptSystemApps() {
        guard let id = state.customDock.profileID, let index = self.index(of: id) else { return }
        let displayed = effectiveItems          // must be read while still mirroring
        state.customDock.mirrorSystemApps = false
        state.profiles[index].items = displayed
    }

    /// Whether the shelf is holding its own copy of the Dock's apps.
    public var hasAdoptedApps: Bool { following && state.customDock.mirrorSystemApps == false }

    /// Hand the app list back to the real Dock.
    ///
    /// The counterpart to `adoptSystemApps`, which had none: taking the list
    /// over happened implicitly on the first drag, and nothing anywhere turned
    /// it back on, so rearranging one icon stopped the shelf tracking the Dock
    /// for good.
    ///
    /// Undoing it has to remove the copies as well as flip the flag, or the
    /// adopted apps and the mirrored ones would both be shown and every app
    /// would appear twice. Matched by bundle identifier against what the Dock
    /// currently pins, so an app the user added themselves, and which the Dock
    /// does not have, survives.
    public func resumeMirroringApps() {
        guard let id = state.customDock.profileID, let index = self.index(of: id) else { return }
        func bundleID(_ item: DockItem) -> String? {
            if case .app(_, let bundleID, _) = item, !bundleID.isEmpty { return bundleID }
            return nil
        }
        let pinned = Set(system.pinnedApps.compactMap(bundleID))
        state.profiles[index].items.removeAll { pinned.contains(bundleID($0) ?? "") }
        state.customDock.mirrorSystemApps = true
    }

    /// Applies a displayed ordering back to the active profile.
    ///
    /// Reordering has to work by identity, not by index: while mirroring, the
    /// shelf shows the profile's own items *plus* the Dock's apps, so a
    /// position on screen has no relationship to a position in the profile's
    /// array. Indexing into it moved the wrong item.
    public func reorder(_ displayed: [UUID]) {
        guard let id = state.customDock.profileID, let index = self.index(of: id) else { return }
        state.profiles[index].items = Reorder.apply(order: displayed,
                                                    to: state.profiles[index].items)
    }

    // MARK: Size

    /// Writes through to the active profile so the size sticks to it, not to
    /// the app.
    public func setScale(_ scale: Double) {
        // An override of the size alone. Everything else - edge, hiding,
        // magnification - keeps following the real Dock.
        let clamped = Geometry.clamp(scale, Geometry.scaleRange)
        let profile = state.customDock.profileID.flatMap { index(of: $0) }
        let updateProfile = profile.map { state.profiles[$0].scale != clamped } ?? false
        guard state.customDock.scaleOverridden != true || state.customDock.scale != clamped || updateProfile else { return }
        // 同步提交大小、手动覆盖标记和布局，避免刷新时读到一半更新的状态。
        var next = state
        next.customDock.scaleOverridden = true
        next.customDock.scale = clamped
        if let profile, updateProfile { next.profiles[profile].scale = clamped }
        state = next
    }

    /// Whether the shelf's size is the user's rather than the Dock's.
    public var isScaleOverridden: Bool { following && state.customDock.scaleOverridden == true }

    /// Go back to taking the size from the real Dock.
    ///
    /// `setScale` had no counterpart, so dragging the grip once stopped the
    /// shelf matching the Dock's size permanently, with nothing in the app
    /// able to undo it. The stored size is deliberately left alone: it is what
    /// the shelf goes back to if following is turned off later, and throwing
    /// it away would make this button destructive rather than reversible.
    public func resumeFollowingScale() {
        state.customDock.scaleOverridden = false
    }

    // MARK: Apple's Dock

    /// Captures the live Dock into a new profile without changing anything.
    @discardableResult
    public func captureCurrentDock(named name: String? = nil) async -> DockProfile? {
        let name = name ?? tr("当前程序坞")
        do {
            let tiles = try await nativeDock.capture()
            // Remember the very first capture as the user's original layout,
            // so there is always a way back to what they had before Docket.
            if state.originalMacOSDock == nil { state.originalMacOSDock = tiles }
            // Numbered rather than identical. Capturing twice used to make two
            // profiles with the same name, silently, and nothing could tell
            // them apart or remove either.
            var profile = DockProfile(kind: .macOSDock, name: uniqueName(name))
            profile.items = tiles.compactMap(Self.item(from:))
            state.profiles.append(profile)
            state.macOSDock.profileID = profile.id
            return profile
        } catch {
            lastError = error.localizedDescription
            return nil
        }
    }

    /// The only place Apple's Dock is ever written.
    public func applyMacOSProfile() async {
        guard let profile = state.activeMacOSProfile, !isApplying else { return }
        isApplying = true
        defer { isApplying = false }
        let tiles = profile.applicableItems.compactMap(Self.tile(from:))
        do {
            try await nativeDock.apply(tiles)
            lastError = nil
        } catch {
            lastError = error.localizedDescription
        }
    }

    /// Puts back whatever the user had before Docket first wrote to the Dock.
    public func restoreOriginalDock() async {
        guard let original = state.originalMacOSDock else { return }
        isApplying = true
        defer { isApplying = false }
        do {
            try await nativeDock.apply(original)
            lastError = nil
        } catch {
            lastError = error.localizedDescription
        }
    }

    // MARK: Tile <-> item bridging

    private static func item(from tile: MacOSDockTile) -> DockItem? {
        if tile.isSpacer {
            return .spacer(id: UUID(), size: tile.tileType == SpacerSize.small.dockTileType ? .small : .regular)
        }
        guard let urlString = tile.urlString, let url = URL(string: urlString) else { return nil }
        return .app(id: UUID(), bundleID: tile.bundleID ?? "", ref: .capture(url))
    }

    private static func tile(from item: DockItem) -> MacOSDockTile? {
        switch item {
        // Apple's Dock has no group tile, so there is nothing to mirror back.
        case .group:
            return nil
        case .spacer(_, let size):
            return .spacer(size)
        case .app(_, let bundleID, let ref):
            guard let url = ref.resolve() else { return nil }   // dead path: skip, never invent
            let label = url.deletingPathExtension().lastPathComponent
            return .app(url: url, bundleID: bundleID.isEmpty ? nil : bundleID, label: label)
        case .folder, .file, .link, .widget:
            return nil                                           // not representable in Apple's Dock
        }
    }

    public func clearError() { lastError = nil }

    // MARK: First run

    /// A brand-new install gets a shelf with something on it.
    ///
    /// An empty shelf reads as broken, and "add your first widget" is a worse
    /// introduction than simply showing what the thing does. Everything here
    /// is removable.
    public func installDefaultProfile() {
        guard state.profiles.isEmpty else { return }
        var profile = DockProfile(kind: .customDock, name: tr("日常"), color: .blue)

        for bundleID in ["com.apple.finder", "com.apple.Safari", "com.apple.mail"] {
            guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { continue }
            profile.items.append(.app(id: UUID(), bundleID: bundleID, ref: .capture(url)))
        }
        for kind in [WidgetKind.clock, .system, .battery] {
            if let widget = WidgetCatalog.make(kind) { profile.items.append(.widget(widget)) }
        }

        state.profiles.append(profile)
        state.customDock.profileID = profile.id
        state.customDock.scale = profile.scale
    }
}
