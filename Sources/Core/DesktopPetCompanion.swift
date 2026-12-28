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

    /// 按实际采样时刻起拍，避免慢帧把短按的最高点跳过去。仅保留最近一拍。
    public func typingBeat(at now: Date, previewElapsed: TimeInterval? = nil) -> Double {
        let elapsed: Double
        let right: Bool
        if let previewElapsed {
            let cycle = previewElapsed.truncatingRemainder(dividingBy: 0.4)
            right = cycle >= 0.2
            elapsed = right ? cycle - 0.2 : cycle
        } else {
            guard let beatAt else { return 0 }
            right = rightBeat
            elapsed = now.timeIntervalSince(beatAt)
        }
        guard elapsed >= 0, elapsed < 0.2 else { return 0 }
        let lift = min(1, (elapsed + 0.025) / 0.075, (0.2 - elapsed) / 0.1)
        return right ? -lift : lift
    }

    /// 电脑收起前仍保持坐姿，只有起身或敲击时才提高刷新率。
    public func animatingTyping(at now: Date) -> Bool {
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

    public func acceptsKey(idle: TimeInterval, now: Date) -> Bool {
        guard idle.isFinite, (0...Self.keyFreshWindow).contains(idle) else { return false }
        guard let pausedAt else { return true }
        return now.addingTimeInterval(-idle) > pausedAt
    }
    private var previousPointer: CGPoint?
    private var previousPointerAt: Date?
    private var lastHuntAt: Date?
    /// 办公形态：这一段连续打字从什么时候开始、电脑是不是已经掀开。只在内存里。
    private var typingRunStart: Date?
    private var laptopOpen = false
    private var acknowledgedRun: Date?
    private var visibleResponseStart: Date?
    static let responseDuration: TimeInterval = 0.68

    public static let typingWindow: TimeInterval = 1.0
    public static let keyFreshWindow: TimeInterval = 0.5
    public static let huntCooldown: TimeInterval = 7
    public static let huntReach: Double = 240
    public static let huntSpeed: Double = 1050
    /// 连续打字这么久后拿出小电脑；停手这么久后收起。两次按键间隔超过 runGap 算重新开始。
    public static let laptopAfter: TimeInterval = 0.8
    public static let laptopHold: TimeInterval = 5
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
        if laptopOpen, !laptop(at: now) {
            laptopOpen = false
            typingRunStart = nil
        }
        if !typingEnabled || reduceMotion {
            pausedAt = now
            beatAt = nil
            lastTypingAt = nil
            typingRunStart = nil
            laptopOpen = false
            acknowledgedRun = nil
            visibleResponseStart = nil
        } else if let keyIdle, acceptsKey(idle: keyIdle, now: now) {
            // 同一按键可能被多帧采到，用按键时刻计算持续时间和停手时间。
            let keyAt = now.addingTimeInterval(-keyIdle)
            if !laptopOpen, lastTypingAt.map({ keyAt.timeIntervalSince($0) > Self.runGap }) ?? true {
                typingRunStart = keyAt
            }
            // 同一事件的空闲时间有微小误差。密集输入合并到可分辨的节奏，不排队补播。
            if lastTypingAt.map({ keyAt.timeIntervalSince($0) > 0.012 }) ?? true {
                let gap = beatAt.map { now.timeIntervalSince($0) } ?? .infinity
                if gap >= 0.14 {
                    rightBeat = gap < Self.runGap && !rightBeat
                    beatAt = now
                }
                lastTypingAt = keyAt
            }
            if let typingRunStart, keyAt.timeIntervalSince(typingRunStart) >= Self.laptopAfter {
                laptopOpen = true
            }
        }

        guard huntEnabled, !reduceMotion, let pointer,
              let previousPointer, let previousPointerAt else { return false }
        let dt = now.timeIntervalSince(previousPointerAt)
        guard dt >= 0.025, dt <= 0.5 else { return false }
        let distance = Double(hypot(pointer.x - center.x, pointer.y - center.y))
        guard distance <= Self.huntReach * max(0.1, scale) else { return false }
        let speed = Double(hypot(pointer.x - previousPointer.x, pointer.y - previousPointer.y)) / dt
        guard speed >= Self.huntSpeed else { return false }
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

    /// 办公形态：连续打字约 1 秒后为真，停手约 5 秒后回到假。
    public func laptop(at now: Date) -> Bool {
        guard laptopOpen, let lastTypingAt else { return false }
        let age = now.timeIntervalSince(lastTypingAt)
        return age >= 0 && age <= Self.laptopHold
    }

    public func needsSmooth(at now: Date) -> Bool {
        typingStrength(at: now) > 0 || laptop(at: now)
    }

    /// Start the first response when the user can actually see it on the seated pet.
    public mutating func respondToVisibleTyping(at now: Date) {
        guard typingStrength(at: now) > 0, let typingRunStart,
              acknowledgedRun != typingRunStart else { return }
        acknowledgedRun = typingRunStart
        visibleResponseStart = now
        if beatAt.map({ now.timeIntervalSince($0) >= 0.2 }) ?? true {
            beatAt = now
            rightBeat = false
        }
    }

    public static func responseLift(elapsed: TimeInterval) -> Double {
        guard (0..<responseDuration).contains(elapsed) else { return 0 }
        return 9 * sin(.pi * elapsed / responseDuration)
    }

    /// 轻量动效，不改原来的 PNG、脸型、尺寸锚点，也不覆盖已有的点按/摸头表情。
    public func decorate(_ pose: DesktopPetPose, now: Date, motion: DesktopPetMotion,
                         previewStrength: Double = 0, previewElapsed: TimeInterval? = nil) -> DesktopPetPose {
        guard motion == .full, !ProcessInfo.processInfo.isLowPowerModeEnabled else { return pose }
        let strength = max(typingStrength(at: now), min(1, max(0, previewStrength)))
        guard strength > 0 else { return pose }
        var result = pose
        // 抱电脑时前爪被屏幕挡住，靠同一拍的倾斜和起伏延续反馈。
        let beat = typingBeat(at: now, previewElapsed: previewElapsed)
        result.wobble += 2 * strength * beat
        result.lift += 3 * strength * abs(beat)
        if let elapsed = previewElapsed ?? visibleResponseStart.map({ now.timeIntervalSince($0) }) {
            result.lift += Self.responseLift(elapsed: elapsed)
        }
        result.scaleY *= 1 - 0.016 * strength * abs(beat)
        return result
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
        case .walk, .edgePause, .sleep, .curl, .peek, .stretch, .yawn:
            next.since = now
        default: return nil
        }
        next.activity = .idle(until: now.addingTimeInterval(2))
        return next
    }
}
