import XCTest

final class MenuTrayLinkTests: XCTestCase {
    func testLegacyTrayAndPersistence() throws {
        let id = UUID(), profile = UUID()
        let old = Data(#"{"groups":[{"id":"\#(id)","name":"工作","items":["a"]}]}"#.utf8)
        var layout = try JSONDecoder().decode(MenuTrayLayout.self, from: old)
        XCTAssertNil(layout.linkedGroup(for: nil))
        XCTAssertNil(layout.linkedGroup(for: profile))
        XCTAssertTrue(layout.link(id, to: profile, available: [profile]))
        XCTAssertTrue(layout.saveName("办公", for: id))
        let saved = try JSONDecoder().decode(MenuTrayLayout.self, from: JSONEncoder().encode(layout))
        XCTAssertEqual(saved.linkedGroup(for: profile)?.items, ["a"])
        XCTAssertEqual(saved.linkedGroup(for: profile)?.name, "办公")
        XCTAssertEqual(saved.linkedProfile(for: id, available: [profile]), profile)
    }

    func testOneToOneAndStaleChoices() {
        var layout = MenuTrayLayout()
        layout.saveName("工作")
        layout.saveName("音乐")
        let a = layout.groups[0].id, b = layout.groups[1].id
        let p = UUID(), q = UUID()
        XCTAssertTrue(layout.link(a, to: p, available: [p, q]))
        XCTAssertFalse(layout.link(b, to: p, available: [p, q]))
        XCTAssertFalse(layout.link(a, to: q, available: [p]))
        XCTAssertNil(layout.linkedProfile(for: a, available: []))
        XCTAssertEqual(layout.linkedGroup(for: p)?.id, a)
        XCTAssertTrue(layout.link(a, to: q, available: [q]))
        XCTAssertNil(layout.linkedGroup(for: p))
        XCTAssertTrue(layout.link(b, to: p, available: [p, q]))
        XCTAssertTrue(layout.link(a, to: nil, available: []))
        XCTAssertNil(layout.linkedGroup(for: q))
        layout.delete(b)
        XCTAssertNil(layout.linkedGroup(for: p))
        XCTAssertFalse(layout.link(b, to: p, available: [p]))
    }
}
