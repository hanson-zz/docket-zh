import XCTest

final class PetPointerMotionTests: XCTestCase {
    func testOldSettingsAndMutualExclusion() throws {
        let legacy = try JSONDecoder().decode(DesktopPetSettings.self, from: Data(#"{"pointerPeek":true}"#.utf8))
        XCTAssertTrue(legacy.pointerPeek)
        XCTAssertFalse(legacy.pointerCompanion)
        var next = legacy
        next.pointerCompanion = true
        let restored = try JSONDecoder().decode(DesktopPetSettings.self, from: JSONEncoder().encode(next))
        XCTAssertTrue(restored.pointerCompanion)
        XCTAssertFalse(restored.pointerPeek)
    }

    func testInteractionPriorityAndSleep() {
        var motion = PetPointerMotion()
        func move(_ x: CGFloat, _ t: Double, click: Bool = false, file: Bool = false) {
            motion.update(point: CGPoint(x: x, y: 0), now: t, clicked: click, file: file)
        }
        move(0, 0)
        move(12, 0.1)
        XCTAssertEqual(motion.action, .walk)
        move(95, 0.2)
        XCTAssertEqual(motion.action, .run)
        move(95, 0.3, click: true)
        XCTAssertEqual(motion.action, .wave)
        move(95, 0.4, file: true)
        XCTAssertEqual(motion.action, .carry)
        move(95, 1)
        XCTAssertEqual(motion.action, .sit)
        move(95, 31)
        XCTAssertEqual(motion.action, .sleep)
        move(90, 31.1)
        XCTAssertEqual(motion.action, .walk)
        XCTAssertTrue(motion.left)
    }

    func testShakeAndCooldown() {
        var motion = PetPointerMotion()
        for i in 0...12 {
            let point = CGPoint(x: i.isMultiple(of: 2) ? 0 : 100, y: 20)
            motion.update(point: point, now: Double(i) * 0.1, clicked: false, file: false)
            if i == 3 { XCTAssertNotEqual(motion.action, .roll) }
            if i == 4 { XCTAssertEqual(motion.action, .roll) }
        }
        XCTAssertNotEqual(motion.action, .roll)
    }

    func testPointerStaysClearOnSecondaryDisplay() {
        let screen = CGRect(x: -1440, y: -60, width: 1440, height: 900)
        for x: CGFloat in [-1440, -900, -1] {
            for y: CGFloat in [-60, 20, 839] {
                let point = CGPoint(x: x, y: y)
                let frame = PetPointerMotion.frame(point: point, bounds: screen, side: 52)
                XCTAssertTrue(screen.contains(frame))
                XCTAssertFalse(frame.contains(point))
            }
        }
    }
}
