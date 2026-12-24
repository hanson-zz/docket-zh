import XCTest

final class LidAwakePolicyTests: XCTestCase {
    func testBatteryAndThermalLimits() {
        func check(_ level: Int?, ac: Bool = false, hot: Bool = false, power: Bool = false, protect: Bool = true) -> LidAwakePolicy.Block? {
            LidAwakePolicy.block(level: level, plugged: ac, hot: hot, requiresPower: power, protectBattery: protect)
        }
        XCTAssertEqual(check(nil, ac: true), .unavailable)
        XCTAssertEqual(check(100, ac: true, hot: true), .hot)
        XCTAssertEqual(check(50, power: true), .power)
        XCTAssertEqual(check(20), .low)
        XCTAssertNil(check(21))
        XCTAssertNil(check(15, ac: true))
        XCTAssertNil(check(19, protect: false))
    }

    func testDurationBounds() {
        XCTAssertEqual(LidAwakePolicy.seconds(Int.min), 60)
        XCTAssertEqual(LidAwakePolicy.seconds(30), 1800)
        XCTAssertEqual(LidAwakePolicy.seconds(Int.max), 14400)
    }

    func testPartialSecondDoesNotStopSessionEarly() {
        XCTAssertEqual(LidAwakePolicy.remaining(.milliseconds(1)), 1)
        XCTAssertEqual(LidAwakePolicy.remaining(.milliseconds(1000)), 1)
        XCTAssertEqual(LidAwakePolicy.remaining(.milliseconds(1001)), 2)
        XCTAssertEqual(LidAwakePolicy.remaining(.milliseconds(-10)), 0)
    }
}
