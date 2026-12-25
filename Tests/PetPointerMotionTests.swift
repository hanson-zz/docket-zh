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
            motion.update(point: CGPoint(x: x, y: 0), now: t, leftAge: click ? 0 : .infinity, file: file)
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
        XCTAssertEqual(motion.action, .wake)
        move(84, 31.5)
        XCTAssertEqual(motion.action, .walk)
        XCTAssertTrue(motion.left)
    }

    func testShakeAndCooldown() {
        var motion = PetPointerMotion()
        for i in 0...12 {
            let point = CGPoint(x: i.isMultiple(of: 2) ? 0 : 100, y: 20)
            motion.update(point: point, now: Double(i) * 0.1, file: false)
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

    func testIndependentClicksAndRepeatedSamples() {
        var pet = PetPointerMotion()
        pet.update(point: .zero, now: 1, leftAge: 0)
        XCTAssertEqual(pet.paw, .left)
        XCTAssertEqual(pet.sprite(now: 1), "pet-sprite-front-wave-1")
        pet.update(point: .zero, now: 1.06, leftAge: 0.06)
        XCTAssertEqual(pet.since, 1)
        pet.update(point: .zero, now: 1.12, leftAge: 0.12, rightAge: 0)
        XCTAssertEqual(pet.paw, .right)
        XCTAssertEqual(pet.sprite(now: 1.12), "pet-sprite-front-wave-2")
        pet.update(point: .zero, now: 1.15, leftAge: 0, rightAge: 0.03)
        XCTAssertEqual(pet.paw, .both)
        pet.update(point: .zero, now: 1.2, leftAge: 0, file: true)
        XCTAssertEqual(pet.action, .carry)
    }

    func testRestAndInterruptions() {
        var pet = PetPointerMotion()
        let samples: [(Double, PetPointerMotion.Action)] = [
            (0, .sit), (15, .stretch), (17, .sit), (28, .yawn), (29.5, .lie), (30, .sleep)
        ]
        for (time, expected) in samples {
            pet.update(point: .zero, now: time)
            XCTAssertEqual(pet.action, expected)
        }
        pet.update(point: .zero, now: 30.1, rightAge: 0)
        XCTAssertEqual(pet.action, .wave)
    }

    func testCadenceAndDirectionChange() {
        var pet = PetPointerMotion()
        pet.update(point: .zero, now: 0)
        pet.update(point: CGPoint(x: 6, y: 0), now: 0.05)
        let first = pet.phase
        pet.update(point: CGPoint(x: 33, y: 0), now: 0.10)
        XCTAssertGreaterThan(pet.phase - first, first)
        pet.update(point: CGPoint(x: 31, y: 0), now: 0.15)
        XCTAssertFalse(pet.left)
        pet.update(point: CGPoint(x: 20, y: 0), now: 0.20)
        XCTAssertTrue(pet.left)
        XCTAssertEqual(pet.action, .turn)
        pet.update(point: CGPoint(x: 6, y: 0), now: 0.32)
        XCTAssertEqual(pet.action, .walk)
    }

    func testBrakingAndDisplayChange() {
        var pet = PetPointerMotion()
        let screen = CGRect(x: 0, y: 0, width: 1200, height: 900)
        func follow(_ x: CGFloat, _ t: Double, _ bounds: CGRect) -> CGFloat {
            let point = CGPoint(x: x, y: 300)
            pet.update(point: point, now: t)
            let rect = pet.follow(point: point, bounds: bounds, side: 52)
            XCTAssertTrue(bounds.contains(rect))
            XCTAssertFalse(rect.contains(point))
            return rect.minX
        }
        XCTAssertEqual(follow(100, 0, screen), 112)
        let first = follow(120, 0.05, screen)
        let second = follow(120, 0.10, screen)
        XCTAssertGreaterThan(first, 112)
        XCTAssertGreaterThan(second, first)
        XCTAssertLessThan(second, 132)
        XCTAssertEqual(follow(120, 0.34, screen), 132)
        XCTAssertEqual(follow(-500, 0.4, screen.offsetBy(dx: -1200, dy: 0)), -488)
    }
}
