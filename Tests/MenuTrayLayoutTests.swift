import XCTest

final class MenuTrayLayoutTests: XCTestCase {
    func testNamesAndPersistence() throws {
        var layout = MenuTrayLayout()
        XCTAssertFalse(layout.saveName("   "))
        XCTAssertFalse(layout.saveName(String(repeating: "字", count: 25)))
        XCTAssertTrue(layout.saveName("  Work "))
        XCTAssertFalse(layout.saveName("work"))
        let id = try XCTUnwrap(layout.groups.first?.id)
        XCTAssertTrue(layout.saveName("工作", for: id))
        XCTAssertTrue(layout.place("app", from: nil, in: id))
        let saved = try JSONEncoder().encode(layout)
        XCTAssertEqual(try JSONDecoder().decode(MenuTrayLayout.self, from: saved), layout)
    }

    func testMoveCopyAndReorder() {
        var layout = MenuTrayLayout()
        layout.saveName("工作")
        layout.saveName("音乐")
        let a = layout.groups[0].id, b = layout.groups[1].id
        for app in ["a", "b", "c"] { layout.place(app, from: nil, in: a) }
        layout.place("a", from: a, in: a, before: "c")
        XCTAssertEqual(layout.groups[0].items, ["b", "a", "c"])
        layout.place("b", from: a, in: a)
        layout.place("a", from: a, in: b, copy: true)
        layout.place("a", from: a, in: b, copy: true)
        XCTAssertEqual(layout.groups[0].items, ["a", "c", "b"])
        XCTAssertEqual(layout.groups[1].items, ["a"])
        layout.place("a", from: a, in: b)
        XCTAssertEqual(layout.groups[0].items, ["c", "b"])
        layout.place("b", from: a, in: b, before: "a")
        XCTAssertEqual(layout.groups[1].items, ["b", "a"])
        layout.remove("b", from: b)
        XCTAssertEqual(layout.groups[1].items, ["a"])
    }

    func testStaleDropPreservesSource() {
        var layout = MenuTrayLayout()
        layout.saveName("常用")
        let group = layout.groups[0].id
        layout.place("a", from: nil, in: group)
        let original = layout
        XCTAssertFalse(layout.place("a", from: group, in: UUID()))
        XCTAssertFalse(layout.place("a", from: group, in: group, before: "missing"))
        XCTAssertFalse(layout.place("a", from: UUID(), in: group))
        XCTAssertEqual(layout, original)
        layout.delete(group)
        XCTAssertTrue(layout.groups.isEmpty)
    }
}
