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
        guard let percent, (0...100).contains(percent) else { return nil }
        guard onPower else {
            return percent < BatteryPandaCue.lowLevel ? .low : .battery
        }
        if pulse?.isActive(at: now) == true { return .celebrate }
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
