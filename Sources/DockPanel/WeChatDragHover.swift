import AppKit

/// 一次拖动只唤起一次微信，离开图标或切换到换图标操作即撤销等待。
@MainActor
final class WeChatDragHover {
    private var pending: Task<Void, Never>?
    private var session: Int?
    private var activated = false
    var showing: Bool { false }

    func begin(anchor: CGPoint, edge: DockPosition) {
        let change = NSPasteboard(name: .drag).changeCount
        guard session != change else { return }
        cancel()
        session = change
        pending = Task { @MainActor [weak self] in
            do { try await Task.sleep(for: .milliseconds(500)) } catch { return }
            guard let self, self.active(change) else { return }
            self.activate()
        }
    }

    private func active(_ change: Int) -> Bool {
        session == change && NSPasteboard(name: .drag).changeCount == change
            && NSEvent.pressedMouseButtons & 1 != 0 && !NSEvent.modifierFlags.contains(.option)
    }

    func activate() {
        guard !activated else { return }
        activated = true
        NotchMessageOpener.activate(.wechat)
    }

    func exitIcon() { cancel() }

    func cancel() {
        pending?.cancel()
        pending = nil
        session = nil
        activated = false
    }
}
