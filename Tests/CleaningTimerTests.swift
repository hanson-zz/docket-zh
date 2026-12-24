import XCTest

final class CleaningTimerTests: XCTestCase {
    func testDurationAndFallback() {
        for value in [30, 60, 120, 300] {
            XCTAssertEqual(CleaningTimer.duration(selection: value, custom: 90), value)
        }
        XCTAssertEqual(CleaningTimer.duration(selection: nil, custom: nil), 60)
        XCTAssertEqual(CleaningTimer.duration(selection: -3, custom: 90), 60)
        XCTAssertEqual(CleaningTimer.duration(selection: 0, custom: 85), 85)
        XCTAssertEqual(CleaningTimer.duration(selection: 0, custom: -1), 10)
        XCTAssertEqual(CleaningTimer.duration(selection: 0, custom: Int.max), 600)
    }

    func testCountdownAndExpiry() {
        var timer = CleaningTimer(seconds: 60)
        XCTAssertEqual(CleaningTimer.label(timer.remaining(at: 0)), "01:00")
        XCTAssertEqual(timer.remaining(at: 54.9), 6)
        XCTAssertEqual(CleaningTimer.label(timer.remaining(at: 55)), "00:05")
        timer.extend(at: 60)
        XCTAssertTrue(timer.tick(at: 60))
        XCTAssertEqual(timer.remaining(at: 99), 0)
    }

    func testEscapeNeedsContinuousHold() {
        var timer = CleaningTimer(seconds: 60)
        timer.press(.escape, down: true, at: 0)
        timer.press(.escape, down: false, at: 1.9)
        XCTAssertFalse(timer.tick(at: 2))
        timer.press(.escape, down: true, at: 3)
        timer.press(.escape, down: true, at: 4)
        XCTAssertFalse(timer.tick(at: 4.9))
        XCTAssertTrue(timer.tick(at: 5))
    }

    func testExtensionOncePerHoldAndCap() {
        var timer = CleaningTimer(seconds: 540)
        timer.press(.extend, down: true, at: 0)
        XCTAssertFalse(timer.tick(at: 2))
        XCTAssertFalse(timer.tick(at: 5))
        XCTAssertEqual(timer.remaining(at: 5), 565)
        timer.extend(at: 6)
        timer.extend(at: 7)
        XCTAssertEqual(timer.end, 600)
        XCTAssertTrue(timer.tick(at: 600))
    }

    func testReleaseBetweenTicksAndInterruptedHold() {
        var timer = CleaningTimer(seconds: 60)
        timer.press(.escape, down: true, at: 0)
        XCTAssertFalse(timer.tick(at: 1.99))
        XCTAssertTrue(timer.press(.escape, down: false, at: 2))
        timer.press(.extend, down: true, at: 3)
        XCTAssertFalse(timer.press(.extend, down: false, at: 5.01))
        XCTAssertEqual(timer.end, 90)
        timer.press(.escape, down: true, at: 6)
        timer.press(.extend, down: true, at: 6)
        timer.cancelHolds()
        XCTAssertFalse(timer.tick(at: 9))
        XCTAssertEqual(timer.end, 90)
    }
}
