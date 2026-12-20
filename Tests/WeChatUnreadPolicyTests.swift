import XCTest

final class WeChatUnreadPolicyTests: XCTestCase {
    private var policy = WeChatUnreadPolicy()

    private func sample(_ value: LiveBadgeReading, _ time: Double, seconds: Int = 30, quiet: Bool = false) -> Int? {
        policy.sample(value, at: Date(timeIntervalSince1970: time), seconds: seconds, quiet: quiet)
        return policy.visibleCount
    }

    func testIncreaseExtendsButDecreaseDoesNot() {
        XCTAssertEqual(sample(.count(2), 0), 2)
        XCTAssertEqual(sample(.count(3), 20), 3)
        XCTAssertEqual(sample(.count(1), 49), 1)
        XCTAssertNil(sample(.count(1), 50))
        XCTAssertNil(sample(.count(1), 60))
        XCTAssertEqual(sample(.count(2), 61), 2)
    }

    func testDismissAndReset() {
        XCTAssertEqual(sample(.count(1), 0), 1)
        policy.dismiss()
        XCTAssertNil(sample(.count(1), 2))
        XCTAssertNil(sample(.count(0), 4))
        XCTAssertEqual(sample(.count(1), 6), 1)
    }

    func testQuietAndUnreadableDoNotReplay() {
        XCTAssertNil(sample(.count(3), 0, quiet: true))
        XCTAssertNil(sample(.count(3), 2))
        XCTAssertEqual(sample(.count(4), 4), 4)
        XCTAssertNil(sample(.unknown, 6))
        XCTAssertNil(sample(.count(4), 8))
        XCTAssertNil(sample(.mark, 10))
        XCTAssertEqual(sample(.count(5), 12), 5)
        XCTAssertNil(sample(.count(5), 14, quiet: true))
    }

    func testUntilReadAndDurationChange() {
        XCTAssertEqual(sample(.count(103), 0, seconds: 0), 103)
        XCTAssertEqual(sample(.count(99), 600, seconds: 0), 99)
        XCTAssertNil(sample(.count(99), 601, seconds: 15))
        XCTAssertNil(sample(.count(0), 602))
    }
}
