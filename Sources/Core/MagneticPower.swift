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
