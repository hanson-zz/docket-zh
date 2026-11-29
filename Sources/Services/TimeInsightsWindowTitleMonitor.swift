import ApplicationServices
import Foundation

/// 注册过程可能等待目标进程，始终在后台完成；只把不可变的 CF 句柄交给主运行循环。
private final class TitleObservation: @unchecked Sendable {
    let observer: AXObserver
    let application: AXUIElement
    let window: AXUIElement?
    let observesTitles: Bool

    init(observer: AXObserver, application: AXUIElement, window: AXUIElement?, observesTitles: Bool) {
        self.observer = observer
        self.application = application
        self.window = window
        self.observesTitles = observesTitles
    }

    static func make(pid: pid_t) -> TitleObservation? {
        guard pid > 0, AXIsProcessTrusted() else { return nil }
        let application = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(application, 0.15)
        var observer: AXObserver?
        guard AXObserverCreate(pid, { _, _, notification, _ in
            let rebind = CFEqual(notification, "AXFocusedWindowChanged" as CFString)
            Task { @MainActor in NativeTimeInsightsWindowTitleMonitor.shared.deliver(rebind: rebind) }
        }, &observer) == .success, let observer else { return nil }
        let focus = AXObserverAddNotification(observer, application, "AXFocusedWindowChanged" as CFString, nil)
        var value: CFTypeRef?
        var window: AXUIElement?
        var observesTitles = false
        if AXUIElementCopyAttributeValue(application, "AXFocusedWindow" as CFString, &value) == .success,
           let value, CFGetTypeID(value) == AXUIElementGetTypeID() {
            let focused = value as! AXUIElement
            AXUIElementSetMessagingTimeout(focused, 0.15)
            window = focused
            observesTitles = AXObserverAddNotification(observer, focused, "AXTitleChanged" as CFString, nil) == .success
        }
        guard focus == .success || observesTitles else { return nil }
        return TitleObservation(observer: observer, application: application, window: window, observesTitles: observesTitles)
    }
}

@MainActor
final class NativeTimeInsightsWindowTitleMonitor {
    static let shared = NativeTimeInsightsWindowTitleMonitor()
    var onChange: ((Bool) -> Void)?
    private var observation: TitleObservation?
    private var pending: Task<Void, Never>?
    private var pid: pid_t?
    private var generation = UUID()

    func observesTitles(for pid: pid_t) -> Bool {
        self.pid == pid && observation?.observesTitles == true
    }

    func start(pid: pid_t, force: Bool = false) {
        guard self.pid != pid || force else { return }
        stop()
        self.pid = pid
        let generation = UUID()
        self.generation = generation
        pending = Task { [weak self] in
            let ready = await Task.detached(priority: .utility) { TitleObservation.make(pid: pid) }.value
            guard let self, !Task.isCancelled, self.generation == generation else { return }
            self.pending = nil
            self.observation = ready
            if let ready {
                CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(ready.observer), .commonModes)
                self.onChange?(false)
            }
        }
    }

    func stop() {
        generation = UUID()
        pending?.cancel()
        pending = nil
        if let observation {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observation.observer), .commonModes)
        }
        observation = nil
        pid = nil
    }

    fileprivate func deliver(rebind: Bool) { onChange?(rebind) }
}
