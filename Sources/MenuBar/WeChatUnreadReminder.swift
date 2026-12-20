import AppKit
import Observation

/// 只消费现有程序坞角标采样。保持未读数在内存中，偏好只记录开关和时长。
@MainActor @Observable
final class WeChatUnreadReminder: NSObject {
    static let shared = WeChatUnreadReminder()
    private let defaults = UserDefaults.standard
    private(set) var count: Int?
    private(set) var reading: LiveBadgeReading = .unknown
    private var policy = WeChatUnreadPolicy()
    private var listening = false
    @ObservationIgnored var onChange: (() -> Void)?

    var enabled: Bool { defaults.bool(forKey: "menuTray.wechat.enabled") }
    var quiet: Bool { defaults.object(forKey: "menuTray.wechat.quiet") as? Bool ?? true }
    var duration: Int {
        let value = defaults.object(forKey: "menuTray.wechat.duration") as? Int ?? 30
        return WeChatUnreadPolicy.durations.contains(value) ? value : 30
    }

    func updateSubscription(visible: Bool) {
        let needed = visible && enabled
        guard needed != listening else { return }
        listening = needed
        let monitor = LiveBadgeMonitor.shared
        if needed {
            monitor.onWeChatSample = { [weak self] value in self?.receive(value) }
            monitor.retain()
        } else {
            monitor.onWeChatSample = nil
            monitor.release()
            policy = WeChatUnreadPolicy()
            reading = .unknown
            publish()
        }
    }

    private func receive(_ value: LiveBadgeReading) {
        guard listening else { return }
        reading = value
        let silent = quiet && FocusPandaClimb.isActive(TimerStateProvider.shared.state)
        policy.sample(value, at: Date(), seconds: duration, quiet: silent)
        publish()
    }

    private func publish() {
        guard count != policy.visibleCount else { return }
        count = policy.visibleCount
        onChange?()
    }

    @objc func dismiss() {
        policy.dismiss()
        publish()
    }

    @objc func openWeChat() {
        NotchMessageOpener.activate(.wechat)
    }

    @objc private func toggleEnabled() {
        let next = !enabled
        defaults.set(next, forKey: "menuTray.wechat.enabled")
        updateSubscription(visible: true)
        if next && !AppWindows.isTrusted { AppWindows.requestAccess() }
    }

    @objc private func toggleQuiet() {
        defaults.set(!quiet, forKey: "menuTray.wechat.quiet")
        receive(reading)
    }

    @objc private func chooseDuration(_ sender: NSMenuItem) {
        defaults.set(sender.tag, forKey: "menuTray.wechat.duration")
        receive(reading)
    }

    @objc private func grantAccess() { AppWindows.requestAccess() }

    func menuItem() -> NSMenuItem {
        let root = NSMenuItem(title: tr("微信未读提醒"), action: nil, keyEquivalent: "")
        let menu = NSMenu()
        func add(_ title: String, _ action: Selector, checked: Bool = false) -> NSMenuItem {
            let entry = NSMenuItem(title: title, action: action, keyEquivalent: "")
            entry.target = self
            entry.state = checked ? .on : .off
            menu.addItem(entry)
            return entry
        }
        _ = add(tr("临时显示微信图标和未读数"), #selector(toggleEnabled), checked: enabled)
        if enabled {
            if !AppWindows.isTrusted {
                _ = add(tr("授权读取程序坞角标…"), #selector(grantAccess))
            } else if reading.reliableCount == nil {
                menu.addItem(NSMenuItem(title: tr("未读到数字，请检查系统程序坞中的微信角标"), action: nil, keyEquivalent: ""))
            }
            if count != nil { _ = add(tr("收起本次提醒"), #selector(dismiss)) }
        }
        menu.addItem(.separator())
        for seconds in WeChatUnreadPolicy.durations {
            let label = seconds == 0 ? tr("直到已读") : tr("显示 \(seconds) 秒")
            add(label, #selector(chooseDuration(_:)), checked: duration == seconds).tag = seconds
        }
        menu.addItem(.separator())
        _ = add(tr("码头专注计时期间暂停提醒"), #selector(toggleQuiet), checked: quiet)
        root.submenu = menu
        return root
    }
}
