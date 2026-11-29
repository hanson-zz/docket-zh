import Foundation
import XCTest

final class TimeInsightsHistoryTests: XCTestCase {
    func testLocalizedDurationAndNarrowClock() {
        XCTAssertEqual(TimeInsightsFormat.compactDuration(0), "0 分")
        XCTAssertEqual(TimeInsightsFormat.compactDuration(30), "不到 1 分")
        XCTAssertEqual(TimeInsightsFormat.compactDuration(6 * 3600 + 32 * 60), "6 小时 32 分")
        XCTAssertEqual(TimeInsightsFormat.compactDuration(6 * 3600 + 32 * 60, narrow: true), "6:32")
    }

    func testHistoryUsesOnlyRealDaysAndOrdersNewestFirst() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0)!
        let day = cal.date(from: DateComponents(year: 2026, month: 11, day: 27))!
        let active = ActivitySession(id: "active", start: day.addingTimeInterval(23.5 * 3600),
                                     end: day.addingTimeInterval(24.5 * 3600), bundleID: "code", appName: "Code")
        let idle = ActivitySession(id: "idle", start: day.addingTimeInterval(3 * 86400),
                                   end: day.addingTimeInterval(3 * 86400 + 600), bundleID: "browser",
                                   appName: "Browser", source: .idleForeground)
        let rows = TimeInsightsHistory.make([active, active, idle], calendar: cal)
        XCTAssertEqual(rows.count, 3)
        XCTAssertEqual(rows.map(\.active), [0, 1800, 1800])
        XCTAssertNil(rows[0].topApp)
        XCTAssertEqual(rows[1].topApp?.appName, "Code")
        XCTAssertEqual(rows[0].date, day.addingTimeInterval(3 * 86400))
        XCTAssertTrue(TimeInsightsHistory.make([], calendar: cal).isEmpty)
    }
}
