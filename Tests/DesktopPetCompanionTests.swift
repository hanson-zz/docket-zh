import CoreGraphics
import Foundation
import XCTest

/// 桌面伙伴 2.0：只检测系统输入的“活动时刻”，不读取任何按键内容。
final class DesktopPetCompanionTests: XCTestCase {
    func testMousePawsHoldReleaseAndDisable() {
        var paws = DesktopPetMousePaws()
        let start = Date(timeIntervalSinceReferenceDate: 100)
        paws.update(buttons: 3, now: start, enabled: true)
        XCTAssertTrue(paws.needsSmooth)
        for i in 1...20 {
            paws.update(buttons: 3, now: start.addingTimeInterval(Double(i) / 20), enabled: true)
        }
        XCTAssertEqual(paws.left, 0.9)
        XCTAssertEqual(paws.right, 0.9)
        XCTAssertFalse(paws.needsSmooth, "长按稳定后不应维持高频刷新")
        paws.update(buttons: 2, now: start.addingTimeInterval(1.05), enabled: true)
        XCTAssertGreaterThan(paws.left, 0)
        XCTAssertLessThan(paws.left, 0.9)
        XCTAssertEqual(paws.right, 0.9)
        for i in 22...50 {
            paws.update(buttons: 0, now: start.addingTimeInterval(Double(i) / 20), enabled: true)
        }
        XCTAssertEqual(paws.left, 0)
        XCTAssertEqual(paws.right, 0)
        XCTAssertFalse(paws.needsSmooth)
        paws.update(buttons: 3, now: start.addingTimeInterval(2.55), enabled: true)
        paws.update(buttons: 3, now: start.addingTimeInterval(2.6), enabled: true)
        paws.update(buttons: 3, now: start.addingTimeInterval(2.65), enabled: false)
        XCTAssertEqual(paws, DesktopPetMousePaws(), "禁用、表情、拖动或睡眠立即归零")
    }

    func testTypingDisabledClearsLaptopAndCannotResumeOldActivity() {
        var state = DesktopPetCompanionState()
        let start = Date(timeIntervalSinceReferenceDate: 100)
        for i in 0...40 {
            _ = state.observe(now: start.addingTimeInterval(Double(i) / 10), pointer: nil,
                              center: .zero, scale: 1, keyIdle: 0.05,
                              typingEnabled: true, huntEnabled: false, reduceMotion: false)
        }
        XCTAssertTrue(state.laptop(at: start.addingTimeInterval(4)))
        _ = state.observe(now: start.addingTimeInterval(4.1), pointer: nil,
                          center: .zero, scale: 1, keyIdle: nil,
                          typingEnabled: false, huntEnabled: false, reduceMotion: false)
        XCTAssertEqual(state.typingStrength(at: start.addingTimeInterval(4.1)), 0)
        XCTAssertFalse(state.laptop(at: start.addingTimeInterval(4.1)))
        _ = state.observe(now: start.addingTimeInterval(4.2), pointer: nil,
                          center: .zero, scale: 1, keyIdle: 0.05,
                          typingEnabled: true, huntEnabled: false, reduceMotion: false)
        XCTAssertFalse(state.laptop(at: start.addingTimeInterval(4.2)))
    }

    private let t0 = Date(timeIntervalSinceReferenceDate: 800_000_000)
    private let center = CGPoint(x: 500, y: 300)

    private func sample(_ state: inout DesktopPetCompanionState, offset: TimeInterval,
                        pointer: CGPoint? = nil, keyIdle: TimeInterval? = nil,
                        typing: Bool = false, hunt: Bool = false, reduce: Bool = false) -> Bool {
        state.observe(now: t0.addingTimeInterval(offset), pointer: pointer,
                      center: center, scale: 1, keyIdle: keyIdle,
                      typingEnabled: typing, huntEnabled: hunt, reduceMotion: reduce)
    }

    func testTypingIsOptInAndExpires() {
        var state = DesktopPetCompanionState()
        XCTAssertFalse(sample(&state, offset: 0, keyIdle: 0.05), "默认不采样打字节奏")
        XCTAssertEqual(state.typingStrength(at: t0), 0)
        XCTAssertFalse(sample(&state, offset: 0.1, keyIdle: 0.08, typing: true))
        XCTAssertGreaterThan(state.typingStrength(at: t0.addingTimeInterval(0.2)), 0)
        XCTAssertGreaterThan(state.typingStrength(at: t0.addingTimeInterval(0.6)), 0,
                             "约 1 秒内仍保持打字动作，避免一闪而过")
        XCTAssertEqual(state.typingStrength(at: t0.addingTimeInterval(1.2)), 0,
                       "停止输入约 1 秒后恢复普通动画")
        _ = sample(&state, offset: 0.7, keyIdle: 0.05, typing: true)
        _ = sample(&state, offset: 0.8, keyIdle: 100, typing: false)
        XCTAssertEqual(state.typingStrength(at: t0.addingTimeInterval(0.8)), 0)
    }

    func testRestingTickCatchesFirstKeyPress() {
        // 静止时计时器每秒 10 次：两次采样之间按下的键，下一次采样时 keyIdle 不超过 0.1 秒，
        // 只要在 0.5 秒的新鲜窗口内就算开始打字；超过窗口的旧按键不算。
        var state = DesktopPetCompanionState()
        _ = sample(&state, offset: 0, keyIdle: 0.45, typing: true)
        XCTAssertGreaterThan(state.typingStrength(at: t0), 0)
        var stale = DesktopPetCompanionState()
        _ = sample(&stale, offset: 0, keyIdle: 0.6, typing: true)
        XCTAssertEqual(stale.typingStrength(at: t0), 0)
    }

    func testInvalidIdleTimeCannotAnimate() {
        var state = DesktopPetCompanionState()
        _ = sample(&state, offset: 0, keyIdle: -1, typing: true)
        XCTAssertEqual(state.typingStrength(at: t0), 0)
        _ = sample(&state, offset: 0.1, keyIdle: .infinity, typing: true)
        XCTAssertEqual(state.typingStrength(at: t0.addingTimeInterval(0.1)), 0)
    }

    func testFastNearbyMouseTriggersOnceAndCooldown() {
        var state = DesktopPetCompanionState()
        XCTAssertFalse(sample(&state, offset: 0, pointer: center, hunt: true))
        let near = CGPoint(x: 650, y: 300)
        XCTAssertTrue(sample(&state, offset: 0.1, pointer: near, hunt: true),
                      "150pt / 0.1s = 1500pt/s，应触发")
        XCTAssertFalse(sample(&state, offset: 0.2, pointer: center, hunt: true),
                       "冷却期间不重复惊讶")
        XCTAssertFalse(sample(&state, offset: 7.5, pointer: center, hunt: true),
                       "大于采样跨度时不误判速度")
        XCTAssertTrue(sample(&state, offset: 7.6, pointer: near, hunt: true))
    }

    func testFarAwaySlowPointerAndReducedMotionNeverHunt() {
        var state = DesktopPetCompanionState()
        XCTAssertFalse(sample(&state, offset: 0, pointer: center, hunt: true))
        XCTAssertFalse(sample(&state, offset: 0.1, pointer: CGPoint(x: 520, y: 300), hunt: true),
                       "鼠标移动太慢")
        XCTAssertFalse(sample(&state, offset: 0.2, pointer: CGPoint(x: 880, y: 300), hunt: true),
                       "虽然很快但距离桌宠太远")
        state.reset()
        XCTAssertFalse(sample(&state, offset: 1, pointer: center, hunt: true))
        XCTAssertFalse(sample(&state, offset: 1.1, pointer: CGPoint(x: 650, y: 300),
                              hunt: true, reduce: true), "减弱动态效果优先")
    }

    func testVisibleTypingResponsePlaysOncePerRunAndWaitsForSeatedPose() {
        var state = DesktopPetCompanionState()
        func observe(_ date: Date) {
            _ = state.observe(now: date, pointer: nil, center: .zero, scale: 1,
                              keyIdle: 0, typingEnabled: true, huntEnabled: false, reduceMotion: false)
        }
        let pose = DesktopPetPose(image: "pet-sprite-front-sit-1")
        observe(t0)
        let seated = t0.addingTimeInterval(0.2)
        state.respondToVisibleTyping(at: seated)
        let peak = seated.addingTimeInterval(0.24)
        XCTAssertGreaterThan(state.decorate(pose, now: peak, motion: .full).lift, 5)
        let later = seated.addingTimeInterval(0.7)
        observe(later)
        state.respondToVisibleTyping(at: later)
        XCTAssertLessThanOrEqual(state.decorate(pose, now: later.addingTimeInterval(0.24), motion: .full).lift, 3)
        let nextRun = later.addingTimeInterval(6)
        observe(nextRun)
        state.respondToVisibleTyping(at: nextRun)
        XCTAssertGreaterThan(state.decorate(pose, now: nextRun.addingTimeInterval(0.24), motion: .full).lift, 5)
    }

    func testMotionDecorationIsTemporaryAndRespectReducedMotion() {
        var state = DesktopPetCompanionState()
        _ = sample(&state, offset: 0, keyIdle: 0.05, typing: true)
        let pose = DesktopPetPose(image: "pet-sprite-front-sit-1")
        XCTAssertEqual(state.decorate(pose, now: t0, motion: .reduced), pose)
        XCTAssertNotEqual(state.decorate(pose, now: t0.addingTimeInterval(0.1), motion: .full), pose)
        XCTAssertEqual(state.decorate(pose, now: t0.addingTimeInterval(1.5), motion: .full), pose)
    }
    func testArticulatedGazeAndDistance() {
        let center = CGPoint(x: 500, y: 300)
        let now = Date(timeIntervalSinceReferenceDate: 800_000_000)
        let near = DesktopPetArticulationLogic.pose(
            pointer: CGPoint(x: 620, y: 360), center: center, scale: 1,
            headTracking: true, typingStrength: 0, now: now,
            reduceMotion: false, lowPower: false)
        XCTAssertEqual(near?.headYaw, 0.5)
        XCTAssertEqual(near?.headPitch, 0.25)
        XCTAssertNil(DesktopPetArticulationLogic.pose(
            pointer: CGPoint(x: 2000, y: 360), center: center, scale: 1,
            headTracking: true, typingStrength: 0, now: now,
            reduceMotion: false, lowPower: false))
    }

    func testArticulatedPawsAlternateAndPowerModeDisablesThem() {
        let center = CGPoint(x: 500, y: 300)
        let t = Date(timeIntervalSinceReferenceDate: 800_000_000.125)
        let first = DesktopPetArticulationLogic.pose(
            pointer: nil, center: center, scale: 1, headTracking: false,
            typingStrength: 0.8, now: t, reduceMotion: false, lowPower: false)
        let second = DesktopPetArticulationLogic.pose(
            pointer: nil, center: center, scale: 1, headTracking: false,
            typingStrength: 0.8,
            now: t.addingTimeInterval(0.5 / DesktopPetArticulationLogic.typingFrequency),
            reduceMotion: false, lowPower: false)
        XCTAssertGreaterThan(first!.leftPaw, 0)
        XCTAssertEqual(first!.rightPaw, 0, accuracy: 0.001)
        XCTAssertEqual(second!.leftPaw, 0, accuracy: 0.001)
        XCTAssertGreaterThan(second!.rightPaw, 0)
        XCTAssertNil(DesktopPetArticulationLogic.pose(
            pointer: center, center: center, scale: 1, headTracking: true,
            typingStrength: 1, now: t, reduceMotion: true, lowPower: false))
        XCTAssertNil(DesktopPetArticulationLogic.pose(
            pointer: center, center: center, scale: 1, headTracking: true,
            typingStrength: 1, now: t, reduceMotion: false, lowPower: true))
    }

    func testArticulationPreferencesReadOldSettings() throws {
        let legacy = try JSONDecoder().decode(DesktopPetSettings.self, from: Data("{}".utf8))
        XCTAssertFalse(legacy.headParallax)
        XCTAssertFalse(legacy.mouseButtonCompanion)
        let custom = DesktopPetSettings(typingCompanion: true, mouseHunt: true, headParallax: true)
        let restored = try JSONDecoder().decode(DesktopPetSettings.self,
                                                from: JSONEncoder().encode(custom))
        XCTAssertTrue(restored.headParallax)
        XCTAssertTrue(restored.typingCompanion)
        XCTAssertTrue(restored.mouseHunt)
        XCTAssertFalse(restored.mouseButtonCompanion)
        let mouse = DesktopPetSettings(mouseButtonCompanion: true)
        let mouseRestored = try JSONDecoder().decode(DesktopPetSettings.self,
                                                   from: JSONEncoder().encode(mouse))
        XCTAssertTrue(mouseRestored.mouseButtonCompanion)
    }


    func testMouseButtonPawsDoNotNeedKeyboardEvents() {
        let now = t0
        func pose(_ buttons: Int, lowPower: Bool = false, reduceMotion: Bool = false) -> DesktopPetArticulation? {
            DesktopPetArticulationLogic.pose(pointer: nil, center: center, scale: 1,
                headTracking: false, typingStrength: 0, now: now,
                reduceMotion: reduceMotion, lowPower: lowPower, pressedMouseButtons: buttons)
        }
        XCTAssertNil(pose(0), "默认未按鼠标，不动")
        XCTAssertEqual(pose(1)?.leftPaw, 0.9)
        XCTAssertEqual(pose(1)?.rightPaw, 0)
        XCTAssertEqual(pose(2)?.leftPaw, 0)
        XCTAssertEqual(pose(2)?.rightPaw, 0.9)
        XCTAssertEqual(pose(3)?.leftPaw, 0.9)
        XCTAssertEqual(pose(3)?.rightPaw, 0.9)
        XCTAssertNil(pose(1, lowPower: true))
        XCTAssertNil(pose(2, reduceMotion: true))
    }

    func testLaptopOpensAfterSustainedTypingAndClosesAfterPause() {
        var state = DesktopPetCompanionState()
        for i in 0..<8 { _ = sample(&state, offset: Double(i) * 0.1, keyIdle: 0.05, typing: true) }
        XCTAssertFalse(state.laptop(at: t0.addingTimeInterval(0.7)))
        _ = sample(&state, offset: 0.9, keyIdle: 0.05, typing: true)
        XCTAssertTrue(state.laptop(at: t0.addingTimeInterval(0.9)))
        XCTAssertTrue(state.laptop(at: t0.addingTimeInterval(5.8)))
        _ = sample(&state, offset: 6, keyIdle: 5.1, typing: true)
        XCTAssertFalse(state.laptop(at: t0.addingTimeInterval(6)))
    }

    func testRepeatedPollsAfterShortBurstDoNotOpenLaptop() {
        var state = DesktopPetCompanionState()
        _ = sample(&state, offset: 0, keyIdle: 0, typing: true)
        _ = sample(&state, offset: 0.4, keyIdle: 0, typing: true)
        _ = sample(&state, offset: 0.9, keyIdle: 0.5, typing: true)
        XCTAssertFalse(state.laptop(at: t0.addingTimeInterval(0.9)))
        XCTAssertEqual(state.typingStrength(at: t0.addingTimeInterval(1.5)), 0)
    }

    func testLaptopHoldStartsAtLastKeyInsteadOfLastPoll() {
        var state = DesktopPetCompanionState()
        _ = sample(&state, offset: 0, keyIdle: 0, typing: true)
        _ = sample(&state, offset: 1, keyIdle: 0, typing: true)
        _ = sample(&state, offset: 1.5, keyIdle: 0.5, typing: true)
        XCTAssertTrue(state.laptop(at: t0.addingTimeInterval(5.9)))
        XCTAssertFalse(state.laptop(at: t0.addingTimeInterval(6.1)))
    }

    func testLaptopRunRestartsAfterGapAndIgnoresASingleKey() {
        var state = DesktopPetCompanionState()
        _ = sample(&state, offset: 0, keyIdle: 0, typing: true)
        _ = sample(&state, offset: 0.45, keyIdle: 0.45, typing: true)
        _ = sample(&state, offset: 0.9, keyIdle: 0.9, typing: true)
        XCTAssertFalse(state.laptop(at: t0.addingTimeInterval(0.9)))

        _ = sample(&state, offset: 2.1, keyIdle: 0, typing: true)
        _ = sample(&state, offset: 2.5, keyIdle: 0, typing: true)
        XCTAssertFalse(state.laptop(at: t0.addingTimeInterval(2.5)))
        _ = sample(&state, offset: 3, keyIdle: 0, typing: true)
        XCTAssertTrue(state.laptop(at: t0.addingTimeInterval(3)))
    }

    func testPausedKeyDoesNotReplayOnResume() {
        var state = DesktopPetCompanionState()
        state.pause(at: t0)
        _ = sample(&state, offset: 0.1, keyIdle: 0.3, typing: true)
        XCTAssertFalse(state.needsSmooth(at: t0.addingTimeInterval(0.1)))
        _ = sample(&state, offset: 0.2, keyIdle: 0.05, typing: true)
        XCTAssertTrue(state.needsSmooth(at: t0.addingTimeInterval(0.2)))
        _ = sample(&state, offset: 0.3, typing: false, hunt: true)
        _ = sample(&state, offset: 0.4, keyIdle: 0.25, typing: true)
        XCTAssertFalse(state.needsSmooth(at: t0.addingTimeInterval(0.4)))
    }

    func testTypingBeatDeduplicatesAndAlternates() {
        var state = DesktopPetCompanionState()
        _ = sample(&state, offset: 0, keyIdle: 0.08, typing: true)
        XCTAssertGreaterThan(state.typingBeat(at: t0), 0)
        XCTAssertGreaterThan(state.typingBeat(at: t0.addingTimeInterval(0.07)), 0.99)
        _ = sample(&state, offset: 0.25, keyIdle: 0.33, typing: true)
        XCTAssertEqual(state.typingBeat(at: t0.addingTimeInterval(0.25)), 0)
        _ = sample(&state, offset: 0.3, keyIdle: 0, typing: true)
        let second = t0.addingTimeInterval(0.36)
        let pose = DesktopPetArticulationLogic.pose(pointer: nil, center: .zero, scale: 1,
            headTracking: false, typingStrength: 1, now: second, reduceMotion: false,
            lowPower: false, pressedMouseButtons: 1, typingBeat: state.typingBeat(at: second))
        XCTAssertEqual(pose?.leftPaw, 0.9)
        XCTAssertEqual(pose?.rightPaw, 1)
    }

    func testTypingDoesNotReplayAfterWakeOrDuringPause() {
        var state = DesktopPetCompanionState()
        _ = sample(&state, offset: 0, keyIdle: 0, typing: true)
        state.pause(at: t0.addingTimeInterval(0.04))
        _ = sample(&state, offset: 0.1, keyIdle: 0.09, typing: true)
        XCTAssertEqual(state.typingBeat(at: t0.addingTimeInterval(0.1)), 0)
        _ = sample(&state, offset: 0.2, keyIdle: 0.02, typing: true)
        XCTAssertGreaterThan(state.typingBeat(at: t0.addingTimeInterval(0.24)), 0)
        _ = sample(&state, offset: 0.25, keyIdle: 0, typing: true, reduce: true)
        XCTAssertFalse(state.animatingTyping(at: t0.addingTimeInterval(0.26)))
    }

    func testTypingClockRestsBeforeLaptopCloses() {
        var state = DesktopPetCompanionState()
        _ = sample(&state, offset: 0, keyIdle: 0, typing: true)
        state.respondToVisibleTyping(at: t0)
        XCTAssertTrue(state.animatingTyping(at: t0.addingTimeInterval(0.5)))
        _ = sample(&state, offset: 0.9, keyIdle: 0, typing: true)
        XCTAssertTrue(state.animatingTyping(at: t0.addingTimeInterval(1)))
        let rest = t0.addingTimeInterval(1.2)
        XCTAssertTrue(state.laptop(at: rest))
        XCTAssertFalse(state.animatingTyping(at: rest))
    }

    func testHeadFollowsElapsedTimeWithoutDelayingPaws() {
        var slow = DesktopPetHeadMotion()
        var fast = DesktopPetHeadMotion()
        let target = DesktopPetArticulation(headYaw: 1, headPitch: -1, leftPaw: 1, rightPaw: 0)
        for i in 0...2 {
            let frame = fast.follow(target, now: t0.addingTimeInterval(Double(i) / 20), enabled: true)
            XCTAssertEqual(frame?.leftPaw, 1)
            if i == 0 { XCTAssertEqual(frame, slow.follow(target, now: t0, enabled: true)) }
            if i == 2 {
                let other = slow.follow(target, now: t0.addingTimeInterval(0.1), enabled: true)
                XCTAssertEqual(frame?.headYaw ?? 0, other?.headYaw ?? -1, accuracy: 0.0001)
                XCTAssertGreaterThan(frame?.headYaw ?? 0, 0.7)
                XCTAssertLessThan(frame?.headYaw ?? 1, 1)
            }
        }
        XCTAssertNil(fast.follow(nil, now: t0.addingTimeInterval(0.15), enabled: false))
        XCTAssertNil(slow.follow(nil, now: t0.addingTimeInterval(5), enabled: true))
    }

    func testTypingRaisesRestingPandaAndPreservesTasks() throws {
        let later = t0.addingTimeInterval(12)
        let rests: [DesktopPetActivity] = [.curl(until: later), .sleep(since: t0), .peek(until: later),
            .yawn(since: t0), .stretch(since: t0), .walk(to: 600), .edgePause(until: later)]
        for style in [DesktopPetStyle.stroll, .sit, .curl] {
            for activity in rests {
                let original = DesktopPetState(x: 265, activity: activity, since: t0)
                let seated = try XCTUnwrap(DesktopPetBrain.seatForTyping(original, style: style, now: t0))
                XCTAssertEqual(seated.x, original.x)
                guard case .idle = seated.activity else { return XCTFail("打字时应坐起") }
            }
            let busy = DesktopPetState(x: 300, activity: .fileDelivery(to: 400), since: t0)
            XCTAssertNil(DesktopPetBrain.seatForTyping(busy, style: style, now: t0))
        }
        let focused = DesktopPetState(x: 300, activity: .sit, since: t0)
        XCTAssertEqual(DesktopPetBrain.seatForTyping(focused, style: .sit, now: t0), focused)
        XCTAssertNil(DesktopPetBrain.seatForTyping(focused, style: .hang, now: t0))
        XCTAssertNil(DesktopPetBrain.seatForTyping(focused, style: .side, now: t0))
    }
}
