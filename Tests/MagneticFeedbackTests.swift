import XCTest

final class MagneticFeedbackTests: XCTestCase {
    func testLayoutTransition() {
        XCTAssertEqual(MagneticTileStyle.minimal.panelHeight, 320)
        XCTAssertEqual(MagneticTileStyle.lively.panelHeight, 388)
        XCTAssertEqual(MagneticTileStyle.mechanical.panelHeight, 414)
        XCTAssertEqual(MagneticTileStyle.transition, 0.25)
    }

    func testConnectorSizeDoesNotChangeDragGeometry() {
        let sizes: [(MagneticTileStyle, CGSize)] = [
            (.minimal, CGSize(width: 22, height: 30)),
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
