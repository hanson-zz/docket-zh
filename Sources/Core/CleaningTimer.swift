import Foundation

/// 清洁倒计时按实际经过的时间计算，避免主线程繁忙时延长输入锁定。
struct CleaningTimer {
    static let selectionKey = "cleaning.seconds"
    static let customKey = "cleaning.custom"
    static let pointerKey = "cleaning.pointer"
    static let presets = [30, 60, 120, 300]
    static let maximum = 600

    static func duration(selection: Int?, custom: Int?) -> Int {
        if selection == 0 { return min(maximum, max(10, custom ?? 90)) }
        guard let selection, presets.contains(selection) else { return 60 }
        return selection
    }

    static func label(_ seconds: Int) -> String {
        let value = max(0, seconds)
        return String(format: "%02d:%02d", value / 60, value % 60)
    }

    enum Key { case escape, extend }
    private var held: [Key: TimeInterval] = [:]
    private(set) var end: TimeInterval

    init(seconds: Int) { end = Double(min(Self.maximum, max(10, seconds))) }

    func remaining(at elapsed: TimeInterval) -> Int {
        Int(max(0, end - max(0, elapsed)).rounded(.up))
    }

    mutating func extend(at elapsed: TimeInterval) {
        guard elapsed < end, end + 30 <= Double(Self.maximum) else { return }
        end += 30
    }

    /// 松手可能落在两次定时检查之间，先结算本次长按再清除状态。
    @discardableResult
    mutating func press(_ key: Key, down: Bool, at elapsed: TimeInterval) -> Bool {
        if !down {
            let finished = tick(at: elapsed)
            held[key] = nil
            return finished
        }
        if held[key] == nil { held[key] = elapsed }
        return false
    }

    mutating func cancelHolds() { held.removeAll() }

    mutating func tick(at elapsed: TimeInterval) -> Bool {
        if elapsed >= end { return true }
        if let start = held[.escape], elapsed - start >= 2 { return true }
        if let start = held[.extend], elapsed - start >= 2 {
            held[.extend] = nil
            extend(at: elapsed)
        }
        return false
    }
}
