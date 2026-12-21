import XCTest

final class MagneticPowerTests: XCTestCase {
    func testSignedBatteryPower() {
        XCTAssertEqual(MagneticPower.watts(milliamps: 2000, millivolts: 12000), 24)
        XCTAssertEqual(MagneticPower.watts(milliamps: -2000, millivolts: 12000), -24)
        XCTAssertNil(MagneticPower.watts(milliamps: nil, millivolts: 12000))
        XCTAssertNil(MagneticPower.watts(milliamps: Int.max, millivolts: 12000))
    }

    func testDirectionalSnap() {
        XCTAssertFalse(MagneticPower.accepts(dx: 45, dy: 0, travel: 100, detached: false))
        XCTAssertFalse(MagneticPower.accepts(dx: 90, dy: 110, travel: 100, detached: false))
        XCTAssertTrue(MagneticPower.accepts(dx: 80, dy: 2, travel: 100, detached: false))
        XCTAssertTrue(MagneticPower.accepts(dx: -60, dy: 2, travel: 100, detached: true))
        XCTAssertFalse(MagneticPower.accepts(dx: 80, dy: 2, travel: 100, detached: true))
    }

    func testPauseCannotReplay() {
        let now = Date()
        let end = now.addingTimeInterval(3600)
        for (ac, level) in [(false, 80 as Int?), (true, 20), (true, nil)] {
            var session = ChargePauseSession(previous: nil)
            XCTAssertEqual(session.update(until: end, now: now, plugged: true, percent: 80), end)
            XCTAssertNil(session.update(until: end, now: now, plugged: ac, percent: level))
            XCTAssertNil(session.update(until: end, now: now, plugged: true, percent: 80))
        }
        var session = ChargePauseSession(previous: end)
        XCTAssertNil(session.update(until: end, now: now, plugged: true, percent: 80))
        XCTAssertNil(session.update(until: end.addingTimeInterval(10), now: now, plugged: true, percent: 80))
        XCTAssertNil(session.update(until: end, now: end, plugged: true, percent: 80))
    }

    func testLicenseAndOldSettings() throws {
        let old = Data(#"{"enabled":true,"limit":85,"buffer":3}"#.utf8)
        var config = try ChargeHelperFiles.decoder().decode(ChargeLimitConfig.self, from: old)
        XCTAssertNil(config.pauseUntil)
        config.pauseUntil = Date()
        XCTAssertNil(ProLicenseGate.chargeLimitConfig(config, unlocked: false).pauseUntil)
        XCTAssertEqual(ProLicenseGate.chargeLimitConfig(config, unlocked: true), config)
    }
}
