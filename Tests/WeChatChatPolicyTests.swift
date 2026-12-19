import XCTest

final class WeChatChatPolicyTests: XCTestCase {
    func testList() {
        XCTAssertTrue(WeChatChatPolicy.isList("聊天列表"))
        XCTAssertTrue(WeChatChatPolicy.isList("Chats"))
        XCTAssertFalse(WeChatChatPolicy.isList("聊天记录"))
        XCTAssertFalse(WeChatChatPolicy.isList("Contacts"))
    }

    func testVisibleChats() {
        let rows = ["重复", "工作群", "重复", " ", "姓名\n预览", "文件传输助手", "同学", "\u{202e}姓名"]
        XCTAssertEqual(WeChatChatPolicy.names(rows), ["文件传输助手", "工作群", "同学"])
        XCTAssertEqual(WeChatChatPolicy.names((0...10).map { String($0) }), ["0","1","2","3","4","5"])
        XCTAssertTrue(WeChatChatPolicy.names([]).isEmpty)
    }
}
