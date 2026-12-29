import AppKit

/// 只移动自己的分隔线，不保存或改写其他应用的菜单栏配置。
@MainActor
final class MenuBarManager: NSObject {
    private static let dividerLength: CGFloat = 22
    private var divider: NSStatusItem?
    private var recoveryTask: Task<Void, Never>?

    var isEnabled: Bool { divider != nil }
    private(set) var isCollapsed = false

    func enable(keeping panda: NSStatusItem) {
        guard divider == nil else { return }
        let item = NSStatusBar.system.statusItem(withLength: Self.dividerLength)
        item.autosaveName = "DocklingMenuBarDivider"
        item.button?.image = NSImage(
            systemSymbolName: "line.vertical",
            accessibilityDescription: tr("菜单栏分隔线")
        )
        item.button?.toolTip = tr("按住 ⌘ 把图标拖到线左侧，再从「菜单栏管理」选择「隐藏图标」。")
        divider = item
        // 窄屏上新增分隔线可能挤走入口，等系统排完版后再确认一次。
        Task { @MainActor [weak self, weak item, weak panda] in
            try? await Task.sleep(for: .milliseconds(600))
            guard let self, let item, self.divider === item else { return }
            guard let panda, Self.reachable(panda) else {
                self.restoreAll()
                return
            }
        }
        NotificationCenter.default.addObserver(
            self, selector: #selector(displayConfigurationChanged(_:)),
            name: NSApplication.didChangeScreenParametersNotification, object: nil
        )
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(displayConfigurationChanged(_:)),
            name: NSWorkspace.willSleepNotification, object: nil
        )
    }

    private static func reachable(_ panda: NSStatusItem) -> Bool {
        guard panda.isVisible, let window = panda.button?.window, window.isVisible,
              let screen = window.screen, !window.frame.isEmpty, screen.frame.contains(window.frame) else { return false }
        return window.frame.minX >= (screen.auxiliaryTopRightArea?.minX ?? screen.frame.minX)
    }

    func state(keeping panda: NSStatusItem) -> MenuBarDividerPolicy.State {
        guard NSScreen.screens.count == 1 else { return .multipleDisplays }
        guard let divider, let line = divider.button?.window,
              let window = panda.button?.window, let screen = window.screen,
              line.screen == screen else { return .unavailable }
        return MenuBarDividerPolicy.check(screens: NSScreen.screens.count,
            visible: panda.isVisible && divider.isVisible && window.isVisible && line.isVisible,
            bounds: screen.frame, entrance: window.frame, divider: line.frame,
            rightArea: screen.auxiliaryTopRightArea)
    }

    func collapse(keeping panda: NSStatusItem) -> Bool {
        guard !isCollapsed, state(keeping: panda) == .ready, let divider,
              let screen = panda.button?.window?.screen else { return false }

        isCollapsed = true
        divider.button?.isEnabled = false
        divider.length = screen.frame.width + Self.dividerLength
        // 状态栏对象只在主线程访问。展开或移除分隔线后不再唤醒。
        recoveryTask = Task { @MainActor [weak self, weak panda] in
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(1), tolerance: .milliseconds(200)) }
                catch { return }
                guard !Task.isCancelled, let self, self.isCollapsed else { return }
                guard let panda, Self.reachable(panda), self.divider?.isVisible == true else {
                    self.expand()
                    return
                }
            }
        }
        return true
    }

    func expand() {
        recoveryTask?.cancel()
        recoveryTask = nil
        isCollapsed = false
        divider?.length = Self.dividerLength
        divider?.button?.isEnabled = true
    }

    func restoreAll() {
        expand()
        HotKeyService.shared.setDividerAction(nil)
        guard let divider else { return }
        NotificationCenter.default.removeObserver(
            self, name: NSApplication.didChangeScreenParametersNotification, object: nil
        )
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        NSStatusBar.system.removeStatusItem(divider)
        self.divider = nil
    }

    @objc private func displayConfigurationChanged(_ notification: Notification) {
        restoreAll()
    }
}
