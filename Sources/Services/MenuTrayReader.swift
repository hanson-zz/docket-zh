import AppKit
import ApplicationServices

/// 只检查菜单栏附加项，不读取普通应用窗口或截图。控件仅在当前托盘会话中使用。
enum MenuTrayReader {
    struct Item: @unchecked Sendable {
        let pid: pid_t
        let element: AXUIElement
        let label: String

        func press() -> Bool {
            guard AXIsProcessTrusted() else { return false }
            var current: pid_t = 0
            guard AXUIElementGetPid(element, &current) == .success, current == pid else { return false }
            AXUIElementSetMessagingTimeout(element, 0.8)
            // 不在超时后重试，避免把已经打开的菜单再关上。
            return AXUIElementPerformAction(element, kAXPressAction as CFString) == .success
        }
    }

    static func scan(_ candidates: [(String, pid_t)]) -> [String: [Item]] {
        var result: [String: [Item]] = [:]
        for (id, pid) in candidates {
            guard !Task.isCancelled, AXIsProcessTrusted() else { break }
            let root = AXUIElementCreateApplication(pid)
            AXUIElementSetMessagingTimeout(root, 0.08)
            guard let raw = AXWindowReader.copy(root, "AXExtrasMenuBar"),
                  CFGetTypeID(raw) == AXUIElementGetTypeID() else { continue }
            let bar = raw as! AXUIElement
            AXUIElementSetMessagingTimeout(bar, 0.08)
            guard let children = AXWindowReader.copy(bar, kAXChildrenAttribute) as? [AXUIElement] else { continue }
            for element in children {
                if Task.isCancelled { return [:] }
                AXUIElementSetMessagingTimeout(element, 0.08)
                guard AXWindowReader.copy(element, kAXRoleAttribute) as? String == "AXMenuBarItem" else { continue }
                let label = AXWindowReader.copy(element, kAXDescriptionAttribute) as? String
                    ?? AXWindowReader.copy(element, kAXTitleAttribute) as? String ?? ""
                result[id, default: []].append(Item(pid: pid, element: element, label: label))
            }
        }
        return result
    }
}
