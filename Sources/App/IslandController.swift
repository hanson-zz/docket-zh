import AppKit
import Observation
import SwiftUI

/// 灵动提示: a capsule at the top centre of the main screen, just under the
/// notch, that shows the volume or brightness for a moment after either
/// changes, and counts down to the next meeting.
///
/// A borderless, non-activating panel at status-bar level that ignores the
/// mouse entirely, so it can never take a click or focus from the app
/// underneath. By default it only reads levels and the system's own OSD
/// still appears. With 替代系统音量和亮度提示 on (and Accessibility granted)
/// it takes the volume and brightness keys itself through `MediaKeyTap`, so
/// only this capsule shows; without the permission it falls back to reading.
///
/// 和刘海小岛（`NotchIslandController`）不叠在一起：音量、亮度一闪时告诉小岛先收起；
/// 小岛显示着时会议倒计时交给小岛，胶囊不另起（`NotchIslandCapsule`）。
@MainActor
final class IslandController {
    static let shared = IslandController()

    private var settings = IslandSettings()
    private let model = IslandModel()
    private var panel: NSPanel?

    private let volume = SystemVolumeWatcher()
    private var lastVolume: Double?
    private var lastMuted: Bool?

    private var brightnessTimer: Timer?
    private var lastBrightness: Double?

    private var meetingTimer: Timer?

    /// 替代系统音量和亮度提示：媒体键拦截、按下松开的记账，和没装上时的重试。
    private let keyTap = MediaKeyTap()
    private var keyLedger = IslandKeyLedger()
    private var keyTapTimer: Timer?

    private var flashGeneration = 0
    private var hideGeneration = 0
    private var screenObserver: NSObjectProtocol?
    private var messageObserver: NSObjectProtocol?
    private var notchIslandObserver: NSObjectProtocol?

    /// 现在要倒数的会议（会议倒计时关着时 nil）。刘海小岛显示着时由小岛来画。
    var meeting: IslandContent? { model.meeting }

    /// 消息灵动岛的卡片展开时小胶囊让位（音量、亮度只闪一下，会议倒计时等卡片收起后
    /// 回来），见 `NotchMessagePriority.islandYields`。
    private init() {
        messageObserver = NotificationCenter.default.addObserver(
            forName: NotchMessageOccupancy.didChange, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.model.yielded = NotchMessagePriority.islandYields(
                    cardExpanded: NotchMessageOccupancy.shared.cardExpanded)
            }
        }
        // 刘海小岛出现、收起：会议倒计时在胶囊和小岛之间交接。
        notchIslandObserver = NotificationCenter.default.addObserver(
            forName: NotchIslandOccupancy.didChange, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                let shown = NotchIslandOccupancy.shared.frame != nil
                guard shown != self.model.notchIslandShown else { return }
                self.sync()
            }
        }
    }

    func apply(_ next: IslandSettings) {
        settings = next

        if next.volume {
            volume.start { [weak self] level, muted, deviceChanged in
                self?.volumeChanged(level: level, muted: muted, deviceChanged: deviceChanged)
            }
        } else if volume.isRunning {
            volume.stop()
            lastVolume = nil
            lastMuted = nil
        }

        if next.brightness, DisplayBrightness.isAvailable {
            startBrightness()
        } else {
            brightnessTimer?.invalidate()
            brightnessTimer = nil
            lastBrightness = nil
        }

        if next.meeting {
            MeetingSource.requestAccessIfNeeded()
            startMeeting()
        } else {
            meetingTimer?.invalidate()
            meetingTimer = nil
            if model.meeting != nil {
                model.meeting = nil
                NotchIslandController.shared.meetingChanged()
            }
        }

        if !next.anyEnabled {
            model.flash = nil
            model.meeting = nil
            NotchIslandController.shared.levelFlashChanged(false)
        }
        updateKeyTap()
        sync()
    }

    /// 退出码头时撤掉拦截，音量、亮度键马上回到系统手里。
    func shutdown() {
        removeKeyTap()
    }

    // MARK: Taking over the keys

    /// 设置页出现、码头回到前台时叫一次：权限可能刚在系统设置里改过。
    func recheckKeyTap() {
        updateKeyTap()
    }

    /// 按设置装上或撤掉媒体键拦截，并更新设置里那一行状态。
    ///
    /// 没有辅助功能权限时不去创建（免得系统反复弹输入监控的提示），退回只读；
    /// 想要但没装上时每 5 秒再看一次，授权后不用重开码头。装着时也每 5 秒看一眼，
    /// 权限被收回就撤掉，退回只读。
    private func updateKeyTap() {
        guard settings.wantsKeyTap else {
            removeKeyTap()
            return
        }
        let trusted = AXIsProcessTrusted()
        if trusted, !keyTap.isInstalled {
            _ = keyTap.install { [weak self] press, modifiers, pointer in
                self?.handleKey(press, modifiers: modifiers, pointer: pointer) ?? false
            }
        } else if !trusted, keyTap.isInstalled {
            keyTap.remove()
            keyLedger.reset()
        }
        IslandTakeover.shared.status = IslandTakeoverStatus.resolve(
            wanted: true, trusted: trusted, installed: keyTap.isInstalled)
        if keyTapTimer == nil {
            let timer = Timer(timeInterval: 5, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.updateKeyTap() }
            }
            timer.tolerance = 1
            RunLoop.main.add(timer, forMode: .common)
            keyTapTimer = timer
        }
    }

    private func removeKeyTap() {
        keyTapTimer?.invalidate()
        keyTapTimer = nil
        keyTap.remove()
        keyLedger.reset()
        IslandTakeover.shared.status = .off
    }

    /// 拦截回调：true 吞掉这一下（码头已经改好并显示），false 交给系统。
    private func handleKey(_ press: IslandMediaKeyPress, modifiers: IslandMediaModifiers,
                           pointer: CGPoint) -> Bool {
        guard press.isDown else {
            let swallowed = keyLedger.up(press.key)
            if swallowed, press.key == .soundUp || press.key == .soundDown {
                VolumeFeedback.play(shift: modifiers.shift)
            }
            return swallowed
        }
        var handled = IslandKeyRoute.handles(press, settings: settings, modifiers: modifiers,
                                             context: keyContext(for: press.key, pointer: pointer))
        if handled {
            handled = press.key.isVolume ? changeVolume(press, fine: modifiers.fine)
                                         : changeBrightness(press, fine: modifiers.fine)
        }
        keyLedger.down(press.key, handled: handled)
        return handled
    }

    /// 只读这一下用得上的那一半，按键连发时不白读另一种设备。
    private func keyContext(for key: IslandMediaKey, pointer: CGPoint) -> IslandKeyContext {
        var context = IslandKeyContext(volumeWritable: false, muteWritable: false, brightnessWritable: false,
                                       keyboardLocked: KeyboardBlocker.shared.isActive)
        if key.isVolume, let device = CoreAudioReader.defaultOutput() {
            context.volumeWritable = SystemVolumeControl.volumeWritable(device)
            context.muteWritable = SystemVolumeControl.muteWritable(device)
        } else if key.isBrightness {
            context.brightnessWritable = DisplayBrightness.canWrite(pointer: pointer)
        }
        return context
    }

    /// 改默认输出的音量或静音，然后闪一下胶囊。一样都没改成时返回 false，放行给系统。
    private func changeVolume(_ press: IslandMediaKeyPress, fine: Bool) -> Bool {
        guard let device = CoreAudioReader.defaultOutput(),
              let now = SystemVolumeControl.read(device) else { return false }
        // 按住静音键的连发：什么都不改，但这一下也是码头的，照样吞掉。
        guard let next = IslandKeyEffect.volume(press, level: now.level, muted: now.muted, fine: fine) else {
            return true
        }
        var wrote = false
        if next.level != now.level {
            wrote = SystemVolumeControl.setVolume(next.level, on: device)
        }
        if next.muted != now.muted, SystemVolumeControl.muteWritable(device) {
            wrote = SystemVolumeControl.setMute(next.muted, on: device) || wrote
        }
        // 已经到顶或到底：没有要写的，胶囊照样亮一下，和系统一样。
        if !wrote, next.level == now.level, next.muted == now.muted { wrote = true }
        guard wrote else { return false }
        let after = SystemVolumeControl.read(device) ?? next
        lastVolume = after.level
        lastMuted = after.muted
        flash(.volume(level: after.level, muted: after.muted))
        return true
    }

    /// 改内建屏亮度，然后闪一下胶囊。读写失败时返回 false，放行给系统。
    private func changeBrightness(_ press: IslandMediaKeyPress, fine: Bool) -> Bool {
        guard let now = DisplayBrightness.read(),
              let next = IslandKeyEffect.brightness(press, level: now, fine: fine),
              let after = DisplayBrightness.write(next) else { return false }
        lastBrightness = after
        flash(.brightness(level: after))
        return true
    }

    // MARK: Sources

    private func volumeChanged(level: Double, muted: Bool, deviceChanged: Bool) {
        defer {
            lastVolume = level
            lastMuted = muted
        }
        // A new output reports its own level; that is not the user turning
        // anything, so it only sets the baseline.
        guard !deviceChanged else { return }
        let moved = IslandLevel.changed(from: lastVolume, to: level)
        let toggled = lastMuted.map { $0 != muted } ?? false
        guard moved || toggled else { return }
        flash(.volume(level: level, muted: muted))
    }

    private func startBrightness() {
        guard brightnessTimer == nil else { return }
        lastBrightness = DisplayBrightness.read()
        // Polled: there is no notification for a brightness change. Five
        // reads a second is fast enough to follow a held key and costs one
        // cheap call into WindowServer each.
        let timer = Timer(timeInterval: 0.2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.readBrightness() }
        }
        timer.tolerance = 0.05
        RunLoop.main.add(timer, forMode: .common)
        brightnessTimer = timer
    }

    private func readBrightness() {
        guard let level = DisplayBrightness.read() else { return }
        defer { lastBrightness = level }
        guard IslandLevel.changed(from: lastBrightness, to: level, threshold: 0.01) else { return }
        flash(.brightness(level: level))
    }

    private func startMeeting() {
        refreshMeeting()
        guard meetingTimer == nil else { return }
        let timer = Timer(timeInterval: 15, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshMeeting() }
        }
        timer.tolerance = 3
        RunLoop.main.add(timer, forMode: .common)
        meetingTimer = timer
    }

    private func refreshMeeting() {
        guard settings.meeting else { return }
        let next = MeetingSource.next(now: .now, leadMinutes: settings.leadMinutes)
        let content = next.map { IslandContent.meeting(title: $0.title, start: $0.start) }
        if content != model.meeting {
            model.meeting = content
            NotchIslandController.shared.meetingChanged()
            sync()
        }
    }

    // MARK: Showing

    /// 手势是用户主动调节，独立于系统按键提示的开关。
    func applyEdge(_ action: EdgeGesture.Action, backlight: EdgeBacklight?) -> (before: Double, after: Double)? {
        switch action {
        case .mute, .adjust(.volume, _):
            guard let device = CoreAudioReader.defaultOutput(),
                  let old = SystemVolumeControl.read(device) else { return nil }
            if case .adjust(_, let delta) = action {
                let value = min(1, max(0, old.level + delta))
                guard SystemVolumeControl.setVolume(value, on: device) else { return nil }
                if old.muted && value > 0 { _ = SystemVolumeControl.setMute(false, on: device) }
            } else {
                guard SystemVolumeControl.setMute(!old.muted, on: device) else { return nil }
            }
            guard let new = SystemVolumeControl.read(device) else { return nil }
            lastVolume = new.level
            lastMuted = new.muted
            flash(.volume(level: new.level, muted: new.muted))
            return (old.muted ? 0 : old.level, new.muted ? 0 : new.level)
        case .adjust(.display, let delta):
            guard let point = CGEvent(source: nil)?.location, DisplayBrightness.canWrite(pointer: point),
                  let old = DisplayBrightness.read(), let new = DisplayBrightness.write(old + delta) else { return nil }
            lastBrightness = new
            flash(.brightness(level: new))
            return (old, new)
        case .adjust(.keyboard, let delta):
            guard let backlight, let old = backlight.read() else { return nil }
            let new = min(1, max(0, old + delta))
            guard backlight.write(new) else { return nil }
            flash(.keyboard(level: new))
            return (old, new)
        }
    }

    private func flash(_ content: IslandContent) {
        flashGeneration += 1
        let generation = flashGeneration
        model.flash = content
        // 小岛先收起，胶囊再出来（小岛不在时什么都不做）。
        NotchIslandController.shared.levelFlashChanged(true)
        sync()
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(IslandContent.flashDuration))
            guard let self, self.flashGeneration == generation else { return }
            self.model.flash = nil
            // 小岛先回来，会议倒计时这时就归小岛，胶囊不会闪一下会议再收起。
            NotchIslandController.shared.levelFlashChanged(false)
            self.sync()
        }
    }

    /// Puts the panel up when there is something to show, and takes it down
    /// once the capsule has finished animating away.
    ///
    /// Its footprint is published to `IslandOccupancy` for as long as the
    /// window is up, from before the capsule draws until after it has
    /// finished leaving, so a top shelf can step aside first and come back
    /// only once the capsule is gone.
    private func sync() {
        model.notchIslandShown = NotchIslandOccupancy.shared.frame != nil
        if model.content != nil {
            hideGeneration += 1
            let appearing = panel?.isVisible != true
            let panel = panel ?? makePanel()
            place(panel)
            if appearing, let footprint = IslandOccupancy.shared.frame,
               IslandOccupancy.shared.wouldDisplace(footprint) {
                hold()
            }
            panel.orderFrontRegardless()
        } else if let panel {
            hideGeneration += 1
            let generation = hideGeneration
            Task { @MainActor [weak self] in
                try? await Task.sleep(for: .milliseconds(600))
                guard let self, self.hideGeneration == generation, self.model.content == nil else { return }
                panel.orderOut(nil)
                IslandOccupancy.shared.update(nil)
            }
        }
    }

    private var holdGeneration = 0

    /// Keeps the capsule back while the shelf slides out of its way.
    private func hold() {
        holdGeneration += 1
        let generation = holdGeneration
        model.held = true
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(IslandLayout.yieldDelay))
            guard let self, self.holdGeneration == generation else { return }
            self.model.held = false
        }
    }

    private static let panelSize = IslandLayout.panelSize

    private func makePanel() -> NSPanel {
        let panel = NSPanel(contentRect: CGRect(origin: .zero, size: Self.panelSize),
                            styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: true)
        panel.level = .statusBar
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.isMovable = false
        panel.hidesOnDeactivate = false
        panel.becomesKeyOnlyIfNeeded = true
        panel.isReleasedWhenClosed = false
        panel.animationBehavior = .none
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        let host = NSHostingView(rootView: IslandView(model: model))
        host.frame = CGRect(origin: .zero, size: Self.panelSize)
        host.autoresizingMask = [.width, .height]
        panel.contentView = host
        self.panel = panel
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, let panel = self.panel, panel.isVisible else { return }
                self.place(panel)
            }
        }
        return panel
    }

    /// Top centre of the screen with the menu bar, under the notch when
    /// there is one and under the menu bar when there is not. Shown on
    /// displays without a notch too. See IslandLayout.panelFrame.
    private func place(_ panel: NSPanel) {
        guard let screen = NSScreen.screens.first else { return }
        let frame = IslandLayout.panelFrame(screen: screen.frame,
                                            visibleMaxY: screen.visibleFrame.maxY,
                                            notch: screen.safeAreaInsets.top)
        panel.setFrame(frame, display: false)
        IslandOccupancy.shared.update(IslandLayout.occupied(panel: frame))
    }
}

/// 替代系统音量和亮度提示的状态，设置里那一行说明读它。
@MainActor @Observable
final class IslandTakeover {
    static let shared = IslandTakeover()
    var status: IslandTakeoverStatus = .off
    private init() {}
}

/// Where the island is, for whatever has to keep clear of it.
///
/// The island owns the frame and posts `didChange` whenever it changes, so
/// the shelf reacts to the capsule appearing, leaving or moving to another
/// display without polling. The shelf in turn says whether a footprint would
/// push it aside, so the capsule can wait for it to get out of the way.
/// Both sides live on the main actor.
@MainActor
final class IslandOccupancy {
    static let shared = IslandOccupancy()

    /// Posted on the main thread after `frame` changes.
    nonisolated static let didChange = Notification.Name("DocklingIslandOccupancyDidChange")

    /// The capsule's footprint in screen coordinates while its window is up,
    /// nil while it is not. See IslandLayout.occupied.
    private(set) var frame: CGRect?

    /// Installed by the shelf: whether keeping clear of `footprint` would
    /// move it right now.
    var displaces: (@MainActor (CGRect) -> Bool)?

    private init() {}

    func update(_ next: CGRect?) {
        guard next != frame else { return }
        frame = next
        NotificationCenter.default.post(name: Self.didChange, object: nil)
    }

    func wouldDisplace(_ footprint: CGRect) -> Bool {
        displaces?(footprint) ?? false
    }
}

/// What the capsule is showing, observed by the SwiftUI view.
@MainActor @Observable
final class IslandModel {
    var flash: IslandContent?
    var meeting: IslandContent?
    /// True for a moment while a top shelf steps aside, so the capsule
    /// makes its entrance into space that is already clear.
    var held = false
    /// 消息灵动岛的卡片正展开着：胶囊先不画，卡片收起后回来。
    var yielded = false
    /// 刘海小岛正显示着：会议倒计时交给小岛，胶囊只闪音量、亮度。
    var notchIslandShown = false

    var content: IslandContent? {
        NotchIslandCapsule.content(flash: flash, meeting: meeting, islandShown: notchIslandShown)
    }
    var shown: IslandContent? { held || yielded ? nil : content }
}

// MARK: - The capsule

struct IslandView: View {
    var model: IslandModel

    var body: some View {
        VStack(spacing: 0) {
            if let content = model.shown {
                IslandCapsule(content: content)
                    .transition(.asymmetric(
                        insertion: .scale(scale: 0.55, anchor: .top).combined(with: .opacity),
                        removal: .scale(scale: 0.7, anchor: .top).combined(with: .opacity)))
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .animation(.spring(response: 0.36, dampingFraction: 0.72), value: model.shown)
    }
}

private struct IslandCapsule: View {
    var content: IslandContent

    var body: some View {
        HStack(spacing: 10) {
            switch content {
            case .volume(let level, let muted):
                levelRow(symbol: IslandLevel.volumeSymbol(level, muted: muted),
                         level: muted ? 0 : level,
                         label: muted ? tr("静音") : "\(IslandLevel.percent(level))%",
                         name: tr("音量"))
            case .keyboard(let level):
                levelRow(symbol: "keyboard", level: level,
                         label: "\(IslandLevel.percent(level))%", name: tr("键盘背光"))
            case .brightness(let level):
                levelRow(symbol: IslandLevel.brightnessSymbol(level), level: level,
                         label: "\(IslandLevel.percent(level))%", name: tr("亮度"))
            case .meeting(let title, let start):
                TimelineView(.periodic(from: .now, by: 1)) { tick in
                    HStack(spacing: 8) {
                        Image(systemName: "calendar")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(Color(hex: PaletteColor.orange.hex))
                        Text(IslandCountdown.line(title: title, secondsUntil: start.timeIntervalSince(tick.date)))
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                            .truncationMode(.tail)
                            .contentTransition(.numericText())
                    }
                }
                .frame(maxWidth: 360)
            }
        }
        .padding(.horizontal, 16)
        .frame(height: 34)
        .background {
            Capsule(style: .continuous)
                .fill(.black)
                .overlay { Capsule(style: .continuous).strokeBorder(.white.opacity(0.12), lineWidth: 0.5) }
                .shadow(color: .black.opacity(0.3), radius: 8, y: 3)
        }
        .environment(\.colorScheme, .dark)
        .accessibilityElement(children: .combine)
    }

    private func levelRow(symbol: String, level: Double, label: String, name: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 20)
                .contentTransition(.symbolEffect(.replace))
            SegmentBar(lit: IslandLevel.lit(level))
                .frame(width: 128, height: 6)
            Text(label)
                .font(.system(size: 13, weight: .semibold).monospacedDigit())
                .foregroundStyle(.white.opacity(0.85))
                .frame(width: 36, alignment: .trailing)
                .contentTransition(.numericText())
        }
        .accessibilityLabel(name)
        .accessibilityValue(label)
    }
}

private struct SegmentBar: View {
    var lit: Int

    var body: some View {
        HStack(spacing: 2) {
            ForEach(0..<IslandLevel.segments, id: \.self) { index in
                Capsule(style: .continuous)
                    .fill(index < lit ? Color.white : Color.white.opacity(0.18))
            }
        }
        .animation(.spring(response: 0.25, dampingFraction: 0.8), value: lit)
    }
}
