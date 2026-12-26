import XCTest

final class VisualPollingTests: XCTestCase {
    func testSleepAndSessionOverlap() {
        var pause = VisualPause()
        pause.set(.display, active: true)
        pause.set(.system, active: true)
        pause.set(.session, active: true)
        pause.set(.system, active: false)
        pause.set(.system, active: false)
        XCTAssertTrue(pause.paused)
        pause.set(.display, active: false)
        XCTAssertTrue(pause.paused)
        pause.set(.session, active: false)
        XCTAssertFalse(pause.paused)
    }

    func testOnlyHiddenStationaryShelfSlowsDown() {
        var poll = ShelfPolling()
        poll.update(point: .zero, now: 10, interacting: false)
        poll.update(point: .zero, now: 11.99, interacting: false)
        XCTAssertFalse(poll.slow)
        poll.update(point: .zero, now: 12, interacting: false)
        XCTAssertTrue(poll.slow)
        let next = CGPoint(x: 1, y: 0)
        poll.update(point: next, now: 12.1, interacting: false)
        XCTAssertFalse(poll.slow)
        poll.update(point: next, now: 18, interacting: true)
        XCTAssertFalse(poll.slow)
    }

    func testRejectedContactsStillProcessLift() {
        var gesture = EdgeGesture()
        gesture.reject(.multiple)
        XCTAssertTrue(gesture.canSkipSample(count: 2))
        XCTAssertTrue(gesture.canSkipSample(count: 1))
        XCTAssertFalse(gesture.canSkipSample(count: 0))
        _ = gesture.sample(nil, count: 0, time: 1, settings: TrackpadEdges())
        XCTAssertFalse(gesture.canSkipSample(count: 1))
    }

    func testPointerDoesNotBounceAtCorner() {
        var pet = PetPointerMotion()
        let screen = CGRect(x: 0, y: 0, width: 1000, height: 800)
        for (i, distance) in [63, 65, 63, 66, 75].enumerated() {
            let point = CGPoint(x: 1000 - distance, y: distance)
            pet.update(point: point, now: Double(i) * 0.05)
            let frame = pet.follow(point: point, bounds: screen, side: 52)
            XCTAssertTrue(screen.contains(frame))
            XCTAssertFalse(frame.contains(point))
            XCTAssertEqual(frame.midX < point.x, distance < 72)
            XCTAssertEqual(frame.midY > point.y, distance < 72)
        }
    }
}
