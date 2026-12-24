import AppKit
import Observation

// 仅预览可见期间由设置页持有，不记录轨迹。
@MainActor @Observable
final class EdgePreview {
    var point: CGPoint?
    var edge: TrackpadEdges.Edge?
    var reason: EdgeGesture.Rejection?
    var level: Double?
    var control: TrackpadEdges.Control?

    func reset() {
        point = nil
        edge = nil
        reason = nil
        level = nil
        control = nil
    }

    func update(point: CGPoint?, count: Int, gesture: EdgeGesture) {
        if count == 0 {
            self.point = nil
            edge = nil
            return
        }
        self.point = point
        edge = gesture.activeEdge
        reason = gesture.rejection
        if edge == nil { level = nil }
    }
}

@MainActor @Observable
final class EdgeController {
    static let shared = EdgeController()
    private static let key = "trackpadEdges.settings"
    var settings: TrackpadEdges {
        didSet {
            guard settings != oldValue else { return }
            UserDefaults.standard.set(try? JSONEncoder().encode(settings), forKey: Self.key)
            cancelGestures()
            if settings.enabled != oldValue.enabled { apply() }
        }
    }
    private(set) var supported = true
    private(set) var connected = false
    private(set) var needsPermission = false
    private(set) var backlight: EdgeBacklight?
    @ObservationIgnored weak var preview: EdgePreview?
    @ObservationIgnored private lazy var contacts = EdgeContacts()
    @ObservationIgnored private var observers: [NSObjectProtocol] = []
    @ObservationIgnored private var reloadTask: Task<Void, Never>?
    @ObservationIgnored private var sleeping = false
    @ObservationIgnored private var inactive = false
    @ObservationIgnored private var gestures: [UInt: EdgeGesture] = [:]
    @ObservationIgnored private var pointerTap: CFMachPort?
    @ObservationIgnored private var source: CFRunLoopSource?
    @ObservationIgnored private var motionDeadline = 0.0
    @ObservationIgnored private var lastFeedback = 0.0
    @ObservationIgnored private var lastConfig: TrackpadEdges?

    private init() {
        let data = UserDefaults.standard.data(forKey: Self.key) ?? Data()
        settings = (try? JSONDecoder().decode(TrackpadEdges.self, from: data)) ?? TrackpadEdges()
    }

    func apply() {
        let workspace = NSWorkspace.shared.notificationCenter
        for observer in observers { workspace.removeObserver(observer) }
        observers.removeAll()
        sleeping = false
        inactive = false
        guard settings.enabled else {
            if !observers.isEmpty || connected || pointerTap != nil || reloadTask != nil { stop() }
            return
        }
        supported = contacts != nil
        guard supported else { return }
        for name in [NSWorkspace.willSleepNotification, NSWorkspace.didWakeNotification,
                     NSWorkspace.sessionDidResignActiveNotification, NSWorkspace.sessionDidBecomeActiveNotification] {
            let token = workspace.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    switch name {
                    case NSWorkspace.willSleepNotification: self.sleeping = true
                    case NSWorkspace.didWakeNotification: self.sleeping = false
                    case NSWorkspace.sessionDidResignActiveNotification: self.inactive = true
                    default: self.inactive = false
                    }
                    self.stop()
                    self.scheduleReload()
                }
            }
            observers.append(token)
        }
        restart()
    }

    func scheduleReload() {
        guard settings.enabled, !sleeping, !inactive else { return }
        reloadTask?.cancel()
        reloadTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(450))
            guard !Task.isCancelled else { return }
            self?.restart()
        }
    }

    func checkPermission() {
        guard settings.enabled, supported, !sleeping, !inactive else { return }
        if needsPermission || !AXIsProcessTrusted() { restart() }
    }

    private func restart() {
        guard settings.enabled, !sleeping, !inactive, let contacts else { return }
        backlight = EdgeBacklight()
        guard AXIsProcessTrusted(), installPointerTap() else {
            stop()
            needsPermission = true
            return
        }
        needsPermission = false
        preview?.reset()
        gestures.removeAll()
        motionDeadline = 0
        contacts.watch()
        connected = contacts.reload()
    }

    private func stop() {
        reloadTask?.cancel()
        reloadTask = nil
        contacts?.close()
        preview?.reset()
        gestures.removeAll()
        motionDeadline = 0
        connected = false
        if let pointerTap { CFMachPortInvalidate(pointerTap) }
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        pointerTap = nil
        source = nil
    }

    private func cancelGestures() {
        preview?.reset()
        for id in Array(gestures.keys) { gestures[id]?.cancel() }
        motionDeadline = 0
    }

    // 仅在单指操作确认后拦截移动，点击、拖动和滚动事件始终交给系统。
    private func installPointerTap() -> Bool {
        if let pointerTap, CFMachPortIsValid(pointerTap) { return true }
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        let mask = CGEventMask(1) << CGEventMask(CGEventType.mouseMoved.rawValue)
        guard let tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap,
                                          options: .defaultTap, eventsOfInterest: mask,
                                          callback: { _, type, event, _ in
            let consume = MainActor.assumeIsolated {
                EdgeController.shared.filterMovement(type)
            }
            return consume ? nil : Unmanaged.passUnretained(event)
        }, userInfo: nil), let loop = CFMachPortCreateRunLoopSource(nil, tap, 0) else { return false }
        source = loop
        pointerTap = tap
        CFRunLoopAddSource(CFRunLoopGetMain(), loop, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        return true
    }

    private func filterMovement(_ type: CGEventType) -> Bool {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            cancelGestures()
            if let pointerTap { CGEvent.tapEnable(tap: pointerTap, enable: true) }
            return false
        }
        return type == .mouseMoved && ProcessInfo.processInfo.systemUptime < motionDeadline
    }

    func receive(device: UInt, point: CGPoint?, count: Int, time: Double) {
        guard settings.enabled, connected, contacts?.contains(device) == true else { return }
        if CleanMode.shared.isActive {
            // 清洁时私有触点回调仍可到达，不能把擦拭当作音量或亮度手势。
            if count == 0 { gestures[device] = nil }
            else { gestures[device, default: EdgeGesture()].reject() }
            motionDeadline = 0
            return
        }
        let pro = ProLicenseGate.canUse(.trackpadEdges, unlocked: ProAccess.isUnlocked)
        let config = settings.effective(unlocked: pro, backlight: backlight != nil)
        if lastConfig != config {
            cancelGestures()
            lastConfig = config
        }
        let flags = CGEventSource.flagsState(.combinedSessionState)
        let fine = pro && flags.contains(.maskShift)
        let action = gestures[device, default: EdgeGesture()].sample(
            point, count: count, time: time, settings: config,
            fn: flags.contains(.maskSecondaryFn), fine: fine, pressed: NSEvent.pressedMouseButtons != 0)
        if let preview, let gesture = gestures[device] {
            preview.update(point: point, count: count, gesture: gesture)
        }
        let uptime = ProcessInfo.processInfo.systemUptime
        if gestures[device]?.adjusting == true {
            motionDeadline = uptime + 0.09
        } else {
            motionDeadline = 0
        }
        guard let action else { return }
        guard let result = IslandController.shared.applyEdge(action, backlight: backlight) else {
            gestures[device]?.reject(.unavailable)
            preview?.edge = nil
            preview?.reason = .unavailable
            preview?.level = nil
            motionDeadline = 0
            return
        }
        if let preview {
            switch action {
            case .mute: preview.control = .volume
            case .adjust(let control, _): preview.control = control
            }
            preview.reason = nil
            preview.level = result.after
        }
        guard config.haptics, result.before != result.after else { return }
        let limit = result.after == 0 || result.after == 1
        let smooth = !fine && config.step == .smooth
        if !smooth || limit || uptime - lastFeedback >= 0.065 {
            lastFeedback = uptime
            NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
        }
        if limit, action != .mute {
            Task { @MainActor [weak self] in
                try? await Task.sleep(for: .milliseconds(48))
                guard let self, self.connected, self.settings.haptics else { return }
                NSHapticFeedbackManager.defaultPerformer.perform(.levelChange, performanceTime: .now)
            }
        }
    }
}
