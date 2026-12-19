import AppKit
import SwiftUI

/// 一次拖动只唤起一次微信，离开图标或切换到换图标操作即撤销等待。
@MainActor
final class WeChatDragHover {
    private var pending: Task<Void, Never>?
    private var session: Int?
    private var activated = false
    private var panel: NSPanel?
    private var monitor: Task<Void, Never>?
    private var onIcon = false
    var showing: Bool { panel != nil }

    func begin(anchor: CGPoint, edge: DockPosition) {
        let change = NSPasteboard(name: .drag).changeCount
        guard session != change else { onIcon = true; return }
        cancel()
        session = change
        onIcon = true
        pending = Task { @MainActor [weak self] in
            do { try await Task.sleep(for: .milliseconds(500)) } catch { return }
            guard let self, self.active(change) else { return }
            self.activate()
            guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: LiveBadgeApp.wechat.bundleID).first else { return }
            let pid = app.processIdentifier
            let chats = await Task.detached(priority: .userInitiated) { WeChatChatReader.chats(pid: pid) }.value
            guard !Task.isCancelled, self.active(change), self.onIcon, !chats.isEmpty else { return }
            self.show(chats, anchor: anchor, edge: edge, change: change)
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

    func exitIcon() {
        onIcon = false
        if !showing { cancel() }
    }

    func cancel() {
        monitor?.cancel()
        monitor = nil
        panel?.orderOut(nil)
        panel = nil
        onIcon = false
        pending?.cancel()
        pending = nil
        session = nil
        activated = false
    }

    private func show(_ chats: [WeChatChatReader.Chat], anchor: CGPoint, edge: DockPosition, change: Int) {
        let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: false)
        let view = NSHostingView(rootView: WeChatDropList(chats: chats, change: change) { [weak self] chat, files in
            self?.cancel()
            Task { @MainActor in
                await WeChatDragHover.confirm(chat, files: files)
            }
        })
        panel.contentView = view
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        let size = view.fittingSize
        var point = Geometry.popupOrigin(edge: edge, anchor: anchor, size: size, gap: 4)
        if let screen = NSScreen.screens.first(where: { $0.frame.contains(anchor) }) ?? NSScreen.main {
            let bounds = screen.visibleFrame
            point.x = max(bounds.minX, min(point.x, bounds.maxX - size.width))
            point.y = max(bounds.minY, min(point.y, bounds.maxY - size.height))
        }
        panel.setFrame(CGRect(origin: point, size: size), display: false)
        self.panel = panel
        DockIconDropHint.shared.hide()
        panel.orderFrontRegardless()
        // 给指针留出从图标到浮窗的过渡时间。只在显示浮窗时检查拖动状态。
        monitor = Task { @MainActor [weak self, weak panel] in
            var misses = 0
            while !Task.isCancelled {
                do { try await Task.sleep(for: .milliseconds(60)) } catch { return }
                guard let self, let panel, self.panel === panel else { return }
                let inside = panel.frame.insetBy(dx: -12, dy: -12).contains(NSEvent.mouseLocation)
                misses = self.onIcon || inside ? 0 : misses + 1
                if !self.active(change) || misses >= 5 {
                    self.cancel()
                    return
                }
            }
        }
    }

    private static func confirm(_ chat: WeChatChatReader.Chat, files: [URL]) async {
        let alert = NSAlert()
        alert.messageText = tr("打开微信会话“\(chat.title)”？")
        alert.informativeText = tr("将用 \(files.count) 个文件替换剪贴板内容。请在微信核对收件人，再按 ⌘V 粘贴。")
        alert.addButton(withTitle: tr("打开并复制文件"))
        alert.addButton(withTitle: tr("取消"))
        NSApp.activate()
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let selected = await Task.detached(priority: .userInitiated) { chat.select() }.value
        guard selected, let app = NSRunningApplication(processIdentifier: chat.pid),
              app.bundleIdentifier == LiveBadgeApp.wechat.bundleID, app.activate(options: []) else {
            let error = NSAlert()
            error.messageText = tr("无法确认微信会话，请重新拖放。")
            error.runModal()
            return
        }
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        if !pasteboard.writeObjects(files.map { $0 as NSURL }) {
            let error = NSAlert()
            error.messageText = tr("复制文件失败，请直接拖入微信。")
            error.runModal()
        }
    }
}
