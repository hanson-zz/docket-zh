import XCTest

final class SystemOverviewTests: XCTestCase {
    func testLegacyLayoutsAndSelection() {
        for (raw, width) in [("numbers", 320), ("rings", 380), ("liquid", 350), ("bars", 400), ("other", 320)] {
            let style = SystemOverview(WidgetConfig(["layout": .string(raw)]))
            XCTAssertEqual(style.width, CGFloat(width))
            XCTAssertEqual(style.keys(["memory", "bad", "memory", "cpu"], battery: false),
                           ["memory", "cpu", "disk", "network"])
            XCTAssertEqual(style.keys(["network", "disk"], battery: true),
                           ["network", "disk", "cpu", "memory", "battery"])
        }
    }

    func testTimeWindowDoesNotInventMissingMinutes() {
        let data = [0, 1, 1080, 1380, 1381, 1440, 1441].map {
            SystemMinuteSample(minute: $0, cpu: 0.3, memory: 0.6, network: 0, diskFree: 0)
        }
        XCTAssertEqual(SystemOverview.window(data, end: 1440, hours: 1).map(\.minute), [1381, 1440])
        XCTAssertEqual(SystemOverview.window(data, end: 1440, hours: 6).map(\.minute), [1380, 1381, 1440])
        XCTAssertEqual(SystemOverview.window(data, end: 1440, hours: 24).count, 5)
    }
}
