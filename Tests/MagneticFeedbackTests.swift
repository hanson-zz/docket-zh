import XCTest

final class MagneticFeedbackTests: XCTestCase {
    func testMinimalMeterPreservesEveryPercent() {
        for percent in 0...100 {
            let units = (0..<10).map { MinimalChargeState.fraction($0, percent: percent) }
            XCTAssertTrue(units.allSatisfy { (0...1).contains($0) })
            XCTAssertEqual(units.reduce(0, +) * 10, Double(percent), accuracy: 0.0001)
        }
    }

    func testMinimalChargeConfirmation() {
        let now = Date()
        var helper = ChargeHelperStatus(version: 1, supported: true, key: nil, inhibited: true,
                                        percent: 80, pluggedIn: true, updated: now)
        func state(_ level: Int?, power: Bool = true, charging: Bool = false,
                   limit: Int? = 80) -> MinimalChargeState {
            .resolve(percent: level, onPower: power, charging: charging, charged: false,
                     limit: limit, helper: helper, now: now)
        }
        XCTAssertEqual(state(nil), .unavailable)
        XCTAssertEqual(state(80, power: false), .battery)
        XCTAssertEqual(state(80, charging: true), .charging)
        XCTAssertEqual(state(80), .external)
        helper.verified = true
        XCTAssertEqual(state(80), .complete)
        XCTAssertEqual(state(79), .external)
        XCTAssertEqual(state(80, limit: nil), .external)
        helper.confirmedPauseUntil = now.addingTimeInterval(300)
        XCTAssertEqual(state(80), .external)
        helper.confirmedPauseUntil = nil
        helper.updated = now.addingTimeInterval(-121)
        XCTAssertEqual(state(80), .external)
        XCTAssertEqual(state(100, limit: nil), .complete)
    }

    func testLayoutTransition() {
        XCTAssertEqual(MagneticTileStyle.minimal.panelHeight, 320)
        XCTAssertEqual(MagneticTileStyle.lively.panelHeight, 388)
        XCTAssertEqual(MagneticTileStyle.mechanical.panelHeight, 414)
        XCTAssertEqual(MagneticTileStyle.transition, 0.25)
    }

    func testConnectorSizeDoesNotChangeDragGeometry() {
        let sizes: [(MagneticTileStyle, CGSize)] = [
            (.minimal, CGSize(width: 20, height: 27)),
            (.lively, CGSize(width: 22, height: 32)),
            (.mechanical, CGSize(width: 36, height: 62))
        ]
        for (style, expected) in sizes {
            for show in [false, true] {
                let size = CGSize(width: 286, height: style.sceneHeight)
                let layout = MagneticSceneLayout(style: style, size: size, showsPanda: show)
                XCTAssertEqual(layout.plug, expected)
                let originalWidth: CGFloat = style == .mechanical ? 36 : 28
                XCTAssertEqual(layout.dragWidth, originalWidth)
                XCTAssertEqual(layout.travel, min(size.width * 0.23, size.width - layout.socket.x - originalWidth - 8))
            }
        }
    }

    func testMagneticSceneKeepsSocketAndPlugInsidePanel() {
        for style in MagneticTileStyle.allCases {
            for width: CGFloat in [224, 240, 286, 320] {
                for show in [false, true] {
                    let size = CGSize(width: width, height: style.sceneHeight)
                    let layout = MagneticSceneLayout(style: style, size: size, showsPanda: show)
                    XCTAssertTrue(CGRect(origin: .zero, size: size).contains(layout.body))
                    XCTAssertGreaterThan(layout.travel, 30)
                    XCTAssertLessThanOrEqual(layout.socket.x + layout.plug.width + layout.travel, width - 7)
                    XCTAssertGreaterThan(layout.socket.y - layout.plug.height / 2 - 12, 0)
                    XCTAssertLessThan(layout.socket.y + layout.plug.height / 2 + 12, size.height)
                }
            }
        }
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
