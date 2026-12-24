import XCTest

final class TrackpadEdgesTests: XCTestCase {
    private var config: TrackpadEdges {
        var settings = TrackpadEdges()
        settings.enabled = true
        return settings
    }

    private let right = CGPoint(x: 0.97, y: 0.5)
    private let up = CGPoint(x: 0.97, y: 0.6)

    func testDefaultsAndLicense() throws {
        XCTAssertFalse(TrackpadEdges().enabled)
        var saved = config
        saved.swapped = true
        saved.requireFn = true
        saved.step = .ten
        let free = saved.effective(unlocked: false, backlight: true)
        XCTAssertEqual(free.control(.right), .volume)
        XCTAssertNil(free.control(.left))
        XCTAssertNil(free.control(.top))
        XCTAssertFalse(free.requireFn)
        XCTAssertFalse(free.doubleTap)
        XCTAssertEqual(free.step, .smooth)
        let pro = saved.effective(unlocked: true, backlight: false)
        XCTAssertEqual(pro.control(.left), .volume)
        XCTAssertEqual(pro.control(.right), .display)
        XCTAssertNil(pro.control(.top))
        XCTAssertEqual(try JSONDecoder().decode(TrackpadEdges.self, from: JSONEncoder().encode(saved)), saved)
    }

    func testWidthCornersAndDisabledEdges() {
        var settings = config
        let point = CGPoint(x: 0.06, y: 0.5)
        settings.width = .narrow
        XCTAssertNil(settings.edge(at: point))
        settings.width = .wide
        XCTAssertEqual(settings.edge(at: point), .left)
        XCTAssertEqual(settings.edge(at: CGPoint(x: 1, y: 1)), .right)
        settings.right = false
        XCTAssertEqual(settings.edge(at: CGPoint(x: 1, y: 1)), .top)
        XCTAssertNil(settings.edge(at: CGPoint(x: 0.5, y: 0)))
    }

    func testRejectUntilAllFingersLeave() {
        for (point, count, pressed) in [(CGPoint(x: 0.5, y: 0.5), 1, false),
                                        (right, 2, false), (right, 1, true),
                                        (CGPoint(x: 0.91, y: 0.5), 1, false)] {
            var gesture = EdgeGesture()
            _ = gesture.sample(right, count: 1, time: 0, settings: config)
            XCTAssertNil(gesture.sample(point, count: count, time: 0.12, settings: config, pressed: pressed))
            XCTAssertNil(gesture.sample(up, count: 1, time: 0.25, settings: config))
            XCTAssertNil(gesture.sample(nil, count: 0, time: 0.3, settings: config))
            _ = gesture.sample(right, count: 1, time: 0.4, settings: config)
            XCTAssertNotNil(gesture.sample(up, count: 1, time: 0.6, settings: config))
        }
    }

    func testCenterStartAndFn() {
        var settings = config
        settings.requireFn = true
        for fn in [true, false] {
            var gesture = EdgeGesture()
            let start = fn ? CGPoint(x: 0.5, y: 0.5) : right
            _ = gesture.sample(start, count: 1, time: 0, settings: settings, fn: fn)
            XCTAssertNil(gesture.sample(up, count: 1, time: 0.2, settings: settings, fn: true))
        }
    }

    func testThresholdsAndSteps() {
        var settings = config
        settings.step = .five
        var gesture = EdgeGesture()
        _ = gesture.sample(right, count: 1, time: 0, settings: settings)
        XCTAssertNil(gesture.sample(up, count: 1, time: 0.08, settings: settings))
        XCTAssertNil(gesture.sample(CGPoint(x: 0.97, y: 0.52), count: 1, time: 0.13, settings: settings))
        XCTAssertEqual(gesture.sample(up, count: 1, time: 0.2, settings: settings), .adjust(.volume, 0.1))
        XCTAssertNil(gesture.sample(up, count: 1, time: 0.3, settings: settings))
    }

    func testTopHorizontalFineAndLeftDown() {
        var gesture = EdgeGesture()
        _ = gesture.sample(CGPoint(x: 0.4, y: 0.98), count: 1, time: 0, settings: config)
        XCTAssertEqual(gesture.sample(CGPoint(x: 0.5, y: 0.98), count: 1, time: 0.15,
                                      settings: config, fine: true), .adjust(.keyboard, 0.03))
        gesture = EdgeGesture()
        _ = gesture.sample(CGPoint(x: 0.03, y: 0.5), count: 1, time: 0, settings: config)
        guard case .adjust(.display, let delta) = gesture.sample(
            CGPoint(x: 0.03, y: 0.4), count: 1, time: 0.2, settings: config) else { return XCTFail() }
        XCTAssertEqual(delta, -0.14, accuracy: 0.0001)
    }

    func testDoubleTapRequiresTwoShortStationaryTouches() {
        var gesture = EdgeGesture()
        for time in [0.0, 0.2, 1.0] {
            _ = gesture.sample(right, count: 1, time: time, settings: config)
            XCTAssertEqual(gesture.sample(nil, count: 0, time: time + 0.07, settings: config),
                           time == 0.2 ? .mute : nil)
        }
    }

    func testIdleCancellationDoesNotSwallowNextSwipe() {
        var gesture = EdgeGesture()
        gesture.cancel()
        _ = gesture.sample(right, count: 1, time: 0, settings: config)
        XCTAssertNotNil(gesture.sample(up, count: 1, time: 0.12, settings: config))
        gesture.cancel()
        XCTAssertNil(gesture.sample(right, count: 1, time: 0.3, settings: config))
        XCTAssertNil(gesture.activeEdge)
        XCTAssertEqual(gesture.rejection, .cancelled)
    }

    func testInitialDriftAndShortStep() {
        var gesture = EdgeGesture()
        var settings = config
        settings.step = .ten
        let end = CGPoint(x: 0.96, y: 0.528)
        _ = gesture.sample(right, count: 1, time: 0, settings: settings)
        XCTAssertNil(gesture.sample(CGPoint(x: 0.948, y: 0.509), count: 1, time: 0.04, settings: settings))
        XCTAssertNil(gesture.sample(end, count: 1, time: 0.09, settings: settings))
        XCTAssertEqual(gesture.sample(end, count: 1, time: 0.12, settings: settings), .adjust(.volume, 0.1))
        XCTAssertEqual(gesture.activeEdge, .right)
        XCTAssertNil(gesture.sample(end, count: 1, time: 0.2, settings: settings))
        XCTAssertNil(gesture.sample(CGPoint(x: 0.96, y: 0.59), count: 1, time: 0.24, settings: settings))
    }

    func testSensitivityAndDiagonalProtection() {
        for sensitivity in [TrackpadEdges.Sensitivity.low, .medium, .high] {
            var settings = config
            settings.sensitivity = sensitivity
            var gesture = EdgeGesture()
            _ = gesture.sample(right, count: 1, time: 0, settings: settings)
            XCTAssertNil(gesture.sample(CGPoint(x: 0.94, y: 0.53), count: 1, time: 0.12, settings: settings))
            let action = gesture.sample(CGPoint(x: 0.97, y: 0.523), count: 1, time: 0.15, settings: settings)
            XCTAssertEqual(action != nil, sensitivity == .high)
        }
    }

    func testFineModeDoesNotSpendPriorRemainder() {
        var settings = config
        settings.step = .ten
        var gesture = EdgeGesture()
        _ = gesture.sample(right, count: 1, time: 0, settings: settings)
        XCTAssertEqual(gesture.sample(up, count: 1, time: 0.15, settings: settings), .adjust(.volume, 0.1))
        XCTAssertNil(gesture.sample(up, count: 1, time: 0.18, settings: settings, fine: true))
        XCTAssertNil(gesture.sample(up, count: 1, time: 0.2, settings: settings))
    }

    func testStaleAndInvalidSamplesRequireNewTouch() {
        for (point, time) in [(up, 0.11), (up, Double.infinity), (CGPoint(x: 0.97, y: 1.2), 0.2)] {
            var gesture = EdgeGesture()
            _ = gesture.sample(right, count: 1, time: 0, settings: config)
            XCTAssertNotNil(gesture.sample(up, count: 1, time: 0.15, settings: config))
            XCTAssertNil(gesture.sample(point, count: 1, time: time, settings: config))
            XCTAssertFalse(gesture.adjusting)
            XCTAssertNil(gesture.sample(right, count: 1, time: 0.3, settings: config))
            _ = gesture.sample(nil, count: 0, time: 0.4, settings: config)
            _ = gesture.sample(right, count: 1, time: 0.5, settings: config)
            XCTAssertNotNil(gesture.sample(up, count: 1, time: 0.65, settings: config))
        }
    }
}
