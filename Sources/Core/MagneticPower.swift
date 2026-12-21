import Foundation

enum MagneticPower {
    static func watts(milliamps: Int?, millivolts: Int?) -> Int? {
        guard let current = milliamps, let voltage = millivolts,
              (-30000...30000).contains(current), (1000...30000).contains(voltage) else { return nil }
        return Int((Double(current * voltage) / 1_000_000).rounded())
    }

    static func accepts(dx: Double, dy: Double, travel: Double, detached: Bool) -> Bool {
        guard travel > 0, abs(dx) > abs(dy) else { return false }
        return (detached ? -dx : dx) >= travel * (detached ? 0.52 : 0.68)
    }
}

/// 卡片和面板共用真实电池状态。拖拽和助手请求都不能直接触发休息或庆祝。
enum MagneticPandaPhase: Equatable, Sendable {
    case battery, low, charging, resting, full, celebrate

    static func resolve(percent: Int?, onPower: Bool, charging: Bool,
                        charged: Bool, pulse: PandaPulse?, now: Date) -> Self? {
        guard let phase = steady(percent: percent, onPower: onPower, charging: charging,
                                 charged: charged) else { return nil }
        return onPower && pulse?.isActive(at: now) == true ? .celebrate : phase
    }

    /// 达标庆祝只改变姿势，灯色始终跟随电池实际读数。
    var lightsTerminal: Bool { self == .charging || self == .full }

    static func steady(percent: Int?, onPower: Bool, charging: Bool, charged: Bool) -> Self? {
        guard let percent, (0...100).contains(percent) else { return nil }
        guard onPower else {
            return percent < BatteryPandaCue.lowLevel ? .low : .battery
        }
        if charging { return .charging }
        return charged || percent == 100 ? .full : .resting
    }

    var pose: PandaState {
        switch self {
        case .battery, .full: .idle
        case .low: .alert
        case .charging: .peek
        case .resting: .rest
        case .celebrate: .done
        }
    }
}

enum MagneticTileStyle: String, CaseIterable {
    case minimal, lively, mechanical

    static func stored(_ value: String) -> Self { Self(rawValue: value) ?? .lively }

    var title: String {
        switch self {
        case .minimal: tr("极简版")
        case .lively: tr("灵动版")
        case .mechanical: tr("机械版")
        }
    }

    /// 分段灯同样按真实电量填充，保留最后一格的部分亮度。
    static func segment(_ index: Int, percent: Int) -> Double {
        min(1, max(0, Double(percent) / 20 - Double(index)))
    }
}

/// 机械外壳在卡片内留出同心圆角和端子空间，不改变码头的占位。
struct MagneticTileFit {
    let vertical: Bool
    let mechanical: Bool

    var panda: CGFloat { vertical ? (mechanical ? 36 : 40) : (mechanical ? 40 : 48) }
    var portrait: CGFloat { vertical ? 54 : (mechanical ? 50 : 60) }
    var digits: CGFloat { vertical ? (mechanical ? 44 : 48) : (mechanical ? 56 : 60) }
    var rim: CGFloat { 3 }
    var terminal: CGFloat { vertical ? 0 : 9 }
    var trailing: CGFloat { mechanical ? terminal : 0 }

    /// 趴睡素材上方留白较多，抬高爪子。弹跳姿势保持居中。
    func lift(_ phase: MagneticPandaPhase) -> CGFloat {
        mechanical && phase == .resting ? 5.5 : 0
    }
}
