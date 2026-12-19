import Foundation

/// 仅接受明确的会话列表，不从消息预览推断联系人。
enum WeChatChatPolicy {
    static func isList(_ label: String) -> Bool {
        ["聊天", "会话", "会话列表", "聊天列表", "最近聊天", "chats", "chat list",
         "sessions", "session list", "conversations", "conversation list",
         "sessionlist", "chatlist", "sessionlistview", "conversationlist"]
            .contains(label.trimmingCharacters(in: .whitespaces).lowercased())
    }

    static func names(_ titles: [String]) -> [String] {
        let valid = titles.filter {
            !$0.isEmpty && $0.count <= 48 && $0 == $0.trimmingCharacters(in: .whitespaces)
                && $0.rangeOfCharacter(from: .newlines.union(.controlCharacters)) == nil
        }
        let counts = Dictionary(grouping: valid, by: { $0 }).mapValues(\.count)
        var result = valid.filter { counts[$0] == 1 }
        if let i = result.firstIndex(where: { ["文件传输助手", "File Transfer"].contains($0) }) {
            let helper = result.remove(at: i)
            result.insert(helper, at: 0)
        }
        return Array(result.prefix(6))
    }
}
