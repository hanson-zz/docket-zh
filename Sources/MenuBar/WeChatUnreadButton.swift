import AppKit
import SwiftUI

/// 在同一状态项内给微信留出左侧点击区，避免新增的系统状态项被分隔线收起。
@MainActor
final class WeChatUnreadButton: NSButton {
    private var tracking: NSTrackingArea?
    private var card: NSPanel?
    private var hoverTask: Task<Void, Never>?
    private var unread = 0

    func install(in parent: NSStatusBarButton, count: Int) {
        guard let panda = parent.image else { return }
        let icon = NotchMessageOpener.icon(.wechat)?.copy() as? NSImage
        image = icon ?? NSImage(systemSymbolName: "bubble.left.and.bubble.right", accessibilityDescription: nil)
        image?.size = NSSize(width: 18, height: 18)
        imagePosition = .imageLeading
        font = .monospacedDigitSystemFont(ofSize: 13, weight: .semibold)
        isBordered = false
        title = " " + LiveBadgeLook.text(count)
        setAccessibilityLabel(tr("微信，\(count) 条未读，点击打开"))
        target = WeChatUnreadReminder.shared
        action = #selector(WeChatUnreadReminder.openWeChat)
        if unread != count { hideCard() }
        unread = count

        let width = ceil(max(34, intrinsicContentSize.width)) + 4
        let gap = width + 6
        let size = NSSize(width: panda.size.width + gap, height: panda.size.height)
        let padded = NSImage(size: size)
        padded.lockFocus()
        panda.draw(at: NSPoint(x: gap, y: 0), from: .zero, operation: .sourceOver, fraction: 1)
        padded.unlockFocus()
        padded.isTemplate = true
        parent.image = padded
        frame = NSRect(x: 4, y: 0, width: width, height: parent.bounds.height)
        autoresizingMask = [.height]
        if superview !== parent { parent.addSubview(self) }
        // 给菜单栏排版留一点时间，若挤入刘海则恢复原入口，托盘仍可显示提醒。
        Task { @MainActor [weak self, weak parent] in
            try? await Task.sleep(for: .milliseconds(250))
            guard let self, self.unread == count, let parent, self.superview === parent,
                  let window = parent.window, let screen = window.screen else { return }
            let left = screen.auxiliaryTopRightArea?.minX ?? screen.frame.minX
            if window.frame.minX < left || !screen.frame.contains(window.frame) {
                self.clear()
                parent.image = panda
            }
        }
    }

    func clear() {
        hideCard()
        unread = 0
        removeFromSuperview()
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: .zero, options: [.activeAlways, .mouseEnteredAndExited, .inVisibleRect],
                                  owner: self, userInfo: nil)
        addTrackingArea(area)
        tracking = area
    }

    override func mouseEntered(with event: NSEvent) {
        hideCard()
        hoverTask = Task { @MainActor [weak self] in
            do { try await Task.sleep(for: .milliseconds(350)) } catch { return }
            self?.showCard()
        }
    }

    override func mouseExited(with event: NSEvent) { hideCard() }
    override func mouseDown(with event: NSEvent) {
        hideCard()
        super.mouseDown(with: event)
    }

    private func hideCard() {
        hoverTask?.cancel()
        hoverTask = nil
        card?.orderOut(nil)
        card = nil
    }

    private func showCard() {
        guard let window, let screen = window.screen, unread > 0,
              WeChatUnreadReminder.shared.count == unread else { return }
        let anchor = window.convertToScreen(convert(bounds, to: nil))
        guard anchor.contains(NSEvent.mouseLocation) else { return }
        let content = NSHostingView(rootView: WeChatHoverCard(count: unread))
        let size = content.fittingSize
        let x = min(max(anchor.midX - size.width / 2, screen.frame.minX + 6), screen.frame.maxX - size.width - 6)
        let rect = NSRect(x: x, y: anchor.minY - size.height - 4, width: size.width, height: size.height)
        let panel = NSPanel(contentRect: rect, styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.level = .popUpMenu
        panel.ignoresMouseEvents = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.contentView = content
        panel.orderFrontRegardless()
        card = panel
    }
}

private struct WeChatHoverCard: View {
    let count: Int
    var body: some View {
        HStack(spacing: 10) {
            if let icon = NotchMessageOpener.icon(.wechat) {
                Image(nsImage: icon).resizable().frame(width: 32, height: 32)
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(tr("微信 · \(count) 条未读")).fontWeight(.semibold)
                Text(tr("点击打开微信")).foregroundStyle(.secondary)
            }
        }
        .font(.system(size: 13))
        .fixedSize()
        .padding(12)
        .readableGlass(in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

struct WeChatTrayReminder: View {
    var body: some View {
        if let count = WeChatUnreadReminder.shared.count {
            Button {
                WeChatUnreadReminder.shared.openWeChat()
            } label: {
                HStack(spacing: 10) {
                    if let icon = NotchMessageOpener.icon(.wechat) {
                        Image(nsImage: icon).resizable().frame(width: 28, height: 28)
                    }
                    Text(tr("微信")).fontWeight(.semibold)
                    Spacer()
                    Text(verbatim: LiveBadgeLook.text(count))
                        .monospacedDigit().bold().foregroundStyle(.white)
                        .padding(.horizontal, 9).padding(.vertical, 3)
                        .background(Color(red: 0.02, green: 0.46, blue: 0.24), in: Capsule())
                    Image(systemName: "chevron.right").foregroundStyle(.secondary)
                }
                .padding(.horizontal, 12).padding(.vertical, 8)
                .background(Color.green.opacity(0.12), in: RoundedRectangle(cornerRadius: 12))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(tr("点击打开微信"))
        }
    }
}
