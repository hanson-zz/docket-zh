import CoreGraphics
import Foundation

/// 桌面伙伴 2.0 的轻量输入节奏状态。只处理鼠标位置/速度和“距离上次按键过去几秒”，
/// 不建立键盘事件监听、不接收实际按键、不存储按键或鼠标轨迹。
///
/// 与 DesktopPetFace 的既有视线跟随和睡眠行为互补：本类只负责掠过触发和打字节奏。
public struct DesktopPetCompanionState: Sendable {
    /// 只有打字节奏开关开启时才会有值，保留不超过短暂动画时间。
    private var lastTypingAt: Date?
    private var beatAt: Date?
    private var rightBeat = false
    private var speed = 0.0

    /// 按实际采样时刻起拍，避免慢帧把短按的最高点跳过去。仅保留最近一拍。
    public func typingBeat(at now: Date, previewElapsed: TimeInterval? = nil) -> Double {
        let elapsed: Double
        let right: Bool
        if let previewElapsed {
            guard previewElapsed < 1.2 else { return 0 }
            let interval = previewElapsed < 0.6 ? 0.3 : 0.15
            let cycle = previewElapsed.truncatingRemainder(dividingBy: 2 * interval)
            right = cycle >= interval
            elapsed = right ? cycle - interval : cycle
        } else {
            guard let beatAt else { return 0 }
            right = rightBeat
            elapsed = now.timeIntervalSince(beatAt)
        }
        guard elapsed >= 0, elapsed < 0.2 else { return 0 }
        let lift = min(1, (elapsed + 0.025) / 0.075, (0.2 - elapsed) / 0.1)
        let pressure = lift * lift * (3 - 2 * lift)
        return right ? -pressure : pressure
    }

    /// 沿用桌宠计时器。睡姿原为每秒两次，加上定时器容差可能错过首键。
    /// 仅在允许打字时提高采样下限，停手等候时不持续刷新动画。
    static func samplingRate(base: Double, enabled: Bool, animating: Bool, holding: Bool) -> Double {
        guard enabled else { return base }
        if animating { return max(base, 20) }
        if holding && base <= 10 { return 8 }
        return max(base, 8)
    }

    /// 静止等候时使用原有低频时钟。
    public func animatingTyping(at now: Date) -> Bool {
        if let lastTypingAt {
            let age = now.timeIntervalSince(lastTypingAt)
            if (Self.runGap..<(Self.runGap + 0.35)).contains(age)
                || ((Self.keyboardHold - 0.24)..<Self.keyboardHold).contains(age) { return true }
        }
        guard typingStrength(at: now) > 0 else { return false }
        if typingBeat(at: now) != 0 { return true }
        guard let visibleResponseStart else { return false }
        return (0..<Self.responseDuration).contains(now.timeIntervalSince(visibleResponseStart))
    }

    private var pausedAt: Date?

    /// 暂停时清空节奏。恢复后即使系统仍报告近期按键，也不重放暂停前的活动。
    public mutating func pause(at now: Date) {
        reset()
        pausedAt = now
    }

    /// 开关变化以设置生效的时刻为界，保留鼠标掠过的冷却记录。
    mutating func typingAvailabilityChanged(at now: Date) {
        pausedAt = now
        beatAt = nil
        lastTypingAt = nil
        typingRunStart = nil
        speed = 0
        acknowledgedRun = nil
        visibleResponseStart = nil
    }

    public func acceptsKey(idle: TimeInterval, now: Date) -> Bool {
        guard idle.isFinite, (0...Self.keyFreshWindow).contains(idle) else { return false }
        guard let pausedAt else { return true }
        return now.addingTimeInterval(-idle) > pausedAt
    }
    private var previousPointer: CGPoint?
    private var previousPointerAt: Date?
    private var lastHuntAt: Date?
    private var typingRunStart: Date?
    private var acknowledgedRun: Date?
    private var visibleResponseStart: Date?
    static let responseDuration: TimeInterval = 0.68

    public static let typingWindow: TimeInterval = 1.0
    public static let keyFreshWindow: TimeInterval = 0.5
    public static let huntCooldown: TimeInterval = 7
    public static let huntReach: Double = 240
    public static let huntSpeed: Double = 1050
    static let keyboardHold: TimeInterval = 5
    public static let runGap: TimeInterval = 1.5

    public init() {}

    public mutating func reset() { self = Self() }

    /// 按桌宠原有时钟采样（静止时约 10Hz），避免全局键盘监听和额外计时器。
    /// 返回 true 代表鼠标快速掠过小熊猫且冷却完成，可触发已有的 surprise 表情。
    /// `keyIdle` 来自 CGEventSource 的“距上次 keyDown 时间”，绝不包含按键身份或文本。
    public mutating func observe(now: Date, pointer: CGPoint?, center: CGPoint, scale: Double,
                                 keyIdle: TimeInterval?, typingEnabled: Bool, huntEnabled: Bool,
                                 reduceMotion: Bool) -> Bool {
        defer {
            previousPointer = pointer
            previousPointerAt = pointer == nil ? nil : now
        }
        if !typingEnabled || reduceMotion {
            typingAvailabilityChanged(at: now)
        } else if let keyIdle, acceptsKey(idle: keyIdle, now: now) {
            // 同一按键可能被多帧采到，用按键时刻计算持续时间和停手时间。
            let keyAt = now.addingTimeInterval(-keyIdle)
            // 同一事件的空闲时间有微小误差。密集输入合并到可分辨的节奏，不排队补播。
            if lastTypingAt.map({ keyAt.timeIntervalSince($0) > 0.012 }) ?? true {
                let interval = lastTypingAt.map { keyAt.timeIntervalSince($0) } ?? .infinity
                // 键盘还在时续打，只重置节奏，不让身体重新坐起。
                if interval >= Self.keyboardHold { visibleResponseStart = nil }
                if interval >= Self.runGap {
                    typingRunStart = keyAt
                    speed = 0
                } else {
                    speed += (min(1, max(0, (0.42 - interval) / 0.30)) - speed) * 0.5
                }
                let gap = beatAt.map { now.timeIntervalSince($0) } ?? .infinity
                if gap >= 0.125 {
                    rightBeat = gap < Self.runGap && !rightBeat
                    beatAt = now
                }
                lastTypingAt = keyAt
            }
        }

        guard huntEnabled, !reduceMotion, let pointer,
              let previousPointer, let previousPointerAt else { return false }
        let dt = now.timeIntervalSince(previousPointerAt)
        guard dt >= 0.025, dt <= 0.5 else { return false }
        let distance = Double(hypot(pointer.x - center.x, pointer.y - center.y))
        guard distance <= Self.huntReach * max(0.1, scale) else { return false }
        let pointerSpeed = Double(hypot(pointer.x - previousPointer.x, pointer.y - previousPointer.y)) / dt
        guard pointerSpeed >= Self.huntSpeed else { return false }
        if let lastHuntAt, now.timeIntervalSince(lastHuntAt) < Self.huntCooldown { return false }
        lastHuntAt = now
        return true
    }

    /// 由最新按键活动驱动短暂的呼吸/轻点头节奏，停止输入后自动衰减，不需要新的素材。
    public func typingStrength(at now: Date) -> Double {
        guard let lastTypingAt else { return 0 }
        let age = now.timeIntervalSince(lastTypingAt)
        guard age >= 0, age < Self.typingWindow else { return 0 }
        return 1 - age / Self.typingWindow
    }

    public func needsSmooth(at now: Date) -> Bool {
        guard let lastTypingAt else { return false }
        return (0..<Self.keyboardHold).contains(now.timeIntervalSince(lastTypingAt))
    }

    /// 真正坐好时补上第一拍，避免短按在切换姿势期间丢失。
    public mutating func respondToVisibleTyping(at now: Date) {
        guard typingStrength(at: now) > 0, let typingRunStart,
              acknowledgedRun != typingRunStart else { return }
        acknowledgedRun = typingRunStart
        if visibleResponseStart == nil { visibleResponseStart = now }
        if beatAt.map({ now.timeIntervalSince($0) >= 0.2 }) ?? true {
            beatAt = now
            rightBeat = false
        }
    }

    /// 只使用相邻输入时间。预览先慢后快，最后留出停手和抬头的时间。
    func keyboard(at now: Date, previewElapsed: Double? = nil) -> DesktopPetKeyboardFrame? {
        let age: Double
        let elapsed: Double
        let pace: Double
        if let previewElapsed {
            elapsed = previewElapsed
            age = max(0, elapsed - 1.2)
            pace = elapsed < 0.6 ? 0.2 : 1
        } else {
            guard let lastTypingAt, let typingRunStart else { return nil }
            age = now.timeIntervalSince(lastTypingAt)
            elapsed = now.timeIntervalSince(typingRunStart)
            pace = speed
        }
        guard (0..<Self.keyboardHold).contains(age) else { return nil }
        let beat = typingBeat(at: now, previewElapsed: previewElapsed)
        let motion = max(0, 1 - age / 0.65)
        let raise = min(1, max(0, (age - Self.runGap) / 0.3))
        let twitch = elapsed.truncatingRemainder(dividingBy: 3.7)
        let ear = (0.8..<1.1).contains(twitch) ? sin((twitch - 0.8) * .pi / 0.3) : 0
        // 第一帧即露出键盘，随后平滑坐直。连续输入不重复起身。
        let entry = previewElapsed ?? visibleResponseStart.map { now.timeIntervalSince($0) } ?? elapsed
        let t = min(1, max(0, entry / 0.18))
        let remaining = previewElapsed.map { 3 - $0 } ?? (Self.keyboardHold - age)
        let out = min(1, max(0, remaining / 0.24))
        return DesktopPetKeyboardFrame(
            seated: t * t * (3 - 2 * t), visibility: out * out * (3 - 2 * out),
            beat: beat, lean: (0.35 + 0.65 * pace) * motion,
            raise: raise, blink: age >= Self.runGap && age < Self.runGap + 0.15,
            ear: ear * pace * motion, tail: sin(elapsed * 2.5) * motion)
    }
}

struct DesktopPetKeyboardFrame: Equatable, Sendable {
    let seated: Double
    let visibility: Double
    let beat: Double
    let lean: Double
    let raise: Double
    let blink: Bool
    let ear: Double
    let tail: Double

    // 与透明图集的行优先顺序一致。两次快敲之间回到贴键姿势。
    enum Pose: Int, CaseIterable, Sendable {
        case ready, left, right, lookingUp

        var keyCenterX: CGFloat? {
            switch self {
            case .left: 232
            case .right: 469
            default: nil
            }
        }
    }

    var spritePose: Pose {
        if beat >= 0.5 { return .left }
        if beat <= -0.5 { return .right }
        return raise >= 0.5 ? .lookingUp : .ready
    }

    func pawPressure(left: Bool) -> Double {
        max(0, left ? beat : -beat)
    }

    // 以桌宠高度为单位，爪尖始终落在键盘上，按下时只下沉不到身高的百分之一。
    func pawOffsetY(left: Bool) -> Double {
        0.092 - 0.009 * pawPressure(left: left)
    }

    /// 键盘是独立的全身姿势，不能继承草丛下沉、举爪或趴睡的变形。
    var bodyPose: DesktopPetPose {
        var pose = DesktopPetPose(image: DesktopPetStrip.frontSit.imageName(0), height: 76)
        apply(to: &pose)
        return pose
    }

    func apply(to pose: inout DesktopPetPose) {
        pose.grass = nil
        pose.wobble = 0
        pose.lift = 2 + 3 * seated * visibility
    }
}

extension DesktopPetStyle {
    /// 底边草丛只在打字期间临时坐起，不修改停靠位置或用户设置。
    var supportsTyping: Bool { self == .stroll || self == .sit || self == .curl }
}

extension DesktopPetBrain {
    /// 预览和真实输入共用相同的可打断动作。保留专注坐姿与所有任务动作。
    static func seatForTyping(_ state: DesktopPetState, style: DesktopPetStyle,
                              now: Date) -> DesktopPetState? {
        guard style.supportsTyping else { return nil }
        var next = state
        switch state.activity {
        case .sit: return state
        case .idle(let until):
            if until >= now.addingTimeInterval(1) { return state }
        case .walk, .edgePause, .sleep, .curl, .peek, .droop, .stretch, .yawn, .jump, .cheer:
            next.since = now
        default: return nil
        }
        next.activity = .idle(until: now.addingTimeInterval(2))
        return next
    }
}
