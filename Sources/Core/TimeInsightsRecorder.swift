import Foundation

/// 时间洞察的采集状态机：吃系统事件（前台切换、空闲秒数、锁屏休眠、暂停），吐出
/// 已经结束的 `ActivitySession`。不碰 AppKit，测试直接喂事件。
///
/// 规则：
/// - 同一时刻最多一段开着（`segment`），所以不会双计。
/// - 前台切换：旧的一段在这一刻结束，新的一段从这一刻开始。
/// - 空闲：距上次输入满门槛时，活跃段在「上次输入那一刻」结束（门槛那几分钟不算活跃），
///   接着开一段「前台停留」（`ActivitySource.idleForeground`）；有输入回来时，
///   停留段在回来那一刻结束，再开新的活跃段。
/// - 锁屏、休眠、屏保、显示器睡眠、切换用户、暂停、排除的 App、卡片没放：开着的段
///   立刻结束，期间什么都不开。
/// - 心跳：每次事件都把开着那段的 `lastSeen` 推到现在。两次事件隔得比 `heartbeatGap`
///   久（休眠了却没收到通知、进程被挂起），开着的段按上一次心跳结束，空档不算。
/// - 崩溃恢复：开着的段（带 `lastSeen`）由采集器定期存下来，下次启动用
///   `recover(_:now:)` 按 `lastSeen` 收尾，进程没在跑的那段时间不算。
public struct TimeInsightsRecorder: Sendable {

    public struct App: Equatable, Codable, Sendable {
        public var bundleID: String
        public var name: String
        public init(bundleID: String, name: String) {
            self.bundleID = bundleID
            self.name = name
        }
    }

    /// 不计时的原因。可以同时有好几个，全部解除才恢复。
    public enum Block: String, CaseIterable, Codable, Sendable {
        case asleep, displayOff, locked, screensaver, userSwitched, paused, notPlaced, storage
    }

    public enum Event: Equatable, Sendable {
        /// 前台换成了这个 App；nil 是没有前台 App（极少见）。
        case foreground(App?)
        /// 距上次键盘、鼠标、触控板输入的秒数。
        case idle(TimeInterval)
        case blocked(Block)
        case unblocked(Block)
        /// 定时心跳，什么都没变。
        case tick
    }

    /// 开着的一段，存盘用来崩溃恢复。
    public struct Open: Equatable, Codable, Sendable {
        public var id: String
        public var bundleID: String
        public var appName: String
        public var start: Date
        public var lastSeen: Date
        public var idle: Bool
        public var classification: TimeInsightsCategory
        /// 仅存储经脱敏且同意采集的窗口标题；旧存档默认 nil。
        public var windowTitle: String?
        public var domain: String?
        /// 短网站切片属于连续的应用活动，不应用切 App 的一秒过滤。
        var websitePartition: Bool?
        var precedingWebsiteSlices: [ActivitySession]?

        public init(id: String = UUID().uuidString, bundleID: String, appName: String, start: Date,
                    lastSeen: Date, idle: Bool, classification: TimeInsightsCategory,
                    windowTitle: String? = nil, domain: String? = nil, websitePartition: Bool? = nil) {
            self.id = id
            self.bundleID = bundleID
            self.appName = appName
            self.start = start
            self.lastSeen = lastSeen
            self.idle = idle
            self.classification = classification
            self.windowTitle = windowTitle
            self.domain = domain
            self.websitePartition = websitePartition
        }

        func closed(at end: Date) -> ActivitySession? {
            let finish = max(start, end)
            guard finish > start,
                  websitePartition == true || finish.timeIntervalSince(start) >= TimeInsightsRecorder.minimumLength
            else { return nil }
            return ActivitySession(id: id, start: start, end: finish, bundleID: bundleID, appName: appName,
                                   windowTitle: idle ? nil : windowTitle,
                                   domain: idle ? nil : domain,
                                   classification: classification,
                                   source: idle ? .idleForeground : (domain == nil ? .foreground : .browserBridge),
                                   privacyFlags: !idle && domain != nil ? .domainOnly : [])
        }
    }

    /// 比这短的一段不记（切 App 时一闪而过的）。
    public static let minimumLength: TimeInterval = 1

    public var idleAfter: TimeInterval
    public var excluded: Set<String>
    public var rules: [TimeInsightsRule]
    /// 两次事件之间最多隔多久还算连着；采集器每 10 秒一次心跳，默认 90 秒。
    public var heartbeatGap: TimeInterval

    public private(set) var app: App?
    public private(set) var blocks: Set<Block>
    public private(set) var isIdle: Bool
    public private(set) var segment: Open?
    public private(set) var lastEvent: Date?
    // 无操作状态回溯到最后输入；此后的站点边界暂存，
    // 等待新输入确认，或在进入空闲时按最后输入截断。
    private var pendingWebsiteSlices: [ActivitySession] = []
    public var hasWebsiteSlices: Bool { segment?.websitePartition == true || !pendingWebsiteSlices.isEmpty }

    public init(idleAfter: TimeInterval = TimeInterval(TimeInsightsSettings.defaultIdleMinutes * 60),
                excluded: Set<String> = [], rules: [TimeInsightsRule] = [], heartbeatGap: TimeInterval = 90,
                blocks: Set<Block> = []) {
        self.idleAfter = idleAfter
        self.excluded = excluded
        self.rules = rules
        self.heartbeatGap = heartbeatGap
        self.blocks = blocks
        self.isIdle = false
    }

    /// 现在该不该有一段开着，开的是哪个 App。
    public var eligibleApp: App? {
        guard blocks.isEmpty, let app, !excluded.contains(app.bundleID),
              !TimeInsightsDefaults.alwaysSkipped.contains(app.bundleID) else { return nil }
        return app
    }

    /// 现在的状态，给卡片和面板看。
    public var status: TimeInsightsStatus {
        if blocks.contains(.storage) { return .storageError }
        if blocks.contains(.paused) { return .paused }
        if !blocks.subtracting([.notPlaced]).isEmpty { return .away }
        guard let app else { return .starting }
        if app.bundleID == TimeInsightsDefaults.ownBundleID { return .ownApp }
        if excluded.contains(app.bundleID) || TimeInsightsDefaults.alwaysSkipped.contains(app.bundleID) {
            return .excluded
        }
        return isIdle ? .idle : .recording
    }

    /// 喂一个事件，返回这一下结束了的段（0 到 2 段）。
    public mutating func handle(_ event: Event, at now: Date) -> [ActivitySession] {
        var finished: [ActivitySession] = []

        // 心跳断了：按上一次心跳收尾，空档不算。之后按现在的状态重新开。
        if let last = lastEvent, now.timeIntervalSince(last) > heartbeatGap, let current = segment {
            if let session = current.closed(at: current.lastSeen) { finished.append(session) }
            segment = nil
        }
        lastEvent = max(lastEvent ?? now, now)

        if segment == nil {
            finished += drainWebsiteSlices(through: .distantFuture)
        }
        var reopenAt = now
        switch event {
        case .foreground(let next):
            if next != app {
                finished += drainWebsiteSlices(through: now, discardRemainder: true)
                finished += close(at: now)
                app = next
            }
        case .idle(let seconds):
            let quiet = max(0, seconds)
            let lastInput = now.addingTimeInterval(-quiet)
            // 新的一段不能早于正在结束的这一段的开始（上次输入可能早于唤醒、解锁），
            // 没有开着的段时从现在开始，免得把锁屏、排除的时间算进来。
            let floor = pendingWebsiteSlices.first?.start ?? segment?.start ?? now
            if quiet >= idleAfter, !isIdle {
                // 门槛那几分钟本来就没有输入，活跃段在上次输入那一刻结束。
                finished += drainWebsiteSlices(through: lastInput, discardRemainder: true)
                finished += close(at: lastInput)
                isIdle = true
                reopenAt = max(lastInput, floor)
            } else if quiet < idleAfter, isIdle {
                finished += close(at: lastInput)
                isIdle = false
                reopenAt = max(lastInput, floor)
            } else if !isIdle {
                finished += drainWebsiteSlices(through: lastInput)
            }
        case .blocked(let reason):
            if !blocks.contains(reason) {
                finished += drainWebsiteSlices(through: now, discardRemainder: true)
                finished += close(at: now)
                blocks.insert(reason)
            }
        case .unblocked(let reason):
            blocks.remove(reason)
        case .tick:
            break
        }

        finished += reconcile(now: now, startAt: min(reopenAt, now))
        return finished
    }

    /// 按现在的状态开、关或续上开着的那段。
    private mutating func reconcile(now: Date, startAt: Date) -> [ActivitySession] {
        guard let target = eligibleApp else {
            return drainWebsiteSlices(through: now, discardRemainder: true) + close(at: now)
        }
        if var current = segment {
            if current.bundleID == target.bundleID, current.idle == isIdle {
                current.lastSeen = max(current.lastSeen, now)
                segment = current
                return []
            }
            let ended = close(at: now)
            openSegment(target, at: now)
            return ended
        }
        // 段的开始不能早于上一次事件之前的空档（心跳断了的情况已经在上面收尾）。
        openSegment(target, at: startAt)
        if var current = segment { current.lastSeen = now; segment = current }
        return []
    }

    private mutating func openSegment(_ app: App, at start: Date) {
        segment = Open(bundleID: app.bundleID, appName: app.name, start: start, lastSeen: start, idle: isIdle,
                    classification: TimeInsightsClassifier.classify(bundleID: app.bundleID, rules: rules))
    }

    private mutating func close(at end: Date) -> [ActivitySession] {
        guard let current = segment else { return [] }
        segment = nil
        return current.closed(at: end).map { [$0] } ?? []
    }

    /// 当前活跃 App 的 Pro 窗口标题（或规则）改变：旧片段在这一刻结束，
    /// 新片段从此刻开始，不把新标题错误归到过去已记录的时长上。
    /// 免费清除当前段的标题，保留它的标识和所有时间边界。
    public mutating func eraseRecordedTitles() {
        if var current = segment {
            current.windowTitle = nil
            current.precedingWebsiteSlices = current.precedingWebsiteSlices?.map { record in
                var clean = record
                clean.windowTitle = nil
                return clean
            }
            segment = current
        }
        pendingWebsiteSlices = pendingWebsiteSlices.map { record in
            var clean = record
            clean.windowTitle = nil
            return clean
        }
    }

    /// 免费清除当前域名和待写切片，保留应用时长与片段标识。
    public mutating func eraseRecordedDomains() {
        if var current = segment {
            current.domain = nil
            current.precedingWebsiteSlices = current.precedingWebsiteSlices?.map { record in
                var clean = record
                clean.domain = nil
                return clean
            }
            segment = current
        }
        pendingWebsiteSlices = pendingWebsiteSlices.map { record in
            var clean = record
            clean.domain = nil
            return clean
        }
    }

    public mutating func updateWindowTitle(_ title: String?, at now: Date) -> [ActivitySession] {
        guard let current = segment, !isIdle, let target = eligibleApp else { return [] }
        let safe = TimeInsightsTitlePrivacy.sanitize(title)
        let category = TimeInsightsClassifier.classify(bundleID: target.bundleID,
                                                       windowTitle: safe, rules: rules)
        guard current.windowTitle != safe || current.classification != category else { return [] }
        let finished = close(at: now)
        segment = Open(bundleID: target.bundleID, appName: target.name, start: now, lastSeen: now,
                       idle: false, classification: category, windowTitle: safe)
        lastEvent = max(lastEvent ?? now, now)
        return finished
    }

    public mutating func updateWebsite(_ domain: String?, at boundary: Date, observedAt now: Date) {
        guard var current = segment, !current.idle, let target = eligibleApp else { return }
        let category = TimeInsightsClassifier.classify(bundleID: target.bundleID, domain: domain, rules: rules)
        guard current.domain != domain || current.classification != category else { return }
        let edge = max(current.start, min(boundary, now))
        current.websitePartition = true
        if let closed = current.closed(at: edge) { pendingWebsiteSlices.append(closed) }
        segment = Open(bundleID: target.bundleID, appName: target.name, start: edge, lastSeen: now,
                       idle: false, classification: category, domain: domain, websitePartition: true)
        lastEvent = max(lastEvent ?? now, now)
    }

    private mutating func drainWebsiteSlices(through date: Date, discardRemainder: Bool = false) -> [ActivitySession] {
        let committed = pendingWebsiteSlices.compactMap { slice -> ActivitySession? in
            guard slice.end <= date || (discardRemainder && slice.start < date) else { return nil }
            var clipped = slice
            clipped.end = min(date, slice.end)
            return clipped
        }
        pendingWebsiteSlices.removeAll { discardRemainder || $0.end <= date }
        return committed
    }

    public func provisionalSessions(now: Date) -> [ActivitySession] {
        pendingWebsiteSlices + (provisional(now: now).map { [$0] } ?? [])
    }

    /// 退出或停止时：开着的那段在这一刻结束。
    public mutating func flush(at now: Date) -> [ActivitySession] {
        drainWebsiteSlices(through: now, discardRemainder: true) + close(at: now)
    }

    /// 现在开着、还没结束的那段，按到现在为止算，给今日汇总加上（不写盘）。
    public func provisional(now: Date) -> ActivitySession? {
        segment?.closed(at: now)
    }

    public var checkpoint: Open? {
        var snapshot = segment
        if !pendingWebsiteSlices.isEmpty { snapshot?.precedingWebsiteSlices = pendingWebsiteSlices }
        return snapshot
    }

    public static func recoverCheckpoint(_ segment: Open, now: Date) -> [ActivitySession] {
        let limit = min(segment.lastSeen, now)
        var sessions = (segment.precedingWebsiteSlices ?? []).compactMap { slice -> ActivitySession? in
            guard slice.start < limit else { return nil }
            var clipped = slice
            clipped.end = min(limit, slice.end)
            return clipped
        }
        if let last = recover(segment, now: now) { sessions.append(last) }
        return sessions
    }

    /// 上次没收尾的那段（退出或崩溃时开着）：按最后一次心跳收尾，进程没在跑的时间不算。
    public static func recover(_ segment: Open, now: Date) -> ActivitySession? {
        segment.closed(at: min(segment.lastSeen, now))
    }
}
