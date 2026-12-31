import AppKit
import SwiftUI
import Observation

/// Which Settings tab is showing.
///
/// Outside the view because the window is reused: raising an existing one
/// runs no `onAppear`, so a view holding this in `@State` could never be told
/// to go anywhere.
@MainActor @Observable
final class SettingsSelection {
    static let shared = SettingsSelection()
    var current = "Shelf"
    private init() {}
}

/// Docket's Settings window.
///
/// It owns no state: the app passes a binding to the single `PersistedState`
/// it already persists, so every edit here is saved by the same code path that
/// saves everything else.
struct SettingsView: View {
    @Binding var state: PersistedState
    /// Which tab opens first. The menu bar and the Dock's own menu both land
    /// on Shelf; a caller with something specific to show can say so.
    var initialTab: String = "Shelf"
    var onApplyMacOSProfile: () -> Void
    var onCaptureCurrentDock: () -> Void
    /// Sizing the shelf goes through `AppState.setScale`, which also writes
    /// the active profile and records that the size is now the user's. The
    /// slider used to bind straight to the stored value and do neither.
    var onSetScale: (Double) -> Void
    /// Undoing that, and the same for the app list. Both overrides used to be
    /// one directional, with nothing in the app able to clear them.
    var onResumeFollowingScale: () -> Void
    var onResumeMirroringApps: () -> Void
    /// Both present a file panel, which is AppKit's job rather than a view's.
    var onBackUp: () -> Void
    var onRestore: () -> Void
    /// Profile management. Through closures for the same reason as the rest:
    /// this view owns no state and every one of these has to reach AppState,
    /// which also decides what is allowed.
    var onCreateProfile: (ProfileKind) -> Void
    var onRenameProfile: (UUID, String) -> Void
    var onDuplicateProfile: (UUID?) -> Void
    var onDeleteProfile: (UUID?) -> Void
    /// The last Dock-apply failure, and a way to be rid of it. Read rather
    /// than bound because it belongs to AppState and this view holds only the
    /// persisted state.
    var lastError: String?
    var onClearError: () -> Void
    /// Puts Apple's Dock back the way it was before Docket first wrote to it.
    /// Only offered once there is something to go back to.
    var onRestoreOriginalDock: () -> Void
    /// 重新打开首次启动时的新手引导。
    var onShowOnboarding: () -> Void = {}
    /// 小组件管理里打开“未添加”的开关：和小组件库的“添加”一样放到当前扩展栏末尾。
    var onAddWidget: (WidgetInstance) -> Void = { _ in }
    /// 「扩展栏上的项目」列表排序：拖到另一项上、上移下移、移到最前最后。
    var onMoveItem: (UUID, UUID) -> Void = { _, _ in }
    var onStepItem: (UUID, Int) -> Void = { _, _ in }
    var onEdgeItem: (UUID, Bool) -> Void = { _, _ in }
    /// 拖动经过的那一项，画一条插入线。
    @State private var dropTargetID: UUID?
    @State private var draggingID: UUID?
    /// 导出诊断信息：正在打包时按钮变灰；导出后在按钮下面说一行结果。
    @State private var exportingDiagnostics = false
    @State private var diagnosticsNote: String?

    /// Which tab is showing, held outside the view.
    ///
    /// It was `@State` set from `initialTab` in `onAppear`, and `onAppear`
    /// does not fire again for a window that is merely being raised. So
    /// "Widget Settings…" opened the Widgets tab exactly once, and every time
    /// after that raised whatever tab was last looked at while claiming to go
    /// somewhere specific.
    @State private var selection = SettingsSelection.shared

    /// 设置 ▸ 通用 ▸ 应用图标 的选择。读它是为了换图标后“关于”里的图标跟着重绘。
    @AppStorage(AppIconCatalog.key) private var appIconChoice = AppIconCatalog.defaultOption.id

    /// “关于”里的图标：所选的应用图标，经典时是 bundle 自带的图标。
    private var aboutIcon: NSImage {
        let option = AppIconCatalog.shown(appIconChoice, unlocked: ProAccess.isUnlocked)
        if let image = AppIconSwitcher.image(for: option) { return image }
        return NSWorkspace.shared.icon(forFile: Bundle.main.bundlePath)
    }

    /// The size the shelf is actually drawn at, which is the Dock's while
    /// following and the stored one once overridden. Showing the stored value
    /// unconditionally meant the readout disagreed with the shelf.
    private var shownScale: Double {
        DockFollowing.scale(overridden: state.customDock.scaleOverridden == true,
                            custom: state.customDock.scale,
                            system: SystemDockSettings.shared.matchedScale,
                            following: state.customDock.followSystemDock)
    }

    /// Both overrides only mean anything while following: with following off,
    /// the shelf's size and app list are the user's by definition and there is
    /// nothing to hand back.
    private var scaleOverridden: Bool {
        state.customDock.followSystemDock && state.customDock.scaleOverridden == true
    }

    /// 小组件间距滑杆：读的时候先夹到 2 到 16，写坏的配置也能拖。
    /// 打开浮动时一并回到“两者都显示”，不再借系统程序坞的保留区；一次写回。
    private var floatingBinding: Binding<Bool> {
        Binding(get: { state.customDock.floating },
                set: { on in
                    var next = state
                    next.customDock.floating = on
                    next.customDock.pinned = false
                    if on, next.setup == .customReplacement { next.setup = .both }
                    state = next
                })
    }

    /// 在设置里改对齐不算从菜单“固定”选的；对齐不是居中时菜单照样勾固定。
    private var alignmentBinding: Binding<ShelfAlignment> {
        Binding(get: { state.customDock.alignment },
                set: { value in
                    var dock = state.customDock
                    dock.alignment = value
                    dock.pinned = false
                    state.customDock = dock
                })
    }

    private var itemGapBinding: Binding<Double> {
        Binding(get: { Geometry.itemGap(state.customDock.itemGap) },
                set: { state.customDock.itemGap = Geometry.itemGap($0) })
    }

    private var adoptedApps: Bool {
        state.customDock.followSystemDock && state.customDock.mirrorSystemApps == false
    }


    /// The sections, in the order the sidebar lists them.
    ///
    /// Ordered by how often each is wanted. The shelf is what people come
    /// here to change; General, which used to open first, held the setup and
    /// the profiles, the two least general things in the app, under a name
    /// that promised neither. Plain glyphs rather than tinted tiles: four
    /// rows need no colour to be told apart, and the tiles made a small
    /// window read as a phone's settings screen.
    private static let sections: [(id: String, title: String, symbol: String)] = [
        ("Shelf", tr("扩展栏"), "rectangle.bottomthird.inset.filled"),
        ("Widgets", tr("小组件"), "square.grid.2x2"),
        ("WidgetManager", tr("小组件管理"), "slider.horizontal.3"),
        // 时间洞察：只放采集权限、隐私和配置，统计从扩展栏卡片和面板进。
        (TimeInsightsSettingsTab.id, tr("时间洞察"), "clock"),
        ("Layouts", tr("布局"), "square.stack.3d.up"),
        // AI 和快捷键各自一页，不再堆在“通用”里。
        ("AI", "AI", "sparkles"),
        ("Shortcuts", tr("快捷键"), "command"),
        // 输入法自动切换，夹在快捷键和通用之间。
        ("InputSource", tr("输入法"), "keyboard"),
        // 打字音效：按键时的机械键盘、打字机声音，跟在输入法后面。
        ("TypingSounds", tr("打字音效"), "speaker.wave.2"),
        ("General", tr("通用"), "gearshape"),
        ("Pro", tr("码头 Pro"), "crown"),
    ]

    var body: some View {
        // A sidebar rather than a segmented strip along the top: a strip
        // says nothing about where you are in a scroll, and it cannot grow.
        NavigationSplitView {
            List(selection: Binding(
                get: { selection.current },
                set: { value in
                    // 换行时列表可能短暂取消选择，不要先加载一次扩展栏。
                    guard let value, value != selection.current else { return }
                    var change = Transaction(animation: nil)
                    change.disablesAnimations = true
                    withTransaction(change) { selection.current = value }
                })) {
                ForEach(Self.sections, id: \.id) { section in
                    Label(section.title, systemImage: section.symbol)
                        .tag(section.id)
                }
            }
            .listStyle(.sidebar)
            .navigationSplitViewColumnWidth(min: 150, ideal: 160, max: 200)
        } detail: {
            pane
                // Opens at the top. The Shelf pane landed scrolled past its
                // own setup cards, onto whichever control took focus.
                .defaultScrollAnchor(.top)
                // switch 已区分页面，避免额外重建滚动容器。
                .navigationTitle(Self.sections.first { $0.id == selection.current }?.title ?? tr("设置"))
        }
        // A minimum rather than a fixed size: the window is resizable, and a
        // hard frame here would win against it.
        .frame(minWidth: 640, minHeight: 440)
        .onAppear { if selection.current != initialTab { selection.current = initialTab } }
    }

    @ViewBuilder private var pane: some View {
        switch selection.current {
        case "Widgets": widgets
        case "WidgetManager": widgetManager
        case TimeInsightsSettingsTab.id: TimeInsightsSettingsPane()
        case "Layouts": layouts
        case "AI": ai
        case "Shortcuts": shortcuts
        case "InputSource": InputSourceSettingsPane(settings: $state.inputSource)
        case "TypingSounds": TypingSoundSettingsPane(settings: $state.typingSounds)
        case "General": general
        case "Pro": ProSettingsPane()
        default: shelf
        }
    }

    // MARK: - Shelf

    /// The setup first, as three pictures rather than three paragraphs: which
    /// Dock is on screen is a spatial question, and a sketch of the screen
    /// answers it before the caption is read. With no shelf, nothing below
    /// it applies, so nothing below it is shown.
    private var shelf: some View {
        Form {
            Section {
                HStack(spacing: 10) {
                    ForEach(DockSetup.allCases, id: \.self) { setup in
                        ChoiceCard(title: title(setup), caption: detail(setup),
                                   selected: state.setup == setup) {
                            // 布置切换可能增删整页表单，只让选中框做过渡。
                            guard state.setup != setup || state.customDock.floating else { return }
                            var next = state
                            next.setup = setup
                            next.customDock.floating = false
                            state = next
                        } picture: {
                            SetupSketch(setup: setup).frame(height: 58)
                        }
                    }
                }
                .padding(.vertical, 2)
            }

            if state.setup == .macOSDockOnly {
                Section {
                    Text("扩展栏已关闭。系统程序坞的布局位于“布局”中。")
                        .foregroundStyle(.secondary)
                }
            } else {
                shelfSections
            }
        }
        .formStyle(.grouped)
    }

    // MARK: - Layouts

    /// Every saved layout, for both Docks, as lists you act on in place.
    ///
    /// These were a picker, a name field and a row of buttons per kind, which
    /// is the model's API drawn as a form: you had to pick a layout in one
    /// control to rename it in a second and delete it with a third. Now each
    /// layout is a row: click to use it, type to rename it, and its menu does
    /// the rest.
    private var layouts: some View {
        Form {
            layoutList(.customDock, title: tr("扩展栏"),
                       selection: $state.customDock.profileID, allowsNone: false)
                .disabled(state.setup == .macOSDockOnly)

            layoutList(.macOSDock, title: tr("系统程序坞"),
                       selection: $state.macOSDock.profileID, allowsNone: true)

            Section {
                HStack {
                    Button("应用到程序坞", action: onApplyMacOSProfile)
                        .disabled(state.activeMacOSProfile == nil)
                        .help("将所选布局写入系统程序坞。")
                    Button("存储当前程序坞", action: onCaptureCurrentDock)
                        .help("将系统程序坞的当前状态存储为新布局。")
                    Spacer()
                    if state.originalMacOSDock != nil {
                        Button("恢复原始状态", action: onRestoreOriginalDock)
                            .help("将系统程序坞恢复到码头首次修改之前的样子。")
                    }
                }

                // In the window holding the button that caused it, so pressing
                // Apply and having nothing happen does not look like a broken
                // button, and dismissable, so it does not describe something
                // that happened once for ever.
                if let failure = lastError {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                        Text(failure)
                            .font(.system(size: 13))
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 8)
                        Button("忽略", action: onClearError)
                            .buttonStyle(.link)
                    }
                }
            }

            switching

            Section {
                HStack {
                    Button("备份…", action: onBackUp)
                        .disabled(state.profiles.isEmpty)
                    Button("恢复…", action: onRestore)
                }
            } header: {
                Text("备份")
            } footer: {
                Text("备份包含你的布局、其中的项目、小组件设置和程序坞自定义图标，但不包含它们指向的应用或文件。恢复时会添加到现有内容中，而不是替换现有内容。")
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }

    /// The three ways to change layout without opening the menu.
    ///
    /// The Focus part is a paragraph rather than a control because there is
    /// nothing to set here: macOS keeps a Focus filter's choices in System
    /// Settings, and this is the only place that can say so.
    private var switching: some View {
        Section {
            Toggle(isOn: $state.customDock.switchLayoutsByGesture) {
                subtitled(tr("在扩展栏上用 ⌘ + 滚轮或双指左右轻扫切换布局"),
                          tr("指针位于扩展栏上时生效，在扩展栏布局之间循环切换。扩展栏内容超出屏幕时，左右轻扫仍用于滚动扩展栏。"))
            }
            .disabled(state.setup == .macOSDockOnly)
            // 两指翻页的方向：左右（免费）或上下（Pro），见 ShelfPaging。
            ShelfPageDirectionRow(direction: $state.customDock.pageDirection)
                .disabled(state.setup == .macOSDockOnly || !state.customDock.switchLayoutsByGesture)

            VStack(alignment: .leading, spacing: 6) {
                Text("快捷键：点按布局右侧的按钮，然后按下组合键。组合键须包含 ⌃、⌥ 或 ⌘ 之一；按 Esc 取消，按删除键清除。")
                Text("专注模式：打开“系统设置 ▸ 专注模式”，选择一个专注模式，在“专注模式过滤条件”中点按“添加过滤条件”，选择码头并挑选一个布局。该专注模式开启时会切换到这个布局，结束时恢复之前的布局。")
            }
            .font(.system(size: 13))
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
        } header: {
            Text("切换布局")
        }
    }

    @ViewBuilder
    private func layoutList(_ kind: ProfileKind, title: String,
                            selection: Binding<UUID?>, allowsNone: Bool) -> some View {
        let mine = state.profiles(of: kind)
        Section {
            // "None" is the documented "leave the live Dock completely alone"
            // state, which has to stay reachable after the first capture.
            if allowsNone {
                LayoutRow(name: .constant(tr("无")), editable: false,
                          active: selection.wrappedValue == nil,
                          onUse: { selection.wrappedValue = nil }) { EmptyView() }
            }
            ForEach(mine) { profile in
                LayoutRow(
                    name: Binding(get: { profile.name },
                                  set: { onRenameProfile(profile.id, $0) }),
                    editable: true,
                    active: selection.wrappedValue == profile.id,
                    onUse: { selection.wrappedValue = profile.id },
                    onDuplicate: { onDuplicateProfile(profile.id) },
                    // The shelf has to point at something: deleting its last
                    // layout would leave it empty with no way back.
                    onDelete: kind == .customDock && mine.count <= 1
                        ? nil : { onDeleteProfile(profile.id) }) {
                    strip(profile.items)
                    ShortcutRecorder(combo: profile.shortcut) { combo in
                        state.assignShortcut(combo, to: profile.id)
                    }
                }
            }
        } header: {
            HStack {
                Text(title)
                Spacer()
                Button {
                    onCreateProfile(kind)
                } label: {
                    Label("新建布局", systemImage: "plus")
                }
                .buttonStyle(.borderless)
                .controlSize(.small)
            }
        }
    }

    /// The first few things in a layout, as their icons: two layouts with
    /// similar names are told apart at a glance by what is in them.
    private func strip(_ items: [DockItem]) -> some View {
        HStack(spacing: 3) {
            ForEach(items.prefix(7)) { item in
                settingsItemIcon(for: item).frame(width: 18, height: 18)
            }
            if items.count > 7 {
                Text("+\(items.count - 7)")
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
        }
    }

    // MARK: - AI

    /// 刘海入口、每个服务的打开方式和常用提示词。展开对话的快捷键在“快捷键”页。
    private var ai: some View {
        Form {
            AINotchSettingsSection(state: $state)
        }
        .formStyle(.grouped)
    }

    // MARK: - Shortcuts

    /// 码头里所有的全局快捷键：窗口切换、展开 AI 对话，以及切换到每个布局。
    /// 布局的快捷键和“布局”页里的是同一份，在哪边改都一样。
    private var shortcuts: some View {
        Form {
            WindowSwitcherSettingsSection(state: $state)

            Section {
                LabeledContent {
                    HStack(spacing: 6) {
                        ShortcutRecorder(combo: state.aiNotch.hotKey) { state.aiNotch.hotKey = $0 }
                        if state.aiNotch.hotKey != nil {
                            Button("清除") { state.aiNotch.hotKey = nil }
                                .controlSize(.small)
                        }
                    }
                } label: {
                    subtitled(tr("展开 AI 对话"), tr("默认不设。建议避开 ChatGPT 桌面版的 Option+空格。"))
                }
                if let warning = AIHotKeyAdvice.warning(for: state.aiNotch.hotKey) {
                    Label(warning, systemImage: "exclamationmark.triangle.fill")
                        .font(.system(size: 13))
                        .foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } header: {
                Text("AI 助手")
            }

            Section {
                LabeledContent {
                    HStack(spacing: 6) {
                        ShortcutRecorder(combo: state.quickTodoHotKey) { state.quickTodoHotKey = $0 }
                        if state.quickTodoHotKey != nil {
                            Button("清除") { state.quickTodoHotKey = nil }
                                .controlSize(.small)
                        }
                    }
                } label: {
                    subtitled(tr("记一条快速待办"),
                              tr("默认不设。按下弹出一个小输入框，回车记到扩展栏上第一个快速待办。"))
                }
            } header: {
                Text("快速待办")
            }

            Section {
                shotHotKeyRow(tr("截图编辑"), tr("默认不设。框选一块，截完在旁边出现编辑工具条。"),
                              combo: state.shotHotKeys.edit, others: [state.shotHotKeys.translate]) {
                    state.shotHotKeys.edit = $0
                }
                shotHotKeyRow(tr("截图翻译"), tr("默认不设。框选一块，本机识别并把译文盖在原文上（Pro）。"),
                              combo: state.shotHotKeys.translate, others: [state.shotHotKeys.edit]) {
                    state.shotHotKeys.translate = $0
                }
            } header: {
                Text(verbatim: tr("截图"))
            }

            shortcutList(.customDock, title: tr("切换扩展栏布局"))
                .disabled(state.setup == .macOSDockOnly)
            shortcutList(.macOSDock, title: tr("切换系统程序坞布局"))

            Section {
                Text("点按右侧的按钮，然后按下组合键。组合键须包含 ⌃、⌥ 或 ⌘ 之一；按 Esc 取消，按删除键清除。")
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .formStyle(.grouped)
    }

    /// 截图编辑 / 截图翻译的一行：录制、清除，撞上系统截图键或码头里别的快捷键时提醒一句。
    @ViewBuilder
    private func shotHotKeyRow(_ title: String, _ subtitle: String, combo: KeyCombo?, others: [KeyCombo?],
                               set: @escaping (KeyCombo?) -> Void) -> some View {
        LabeledContent {
            HStack(spacing: 6) {
                ShortcutRecorder(combo: combo) { set($0) }
                if combo != nil {
                    Button("清除") { set(nil) }
                        .controlSize(.small)
                }
            }
        } label: {
            subtitled(title, subtitle)
        }
        if let warning = ShotHotKeyAdvice.warning(for: combo,
                                                  others: others + [state.aiNotch.hotKey, state.quickTodoHotKey,
                                                                    state.windowSwitcher.hotKey]) {
            Label(warning, systemImage: "exclamationmark.triangle.fill")
                .font(.system(size: 13))
                .foregroundStyle(.orange)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder
    private func shortcutList(_ kind: ProfileKind, title: String) -> some View {
        let mine = state.profiles(of: kind)
        if !mine.isEmpty {
            Section {
                ForEach(mine) { profile in
                    LabeledContent(profile.name) {
                        ShortcutRecorder(combo: profile.shortcut) { combo in
                            state.assignShortcut(combo, to: profile.id)
                        }
                    }
                }
            } header: {
                Text(title)
            }
        }
    }

    // MARK: - Widget manager

    /// 小组件管理：上半是当前布局里的小组件（开关显示、拖动排序），下半是还没
    /// 放上去的（打开开关加到扩展栏末尾）。见 `WidgetManagerPane`。
    private var widgetManager: some View {
        WidgetManagerPane(state: $state, onAdd: onAddWidget)
    }

    // MARK: - General

    private var general: some View {
        Form {
            Section {
                HStack(spacing: 10) {
                    ForEach(AppAppearance.allCases, id: \.self) { option in
                        ChoiceCard(title: title(option), selected: state.appearance == option) {
                            state.appearance = option
                        } picture: {
                            AppearanceSketch(appearance: option).frame(height: 52)
                        }
                    }
                }
                .padding(.vertical, 2)
            }

            LanguageSection()

            AppIconSection()

            WidgetLookSection()

            Section("菜单栏") {
                // Refused when there is no shelf, because the icon is then the
                // only way into an app with no Dock tile and no window of its
                // own. Disabled and explained rather than accepted and ignored.
                Toggle("显示菜单栏图标", isOn: $state.menuBar.showIcon)
                    .disabled(state.setup == .macOSDockOnly)
                    .help(state.setup == .macOSDockOnly
                          ? tr("屏幕上没有扩展栏时，这是访问码头的唯一途径。")
                          : tr("关闭此项后，仍可通过扩展栏自身的菜单打开设置。"))
                Picker("图标样式", selection: $state.menuBar.iconStyle) {
                    ForEach(MenuBarIconStyle.allCases, id: \.self) { style in
                        Label {
                            Text(iconStyleTitle(style))
                        } icon: {
                            if let image = Bundle.main.image(forResource: style.resourceName) {
                                Image(nsImage: image).renderingMode(.template)
                            }
                        }
                        .tag(style)
                    }
                }
                .disabled(!state.menuBar.showIcon && state.setup != .macOSDockOnly)
                Picker("在旁边显示", selection: $state.menuBar.label) {
                    ForEach(MenuBarLabelMode.allCases, id: \.self) { Text(title($0)).tag($0) }
                }
                worldClockMenuBarRows
            }

            islandSection
            TrackpadEdgeSettings()

            NotchMessageSettingsSection(settings: $state.notchMessage, island: $state.notchIsland)

            Section("电池") {
                BatteryNeonPlugToggle()
            }

            Section {
                LabeledContent {
                    Button("重新显示", action: onShowOnboarding)
                } label: {
                    subtitled(tr("重新显示新手引导"), tr("再走一遍首次启动时的引导：选扩展栏位置、按用途添加小组件、检查权限，再由小熊猫介绍三个常用功能。只会追加小组件，不会删除已有的。"))
                }
            } header: {
                Text("新手引导")
            }

            Section("更新") {
                // The consent alert promises this control exists, so it does.
                // Binding through a default of false means a state file that
                // predates the question reads as off rather than as answered.
                Toggle("检查新版本", isOn: Binding(
                    get: { state.checkForUpdates == true },
                    set: { state.checkForUpdates = $0 }))
                    .help("码头每天向 GitHub 查询一次最新版本号，如果有更新版本，会在菜单栏项中提示你。不会自动安装任何内容，也不会发送其他任何信息。")
            }

            // 导出诊断信息：出问题时打一个 zip 发给开发者，放在“关于”上面。
            Section {
                LabeledContent {
                    Button("导出诊断信息…", action: exportDiagnostics)
                        .disabled(exportingDiagnostics)
                } label: {
                    subtitled(tr("导出诊断信息"), tr("打包版本、设置摘要、最近 24 小时的日志和崩溃报告，不含激活码、邮箱和密钥。"))
                }
                if let diagnosticsNote {
                    Text(diagnosticsNote)
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                }
            } header: {
                Text("诊断")
            }

            // About, folded in. A whole section in the sidebar for an icon and
            // a version number was a fifth place to look for four things.
            Section {
                HStack(spacing: 12) {
                    Image(nsImage: aboutIcon)
                        .resizable()
                        .frame(width: 44, height: 44)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(tr("码头 \(shortVersion)"))
                            .font(.headline)
                            .monospacedDigit()
                        Text("所有数据都保存在这台 Mac 上 Application Support 中的一个文件里，不会同步。")
                            .font(.system(size: 13))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(.vertical, 2)
            }

            SupportSections()

            // 退出放在通用最下面：菜单栏图标关掉、扩展栏菜单也找不到时，
            // 设置窗口是唯一入口。保存交给 applicationWillTerminate。
            Section {
                LabeledContent {
                    Button("退出码头", role: .destructive) {
                        NSApp.terminate(nil)
                    }
                    .keyboardShortcut("q", modifiers: [.command])
                } label: {
                    subtitled(tr("退出码头"), tr("关闭扩展栏和所有小组件。设置和数据已保存，下次打开会原样恢复。"))
                }
            }
        }
        .formStyle(.grouped)
    }

    // MARK: 菜单栏第二时区

    /// 菜单栏第二时区的开关和城市。城市来自第一张世界时钟卡片（当前布局优先），
    /// 和 `WorldClockStatusItem` 读的是同一份；“自动”是第一个和此处有时差的城市。
    @ViewBuilder
    private var worldClockMenuBarRows: some View {
        Toggle(isOn: $state.menuBar.showWorldClock) {
            subtitled(tr("菜单栏显示第二时区"), tr("在菜单栏显示世界时钟里一个城市的时间，圆点颜色表示现在适不适合联系对方。"))
        }
        if state.menuBar.showWorldClock {
            let cities = worldClockCities
            Picker(tr("城市"), selection: worldClockCityBinding(cities)) {
                Text(tr("自动")).tag(String?.none)
                ForEach(cities) { city in
                    Text(verbatim: city.name).tag(Optional(Self.worldClockKey(city)))
                }
            }
            .help(tr("自动：世界时钟列表里第一个和这里有时差的城市。城市列表在世界时钟面板里编辑。"))
        }
    }

    private static func worldClockKey(_ city: WorldCity) -> String {
        city.isBuiltIn ? city.id : city.storageKey
    }

    /// 选过的城市已经从列表里删掉时按“自动”显示，菜单栏那边也是这么挑的。
    private func worldClockCityBinding(_ cities: [WorldCity]) -> Binding<String?> {
        Binding(
            get: {
                guard let chosen = state.menuBar.worldClockCity,
                      let match = cities.first(where: { $0.id == chosen || $0.storageKey == chosen })
                else { return nil }
                return Self.worldClockKey(match)
            },
            set: { state.menuBar.worldClockCity = $0 }
        )
    }

    /// 第一张世界时钟卡片的城市列表；没有卡片时是默认列表。
    private var worldClockCities: [WorldCity] {
        let active = state.customDock.profileID
        let ordered = state.profiles.filter { $0.id == active } + state.profiles.filter { $0.id != active }
        for profile in ordered {
            if let widget = DockItemTree.widgets(in: profile.items).first(where: { $0.kind == .world }) {
                return WorldClockList.cities(widget.config)
            }
        }
        return WorldClockList.cities(WidgetConfig())
    }

    /// 灵动提示. All off by default; each source starts only when its switch
    /// is on, and the capsule window exists only while something is shown.
    private var islandSection: some View {
        Section {
            Toggle("音量提示", isOn: $state.island.volume)
                .help("调节系统音量或静音时，在屏幕顶部中央显示当前音量。")
            Toggle("亮度提示", isOn: $state.island.brightness)
                .disabled(!brightnessAvailable && !state.island.brightness)
                .help(brightnessAvailable
                      ? tr("调节内建显示器亮度时，在屏幕顶部中央显示当前亮度。")
                      : tr("这台 Mac 没有可读取亮度的内建显示器。"))
            Toggle("替代系统音量和亮度提示", isOn: $state.island.replaceSystemHUD)
                .disabled(!state.island.volume && !state.island.brightness && !state.island.replaceSystemHUD)
                .help("运行码头时由码头调节音量和亮度，只显示码头的提示，系统自带的不再出现。只对上面打开了的提示生效，需要辅助功能权限。")
                .onChange(of: state.island.replaceSystemHUD) { _, on in
                    // 刚打开又没权限：让系统弹一次允许的提示，状态行里也有“去授权”。
                    if on, !AppWindows.isTrusted {
                        _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
                    }
                }
            if let note = islandTakeover.status.note(volume: state.island.volume && state.island.replaceSystemHUD,
                                                     brightness: state.island.brightness && state.island.replaceSystemHUD) {
                islandTakeoverRow(note)
            }
            Toggle("会议倒计时", isOn: $state.island.meeting)
                .help("日程开始前，在屏幕顶部中央显示“X 分钟后：日程标题”。需要日历权限。")
            if state.island.meeting {
                Picker("提前显示", selection: Binding(
                    get: { state.island.leadMinutes },
                    set: { state.island.meetingMinutes = $0 })) {
                    ForEach(IslandSettings.minuteChoices, id: \.self) { minutes in
                        Text(tr("\(minutes) 分钟")).tag(minutes)
                    }
                }
            }
        } header: {
            Text("灵动提示")
        } footer: {
            Text("在屏幕顶部中央（刘海下方）短暂显示一个小胶囊。默认只读取音量、亮度和日程，不拦截按键，系统自带的音量和亮度提示照常出现；打开“替代系统音量和亮度提示”后，音量和亮度键由码头接管，只显示码头的提示。")
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .onAppear { IslandController.shared.recheckKeyTap() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            IslandController.shared.recheckKeyTap()
        }
    }

    private var islandTakeover: IslandTakeover { IslandTakeover.shared }

    /// 替代系统提示的状态：接管中是灰色说明，退回只读时是橙色提醒，缺权限时带“去授权”。
    private func islandTakeoverRow(_ note: String) -> some View {
        let status = islandTakeover.status
        let warning = status != .active
        return HStack(alignment: .firstTextBaseline, spacing: 8) {
            Label(note, systemImage: warning ? "exclamationmark.triangle.fill" : "checkmark.circle")
                .font(.system(size: 13))
                .foregroundStyle(warning ? AnyShapeStyle(Color.orange) : AnyShapeStyle(.secondary))
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            if status.needsGrant {
                Button(tr("去授权")) { AppWindows.requestAccess() }
                    .controlSize(.small)
            }
        }
    }

    private var brightnessAvailable: Bool { DisplayBrightness.isAvailable }

    private var shortVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "-"
    }

    // MARK: - Shelf settings

    /// Everything about the shelf itself, shown under the setup cards while
    /// there is a shelf to set up.
    ///
    /// Four groups, each one idea: where it sits, how it looks, how it
    /// behaves, and what is on it. It was six, with a toggle, a "Currently"
    /// row and a footnote all spent on following the Dock, and two controls
    /// spent on one choice of material.
    @ViewBuilder private var shelfSections: some View {
        Section {
            Toggle(isOn: $state.customDock.followSystemDock) {
                // What is being inherited, under the switch that inherits it,
                // rather than in a row and a footnote of its own.
                subtitled(tr("与系统程序坞保持一致"), state.customDock.followSystemDock
                          ? SystemDockSettings.shared.summary
                          : tr("自行设置扩展栏的位置和大小。"))
            }

            // 浮动和菜单栏 ▸ 位置 ▸ 浮动是同一个设置。
            Toggle(isOn: floatingBinding) {
                subtitled(tr("浮动"), tr("不贴边，按住扩展栏空白处可拖到屏幕任意位置。"))
            }

            // 和菜单栏、扩展栏空白处右键的「锁定扩展栏」是同一个设置。
            Toggle(isOn: $state.customDock.locked) {
                subtitled(tr("锁定扩展栏"),
                          tr("打开后不能拖动图标和小组件，避免误碰。拖出移除、拖进添加也一并停用。右键菜单里也能临时解锁。"))
            }

            // Hidden while the Dock dictates them, not greyed: following is
            // the default, so greyed controls here were permanently dead for
            // anyone who never turned it off.
            if !state.customDock.followSystemDock && !state.customDock.floating {
                HStack(spacing: 10) {
                    ForEach(DockPosition.allCases, id: \.self) { edge in
                        ChoiceCard(title: title(edge), selected: state.customDock.position == edge) {
                            guard state.customDock.position != edge else { return }
                            state.customDock.position = edge
                        } picture: {
                            EdgeSketch(edge: edge).frame(height: 44)
                        }
                    }
                }
                .padding(.vertical, 2)

                // 沿边靠哪一头，和菜单栏 ▸ 位置 ▸ 固定 是同一个设置。
                Picker(tr("对齐"), selection: alignmentBinding) {
                    ForEach(ShelfAlignment.allCases, id: \.self) { option in
                        Text(option.label(vertical: state.customDock.position.isVertical)).tag(option)
                    }
                }
                .pickerStyle(.segmented)

                Picker("显示器", selection: $state.customDock.displayID) {
                    Text("指针所在的显示器").tag(UInt32?.none)
                    ForEach(NSScreen.screens, id: \.self) { screen in
                        if let id = screen.docketDisplayID {
                            Text(screen.localizedName).tag(UInt32?.some(id))
                        }
                    }
                }
            }

            // 跟随程序坞时也给大小滑杆：默认停在程序坞图标大小换算出的值，
            // 拖一下就转成手动（setScale 置上 scaleOverridden），
            // 「保持一致」并进这一行，不再单独占一行。
            LabeledContent {
                HStack {
                    // Through setScale, not around it. Binding straight to
                    // the stored value skipped the override flag and never
                    // wrote the profile, so the size silently reverted.
                    Slider(value: Binding(get: { shownScale }, set: onSetScale),
                           in: Geometry.scaleRange)
                    Text("\(Int((shownScale * 100).rounded()))%")
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .frame(width: 44, alignment: .trailing)
                    // The way back from sizing the shelf with its grip or this
                    // slider while following.
                    if scaleOverridden {
                        Button("保持一致", action: onResumeFollowingScale)
                    }
                }
            } label: {
                if state.customDock.followSystemDock {
                    subtitled(tr("大小"), scaleOverridden
                              ? tr("已手动设置")
                              : tr("默认和程序坞一样大，拖动即改为手动"))
                } else {
                    Text("大小")
                }
            }

            LabeledContent {
                HStack {
                    Slider(value: itemGapBinding, in: Geometry.itemGapRange, step: 1)
                    Text("\(Int(Geometry.itemGap(state.customDock.itemGap))) pt")
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .frame(width: 44, alignment: .trailing)
                }
            } label: {
                subtitled(tr("小组件间距"), tr("扩展栏上各项之间的距离"))
            }
        }

        Section("外观") {
            // One choice, not a material and then a style of that material:
            // these are what anyone is actually choosing between. Drawn in
            // the real materials over a scrap of wallpaper, because the
            // difference between them is only visible over something.
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 4),
                      spacing: 10) {
                ForEach(ShelfLook.ordered, id: \.self) { option in
                    ChoiceCard(title: option.title, selected: look.wrappedValue == option) {
                        look.wrappedValue = option
                    } picture: {
                        MaterialSample(look: option).equatable().frame(height: 44)
                    }
                }
            }
            .padding(.vertical, 2)
            .help("“透明”不绘制底板，每个小组件保留自己的卡片。")

            ShelfBackgroundColorPicker(selection: $state.customDock.shelfColor,
                                       transparent: look.wrappedValue == .transparent)

            Picker(selection: $state.customDock.widgetColor) {
                Text("原色").tag(WidgetColorMode.original)
                Text("单色").tag(WidgetColorMode.monochrome)
            } label: {
                // 实际只给扩展栏上的小组件加 .saturation(0)（DockShelfView 的 TileContent），
                // 应用图标不变，说明照这个写。
                subtitled(tr("小组件单色"), tr("选单色时只把扩展栏上的小组件画成灰阶，应用图标保持原色。"))
            }
            .pickerStyle(.segmented)

            Toggle(isOn: $state.customDock.reduceTransparency) {
                subtitled(tr("降低透明度"),
                          tr("使用不透明的底板。系统设置 ▸ 辅助功能 ▸ 显示 中开启“降低透明度”时会自动生效。"))
            }

            if !state.customDock.followSystemDock {
                Toggle("放大指针下方的项目", isOn: $state.customDock.magnification)
            }
        }

        Section("行为") {
            Picker(selection: $state.customDock.overflow) {
                Text("横向滚动").tag(ShelfOverflow.scroll)
                Text("自动缩小").tag(ShelfOverflow.shrink)
            } label: {
                subtitled(tr("放不下时"),
                          tr("自动缩小会把扩展栏整体缩小到能放下为止，最小为所选大小的一半；仍放不下时再滚动。"))
            }
            .pickerStyle(.segmented)

            // While following, hiding comes from the Dock's own setting.
            if !state.customDock.followSystemDock && !state.customDock.floating {
                if state.setup == .customReplacement {
                    // 替换里打开它就是“替换并自动隐藏”，系统程序坞也跟着藏。
                    Toggle(isOn: $state.customDock.autoHide) {
                        subtitled(tr("隐藏，直到指针移到屏幕边缘"),
                                  tr("会让系统程序坞自动隐藏且不再弹出，退出码头时恢复。"))
                    }
                } else {
                    Toggle("隐藏，直到指针移到屏幕边缘", isOn: $state.customDock.autoHide)
                }
            }
            // Only means anything while something is hiding.
            if state.customDock.followSystemDock || state.customDock.autoHide {
                Toggle(isOn: $state.customDock.showHandleWhenHidden) {
                    subtitled(tr("隐藏时保留一条细边"), tr("便于看到它的位置。"))
                }
            }
            LabeledContent {
                HStack {
                    Slider(value: $state.customDock.edgeGap, in: 0...40, step: 1)
                    Text("\(Int(state.customDock.edgeGap.rounded())) pt")
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .frame(width: 44, alignment: .trailing)
                }
            } label: {
                subtitled(tr("距屏幕边缘"), tr("扩展栏与所在屏幕边缘之间的距离，设为 0 即贴边。"))
            }
            Toggle(isOn: $state.customDock.reserveSystemDockSpace) {
                subtitled(tr("为系统程序坞留出空间"),
                          tr("系统程序坞与扩展栏在同一边缘时，把扩展栏抬到程序坞之外。关闭后扩展栏会贴边并盖在系统程序坞上方。"))
            }
            Toggle(isOn: $state.customDock.hideWhenMacOSDockAppears) {
                subtitled(tr("为系统程序坞让位"),
                          tr("两者位于同一边缘时，移向其中一个会让另一个显露出来。"))
            }
            Toggle(isOn: $state.customDock.useAsDesktopWidget) {
                subtitled(tr("置于窗口之后"), tr("像桌面小组件一样停留在桌面上。"))
            }
            // 悬停扩展栏时外侧浮出布局名小标签，见 LayoutLabelWindow。
            Toggle(isOn: $state.customDock.showLayoutLabelOnHover) {
                subtitled(tr("悬停显示布局名"),
                          tr("指针停在扩展栏上时，在外侧浮出当前布局名和页码点，点点或两边的小箭头直接切换；切换布局时也会闪现一下。只有一个布局时不显示。"))
            }
            // 指针停在小组件上两指沿面板弹出方向滑开面板，见 PanelSwipe。
            Toggle(isOn: $state.customDock.swipeOpensPanels) {
                subtitled(tr("两指滑动打开面板"),
                          tr("指针停在小组件、分组或文件夹上时，用触控板两指朝面板弹出的方向滑一下就打开，反方向滑收起。卡片里能滚动的小组件（比如便签）不受影响，点按照旧。"))
            }
        }

        soundSection

        itemList
    }

    /// 码头所有音效：总开关和音量在最上面，管添加和移除小组件的声音，也管
    /// 提醒到点的声音。风格、音量和提醒音效只在总开关开着时显示；试听不看开关。
    private var soundSection: some View {
        Section {
            Toggle(isOn: $state.widgetSounds.enabled) {
                subtitled(tr("播放音效"),
                          tr("码头所有音效的总开关和音量：添加和移除小组件时的轻响，以及提醒到点时的提示音。添加和移除的声音在系统设置里关闭了“播放用户界面音效”时不会播放。"))
            }
            if state.widgetSounds.enabled {
                Picker("音效风格", selection: $state.widgetSounds.style) {
                    ForEach(WidgetSoundStyle.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .help("“码头”是码头自带的合成音效；“系统”使用这台 Mac 的程序坞音效，没有时改用系统提示音。")
                LabeledContent("音量") {
                    HStack {
                        Slider(value: $state.widgetSounds.volume, in: 0...1)
                        Text("\(Int((state.widgetSounds.volume * 100).rounded()))%")
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                            .frame(width: 44, alignment: .trailing)
                    }
                }
            }
            LabeledContent("添加和移除的声音") {
                Button("试听") {
                    WidgetSoundEffects.shared.preview(settings: state.widgetSounds)
                }
            }
            if state.widgetSounds.enabled {
                Toggle(isOn: $state.reminderSounds.enabled) {
                    subtitled(tr("提醒音效"),
                              tr("提醒事项、喝水、待办到点弹出时轻响一声，用上面的音量。勿扰或专注模式、屏幕共享时不响，几条一起到点只响一声。"))
                }
                if state.reminderSounds.enabled {
                    ForEach(ReminderSoundKind.toneKinds, id: \.self) { kind in
                        reminderToneRow(kind)
                    }
                }
            }
            // 到点弹出卡片不跟音效开关走：音效全关了也照样弹，只是不响。
            VStack(alignment: .leading, spacing: 6) {
                subtitled(tr("到点弹出卡片"),
                          tr("从刘海下方滑出一张卡片，带快捷动作；约 30 秒后自动收起（闹钟的陪它响完两分钟），指针停在上面时不收，按 Esc 关闭，点卡片打开对应的小组件面板。扩展栏隐藏、卡片不在当前布局时也会弹。关掉喝水时改回系统通知；关掉倒计时或闹钟时照样到点响，只是不弹卡片。"))
                // 两行：提醒类三个，计时类两个。
                ForEach([ReminderSoundKind.toneKinds, ReminderSoundKind.allCases.filter(\.isTimer)], id: \.self) { row in
                    HStack(spacing: 16) {
                        ForEach(row, id: \.self) { kind in
                            Toggle(kind.title, isOn: Binding(
                                get: { state.reminderPopups.enabled(kind) },
                                set: { state.reminderPopups.setEnabled($0, for: kind) }))
                                .toggleStyle(.checkbox)
                        }
                    }
                }
            }
        } header: {
            Text("音效")
        }
    }

    /// 一类提醒的音色：系统提示音或“不响”，旁边试听。
    private func reminderToneRow(_ kind: ReminderSoundKind) -> some View {
        let tone = Binding(
            get: { state.reminderSounds.tone(for: kind) },
            set: { state.reminderSounds.setTone($0, for: kind) })
        return VStack(alignment: .leading, spacing: 2) {
            LabeledContent(kind.title) {
                HStack {
                    Picker(kind.title, selection: tone) {
                        ForEach(ReminderTone.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                    .labelsHidden()
                    .fixedSize()
                    Button("试听") {
                        ReminderSoundPlayer.shared.preview(tone.wrappedValue, volume: state.widgetSounds.gain)
                    }
                    .disabled(tone.wrappedValue == .off)
                }
            }
            if kind == .todo {
                Text(tr("在快速待办面板里给一条设上提醒时间，到点就用这个音色。"))
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
            }
        }
    }

    /// Whether the shelf runs top to bottom, for the running apps' labels
    /// (最上边 rather than 最左边). Judged by the shelf's own edge setting;
    /// while it follows the Dock the edge is not known here, and the
    /// horizontal words are the more common case.
    private var runningAppsVertical: Bool {
        !state.customDock.followSystemDock && state.customDock.position.isVertical
    }

    /// A control's label with one line of explanation under it, the way
    /// System Settings does it, in place of a tooltip nobody hovers for.
    private func exportDiagnostics() {
        exportingDiagnostics = true
        diagnosticsNote = nil
        let snapshot = state
        Task { @MainActor in
            defer { exportingDiagnostics = false }
            do {
                if try await DiagnosticsExporter.run(state: snapshot) != nil {
                    diagnosticsNote = tr("已导出，可以把这个文件发给开发者。")
                }
            } catch {
                DockLog.error(.diagnostics, "export failed: \(error)")
                diagnosticsNote = tr("导出失败，请稍后再试。")
            }
        }
    }

    private func subtitled(_ title: String, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
            Text(detail)
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
        }
    }

    private var look: Binding<ShelfLook> {
        Binding(
            get: { ShelfLook(state.customDock) },
            set: { option in
                guard ShelfLook(state.customDock) != option else { return }
                var dock = state.customDock
                option.apply(to: &dock)
                state.customDock = dock
            })
    }

    // MARK: - Widgets

    /// Whether any widget on the active shelf is a Focus Timer.
    private var hasFocusTimer: Bool {
        guard let id = state.customDock.profileID,
              let profile = state.profiles.first(where: { $0.id == id })
        else { return false }
        return profile.items.contains { $0.widget?.kind == .timer }
    }

    /// A minute count that shows the number it is set to.
    private func minutes(_ title: String, _ value: Binding<Int>,
                         in range: ClosedRange<Int>) -> some View {
        Stepper(value: value, in: range) {
            LabeledContent(title) { Text(tr("\(value.wrappedValue) 分钟")) }
        }
    }

    /// What is actually on the shelf, in order.
    ///
    /// Everything about the shelf's contents used to be a toggle: whether to
    /// show running apps, whether to mirror the Dock's. The list itself was
    /// only visible on the shelf, and only editable by dragging on it, so
    /// there was no way to see what was pinned without going and looking, and
    /// no way to remove something you could not reach.
    ///
    /// 11-03 起这里也能排序：上下拖动行，或右键上移、下移、移到最前最后，
    /// 和在扩展栏上拖动写的是同一份项目顺序。
    @ViewBuilder private var itemList: some View {
        let items = activeItems
        Section {
            // What the shelf holds, beside the list of what it holds.
            Toggle("仅小组件", isOn: $state.customDock.widgetsOnly)
            // Both add apps, so neither is a question a widgets-only shelf
            // is asking.
            if !state.customDock.widgetsOnly {
                // Five places rather than a switch: the running apps can lead
                // the row, sit either side of the pinned apps, or trail it.
                // A menu, not segments: five labels do not fit beside the
                // title in English.
                Picker(selection: $state.customDock.runningApps) {
                    ForEach(RunningAppsPlacement.allCases, id: \.self) { placement in
                        Text(placement.label(vertical: runningAppsVertical)).tag(placement)
                    }
                } label: {
                    subtitled(tr("正在运行的应用"),
                              tr("打开了但没固定的 App 运行时出现在扩展栏，和固定的分开。选择它们放在哪，或者关掉。"))
                }
                // 点文件夹格子：扩展栏上方弹出小窗浏览，或者照旧交给访达。
                Picker(selection: $state.customDock.folderClick) {
                    ForEach(FolderClickAction.allCases, id: \.self) { action in
                        Text(action.label).tag(action)
                    }
                } label: {
                    subtitled(tr("点文件夹时"),
                              tr("小窗里可以搜索、排序、进子文件夹、快速查看，点文件直接打开。废纸篓不受影响。"))
                }
                // 悬停正在运行的 App 弹窗口预览（Pro），默认关。
                WindowPreviewSettingRow(enabled: $state.customDock.hoverWindowPreview)
                // 动态图标：小熊猫访达、Chrome 加载时图标转、ChatGPT/Codex 额度水位，默认关。
                LiveIconsSettingRow()
                Toggle("显示废纸篓", isOn: $state.customDock.showTrash)
                if state.customDock.showTrash {
                    Toggle("废纸篓图标上显示苍蝇", isOn: $state.customDock.showTrashFlies)
                    if state.customDock.showTrashFlies {
                        Picker("苍蝇出现的大小", selection: $state.customDock.trashFliesThreshold) {
                            ForEach(TrashFlies.thresholds.indices, id: \.self) { index in
                                Text(TrashFlies.thresholds[index].label)
                                    .tag(TrashFlies.thresholds[index].value)
                            }
                        }
                    }
                }
            }
            // Rearranging a mirrored app takes the list over, which is right,
            // but there has to be a way to give it back.
            if adoptedApps {
                LabeledContent {
                    Button("重新同步", action: onResumeMirroringApps)
                } label: {
                    subtitled(tr("应用"), tr("使用你自己的排序，不再跟随程序坞的变化。"))
                }
            }

            if items.isEmpty {
                Label("扩展栏上还没有任何项目。", systemImage: "tray")
                    .foregroundStyle(.secondary)
            } else {
                ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                    HStack(spacing: 9) {
                        Image(systemName: "line.3.horizontal")
                            .font(.system(size: 13))
                            .foregroundStyle(.tertiary)
                            .frame(width: 16)
                            .help("拖动排序")
                        ShelfItemSummary(item: item).equatable()
                        Button {
                            remove(item.id)
                        } label: {
                            Image(systemName: "minus.circle.fill")
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                        .help("从扩展栏移除")
                    }
                    .contentShape(Rectangle())
                    .overlay(alignment: dropEdge(for: item.id, in: items)) {
                        if dropTargetID == item.id, draggingID != item.id {
                            Capsule()
                                .fill(Color.accentColor)
                                .frame(height: 2)
                                .offset(y: dropEdge(for: item.id, in: items) == .top ? -6 : 6)
                        }
                    }
                    .draggable(item.id.uuidString) {
                        HStack(spacing: 8) {
                            settingsItemIcon(for: item).frame(width: 20, height: 20)
                            Text(item.displayName).lineLimit(1)
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(.regularMaterial, in: Capsule())
                        .onAppear { draggingID = item.id }
                    }
                    .dropDestination(for: String.self) { payload, _ in
                        defer { dropTargetID = nil; draggingID = nil }
                        guard let raw = payload.first, let moving = UUID(uuidString: raw),
                              moving != item.id else { return false }
                        onMoveItem(moving, item.id)
                        return true
                    } isTargeted: { inside in
                        if inside { dropTargetID = item.id }
                        else if dropTargetID == item.id { dropTargetID = nil }
                    }
                    .contextMenu {
                        Button("上移") { onStepItem(item.id, -1) }
                            .disabled(index == 0)
                        Button("下移") { onStepItem(item.id, 1) }
                            .disabled(index == items.count - 1)
                        Divider()
                        Button("移到最前") { onEdgeItem(item.id, true) }
                            .disabled(index == 0)
                        Button("移到最后") { onEdgeItem(item.id, false) }
                            .disabled(index == items.count - 1)
                    }
                }
            }
        } header: {
            Text("扩展栏上的项目")
        } footer: {
            Text("上下拖动列表里的项目即可调整顺序，右键可上移、下移；在扩展栏上直接拖动也行，点按末端的 + 可添加项目。")
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
        }
    }

    /// 插入线画在目标项的上沿还是下沿：被拖的那项原来在它上面，落下后排在它后面，线画在下沿。
    private func dropEdge(for target: UUID, in items: [DockItem]) -> Alignment {
        guard let moving = draggingID,
              let from = items.firstIndex(where: { $0.id == moving }),
              let to = items.firstIndex(where: { $0.id == target }) else { return .top }
        return from < to ? .bottom : .top
    }

    private var activeProfileIndex: Int? {
        guard let id = state.customDock.profileID else { return nil }
        return state.profiles.firstIndex { $0.id == id }
    }

    private var activeItems: [DockItem] {
        guard let index = activeProfileIndex else { return [] }
        return state.profiles[index].items
    }

    private func remove(_ id: UUID) {
        guard let index = activeProfileIndex else { return }
        let before = state.profiles[index].items
        withAnimation(.smooth(duration: 0.22)) {
            state.profiles[index].items.removeAll { $0.id == id }
        }
        WidgetSoundEffects.shared.shelfChanged(from: before, to: state.profiles[index].items,
                                               settings: state.widgetSounds)
    }

    private var widgets: some View {
        Form {
            WidgetSettingsSections(state: $state)

            // 沿边流光：AI 生成中、输入框聚焦、专注进行中的状态提示，所有小组件共用一个开关。
            EdgeBeamSettingsSection()

            // 钉在桌面：扩展栏卡片拖到桌面变成桌面卡片。
            DesktopPinSettingsSection(state: $state)

            // 桌面宠物：小熊猫贴在程序坞上沿，和电子宠物、喝水的角色放在同一页。
            DesktopPetSettingsSection(settings: $state.desktopPet)

            // Only when there is one to configure. These are settings for a
            // widget, and showing them to somebody whose shelf has no Focus
            // Timer on it is the same noise as any other control that does
            // nothing.
            if hasFocusTimer {
                Section {
                    // Every one of these showed a label and a pair of arrows
                    // and no number, so the only way to find out what the
                    // focus length was set to was to click an arrow and
                    // watch the tile change. A Stepper with a title draws
                    // the title, never the value; the value has to be put
                    // there. Same shape the per-widget number controls use.
                    minutes(tr("专注"), $state.timer.work, in: 1...180)
                    minutes(tr("休息"), $state.timer.rest, in: 1...60)
                    minutes(tr("长休息"), $state.timer.longBreak, in: 1...180)
                    Stepper(value: $state.timer.sessions, in: 1...12) {
                        LabeledContent("长休息前的专注次数") {
                            Text("\(state.timer.sessions)")
                        }
                    }
                    LabeledContent("颜色") { swatches }
                    Toggle("提醒", isOn: $state.timer.alerts)
                        .help("专注或休息结束时响一声。")
                    // 吸收久坐提醒：休息环节卡片变绿提示起身，开着专注时久坐提醒让位。
                    Toggle("休息时提醒起身", isOn: $state.timer.standUp)
                        .help("休息时卡片变绿，提示站起来走走；专注计时开着时，久坐提醒不再另外提醒。")
                } header: {
                    Text("专注计时")
                } footer: {
                    Text("所有专注计时小组件共用这些设置，码头将它们视为同一个计时器。")
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                }
            }
        }
        .formStyle(.grouped)
    }

    private var swatches: some View {
        HStack(spacing: 10) {
            ForEach(PaletteColor.picker, id: \.self) { colour in
                Button {
                    state.timer.color = colour
                } label: {
                    Circle()
                        .fill(Color(hex: colour.hex))
                        .frame(width: 18, height: 18)
                        .overlay {
                            Circle()
                                .strokeBorder(.primary.opacity(state.timer.color == colour ? 0.7 : 0), lineWidth: 2)
                                .padding(-3)
                        }
                }
                .buttonStyle(.plain)
                .accessibilityLabel(docketColourName(colour.rawValue))
            }
        }
    }
}

// MARK: - Labels

private func title(_ value: AppAppearance) -> String {
    switch value {
    case .system: tr("跟随系统")
    case .light: tr("浅色")
    case .dark: tr("深色")
    }
}

private func title(_ value: DockSetup) -> String {
    switch value {
    case .macOSDockOnly: tr("系统程序坞")
    case .both: tr("程序坞和扩展栏")
    case .customReplacement: tr("仅扩展栏")
    }
}

private func detail(_ value: DockSetup) -> String {
    switch value {
    case .macOSDockOnly: tr("只使用系统程序坞，并可切换已存储的布局。")
    case .both: tr("系统程序坞放应用，另一侧边缘放一条小组件扩展栏。")
    case .customReplacement: tr("用一条扩展栏同时放应用和小组件，系统程序坞保持隐藏。")
    }
}

private func title(_ value: DockPosition) -> String {
    switch value {
    case .left: tr("左侧")
    case .top: tr("顶部")
    case .bottom: tr("底部")
    case .right: tr("右侧")
    }
}

private func iconStyleTitle(_ value: MenuBarIconStyle) -> String {
    switch value {
    case .head: tr("小熊猫头像")
    case .shelf: tr("趴在扩展栏上")
    case .badge: tr("方框徽章")
    }
}

private func title(_ value: MenuBarLabelMode) -> String {
    switch value {
    case .none: tr("不显示")
    case .native: tr("系统程序坞布局")
    case .custom: tr("扩展栏布局")
    case .both: tr("两种布局")
    }
}

private extension NSScreen {
    /// `CGDirectDisplayID` for this screen, which is what `displayID` stores.
    var docketDisplayID: UInt32? {
        deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? UInt32
    }
}


// MARK: - Pieces

/// A choice shown as a picture of its result, with its name under it.
///
@MainActor
private func settingsItemIcon(for item: DockItem) -> some View {
    settingsItemIcon(for: item, image: item.listIcon)
}

@MainActor
@ViewBuilder private func settingsItemIcon(for item: DockItem, image: NSImage?) -> some View {
    if let image {
        Image(nsImage: image).resizable().interpolation(.high)
    } else {
        Image(systemName: item.listSymbol)
            .font(.system(size: 13))
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// 行内名称和图标可能解析文件书签。选择外观、位置时保持内容不变，拖放操作留在外层。
private struct ShelfItemSummary: View, Equatable {
    let item: DockItem

    @State private var resolved: (reference: FileRef, url: URL?)?

    nonisolated static func == (lhs: Self, rhs: Self) -> Bool { lhs.item == rhs.item }

    var body: some View {
        let reference = item.fileRef
        let ready = resolved?.reference == reference
        // 先按已有路径画名称。书签可指向慢速磁盘，校验后图标与名称共用一次解析结果。
        let url = ready ? resolved?.url : reference?.url
        return HStack(spacing: 9) {
            settingsItemIcon(for: item, image: ready ? item.listImage(resolved: url) : nil)
                .frame(width: 20, height: 20)
            Text(item.listName(resolved: url)).lineLimit(1)
            Spacer(minLength: 8)
            Text(item.kindName)
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
        }
        .task(id: reference) {
            guard let reference, !Task.isCancelled else { return }
            let location = await Task.detached(priority: .utility) { reference.resolve() }.value
            guard !Task.isCancelled else { return }
            resolved = (reference, location)
        }
    }
}

/// Used wherever the options differ in how something looks. A segmented
/// control of three words asks you to imagine each one; a picture shows it.
private struct ChoiceCard<Picture: View>: View {
    let title: String
    var caption: String?
    let selected: Bool
    let action: () -> Void
    @ViewBuilder let picture: () -> Picture
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 8) {
                picture()
                    .frame(maxWidth: .infinity)
                    .clipShape(.rect(cornerRadius: 6))
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(size: 13, weight: .semibold))
                    if let caption {
                        Text(caption)
                            .font(.system(size: 13))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .padding(caption == nil ? 8 : 10)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(.quaternary.opacity(0.35), in: .rect(cornerRadius: 10))
            .overlay {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(selected ? Color.accentColor : .primary.opacity(0.08),
                                  lineWidth: selected ? 2 : 1)
                    .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: selected)
            }
            .contentShape(.rect(cornerRadius: 10))
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
    }
}

/// A screen with the shelf along one edge.
private struct EdgeSketch: View {
    let edge: DockPosition

    var body: some View {
        let vertical = edge.isVertical
        RoundedRectangle(cornerRadius: 6, style: .continuous)
            .fill(.primary.opacity(0.06))
            .overlay(alignment: .top) {
                // A hint of the menu bar on the top card, so it reads as the
                // shelf hanging under the menu bar rather than replacing it.
                if edge == .top {
                    Rectangle()
                        .fill(.primary.opacity(0.12))
                        .frame(height: 3)
                }
            }
            .overlay(alignment: alignment) {
                RoundedRectangle(cornerRadius: 3)
                    .fill(Color.accentColor.opacity(0.85))
                    .frame(width: vertical ? 6 : 44, height: vertical ? 26 : 6)
                    .padding(4)
                    .padding(.top, edge == .top ? 3 : 0)
            }
    }

    private var alignment: Alignment {
        switch edge {
        case .left: .leading
        case .top: .top
        case .bottom: .bottom
        case .right: .trailing
        }
    }
}

/// The shelf's material, for real, over a scrap of colour.
private struct MaterialSample: View, Equatable {
    let look: ShelfLook

    var body: some View {
        ZStack {
            LinearGradient(colors: [.orange, .pink, .indigo],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            // Something behind the shelf for the material to act on.
            Circle().fill(.yellow.opacity(0.9)).frame(width: 22).offset(x: -18, y: 6)
            slab
        }
    }

    private var ink: Color {
        switch look.forcedAppearance {
        case .light?: .black.opacity(0.55)
        default: .white.opacity(0.9)
        }
    }

    @ViewBuilder private var slab: some View {
        let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
        let tiles = HStack(spacing: 4) {
            ForEach(0..<3, id: \.self) { _ in
                RoundedRectangle(cornerRadius: 3).fill(ink).frame(width: 12, height: 12)
            }
        }
        .padding(6)
        switch look {
        case .frosted: tiles.background(.regularMaterial, in: shape)
        case .glass: tiles.glassEffect(.regular, in: shape)
        case .clearGlass: tiles.glassEffect(.clear, in: shape)
        case .lightGlass: tiles.glassEffect(MaterialBackground.glassValue(.regular, tint: .light), in: shape)
        case .darkGlass: tiles.glassEffect(MaterialBackground.glassValue(.regular, tint: .dark), in: shape)
        case .white:
            tiles.background(Color(hex: "#F6F6F6"), in: shape)
                .overlay { shape.strokeBorder(.black.opacity(0.1), lineWidth: 1) }
        case .black:
            tiles.background(Color(hex: "#161616"), in: shape)
                .overlay { shape.strokeBorder(.white.opacity(0.12), lineWidth: 1) }
        case .transparent: tiles
        }
    }
}

/// A window in each appearance, and System as both at once.
private struct AppearanceSketch: View {
    let appearance: AppAppearance

    var body: some View {
        switch appearance {
        case .light: window(dark: false)
        case .dark: window(dark: true)
        case .system:
            HStack(spacing: 0) {
                window(dark: false)
                window(dark: true)
            }
        }
    }

    private func window(dark: Bool) -> some View {
        ZStack(alignment: .topLeading) {
            Rectangle().fill(dark ? Color(white: 0.16) : Color(white: 0.93))
            VStack(alignment: .leading, spacing: 4) {
                RoundedRectangle(cornerRadius: 2)
                    .fill(dark ? Color(white: 0.35) : Color(white: 0.75))
                    .frame(width: 34, height: 5)
                RoundedRectangle(cornerRadius: 2)
                    .fill(Color.accentColor)
                    .frame(width: 22, height: 5)
            }
            .padding(8)
        }
    }
}

/// A thumbnail of the screen: Apple's Dock in grey along the bottom, the
/// shelf in the accent colour wherever it goes.
private struct SetupSketch: View {
    let setup: DockSetup

    var body: some View {
        RoundedRectangle(cornerRadius: 6, style: .continuous)
            .fill(.primary.opacity(0.06))
            .overlay(alignment: .bottom) {
                if setup != .customReplacement {
                    bar(tiles: 5, colour: .primary.opacity(0.35))
                        .padding(.bottom, 5)
                }
            }
            .overlay(alignment: setup == .both ? .trailing : .bottom) {
                if setup != .macOSDockOnly {
                    // Beside Apple's Dock it takes a free edge, which is what
                    // the shelf does rather than stack on the Dock's.
                    shelf(vertical: setup == .both)
                        .padding(setup == .both ? .trailing : .bottom, 5)
                }
            }
    }

    private func bar(tiles: Int, colour: Color) -> some View {
        HStack(spacing: 2.5) {
            ForEach(0..<tiles, id: \.self) { _ in
                RoundedRectangle(cornerRadius: 1.5).fill(colour).frame(width: 6, height: 6)
            }
        }
        .padding(3)
        .background(.primary.opacity(0.1), in: .rect(cornerRadius: 3.5))
    }

    /// Apps and one wide widget, so it reads as the shelf and not a second
    /// Dock.
    private func shelf(vertical: Bool) -> some View {
        let tile = RoundedRectangle(cornerRadius: 1.5).fill(Color.accentColor.opacity(0.85))
        let layout = vertical
            ? AnyLayout(VStackLayout(spacing: 2.5)) : AnyLayout(HStackLayout(spacing: 2.5))
        return layout {
            tile.frame(width: vertical ? 6 : 14, height: vertical ? 14 : 6)
            tile.frame(width: 6, height: 6)
            tile.frame(width: 6, height: 6)
        }
        .padding(3)
        .background(Color.accentColor.opacity(0.18), in: .rect(cornerRadius: 3.5))
    }
}

/// A saved layout: click to use it, type to rename it.
private struct LayoutRow<Preview: View>: View {
    @Binding var name: String
    let editable: Bool
    let active: Bool
    let onUse: () -> Void
    var onDuplicate: (() -> Void)?
    var onDelete: (() -> Void)?
    @ViewBuilder var preview: () -> Preview

    /// Renaming is asked for, not always on. An always-live field took focus
    /// when the pane opened and showed the first name selected, as if it was
    /// about to be typed over.
    @State private var renaming = false
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 8) {
            Button(action: onUse) {
                Image(systemName: active ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(active ? Color.accentColor : .secondary)
                    .imageScale(.large)
            }
            .buttonStyle(.plain)
            .help(active ? tr("使用中") : tr("使用此布局"))
            .accessibilityLabel(active ? tr("使用中") : tr("使用“\(name)”"))

            if renaming {
                // Unlabelled and leading: inside a form a titled field draws
                // its title as a row label and pushes the name to the far
                // edge, so every row read "Name ... Everyday".
                TextField("名称", text: $name)
                    .textFieldStyle(.plain)
                    .labelsHidden()
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .focused($focused)
                    .onSubmit { renaming = false }
                    .onChange(of: focused) { _, now in if !now { renaming = false } }
                    .onAppear { focused = true }
            } else if editable {
                Text(name)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(.rect)
                    .onTapGesture(count: 2) { renaming = true }
                    .onTapGesture(perform: onUse)
            } else {
                Text(name)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(.rect)
                    .onTapGesture(perform: onUse)
            }

            preview()

            if onDuplicate != nil || onDelete != nil {
                Menu {
                    if editable { Button("重命名") { renaming = true } }
                    if let onDuplicate { Button("复制", action: onDuplicate) }
                    if let onDelete { Button("删除", role: .destructive, action: onDelete) }
                } label: {
                    Image(systemName: "ellipsis")
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
            }
        }
    }
}

/// Records a layout's global shortcut: click, then press the combination.
///
/// A button that turns into a prompt, the way the shortcut fields in System
/// Settings behave, rather than a text field: a field would show characters
/// for the keys, and typing into it would be indistinguishable from naming
/// the layout.
struct ShortcutRecorder: View {
    let combo: KeyCombo?
    let onChange: (KeyCombo?) -> Void

    @State private var recorder = ShortcutKeyRecorder()

    var body: some View {
        Button {
            if recorder.isRecording {
                recorder.stop()
            } else {
                recorder.start(onChange)
            }
        } label: {
            Text(title)
                .font(.system(size: 13))
                .monospacedDigit()
                .foregroundStyle(recorder.isRecording || combo != nil ? Color.primary : Color.secondary)
                .frame(minWidth: 72)
        }
        .controlSize(.small)
        .help(recorder.isRecording
              ? tr("按下组合键；按 Esc 取消，按删除键清除。")
              : tr("点按以录制切换到此布局的快捷键。"))
        .accessibilityLabel(Text(spokenTitle))
        // Leaving the pane mid-recording must not leave the hotkeys switched
        // off, or every layout shortcut would stay dead until a relaunch.
        .onDisappear { recorder.stop() }
    }

    private var spokenTitle: String {
        guard let combo else { return tr("录制快捷键") }
        return tr("快捷键 ") + combo.displayString
    }

    private var title: String {
        if recorder.isRecording {
            return recorder.rejected ? tr("须含 ⌃⌥⌘") : tr("请按快捷键…")
        }
        return combo?.displayString ?? tr("录制快捷键")
    }
}

/// The key monitor behind `ShortcutRecorder`.
///
/// A class because the monitor is a token that has to be removed later, and
/// a view's state cannot hold a closure that outlives the view safely.
@MainActor
@Observable
final class ShortcutKeyRecorder {
    private(set) var isRecording = false
    /// The last press lacked a required modifier, so the prompt says why
    /// nothing happened.
    private(set) var rejected = false
    @ObservationIgnored private var monitor: Any?

    func start(_ commit: @escaping (KeyCombo?) -> Void) {
        stop()
        isRecording = true
        rejected = false
        HotKeyService.shared.suspend()
        AIHotKey.shared.suspend()
        TodoHotKey.shared.suspend()
        ShotHotKey.shared.suspend()
        MicMuteHotKey.shared.suspend()
        WindowSwitcherHotKey.shared.suspend()
        DesktopPetHotKey.shared.suspend()
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            self?.handle(event, commit)
            // Swallowed, or the key would also reach whatever has focus.
            return nil
        }
    }

    func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        guard isRecording else { return }
        isRecording = false
        rejected = false
        HotKeyService.shared.resume()
        AIHotKey.shared.resume()
        TodoHotKey.shared.resume()
        ShotHotKey.shared.resume()
        MicMuteHotKey.shared.resume()
        WindowSwitcherHotKey.shared.resume()
        DesktopPetHotKey.shared.resume()
    }

    private func handle(_ event: NSEvent, _ commit: (KeyCombo?) -> Void) {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let bare = flags.intersection([.control, .option, .shift, .command]).isEmpty
        let code = UInt32(event.keyCode)

        if bare, code == KeyCombo.Key.escape {
            stop()
            return
        }
        if bare, code == KeyCombo.Key.delete || code == KeyCombo.Key.forwardDelete {
            commit(nil)
            stop()
            return
        }

        let combo = KeyCombo(keyCode: code,
                             modifiers: KeyCombo.modifiers(control: flags.contains(.control),
                                                           option: flags.contains(.option),
                                                           shift: flags.contains(.shift),
                                                           command: flags.contains(.command)))
        guard combo.hasRequiredModifier else {
            rejected = true
            NSSound.beep()
            return
        }
        commit(combo)
        stop()
    }
}

/// Pro 专属配色: swatches that tint the plate, locked until the sponsor
/// window's thank-you button has been pressed on this Mac.
/// 设置 ▸ 扩展栏 ▸ 外观 ▸ 扩展栏背景颜色（Pro）：无、跟随小组件默认外观、六色。
/// 只染整条扩展栏的底板；小组件的颜色在 设置 ▸ 通用 ▸ 小组件默认外观 和各小组件里。
/// 存储和旧值兼容见 Core `ShelfColorChoice`。
private struct ShelfBackgroundColorPicker: View {
    @Binding var selection: String
    /// 底板选了“透明”：没有底板可染，提示一行。
    var transparent: Bool
    @AppStorage(Supporter.key) private var supporter = false
    @AppStorage(ProAccess.licenseKey) private var licenseUnlocked = false
    private var unlocked: Bool { supporter || licenseUnlocked }

    private var current: ShelfColorChoice { ShelfColorChoice(raw: selection) }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text("扩展栏背景颜色")
                Text(verbatim: "· " + current.statusTitle)
                    .foregroundStyle(.secondary)
                ProBadge()
                Spacer()
                if !unlocked {
                    Button("解锁码头 Pro…") { PaywallWindow.shared.show() }
                        .controlSize(.small)
                }
            }
            Text("仅改变整条扩展栏的背景底板，不影响小组件和应用图标的颜色。")
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 10) {
                swatch(.plain)
                swatch(.followWidgets)
                ForEach(ShelfColor.allCases) { swatch(.color($0)) }
            }
            .disabled(!unlocked)
            .opacity(unlocked ? 1 : 0.45)
            if transparent {
                Text("当前使用透明底板，背景颜色不会显示。")
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
            }
        }
    }

    /// 跟随时的色块：和 DockShelfView 给底板取的颜色同一个解析。
    private func fill(_ choice: ShelfColorChoice) -> Color {
        switch choice.resolved(global: WidgetLook.shared.config) {
        case .hex(let hex)?: Color(hex: hex)
        case .systemAccent?: Color(nsColor: .controlAccentColor)
        case nil: Color.secondary.opacity(0.15)
        }
    }

    private func title(_ choice: ShelfColorChoice) -> String {
        switch choice {
        case .plain: tr("无")
        case .followWidgets: tr("跟随小组件默认外观")
        case .color(let color): color.title
        }
    }

    private func swatch(_ choice: ShelfColorChoice) -> some View {
        let chosen = current == choice
        return Button {
            guard current != choice else { return }
            selection = choice.raw
        } label: {
            ZStack {
                Circle()
                    .fill(fill(choice))
                    .frame(width: 26, height: 26)
                switch choice {
                case .plain:
                    Image(systemName: "nosign")
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                case .followWidgets:
                    Image(systemName: "link")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.white)
                        .shadow(color: .black.opacity(0.35), radius: 1)
                case .color:
                    EmptyView()
                }
                Circle()
                    .strokeBorder(Color.accentColor, lineWidth: 2)
                    .frame(width: 32, height: 32)
                    .opacity(chosen ? 1 : 0)
            }
            .frame(width: 34, height: 34)
            .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .help(title(choice))
        .accessibilityLabel(choice == .plain ? tr("无配色") : title(choice))
    }
}
