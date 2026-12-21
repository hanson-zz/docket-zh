import SwiftUI

struct MagneticSoundSettings: View {
    @AppStorage("magnetic.sound") private var sound = true
    @AppStorage("magnetic.volume") private var volume = 0.5

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Toggle(tr("磁吸音效"), isOn: $sound).font(.headline)
            Divider()
            ForEach(MagneticCue.allCases, id: \.rawValue) { cue in
                CueRow(cue: cue)
            }
            HStack {
                Text(tr("音量"))
                Slider(value: $volume, in: 0...1).accessibilityLabel(tr("音量"))
                Text(volume.formatted(.percent.precision(.fractionLength(0)))).monospacedDigit()
            }
            Text(tr("跟随系统静音，试听不改变开关")).foregroundStyle(.secondary)
        }
        .toggleStyle(.switch)
        .font(.system(size: 13))
        .padding(16)
        .frame(maxWidth: .infinity)
    }
}

private struct CueRow: View {
    let cue: MagneticCue
    @AppStorage private var enabled: Bool
    init(cue: MagneticCue) {
        self.cue = cue
        _enabled = AppStorage(wrappedValue: true, cue.key)
    }

    var body: some View {
        HStack {
            Toggle(cue.title, isOn: $enabled)
            Button(tr("试听")) { MagneticAudio.shared.play(cue, preview: true) }
                .accessibilityLabel(cue.title + " " + tr("试听"))
        }
    }
}
