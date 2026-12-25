import Foundation

extension MagneticTileStyle {
    var panelHeight: CGFloat { 244 + sceneHeight }
    var sceneHeight: CGFloat {
        switch self {
        case .minimal: 76
        case .lively: 144
        case .mechanical: 170
        }
    }
    static let transition = 0.25
}

/// 面板尺寸过渡时，用同一套坐标计算插座、插头和拖动范围。
struct MagneticSceneLayout {
    let body: CGRect
    let socket: CGPoint
    let plug: CGSize
    let dragWidth: CGFloat
    let travel: CGFloat

    init(style: MagneticTileStyle, size: CGSize, showsPanda: Bool) {
        let w = size.width
        let h = size.height
        let mechanical = style == .mechanical
        let hugging = style == .lively && showsPanda
        let width = mechanical ? min(w * 0.55, h * 0.88)
            : hugging ? min(w * 0.66, h * 1.10) : w * 0.59
        let compactHeight = style == .minimal ? min(66, h * 0.82) : min(44, h * 0.6)
        let height = mechanical ? width : hugging ? width * 520 / 600 : compactHeight
        let right = w * (mechanical ? 0.58 : hugging ? 0.70 : 0.66)
        body = CGRect(x: right - width, y: (h - height) / 2, width: width, height: height)
        // 两种抱姿的接头中心均在素材宽度的 97%、高度的 72% 处。
        socket = CGPoint(x: right - width * (hugging ? 0.03 : mechanical ? 0.055 : 0),
                         y: h / 2 + (hugging ? height * 0.22 : 0))
        plug = switch style {
        case .minimal: CGSize(width: 20, height: 27)
        case .lively: CGSize(width: 22, height: 32)
        case .mechanical: CGSize(width: 36, height: 62)
        }
        // 保留原接头的布局宽度，让热区中心和触发距离不随外观缩小而改变。
        dragWidth = mechanical ? 36 : 28
        travel = max(1, min(w * 0.23, w - socket.x - dragWidth - 8))
    }
}

enum MagneticCue: String, CaseIterable, Sendable {
    case connect, disconnect, complete
    var key: String { "magnetic.sound." + rawValue }
    var title: String {
        switch self {
        case .connect: tr("插入电源")
        case .disconnect: tr("拔出电源")
        case .complete: tr("充电完成")
        }
    }
}

/// 以真实电源变化为准。初次采样和唤醒只同步基线，读数短暂丢失不合成拔线事件。
struct MagneticCueTracker {
    private var previous: Bool?
    private var armed = false
    private var completed = false
    private var lastEvent: [MagneticCue: Date] = [:]

    mutating func sample(connected: Bool, percent: Int, charged: Bool, charging: Bool) -> MagneticCue? {
        guard (0...100).contains(percent) else { return nil }
        defer { previous = connected }
        let full = connected && !charging && (charged || percent == 100)
        if previous != connected {
            completed = full
            armed = connected && charging
            guard previous != nil else { return nil }
            return connected ? .connect : .disconnect
        }
        if percent <= 95 { completed = false }
        if connected && charging && !completed { armed = true }
        if full && armed {
            armed = false
            completed = true
            return .complete
        }
        return nil
    }

    mutating func accept(_ cue: MagneticCue, now: Date) -> Bool {
        if let last = lastEvent[cue], now.timeIntervalSince(last) < 1.5 { return false }
        lastEvent[cue] = now
        return true
    }
}

/// 极简版只显示已确认的状态。系统暂缓充电和用户手动暂停都不算达到上限。
enum MinimalChargeState: Equatable {
    case unavailable, battery, external, charging, complete

    static func resolve(percent: Int?, onPower: Bool, charging: Bool, charged: Bool,
                        limit: Int?, helper: ChargeHelperStatus?, now: Date) -> Self {
        guard let percent, (0...100).contains(percent) else { return .unavailable }
        guard onPower else { return .battery }
        if charging { return .charging }
        if charged || percent == 100 { return .complete }
        guard let limit, percent >= limit, let helper, helper.isFresh(now: now),
              helper.verified == true, helper.inhibited, helper.pluggedIn,
              helper.confirmedPauseUntil == nil else { return .external }
        return .complete
    }

    static func fraction(_ index: Int, percent: Int) -> Double {
        min(1, max(0, Double(percent - index * 10) / 10))
    }
}
