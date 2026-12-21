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

extension MagneticPowerTests {
    func testPandaFollowsBatteryInsteadOfDrag() {
        let now = Date()
        func phase(_ level: Int?, plugged: Bool = true, charging: Bool = false,
                   charged: Bool = false) -> MagneticPandaPhase? {
            MagneticPandaPhase.resolve(percent: level, onPower: plugged, charging: charging,
                                       charged: charged, pulse: nil, now: now)
        }
        XCTAssertNil(phase(nil))
        XCTAssertNil(phase(101))
        XCTAssertEqual(phase(19, plugged: false), .low)
        XCTAssertEqual(phase(20, plugged: false), .battery)
        XCTAssertEqual(phase(19, charging: true), .charging)
        XCTAssertEqual(phase(82), .resting)
        XCTAssertEqual(phase(82, charged: true), .full)
        XCTAssertEqual(phase(100), .full)
    }

    func testPandaCelebrationExpiresAndUnplugWins() {
        let now = Date()
        let pulse = BatteryPandaCue.fullPulse(at: now)
        func pose(_ time: Date, plugged: Bool = true) -> PandaState? {
            MagneticPandaPhase.resolve(percent: 85, onPower: plugged, charging: false,
                                       charged: false, pulse: pulse, now: time)?.pose
        }
        XCTAssertEqual(pose(now), .done)
        XCTAssertEqual(pose(now, plugged: false), .idle)
        XCTAssertEqual(pose(pulse.until), .rest)
    }
}

extension MagneticPowerTests {
    func testStyleFallbackAndBatteryIdle() {
        XCTAssertEqual(MagneticTileStyle.stored(""), .lively)
        XCTAssertEqual(MagneticTileStyle.stored("mechanical"), .mechanical)
        XCTAssertEqual(MagneticTileStyle.stored("minimal"), .minimal)
        XCTAssertEqual(MagneticPandaPhase.battery.pose, .idle)
    }

    func testSegmentsPreserveEveryPercentage() {
        for percent in 0...100 {
            let filled = (0..<5).map { MagneticTileStyle.segment($0, percent: percent) }
            XCTAssertTrue(filled.allSatisfy { (0...1).contains($0) })
            XCTAssertEqual(filled.reduce(0, +) * 20, Double(percent), accuracy: 0.00001)
        }
    }

    func testMagneticShelfKeepsOriginalFootprint() {
        let tile = WidgetInstance(kind: .battery, config: WidgetConfig(["layout": .string("magnetic")]))
        XCTAssertEqual(WidgetCatalog.contentSize(tile, position: .bottom).width, 148)
        XCTAssertEqual(WidgetCatalog.contentSize(tile, position: .bottom).height, 58)
        XCTAssertEqual(WidgetCatalog.contentSize(tile, position: .left).width, 76)
        XCTAssertEqual(WidgetCatalog.contentSize(tile, position: .left).height, 86)
    }
}

extension MagneticPowerTests {
    func testMechanicalPandaAndTerminalClearance() {
        let tile = WidgetInstance(kind: .battery, config: WidgetConfig(["layout": .string("magnetic")]))
        for position in DockPosition.allCases {
            let size = WidgetCatalog.contentSize(tile, position: position)
            let fit = MagneticTileFit(vertical: position.isVertical, mechanical: true)
            let available = size.width - 2 * DockMetrics.cardInset
            if position.isVertical {
                XCTAssertLessThanOrEqual(max(fit.portrait, fit.digits), available)
                XCTAssertGreaterThanOrEqual((size.width - fit.digits) / 2, fit.rim + 7 + 2)
            } else {
                XCTAssertLessThanOrEqual(fit.portrait + 6 + fit.digits + fit.trailing, available)
                let gap = (size.height - fit.panda) / 2 - fit.rim - 3.4
                XCTAssertGreaterThan(gap, 2)
                XCTAssertGreaterThan(gap + fit.lift(.resting), 6)
                XCTAssertEqual(fit.terminal, 9)
            }
            let lively = MagneticTileFit(vertical: position.isVertical, mechanical: false)
            XCTAssertEqual(lively.panda, position.isVertical ? 40 : 48)
            XCTAssertEqual(lively.trailing, 0)
            XCTAssertEqual(lively.lift(.resting), 0)
        }
    }
}

extension MagneticPowerTests {
    func testTerminalUsesActualPowerEvenDuringCelebration() {
        let now = Date()
        let pulse = BatteryPandaCue.fullPulse(at: now)
        XCTAssertEqual(MagneticPandaPhase.resolve(percent: 80, onPower: true, charging: false,
                                                   charged: false, pulse: pulse, now: now), .celebrate)
        let resting = MagneticPandaPhase.steady(percent: 80, onPower: true, charging: false, charged: false)
        XCTAssertEqual(resting, .resting)
        XCTAssertEqual(resting?.lightsTerminal, false)
        XCTAssertTrue(MagneticPandaPhase.charging.lightsTerminal)
        XCTAssertTrue(MagneticPandaPhase.full.lightsTerminal)
        XCTAssertFalse(MagneticPandaPhase.low.lightsTerminal)
        XCTAssertFalse(MagneticPandaPhase.battery.lightsTerminal)
        XCTAssertFalse(MagneticPandaPhase.celebrate.lightsTerminal)
        XCTAssertNil(MagneticPandaPhase.steady(percent: nil, onPower: true, charging: true, charged: false))
    }

    func testOnlyMechanicalSleepingPoseMovesUp() {
        for vertical in [true, false] {
            let fit = MagneticTileFit(vertical: vertical, mechanical: true)
            XCTAssertEqual(fit.lift(.resting), 5.5)
            XCTAssertEqual(fit.lift(.celebrate), 0)
            XCTAssertEqual(MagneticTileFit(vertical: vertical, mechanical: false).lift(.resting), 0)
        }
    }
}
