import Foundation

/// 合盖、熄屏和切换用户可能交错，只有所有暂停原因都解除后才能恢复。
struct VisualPause {
    enum Reason: Hashable { case display, system, session }
    private var reasons = Set<Reason>()
    var paused: Bool { !reasons.isEmpty }

    mutating func set(_ reason: Reason, active: Bool) {
        if active { reasons.insert(reason) } else { reasons.remove(reason) }
    }
}

/// 收起且指针静止两秒后降低轮询频率。靠近边缘后仍由原来的命中逻辑决定是否展开。
struct ShelfPolling {
    private var last: CGPoint?
    private var changedAt: TimeInterval = 0
    private(set) var slow = false

    mutating func update(point: CGPoint, now: TimeInterval, interacting: Bool) {
        if last != point || interacting || now < changedAt {
            last = point
            changedAt = now
        }
        slow = now - changedAt >= 2
    }
}
