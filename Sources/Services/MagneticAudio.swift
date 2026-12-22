import AppKit

/// 复用刘海的电源监听。只在已添加磁吸卡片的情况下自动播放。
@MainActor
final class MagneticAudio {
    static let shared = MagneticAudio()
    var installed: () -> Bool = { false }
    private var tracker = MagneticCueTracker()
    private var player: NSSound?
    private var sleeping = false
    private var quietUntil = Date.distantPast
    private var observers: [NSObjectProtocol] = []

    func start() {
        guard observers.isEmpty else { return }
        for name in [NSWorkspace.willSleepNotification, NSWorkspace.didWakeNotification] {
            let sleep = name == NSWorkspace.willSleepNotification
            observers.append(NSWorkspace.shared.notificationCenter.addObserver(
                forName: name, object: nil, queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.sleeping = sleep
                    self?.quietUntil = Date().addingTimeInterval(3)
                    self?.tracker = MagneticCueTracker()
                    self?.sample(BatteryNeonPlugController.read())
                }
            })
        }
    }

    func sample(_ reading: BatteryNeonPlugController.Reading?) {
        guard !sleeping, let reading else { return }
        if let event = tracker.sample(connected: reading.source == .ac, percent: reading.percent,
                                      charged: reading.charged, charging: reading.charging) {
            play(event)
        }
    }

    func play(_ cue: MagneticCue, preview: Bool = false) {
        let defaults = UserDefaults.standard
        guard ProAccess.isUnlocked, !sleeping, Date() >= quietUntil else { return }
        if !preview {
            guard installed(), defaults.object(forKey: "magnetic.sound") as? Bool != false,
                  defaults.object(forKey: cue.key) as? Bool != false,
                  tracker.accept(cue, now: Date()) else { return }
        }
        let volume = min(1, max(0, defaults.object(forKey: "magnetic.volume") as? Double ?? 0.5))
        guard volume > 0, let output = CoreAudioReader.defaultOutput() else { return }
        if let state = SystemVolumeControl.read(output), state.muted || state.level <= 0 { return }
        guard let url = Bundle.main.url(forResource: "magnetic-" + cue.rawValue, withExtension: "wav"),
              let sound = NSSound(contentsOf: url, byReference: false) else { return }
        player?.stop()
        player = sound
        sound.volume = Float(volume)
        sound.play()
    }
}
