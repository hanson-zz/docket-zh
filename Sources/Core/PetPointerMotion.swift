import Foundation

/// 仅保存短时运动状态和两键的上次按下时间，不保存输入内容或轨迹。
struct PetPointerMotion {
    enum Action: Equatable { case sit, walk, run, turn, wave, roll, stretch, yawn, lie, sleep, wake, carry }
    enum Paw: Equatable { case left, right, both }
    private var last: CGPoint?
    private var frameInterval = 0.0
    private var sampleTime: TimeInterval = 0
    private var activeAt: TimeInterval = 0
    static let rollDuration = 1.2
    static let waveDuration = 0.4
    static let wakeDuration = 2.0
    private var movedAt: TimeInterval = -.infinity
    private var leftAt: TimeInterval = -.infinity
    private var rightAt: TimeInterval = -.infinity
    private var rolledAt: TimeInterval = -.infinity
    private var turnAt: TimeInterval = -.infinity
    private var turns = 0
    private var direction = 0
    private var extreme: CGFloat = 0
    private var running = false
    private var speed = 0.0
    private var turnDistance: CGFloat = 0
    private var goal: CGRect?
    private var displayBounds: CGRect?
    private var previousFrame: CGRect?
    private(set) var action = Action.sit
    private(set) var left = false
    private(set) var since: TimeInterval = 0
    private(set) var phase = 0.0
    private(set) var paw = Paw.left
    private(set) var settling = false

    var rate: Double { !settling && (action == .sleep || action == .sit) ? 10 : 30 }

    /// 两个按键分开去重。同一次按下在多个刷新周期内只触发一次。
    mutating func update(point: CGPoint, now: TimeInterval, leftAge: Double = .infinity,
                         rightAge: Double = .infinity, file: Bool = false) {
        let dt = now - sampleTime
        let dx = point.x - (last?.x ?? point.x)
        let distance = hypot(dx, point.y - (last?.y ?? point.y))
        let jump = distance > 420
        if last == nil || dt < 0 || jump {
            self = Self()
            activeAt = now
            extreme = point.x
        }
        frameInterval = dt
        let step = last == nil ? 0 : min(0.1, max(0, dt))
        let moving = last != nil && distance >= 1 && dt > 0
        let velocity = moving ? Double(distance) / max(0.001, dt) : 0
        speed += (velocity - speed) * (1 - exp(-24 * step))
        running = speed >= (running ? 420 : 680)
        var turning = false
        if moving {
            movedAt = now
            activeAt = now
            if abs(dx) > 1 {
                let towardLeft = dx < 0
                turnDistance = towardLeft == left ? 0 : turnDistance + abs(dx)
                if turnDistance >= 6 || (action != .walk && action != .run && action != .turn) {
                    turning = left != towardLeft && (action == .walk || action == .run)
                    left = towardLeft
                    turnDistance = 0
                }
            }
            if !file && dt < 0.25 { shake(point.x, now: now) }
            else {
                direction = 0
                turns = 0
                extreme = point.x
            }
        }
        last = point
        sampleTime = now
        let l = leftAge < 0.16 && now - leftAge > leftAt + 0.025
        let r = rightAge < 0.16 && now - rightAge > rightAt + 0.025
        if l { leftAt = now - leftAge }
        if r { rightAt = now - rightAge }
        if l || r || file { activeAt = now }
        if l || r {
            paw = abs(leftAt - rightAt) < 0.075 ? .both : (leftAt > rightAt ? .left : .right)
        }
        let idle = now - activeAt
        let elapsed = now - since
        let next: Action
        if file {
            next = .carry
            rolledAt = -.infinity
        } else if l || r {
            next = .wave
            rolledAt = -.infinity
            since = now
        } else if now - rolledAt < Self.rollDuration { next = .roll }
        else if action == .wave && elapsed < Self.waveDuration { next = .wave }
        else if (action == .sleep || action == .lie) && moving { next = .wake }
        else if action == .wake && elapsed < Self.wakeDuration && (!moving || elapsed < 0.32) {
            // 轻推时完整起身，持续移动则尽快跟上，拖放和点按始终优先。
            next = .wake
        }
        else if idle >= 30 { next = .sleep }
        else if idle >= 28.6 { next = .lie }
        else if idle >= 27 { next = .yawn }
        else if idle >= 15 && idle < 16.6 { next = .stretch }
        else if turning || (action == .turn && elapsed < 0.10) { next = .turn }
        else if now - movedAt < 0.16 { next = running ? .run : .walk }
        else { next = .sit }
        // 用步态周期衔接走和跑，跨越速度阈值时不用重播第一帧。
        if next == .walk || next == .run {
            let cycles = next == .run ? min(3.25, max(1.7, speed / 400))
                : min(1.75, max(0.55, speed / 240))
            phase = (phase + step * cycles).truncatingRemainder(dividingBy: 1)
        }
        if next != action { since = now }
        action = next
    }

    /// 用真实采样间隔平滑追赶，停止时逐渐收敛。跨屏、边缘换侧和遮挡时直接让开。
    mutating func follow(point: CGPoint, bounds: CGRect, side: CGFloat) -> CGRect {
        let dt = frameInterval
        var target = Self.frame(point: point, bounds: bounds, side: side)
        // 刚在屏幕边缘换侧时，留出 8 点回程距离，避免指针轻微抖动就来回跳。
        if let goal, displayBounds == bounds, goal.width == side {
            let gap: CGFloat = 12
            let leftX = point.x - gap - side
            let upperY = point.y + gap
            if goal.maxX < point.x, target.minX > point.x, bounds.maxX - target.maxX < 8,
               leftX >= bounds.minX { target.origin.x = leftX }
            if goal.minY > point.y, target.maxY < point.y, target.minY - bounds.minY < 8,
               upperY + side <= bounds.maxY { target.origin.y = upperY }
        }
        defer {
            goal = target
            displayBounds = bounds
        }
        var frame = target
        if let previousFrame, let goal, displayBounds == bounds, goal.size == target.size,
           dt >= 0, dt <= 0.25, abs(target.midX - goal.midX) < side,
           abs(target.midY - goal.midY) < side {
            let decay = CGFloat(exp(-(action == .carry ? 32 : 17) * dt))
            let dx = previousFrame.minX - target.minX
            let dy = previousFrame.minY - target.minY
            let factor = min(decay, side / max(1, hypot(dx, dy)))
            let candidate = target.offsetBy(dx: dx * factor, dy: dy * factor)
            if hypot(dx, dy) * factor > 0.5 && !candidate.insetBy(dx: -6, dy: -6).contains(point) {
                frame = candidate
            }
        }
        previousFrame = frame
        settling = frame != target
        return frame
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

    /// 图集按行依次为翻滚八姿、抬爪四姿、蜷睡至伸展四姿。按时间索引，掉帧不延长动作。
    func atlasIndex(now: TimeInterval) -> Int? {
        let elapsed = max(0, now - since)
        switch action {
        case .roll:
            return min(7, Int(elapsed / Self.rollDuration * 8))
        case .wave:
            guard paw != .both else { return nil }
            let frames = [8, 9, 10, 11, 11, 10, 9, 8]
            return frames[min(7, Int(elapsed / Self.waveDuration * 8))]
        case .lie:
            if elapsed < 0.36 { return 0 }
            return elapsed < 0.95 ? 14 : 13
        case .sleep: return 12
        case .wake:
            if elapsed < 0.25 { return 13 }
            if elapsed < 0.62 { return 14 }
            if elapsed < 1.45 { return 15 }
            return elapsed < 1.7 ? 0 : 7
        case .sit, .turn: return 7
        default: return nil
        }
    }

    /// 独立帧资源也作为图集加载失败时的退路。
    func sprite(now: TimeInterval) -> String {
        let elapsed = max(0, now - since)
        func arc(_ duration: Double) -> Int {
            let i = min(7, Int(8 * elapsed / duration))
            return min(i, 7 - i)
        }
        switch action {
        case .walk, .run:
            let strip: DesktopPetStrip = action == .run ? .run : .walk
            return strip.imageName(Int(phase * Double(strip.frameCount)))
        case .wave:
            switch paw {
            case .left: return DesktopPetStrip.frontWave.imageName(0)
            case .right: return DesktopPetStrip.frontWave.imageName(1)
            case .both: return DesktopPetStrip.frontStretch.imageName(arc(Self.waveDuration))
            }
        case .stretch: return DesktopPetStrip.frontStretch.imageName(arc(1.6))
        case .yawn: return DesktopPetStrip.frontYawn.imageName(arc(1.6))
        case .lie: return DesktopPetStrip.frontLie.imageName(min(3, Int(elapsed * 7)))
        case .wake: return elapsed < 0.15 ? DesktopPetStrip.frontLie.imageName(1)
            : DesktopPetStrip.frontStretch.imageName(0)
        case .roll, .sleep: return DesktopPetStrip.frontSleep.imageName(0)
        case .sit, .turn, .carry: return DesktopPetStrip.frontSit.imageName(0)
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
