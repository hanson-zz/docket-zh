import CoreGraphics
import Foundation

// MARK: - 设置

/// ⌥Tab 按窗口切换（免费功能）的设置，在设置 ▸ 快捷键 ▸ 窗口切换。
///
/// 快捷键默认 ⌥Tab。清空后存成显式的 null，和“从来没设过”（读成默认 ⌥Tab）分开，
/// 所以编码时 nil 也要写出来。
public struct WindowSwitcherSettings: Codable, Hashable, Sendable {
    /// ⌥Tab：Tab 的键码 48，加 Option。
    public static let defaultHotKey = KeyCombo(keyCode: 48, modifiers: KeyCombo.Modifier.option)

    public var hotKey: KeyCombo? = WindowSwitcherSettings.defaultHotKey
    /// 只列当前桌面的窗口（最小化的窗口拿不到桌面时照样列出）。默认关。
    public var currentDesktopOnly = false
    /// 同一个 App 的窗口挨在一起，App 之间按最近使用排。默认关。
    public var groupByApp = false
    /// 也列已最小化的窗口和已隐藏 App 的窗口。默认开。
    public var includeMinimized = true
    /// 用 ⌘Tab 打开切换器：关掉系统的 ⌘Tab、⌘⇧Tab，由码头接管。和上面的快捷键共存。
    /// 默认关；旧数据没有这个键时读成关。
    public var commandTab = false
    /// 移动选中时在窗口原来的位置显示一张全尺寸预览。默认开。
    public var largePreview = true
    /// 卡片样式：缩略图（默认）、图标、标题列表。
    public var style: WindowSwitcherStyle = .thumbnails

    /// ⌘Tab：打开，选中上一个窗口。
    public static let commandTabHotKey = KeyCombo(keyCode: 48, modifiers: KeyCombo.Modifier.command)
    /// ⌘⇧Tab：打开，选中最后一个。
    public static let commandShiftTabHotKey = KeyCombo(keyCode: 48,
                                                       modifiers: KeyCombo.Modifier.command | KeyCombo.Modifier.shift)

    public init(hotKey: KeyCombo? = WindowSwitcherSettings.defaultHotKey, currentDesktopOnly: Bool = false,
                groupByApp: Bool = false, includeMinimized: Bool = true, commandTab: Bool = false,
                largePreview: Bool = true, style: WindowSwitcherStyle = .thumbnails) {
        self.hotKey = hotKey
        self.currentDesktopOnly = currentDesktopOnly
        self.groupByApp = groupByApp
        self.includeMinimized = includeMinimized
        self.commandTab = commandTab
        self.largePreview = largePreview
        self.style = style
    }

    private enum CodingKeys: String, CodingKey {
        case hotKey, currentDesktopOnly, groupByApp, includeMinimized, commandTab, largePreview, style
    }

    /// 少了键用默认值；快捷键键在但是 null 表示用户清空了；读不懂的快捷键当默认。
    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        if c.contains(.hotKey) {
            if (try? c.decodeNil(forKey: .hotKey)) == true {
                hotKey = nil
            } else {
                hotKey = (try? c.decode(KeyCombo.self, forKey: .hotKey)) ?? Self.defaultHotKey
            }
        } else {
            hotKey = Self.defaultHotKey
        }
        currentDesktopOnly = (try? c.decodeIfPresent(Bool.self, forKey: .currentDesktopOnly)) ?? false
        groupByApp = (try? c.decodeIfPresent(Bool.self, forKey: .groupByApp)) ?? false
        includeMinimized = (try? c.decodeIfPresent(Bool.self, forKey: .includeMinimized)) ?? true
        commandTab = (try? c.decodeIfPresent(Bool.self, forKey: .commandTab)) ?? false
        largePreview = (try? c.decodeIfPresent(Bool.self, forKey: .largePreview)) ?? true
        style = (try? c.decodeIfPresent(WindowSwitcherStyle.self, forKey: .style)) ?? .thumbnails
    }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        if let hotKey { try c.encode(hotKey, forKey: .hotKey) } else { try c.encodeNil(forKey: .hotKey) }
        try c.encode(currentDesktopOnly, forKey: .currentDesktopOnly)
        try c.encode(groupByApp, forKey: .groupByApp)
        try c.encode(includeMinimized, forKey: .includeMinimized)
        try c.encode(commandTab, forKey: .commandTab)
        try c.encode(largePreview, forKey: .largePreview)
        try c.encode(style, forKey: .style)
    }

    /// 真正要注册的快捷键：没设、缺 ⌃⌥⌘ 的不注册。
    public var registrableHotKey: KeyCombo? {
        hotKey.flatMap { $0.hasRequiredModifier ? $0 : nil }
    }

    /// 这会儿要不要接管系统的 ⌘Tab：开关打开并且有辅助功能权限。没权限时保持系统 ⌘Tab。
    public func takesOverCommandTab(trusted: Bool) -> Bool {
        commandTab && trusted
    }

    /// 要注册的全部快捷键（没权限时一个也不注册）。接管 ⌘Tab 时加上 ⌘Tab、⌘⇧Tab；
    /// 自己录的快捷键正好也是其中一个时不重复。
    public func hotKeys(trusted: Bool) -> [KeyCombo] {
        guard trusted else { return [] }
        var list: [KeyCombo] = []
        if let combo = registrableHotKey { list.append(combo) }
        if takesOverCommandTab(trusted: trusted) {
            for combo in [Self.commandTabHotKey, Self.commandShiftTabHotKey] where !list.contains(combo) {
                list.append(combo)
            }
        }
        return list
    }

    /// 从这个快捷键打开时是不是倒着选（⌘⇧Tab 这类带 ⇧ 的 Tab）。
    public static func opensBackward(_ combo: KeyCombo) -> Bool {
        combo.keyCode == WindowSwitcher.Key.tab && combo.modifiers & KeyCombo.Modifier.shift != 0
    }
}

/// 切换器卡片的样式。读不懂的值（以后的新样式）读成缩略图。
public enum WindowSwitcherStyle: String, Codable, CaseIterable, Hashable, Sendable {
    /// 窗口缩略图加图标和标题一行（原来的样子）。
    case thumbnails
    /// 只有大 App 图标，下面一行窗口标题。
    case icons
    /// 紧凑的竖向列表：小图标、窗口标题、App 名。
    case list

    public init(from decoder: any Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = Self(rawValue: raw) ?? .thumbnails
    }

    public var title: String {
        switch self {
        case .thumbnails: tr("缩略图")
        case .icons: tr("图标")
        case .list: tr("标题列表")
        }
    }

    /// 这个样式要不要截窗口缩略图。
    public var showsThumbnails: Bool { self == .thumbnails }
}

/// 选中窗口的全尺寸预览：显不显示、放在哪、截多大。
public enum WindowSwitcherPreview {
    /// 选中变化后等多久再出预览，快速连按时不闪。
    public static let delay: Double = 0.15
    /// 截图最长边最多多少像素。
    public static let maxPixels: CGFloat = 3200

    /// 只给当前桌面上、没最小化、App 没隐藏的窗口显示；开关关掉或没屏幕录制权限时都不显示。
    public static func shows(_ entry: WindowSwitcher.Entry, enabled: Bool, canCapture: Bool) -> Bool {
        guard enabled, canCapture, !entry.dimmed else { return false }
        return entry.desktop == .current
    }

    /// AX 读到的窗口位置（左上角为原点）换成 AppKit 屏幕坐标（左下角为原点，主屏高度为准）。
    public static func appKitFrame(_ axFrame: CGRect, primaryHeight: CGFloat) -> CGRect {
        CGRect(x: axFrame.minX, y: primaryHeight - axFrame.maxY, width: axFrame.width, height: axFrame.height)
    }

    /// 全尺寸截图的像素：窗口大小乘屏幕倍数，最长边不超过 `maxPixels`。
    public static func pixelSize(window: CGSize, scale: CGFloat) -> CGSize {
        let s = max(1, scale)
        let w = max(1, window.width * s)
        let h = max(1, window.height * s)
        let ratio = min(1, maxPixels / max(w, h))
        return CGSize(width: max(1, (w * ratio).rounded()), height: max(1, (h * ratio).rounded()))
    }
}

public enum WindowSwitcherHotKeyAdvice {
    /// 录到常见冲突时在设置里提醒一句，不拒收。
    public static func warning(for combo: KeyCombo?, others: [KeyCombo?] = []) -> String? {
        guard let combo else { return nil }
        typealias M = KeyCombo.Modifier
        if combo.keyCode == 48, combo.modifiers & M.command != 0,
           combo.modifiers & (M.option | M.control) == 0 {
            return tr("⌘Tab 是系统切换 App 的快捷键，建议换一个。")
        }
        if others.contains(where: { $0 == combo }) {
            return tr("和码头里另一个快捷键一样，只有一个会生效。")
        }
        return nil
    }
}

// MARK: - 列表

/// ⌥Tab 窗口切换器里能测的部分：排序、过滤、分组、搜索、选中移动、按键含义和布局。
/// 读窗口、截图、激活窗口在 App 里（`WindowCatalog`、`WindowSwitcherController`）。
public enum WindowSwitcher {

    /// 窗口在哪个桌面。拿不到桌面号时 `other(nil)`，卡片只标「其他桌面」。
    public enum Desktop: Equatable, Hashable, Sendable {
        case current
        case other(Int?)
    }

    /// 一个窗口，排序和搜索要的字段全是值。
    public struct Entry: Equatable, Identifiable, Sendable {
        /// 这次打开里唯一的编号。
        public var id: Int
        /// 跨多次打开认得出同一个窗口的键（系统窗口号，拿不到时进程加标题加位置）。
        public var key: String
        public var pid: Int32
        public var appName: String
        public var title: String
        /// 在当前桌面屏幕上从前往后的位置，0 是最前面那个窗口；不在屏幕上是 nil。
        public var zOrder: Int?
        /// App 最近被切到前台的先后，0 是最近。
        public var appRank: Int
        /// 在这个 App 自己的窗口列表里的位置（系统给的，一般最近用的在前）。
        public var windowIndex: Int
        public var minimized: Bool
        /// App 被隐藏（⌘H）。
        public var hidden: Bool
        public var desktop: Desktop

        public init(id: Int, key: String = "", pid: Int32 = 0, appName: String, title: String,
                    zOrder: Int? = nil, appRank: Int = 0, windowIndex: Int = 0,
                    minimized: Bool = false, hidden: Bool = false, desktop: Desktop = .current) {
            self.id = id
            self.key = key.isEmpty ? "\(id)" : key
            self.pid = pid
            self.appName = appName
            self.title = title
            self.zOrder = zOrder
            self.appRank = appRank
            self.windowIndex = windowIndex
            self.minimized = minimized
            self.hidden = hidden
            self.desktop = desktop
        }

        /// 已最小化或 App 已隐藏：卡片半透明。
        public var dimmed: Bool { minimized || hidden }
    }

    // MARK: 排序（最近使用）

    /// 按最近使用排：
    /// 1. 当前最前面的窗口；
    /// 2. `previous`：上次用切换器离开的那个窗口（只在最前面还是上次切过去的窗口时传），
    ///    这样连按两次 ⌥Tab 总能回到原处，哪怕它在别的桌面；
    /// 3. 当前桌面屏幕上的其他窗口，按前后（系统的叠放次序就是最近用的次序）；
    /// 4. 别的桌面上的窗口，按 App 最近用的先后，同一个 App 按它自己的先后；
    /// 5. 已最小化、已隐藏的，同样按 App 先后。
    public static func ordered(_ entries: [Entry], previous: String? = nil) -> [Entry] {
        func tier(_ e: Entry) -> Int {
            if e.dimmed { return 4 }
            if e.zOrder == 0 { return 0 }
            if let previous, e.key == previous { return 1 }
            if e.zOrder != nil { return 2 }
            return 3
        }
        return entries.enumerated().sorted { a, b in
            let x = a.element, y = b.element
            let tx = tier(x), ty = tier(y)
            if tx != ty { return tx < ty }
            if tx == 2, let zx = x.zOrder, let zy = y.zOrder, zx != zy { return zx < zy }
            if x.appRank != y.appRank { return x.appRank < y.appRank }
            if x.windowIndex != y.windowIndex { return x.windowIndex < y.windowIndex }
            return a.offset < b.offset
        }.map(\.element)
    }

    /// 按设置过滤：只显示当前桌面时去掉确定在别的桌面上的；不含最小化时去掉已最小化、已隐藏的。
    public static func filtered(_ entries: [Entry], settings: WindowSwitcherSettings) -> [Entry] {
        entries.filter { e in
            if !settings.includeMinimized, e.dimmed { return false }
            if settings.currentDesktopOnly, case .other = e.desktop { return false }
            return true
        }
    }

    /// 按 App 分组：App 按它排得最前的那个窗口的先后排，组内保持原来的先后。
    public static func grouped(_ entries: [Entry]) -> [Entry] {
        var firstSeen: [Int32: Int] = [:]
        for (i, e) in entries.enumerated() where firstSeen[e.pid] == nil { firstSeen[e.pid] = i }
        return entries.enumerated().sorted { a, b in
            let ga = firstSeen[a.element.pid] ?? 0, gb = firstSeen[b.element.pid] ?? 0
            if ga != gb { return ga < gb }
            return a.offset < b.offset
        }.map(\.element)
    }

    /// 排序、过滤、分组一步做完，给面板用。
    public static func arrange(_ entries: [Entry], settings: WindowSwitcherSettings,
                               previous: String? = nil) -> [Entry] {
        let list = filtered(ordered(entries, previous: previous), settings: settings)
        return settings.groupByApp ? grouped(list) : list
    }

    /// 窗口服务器列出的一个屏幕上的窗口（第 0 层），从前往后排。
    public struct StackWindow: Equatable, Sendable {
        public var id: UInt32
        public var pid: Int32
        public var size: CGSize
        public var alpha: Double

        public init(id: UInt32, pid: Int32, size: CGSize, alpha: Double = 1) {
            self.id = id
            self.pid = pid
            self.size = size
            self.alpha = alpha
        }
    }

    /// 窗口的前后位置，0 最前。只数切换器会列出来的窗口：属于 `pids` 里的 App（普通 App，
    /// 不含码头自己），看得见（不透明度大于 0），也不是太小的工具窗口。输入法候选框、
    /// 菜单栏小工具、码头自己的设置窗口这类也在第 0 层，以前会占掉 0 号，
    /// 结果当前窗口不算「最前」，⌘Tab 一按一松停在原窗口，切不到下一个。
    public static func stackOrder(_ windows: [StackWindow], pids: Set<Int32>) -> [UInt32: Int] {
        var out: [UInt32: Int] = [:]
        for w in windows where pids.contains(w.pid) && w.alpha > 0
            && w.size.width >= 40 && w.size.height >= 30 && out[w.id] == nil {
            out[w.id] = out.count
        }
        return out
    }

    /// 刚弹出时选中第二个（上一个用过的窗口），只有一个时选它。排第一的不是前台 App 的
    /// 当前窗口时（比如点了桌面，前台是没有窗口的访达）选第一个。
    public static func initialSelection(count: Int, firstIsFront: Bool = true, backward: Bool = false) -> Int {
        // ⌘⇧Tab 打开：选最后一个，和系统的 ⌘⇧Tab 一样。
        if backward { return max(count - 1, 0) }
        return count > 1 && firstIsFront ? 1 : 0
    }

    // MARK: 卡片文字

    /// 卡片底下那一行：「备忘录 · 周末采购清单」。没标题或标题就是 App 名时只写 App 名。
    public static func cardTitle(appName: String, title: String) -> String {
        let t = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.isEmpty || t == appName || t == tr("无标题窗口") { return appName }
        if appName.isEmpty { return t }
        return "\(appName) · \(t)"
    }

    /// 缩略图右上角的小角标，一张卡片最多一个：最小化优先，其次隐藏，再其次别的桌面。
    public enum Badge: Equatable, Sendable {
        case minimized
        case hidden
        case desktop(Int?)

        public var text: String {
            switch self {
            case .minimized: tr("已最小化")
            case .hidden: tr("已隐藏")
            case .desktop(let n?): tr("桌面 \(n)")
            case .desktop(nil): tr("其他桌面")
            }
        }
    }

    public static func badge(for e: Entry) -> Badge? {
        if e.minimized { return .minimized }
        if e.hidden { return .hidden }
        if case .other(let n) = e.desktop { return .desktop(n) }
        return nil
    }

    /// 顶上搜索框右边：「6 个窗口」。
    public static func countText(_ n: Int) -> String {
        tr("\(n) 个窗口")
    }

    // MARK: 选中移动

    /// 前后移动，到头环绕。
    public static func step(_ index: Int, by delta: Int, count: Int) -> Int {
        guard count > 0 else { return 0 }
        let i = ((index % count) + count) % count
        return (((i + delta) % count) + count) % count
    }

    /// 上下移动一行（按行从左到右排的网格）。目标格子不存在时：往下落到最后一个，
    /// 往上不动；只有一行时不动。
    public static func vertical(_ index: Int, rows delta: Int, columns: Int, count: Int) -> Int {
        guard count > 0, columns > 0 else { return 0 }
        let i = min(max(0, index), count - 1)
        let target = i + delta * columns
        if target >= 0, target < count { return target }
        if delta > 0, i / columns < (count - 1) / columns { return count - 1 }
        return i
    }

    // MARK: 按键

    /// 弹出期间一次按键的意思。
    public enum KeyAction: Equatable, Sendable {
        case next, previous, left, right, up, down
        case commit, cancel
        case closeWindow, minimizeWindow, quitApp
        /// 开始搜索但还没有字（按了 /）。
        case startSearch
        case type(String)
        case backspace
        /// 不认识的键：吞掉，什么也不做。
        case ignore
        /// 带 ⌘ 的组合：收起切换器，把按键交还给前台 App。
        case passThrough
    }

    /// 键码（ANSI 布局，按物理位置，和输入法无关）。
    public enum Key {
        public static let tab: UInt32 = 48
        public static let returnKey: UInt32 = 36
        public static let enter: UInt32 = 76
        public static let escape: UInt32 = 53
        public static let delete: UInt32 = 51
        public static let forwardDelete: UInt32 = 117
        public static let left: UInt32 = 123
        public static let right: UInt32 = 124
        public static let down: UInt32 = 125
        public static let up: UInt32 = 126
        public static let w: UInt32 = 13
        public static let m: UInt32 = 46
        public static let q: UInt32 = 12
        public static let slash: UInt32 = 44
        public static let space: UInt32 = 49
        /// ` 键（⌘` 切同一 App 的窗口，交还给系统）。
        public static let grave: UInt32 = 50
    }

    /// - Parameters:
    ///   - keyCode: 按下的键。
    ///   - characters: 不算修饰键时这个键打出的字（`charactersIgnoringModifiers`）。
    ///   - modifiers: Carbon 修饰键位（`KeyCombo.Modifier`）。
    ///   - triggerKey: 快捷键本身的键（默认 Tab），按它也是下一个。
    ///   - searching: 已经在搜索（打过字或按过 /）：W、M、Q 当字打进搜索框。
    ///   - holding: 快捷键要按住的修饰键（⌥Tab 是 ⌥，⌘Tab 是 ⌘）。按住它不算额外的组合：
    ///     ⌘Tab 打开时按着 ⌘ 按 W、M、Q 仍是关窗口、最小化、退出，不交给前台 App。
    public static func action(keyCode: UInt32, characters: String, modifiers: UInt32,
                              triggerKey: UInt32 = Key.tab, searching: Bool,
                              holding: UInt32 = 0) -> KeyAction {
        typealias M = KeyCombo.Modifier
        let shift = modifiers & M.shift != 0
        // ⌘` 一直交还给系统，切换器先收起。
        if keyCode == Key.grave, triggerKey != Key.grave, modifiers & M.command != 0 { return .passThrough }
        switch keyCode {
        case Key.escape: return .cancel
        case Key.returnKey, Key.enter: return .commit
        case Key.left: return .left
        case Key.right: return .right
        case Key.up: return .up
        case Key.down: return .down
        default: break
        }
        if keyCode == triggerKey || keyCode == Key.tab {
            return shift ? .previous : .next
        }
        if modifiers & ~holding & M.command != 0 { return .passThrough }
        if keyCode == Key.delete || keyCode == Key.forwardDelete {
            return searching ? .backspace : .ignore
        }
        if !searching {
            switch keyCode {
            case Key.w: return .closeWindow
            case Key.m: return .minimizeWindow
            case Key.q: return .quitApp
            case Key.slash: return .startSearch
            case Key.space: return .ignore
            default: break
            }
        }
        let text = characters.lowercased()
        guard text.count == 1, let ch = text.unicodeScalars.first,
              CharacterSet.alphanumerics.contains(ch) || (searching && (ch == " " || CharacterSet.punctuationCharacters.contains(ch)))
        else { return .ignore }
        return .type(text)
    }

    /// 快捷键的修饰键（不算 ⇧）有没有松开：任何一个松开就算，松开就切换。
    public static func released(trigger: UInt32, current: UInt32) -> Bool {
        typealias M = KeyCombo.Modifier
        let held = trigger & (M.control | M.option | M.command)
        guard held != 0 else { return true }
        return current & held != held
    }
}

// MARK: - 搜索

/// 搜索匹配：App 名和窗口标题，不分大小写，也认拼音全拼和首字母（「微信」打 wx 或 weixin）。
public enum WindowSwitcherSearch {

    /// 一个窗口的搜索索引。拼音只在第一次打字时算一次。
    public struct Index: Equatable, Sendable {
        public var app: String
        public var title: String
        public var appPinyin: String
        public var appInitials: String
        public var titlePinyin: String
        public var titleInitials: String

        public init(appName: String, title: String) {
            app = normalized(appName)
            self.title = normalized(title)
            let a = pinyin(appName)
            let t = pinyin(title)
            appPinyin = a.full
            appInitials = a.initials
            titlePinyin = t.full
            titleInitials = t.initials
        }
    }

    static func normalized(_ s: String) -> String {
        s.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
    }

    /// 全拼（去声调、去空格）和首字母。汉字用系统的汉字转拉丁字母；英文单词各取首字母。
    public static func pinyin(_ text: String) -> (full: String, initials: String) {
        guard text.unicodeScalars.contains(where: { (0x3400...0x9FFF).contains($0.value) }) else {
            let words = normalized(text).split(whereSeparator: { !$0.isLetter && !$0.isNumber })
            return (words.joined(), String(words.compactMap(\.first)))
        }
        let latin = (text.applyingTransform(.mandarinToLatin, reverse: false) ?? text)
        let plain = normalized(latin)
        let words = plain.split(whereSeparator: { !$0.isLetter && !$0.isNumber })
        return (words.joined(), String(words.compactMap(\.first)))
    }

    /// 匹配得多好，越小越靠前；不匹配是 nil。多个词用空格分开时每个词都要匹配。
    public static func score(_ query: String, _ index: Index) -> Int? {
        let tokens = normalized(query).split(separator: " ").map(String.init).filter { !$0.isEmpty }
        guard !tokens.isEmpty else { return 0 }
        var worst = 0
        for token in tokens {
            guard let s = tokenScore(token, index) else { return nil }
            worst = max(worst, s)
        }
        return worst
    }

    private static func tokenScore(_ q: String, _ i: Index) -> Int? {
        if i.app.hasPrefix(q) || i.title.hasPrefix(q) { return 0 }
        if i.appInitials.hasPrefix(q) || i.titleInitials.hasPrefix(q)
            || i.appPinyin.hasPrefix(q) || i.titlePinyin.hasPrefix(q) { return 1 }
        if wordStart(q, i.app) || wordStart(q, i.title) { return 2 }
        if i.app.contains(q) || i.title.contains(q) { return 3 }
        if i.appPinyin.contains(q) || i.titlePinyin.contains(q)
            || i.appInitials.contains(q) || i.titleInitials.contains(q) { return 4 }
        return nil
    }

    private static func wordStart(_ q: String, _ s: String) -> Bool {
        s.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).contains { $0.hasPrefix(q) }
    }

    /// 按匹配程度过滤并排序，同样程度的保持原来（最近使用）的先后。返回原列表里的位置。
    public static func filter(_ query: String, indexes: [Index]) -> [Int] {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return Array(indexes.indices) }
        let matches: [(offset: Int, score: Int)] = indexes.enumerated().compactMap { offset, index in
            guard let score = score(q, index) else { return nil }
            return (offset: offset, score: score)
        }
        let ordered = matches.sorted { lhs, rhs in
            lhs.score == rhs.score ? lhs.offset < rhs.offset : lhs.score < rhs.score
        }
        return ordered.map(\.offset)
    }
}

// MARK: - 布局

/// 面板和卡片的尺寸（pt）。照效果图 design/window-switcher.png：卡片 186 宽，缩略图 112 高，
/// 间距 14，左右内边距 26；窗口多时先换行，再缩小卡片，到上限后横向滚动。
public enum WindowSwitcherLayout {
    public static let cardWidth: CGFloat = 186
    public static let thumbnailHeight: CGFloat = 112
    /// 卡片里缩略图四周的留白。
    public static let cardInset: CGFloat = 10
    /// 图标加标题那一行。
    public static let captionHeight: CGFloat = 22
    public static let gap: CGFloat = 14
    public static let paddingX: CGFloat = 26
    public static let paddingTop: CGFloat = 22
    public static let searchHeight: CGFloat = 40
    public static let searchGap: CGFloat = 24
    public static let hintsGap: CGFloat = 18
    public static let hintsHeight: CGFloat = 22
    public static let paddingBottom: CGFloat = 20
    /// 选中时往上抬多少。
    public static let lift: CGFloat = 4
    /// 面板最窄，放得下搜索框和底部按键提示。
    public static let minPanelWidth: CGFloat = 600
    /// 面板最多占屏幕可见范围的比例。
    public static let maxWidthFraction: CGFloat = 0.9
    public static let maxHeightFraction: CGFloat = 0.82
    /// 最多几行，再多就缩小卡片，缩到最小后横向滚动。
    public static let maxRows = 3
    /// 依次试的缩放。
    public static let scales: [CGFloat] = [1, 0.9, 0.8, 0.72]

    /// 图标样式：卡片宽、图标框高、App 图标边长。
    public static let iconCardWidth: CGFloat = 140
    public static let iconBoxHeight: CGFloat = 84
    public static let iconSize: CGFloat = 72
    /// 标题列表样式：一行高、行间距、App 图标边长。宽度是面板最窄时的卡片区宽。
    public static let listRowHeight: CGFloat = 40
    public static let listGap: CGFloat = 4
    public static let listIconSize: CGFloat = 24
    public static var listRowWidth: CGFloat { minPanelWidth - 2 * paddingX }

    public struct Layout: Equatable, Sendable {
        public var style: WindowSwitcherStyle = .thumbnails
        public var scale: CGFloat
        /// 一行几张（滚动时是总列数）。
        public var columns: Int
        public var rows: Int
        /// 一屏露出几列。
        public var visibleColumns: Int
        public var scrolls: Bool
        public var cardSize: CGSize
        public var thumbnailSize: CGSize
        /// 卡片区露出部分的大小。
        public var gridSize: CGSize
        public var panelSize: CGSize
        /// 卡片之间的间距（标题列表是行间距）。
        public var gap: CGFloat = WindowSwitcherLayout.gap
    }

    /// 一张卡片（标题列表是一行）的大小。
    public static func cardSize(scale: CGFloat, style: WindowSwitcherStyle = .thumbnails) -> CGSize {
        switch style {
        case .thumbnails:
            let width = (cardWidth * scale).rounded()
            let thumb = (thumbnailHeight * scale).rounded()
            return CGSize(width: width, height: cardInset + thumb + cardInset + captionHeight + cardInset)
        case .icons:
            let width = (iconCardWidth * scale).rounded()
            let box = (iconBoxHeight * scale).rounded()
            return CGSize(width: width, height: cardInset + box + cardInset + captionHeight + cardInset)
        case .list:
            return CGSize(width: listRowWidth, height: listRowHeight)
        }
    }

    /// 卡片里图片框的大小：缩略图样式是缩略图，图标样式是放大图标的框，标题列表是小图标。
    public static func thumbnailSize(scale: CGFloat, style: WindowSwitcherStyle = .thumbnails) -> CGSize {
        switch style {
        case .thumbnails:
            return CGSize(width: (cardWidth * scale).rounded() - 2 * cardInset,
                          height: (thumbnailHeight * scale).rounded())
        case .icons:
            return CGSize(width: (iconCardWidth * scale).rounded() - 2 * cardInset,
                          height: (iconBoxHeight * scale).rounded())
        case .list:
            return CGSize(width: listIconSize, height: listIconSize)
        }
    }

    /// 卡片以外的高度：顶边、搜索框、间距、按键提示、底边。
    public static var chromeHeight: CGFloat {
        paddingTop + searchHeight + searchGap + hintsGap + hintsHeight + paddingBottom
    }

    /// - Parameters:
    ///   - count: 卡片数，0 时按一张卡片的高度留出空状态。
    ///   - visible: 所在屏幕可见范围的大小。
    public static func layout(count: Int, visible: CGSize, style: WindowSwitcherStyle = .thumbnails) -> Layout {
        if style == .list { return listLayout(count: count, visible: visible) }
        let n = max(1, count)
        let maxWidth = max(minPanelWidth, visible.width * maxWidthFraction)
        let maxGridHeight = max(cardSize(scale: scales.last ?? 1, style: style).height,
                                visible.height * maxHeightFraction - chromeHeight)

        func fitColumns(_ card: CGSize) -> Int {
            max(1, Int((maxWidth - 2 * paddingX + gap) / (card.width + gap)))
        }
        func rowsThatFit(_ card: CGSize) -> Int {
            max(1, min(maxRows, Int((maxGridHeight + gap) / (card.height + gap))))
        }

        for scale in scales {
            let card = cardSize(scale: scale, style: style)
            let columns = min(n, fitColumns(card))
            let rows = Int((Double(n) / Double(columns)).rounded(.up))
            if rows <= rowsThatFit(card) {
                return make(scale: scale, style: style, columns: columns, rows: rows, visibleColumns: columns,
                            scrolls: false, count: count)
            }
        }
        let scale = scales.last ?? 1
        let card = cardSize(scale: scale, style: style)
        let rows = rowsThatFit(card)
        let columns = Int((Double(n) / Double(rows)).rounded(.up))
        return make(scale: scale, style: style, columns: columns, rows: rows,
                    visibleColumns: min(columns, fitColumns(card)), scrolls: true, count: count)
    }

    private static func make(scale: CGFloat, style: WindowSwitcherStyle, columns: Int, rows: Int,
                             visibleColumns: Int, scrolls: Bool, count: Int) -> Layout {
        let card = cardSize(scale: scale, style: style)
        let gridWidth = CGFloat(visibleColumns) * card.width + CGFloat(max(0, visibleColumns - 1)) * gap
        let gridHeight = CGFloat(rows) * card.height + CGFloat(max(0, rows - 1)) * gap
        let panelWidth = max(minPanelWidth, gridWidth + 2 * paddingX)
        return Layout(style: style, scale: scale, columns: columns, rows: rows, visibleColumns: visibleColumns,
                      scrolls: scrolls, cardSize: card, thumbnailSize: thumbnailSize(scale: scale, style: style),
                      gridSize: CGSize(width: gridWidth, height: gridHeight),
                      panelSize: CGSize(width: panelWidth, height: gridHeight + chromeHeight))
    }

    /// 标题列表：一列，面板最窄宽度；放不下就竖向滚动，露出能放下的行数。
    /// `rows` 是总行数，`columns` 是 1，上下键一次一行。
    private static func listLayout(count: Int, visible: CGSize) -> Layout {
        let n = max(1, count)
        let maxGridHeight = max(listRowHeight, visible.height * maxHeightFraction - chromeHeight)
        let fit = max(1, Int((maxGridHeight + listGap) / (listRowHeight + listGap)))
        let shown = min(n, fit)
        let gridHeight = CGFloat(shown) * listRowHeight + CGFloat(max(0, shown - 1)) * listGap
        let card = cardSize(scale: 1, style: .list)
        return Layout(style: .list, scale: 1, columns: 1, rows: n, visibleColumns: 1, scrolls: n > fit,
                      cardSize: card, thumbnailSize: thumbnailSize(scale: 1, style: .list),
                      gridSize: CGSize(width: card.width, height: gridHeight),
                      panelSize: CGSize(width: minPanelWidth, height: gridHeight + chromeHeight),
                      gap: listGap)
    }

    /// 面板左下角（AppKit 屏幕坐标）：在可见范围里水平居中，竖直略偏上（上下留白 4:6）。
    public static func origin(size: CGSize, visible: CGRect) -> CGPoint {
        let x = visible.minX + ((visible.width - size.width) / 2).rounded()
        let free = max(0, visible.height - size.height)
        let y = visible.minY + (free * 0.6).rounded()
        return CGPoint(x: x, y: y)
    }

    /// 缩略图要截多大（像素）：窗口按比例铺满缩略图框（多出来的裁掉），再乘屏幕倍数。
    public static func captureSize(window: CGSize, box: CGSize, scale: CGFloat) -> CGSize {
        let s = max(1, scale)
        guard window.width > 0, window.height > 0 else {
            return CGSize(width: box.width * s, height: box.height * s)
        }
        let ratio = min(1, max(box.width / window.width, box.height / window.height))
        return CGSize(width: max(1, (window.width * ratio * s).rounded()),
                      height: max(1, (window.height * ratio * s).rounded()))
    }
}
