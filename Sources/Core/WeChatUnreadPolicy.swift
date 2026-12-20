import Foundation

/// 非数字、暂时失去权限或静音时都不展示。相同读数不续期，清零后重新计数。
struct WeChatUnreadPolicy {
    static let durations = [15, 30, 60, 0]
    private var lastCount = 0
    private var started: Date?
    private(set) var visibleCount: Int?

    mutating func sample(_ reading: LiveBadgeReading, at now: Date, seconds: Int, quiet: Bool) {
        guard let count = reading.reliableCount else {
            dismiss()
            return
        }
        defer { lastCount = count }
        guard count > 0, !quiet else {
            dismiss()
            return
        }
        if count > lastCount { started = now }
        guard let started else { return }
        if seconds > 0 && now.timeIntervalSince(started) >= Double(seconds) {
            dismiss()
        } else {
            visibleCount = count
        }
    }

    mutating func dismiss() {
        visibleCount = nil
        started = nil
    }
}
