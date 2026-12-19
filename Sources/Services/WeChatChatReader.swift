import AppKit
import ApplicationServices

/// 拖动期间按需读取微信暴露的辅助功能列表。后台串行使用行引用，不保存聊天记录。
enum WeChatChatReader {
    struct Chat: @unchecked Sendable {
        let title: String
        let row: AXUIElement
        let pid: pid_t

        /// 新消息可能让列表重新排序。确认后重新核对控件、标题和选中状态。
        func select() -> Bool {
            guard let current = WeChatChatReader.chats(pid: pid).first(where: { $0.title == title }),
                  CFEqual(current.row, row),
                  AXUIElementSetAttributeValue(row, kAXSelectedAttribute as CFString, kCFBooleanTrue) == .success,
                  AXWindowReader.copy(row, kAXSelectedAttribute) as? Bool == true,
                  AXWindowReader.copy(row, kAXTitleAttribute) as? String == title else { return false }
            return true
        }
    }

    static func chats(pid: pid_t) -> [Chat] {
        guard AXIsProcessTrusted() else { return [] }
        let root = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(root, 0.06)
        guard let window = (AXWindowReader.copy(root, kAXWindowsAttribute) as? [AXUIElement])?.first else { return [] }
        let deadline = ProcessInfo.processInfo.systemUptime + 0.4
        var queue = [window]
        var index = 0
        while index < queue.count && ProcessInfo.processInfo.systemUptime < deadline {
            let node = queue[index]
            index += 1
            AXUIElementSetMessagingTimeout(node, 0.06)
            guard let role = AXWindowReader.copy(node, kAXRoleAttribute) as? String else { continue }
            if ["AXTable", "AXList", "AXOutline"].contains(role) {
                guard [kAXTitleAttribute, kAXDescriptionAttribute, kAXIdentifierAttribute].contains(where: {
                    WeChatChatPolicy.isList(AXWindowReader.copy(node, $0) as? String ?? "")
                }) else { continue }
                let rows = (AXWindowReader.copy(node, "AXVisibleRows") as? [AXUIElement])
                    ?? (AXWindowReader.copy(node, "AXVisibleChildren") as? [AXUIElement]) ?? []
                guard rows.count <= 64 else { return [] }
                var candidates: [Chat] = []
                for row in rows {
                    guard ProcessInfo.processInfo.systemUptime < deadline else { return [] }
                    AXUIElementSetMessagingTimeout(row, 0.06)
                    guard let title = AXWindowReader.copy(row, kAXTitleAttribute) as? String else { continue }
                    candidates.append(Chat(title: title, row: row, pid: pid))
                }
                return WeChatChatPolicy.names(candidates.map(\.title)).compactMap { name in
                    var writable = DarwinBoolean(false)
                    guard let chat = candidates.first(where: { $0.title == name }),
                          AXUIElementIsAttributeSettable(chat.row, kAXSelectedAttribute as CFString, &writable) == .success,
                          writable.boolValue else { return nil }
                    return chat
                }
            }
            guard ["AXWindow", "AXGroup", "AXSplitGroup", "AXScrollArea", "AXTabGroup"].contains(role),
                  queue.count < 72,
                  let children = AXWindowReader.copy(node, kAXChildrenAttribute) as? [AXUIElement] else { continue }
            queue.append(contentsOf: children.prefix(72 - queue.count))
        }
        return []
    }
}
