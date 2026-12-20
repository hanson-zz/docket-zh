import AppKit
import SwiftUI

extension MenuTrayView {
    func scan() async {
        trusted = AppWindows.isTrusted
        feedback = ""
        guard trusted else { inventory = [:]; scanning = false; return }
        scanning = true
        let apps: [(String, pid_t)] = NSWorkspace.shared.runningApplications.compactMap { app in
            guard let id = app.bundleIdentifier, id != Bundle.main.bundleIdentifier,
                  !app.isTerminated, app.processIdentifier > 0 else { return nil }
            return (id, app.processIdentifier)
        }
        let job = Task.detached(priority: .userInitiated) { MenuTrayReader.scan(apps) }
        let result = await withTaskCancellationHandler(operation: { await job.value }, onCancel: { job.cancel() })
        guard !Task.isCancelled else { return }
        trusted = AppWindows.isTrusted
        inventory = trusted ? result : [:]
        scanning = false
    }

    func open(_ item: MenuTrayReader.Item, id: String) {
        guard AppWindows.isTrusted, NSRunningApplication(processIdentifier: item.pid)?.bundleIdentifier == id else {
            refresh = UUID()
            return
        }
        feedback = ""
        let wasCollapsed = manager.isCollapsed
        if wasCollapsed { manager.expand() }
        Task { @MainActor in
            if wasCollapsed { try? await Task.sleep(for: .milliseconds(250)) }
            let success = await Task.detached(priority: .userInitiated) { item.press() }.value
            if !success { feedback = tr("菜单栏项目没有响应，请刷新或直接点击系统图标。") }
        }
    }
}
