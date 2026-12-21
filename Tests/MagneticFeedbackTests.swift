import XCTest

final class MagneticFeedbackTests: XCTestCase {
    func testLayoutTransition() {
        XCTAssertEqual(MagneticTileStyle.minimal.panelHeight, 320)
        for style in [MagneticTileStyle.lively, .mechanical] {
            XCTAssertEqual(style.panelHeight, 380)
            XCTAssertEqual(style.sceneHeight - MagneticTileStyle.minimal.sceneHeight, 60)
        }
        XCTAssertEqual(MagneticTileStyle.transition, 0.25)
    }

    func testStartupAndConnectionChanges() {
        var t = MagneticCueTracker()
        XCTAssertNil(t.sample(connected: true, percent: 80, charged: false, charging: true))
        XCTAssertNil(t.sample(connected: true, percent: 80, charged: false, charging: false))
        XCTAssertEqual(t.sample(connected: false, percent: 80, charged: false, charging: false), .disconnect)
        XCTAssertNil(t.sample(connected: false, percent: 79, charged: false, charging: false))
        XCTAssertEqual(t.sample(connected: true, percent: 79, charged: false, charging: false), .connect)
        XCTAssertNil(t.sample(connected: true, percent: 79, charged: false, charging: true))
    }

    func testCompletionRequiresAnActualChargingSession() {
        var t = MagneticCueTracker()
        XCTAssertNil(t.sample(connected: true, percent: 100, charged: true, charging: false))
        XCTAssertNil(t.sample(connected: true, percent: 94, charged: false, charging: true))
        XCTAssertEqual(t.sample(connected: true, percent: 100, charged: true, charging: false), .complete)
        XCTAssertNil(t.sample(connected: true, percent: 99, charged: false, charging: true))
        XCTAssertNil(t.sample(connected: true, percent: 100, charged: true, charging: false))
    }

    func testDuplicateSounds() {
        var t = MagneticCueTracker()
        let now = Date()
        XCTAssertTrue(t.accept(.connect, now: now))
        XCTAssertFalse(t.accept(.connect, now: now.addingTimeInterval(0.5)))
        XCTAssertTrue(t.accept(.disconnect, now: now.addingTimeInterval(0.6)))
        XCTAssertTrue(t.accept(.connect, now: now.addingTimeInterval(2)))
    }
}
