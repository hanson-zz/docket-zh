import AppKit

/// 仅托管可见界面的轮询。业务计时、提醒、统计和文件事件仍按原周期运行。
@MainActor
final class VisualTimers {
    static let shared = VisualTimers()
    private let timers = NSHashTable<Timer>.weakObjects()
    private(set) var pause = VisualPause()
    private var tokens: [NSObjectProtocol] = []

    static let events: [(Notification.Name, VisualPause.Reason, Bool)] = [
        (NSWorkspace.screensDidSleepNotification, .display, true),
        (NSWorkspace.screensDidWakeNotification, .display, false),
        (NSWorkspace.willSleepNotification, .system, true),
        (NSWorkspace.didWakeNotification, .system, false),
        (NSWorkspace.sessionDidResignActiveNotification, .session, true),
        (NSWorkspace.sessionDidBecomeActiveNotification, .session, false)
    ]

    private init() {
        let center = NSWorkspace.shared.notificationCenter
        for (name, reason, active) in Self.events {
            let token = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.change(reason, active: active) }
            }
            tokens.append(token)
        }
    }

    func add(_ timer: Timer) {
        timers.add(timer)
        if pause.paused { timer.fireDate = .distantFuture }
        RunLoop.main.add(timer, forMode: .common)
    }

    private func change(_ reason: VisualPause.Reason, active: Bool) {
        let before = pause.paused
        pause.set(reason, active: active)
        guard before != pause.paused else { return }
        for timer in timers.allObjects where timer.isValid {
            timer.fireDate = pause.paused ? .distantFuture : Date(timeIntervalSinceNow: timer.timeInterval)
        }
    }
}
