import Foundation

/// 只保留上一采样点及短时动作状态，不记录鼠标轨迹或键盘内容。
struct PetPointerMotion {
    enum Action: Equatable { case sit, walk, run, wave, roll, sleep, carry }
    private var last: CGPoint?
    private var sampleTime: TimeInterval = 0
    private var activeAt: TimeInterval = 0
    private var movedAt: TimeInterval = -.infinity
    private var wavedAt: TimeInterval = -.infinity
    private var rolledAt: TimeInterval = -.infinity
    private var turnAt: TimeInterval = -.infinity
    private var turns = 0
    private var direction = 0
    private var extreme: CGFloat = 0
    private var running = false
    private(set) var action = Action.sit
    private(set) var left = false
    private(set) var since: TimeInterval = 0

    mutating func update(point: CGPoint, now: TimeInterval, clicked: Bool, file: Bool) {
        if let last, now > sampleTime {
            let dx = point.x - last.x
            let distance = hypot(dx, point.y - last.y)
            if distance >= 1 {
                activeAt = now
                movedAt = now
                running = distance / (now - sampleTime) >= (running ? 460 : 700)
                if abs(dx) > 1 { left = dx < 0 }
                if distance > 420 || now - sampleTime > 0.25 || file {
                    direction = 0
                    turns = 0
                    extreme = point.x
                } else {
                    shake(point.x, now: now)
                }
            }
        } else if last == nil {
            activeAt = now
            extreme = point.x
        }
        last = point
        sampleTime = now
        if clicked || file { activeAt = now }
        if clicked && !file { wavedAt = now }
        let next: Action
        if file {
            next = .carry
            wavedAt = -.infinity
            rolledAt = -.infinity
        } else if now - rolledAt < 0.55 { next = .roll }
        else if now - wavedAt < 0.44 { next = .wave }
        else if now - activeAt >= 30 { next = .sleep }
        else if now - movedAt < 0.14 { next = running ? .run : .walk }
        else { next = .sit }
        if next != action { since = now }
        action = next
    }

    /// 三次足够宽的快速折返才翻滚，普通调头及触控板抖动忽略。
    private mutating func shake(_ x: CGFloat, now: TimeInterval) {
        if direction > 0 { extreme = max(extreme, x) }
        if direction < 0 { extreme = min(extreme, x) }
        guard abs(x - extreme) >= 48 else { return }
        turns = now - turnAt <= 0.23 && direction != 0 ? turns + 1 : 0
        direction = x > extreme ? 1 : -1
        extreme = x
        turnAt = now
        if turns >= 3 && now - rolledAt > 3 {
            rolledAt = now
            turns = 0
        }
    }

    func sprite(now: TimeInterval) -> String {
        let elapsed = max(0, now - since)
        switch action {
        case .walk: return DesktopPetStrip.walk.imageName(Int(elapsed * 28))
        case .run: return DesktopPetStrip.run.imageName(Int(elapsed * 20))
        case .wave: return DesktopPetStrip.frontWave.imageName(Int(elapsed * 9))
        case .roll, .sleep: return DesktopPetStrip.frontSleep.imageName(0)
        case .sit, .carry: return DesktopPetStrip.frontSit.imageName(0)
        }
    }

    /// 靠边时翻到指针另一侧，不让窗口覆盖点击点。
    static func frame(point: CGPoint, bounds: CGRect, side: CGFloat) -> CGRect {
        let gap: CGFloat = 12
        let x = point.x + gap + side <= bounds.maxX ? point.x + gap : point.x - gap - side
        let y = point.y - gap - side >= bounds.minY ? point.y - gap - side : point.y + gap
        return CGRect(x: min(max(bounds.minX, x), bounds.maxX - side),
                      y: min(max(bounds.minY, y), bounds.maxY - side), width: side, height: side)
    }
}
