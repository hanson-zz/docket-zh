import Foundation

extension MagneticTileStyle {
    var panelHeight: CGFloat { self == .minimal ? 320 : 380 }
    var sceneHeight: CGFloat { self == .minimal ? 66 : 126 }
    static let transition = 0.25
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
