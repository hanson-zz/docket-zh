import XCTest

final class MenuBarDividerPolicyTests: XCTestCase {
    func testSafePlacement() {
        func check(_ x: CGFloat, displays: Int = 1, visible: Bool = true,
                   notch: Bool = false) -> MenuBarDividerPolicy.State {
            MenuBarDividerPolicy.check(screens: displays, visible: visible,
                bounds: CGRect(x: 0, y: 0, width: 1000, height: 800),
                entrance: CGRect(x: 900, y: 775, width: 24, height: 25),
                divider: CGRect(x: x, y: 775, width: 22, height: 25),
                rightArea: notch ? CGRect(x: 600, y: 770, width: 400, height: 30) : nil)
        }
        XCTAssertEqual(check(878), .ready)
        XCTAssertEqual(check(930), .misplaced)
        XCTAssertEqual(check(850, displays: 2), .multipleDisplays)
        XCTAssertEqual(check(850, visible: false), .unavailable)
        XCTAssertEqual(check(-1), .unavailable)
        XCTAssertEqual(check(530, notch: true), .unavailable)
        XCTAssertEqual(check(870, notch: true), .ready)
    }
}
