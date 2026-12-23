import Foundation

enum LidAwakePolicy {
    enum Block { case unavailable, hot, power, low }

    static func block(level: Int?, plugged: Bool, hot: Bool, requiresPower: Bool, protectBattery: Bool) -> Block? {
        guard let level, (0...100).contains(level) else { return .unavailable }
        if hot { return .hot }
        if requiresPower && !plugged { return .power }
        if protectBattery && level <= 20 && !plugged { return .low }
        return nil
    }

    static func seconds(_ minutes: Int) -> Int { min(240, max(1, minutes)) * 60 }
}
