import SwiftUI

struct LidSessionDetail: View {
    let back: () -> Void
    private let session = LidSession.shared
    @AppStorage("lid.power") private var power = true
    @AppStorage("lid.battery") private var battery = true
    @AppStorage("lid.minutes") private var minutes = 60
    @AppStorage("lid.custom") private var custom = 45

    var body: some View {
        VStack(spacing: 14) {
            HStack {
                Button(action: back) { Image(systemName: "chevron.left") }
                    .buttonStyle(.plain).accessibilityLabel(tr("返回"))
                Text(verbatim: tr("合盖保持运行")).font(.system(size: 18, weight: .bold))
                ProBadge(compact: true)
                Spacer()
                Toggle("", isOn: Binding(get: { session.running }, set: { value in
                    if !value { session.stop() }
                    else if !ProAccess.isUnlocked { PaywallWindow.shared.show() }
                    else { session.start(minutes: minutes == 0 ? custom : minutes, power: power, battery: battery) }
                }))
                .labelsHidden().toggleStyle(.switch).tint(.mint)
                .disabled(session.recovery || (session.busy && !session.running))
                .accessibilityLabel(tr("合盖保持运行"))
            }
            HStack {
                if let art = PanelArtwork.lid.image {
                    art.scaledToFit().frame(width: 145).accessibilityHidden(true)
                }
                VStack(alignment: .leading, spacing: 6) {
                    Text(verbatim: session.running ? tr("剩余时间") : session.busy ? tr("正在处理") : tr("运行时长"))
                    let seconds = session.running ? session.remaining : LidAwakePolicy.seconds(minutes == 0 ? custom : minutes)
                    Text(verbatim: String(format: "%02d:%02d", seconds / 60, seconds % 60))
                        .font(.system(size: 26, weight: .bold, design: .rounded)).monospacedDigit()
                    ProgressView(value: Double(session.remaining) / Double(session.duration)).tint(.mint)
                }
            }
            .padding(14).background(.mint.opacity(0.12), in: RoundedRectangle(cornerRadius: 18))
            VStack(spacing: 12) {
                Picker("", selection: $minutes) {
                    Text(verbatim: tr("15 分钟")).tag(15)
                    Text(verbatim: tr("30 分钟")).tag(30)
                    Text(verbatim: tr("1 小时")).tag(60)
                    Text(verbatim: tr("2 小时")).tag(120)
                    Text(verbatim: tr("自定义")).tag(0)
                }.labelsHidden().pickerStyle(.segmented)
                if minutes == 0 {
                    Stepper(value: $custom, in: 1...240) {
                        Text(verbatim: tr("\(custom) 分钟"))
                    }
                }
                VStack {
                    Toggle(tr("仅接通电源时生效"), isOn: $power)
                    Divider()
                    Toggle(tr("低电量自动关闭"), isOn: $battery)
                    Text(verbatim: tr("使用电池且电量不超过 20% 时停止"))
                        .foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
                }
                .toggleStyle(.switch).tint(.mint).padding(12)
                .readableGlass(in: RoundedRectangle(cornerRadius: 14))
            }.disabled(session.busy)
            if !session.message.isEmpty {
                Text(verbatim: session.message).foregroundStyle(.orange)
            }
            if session.recovery {
                Button(tr("恢复系统休眠")) { session.start(minutes: 1, power: true, battery: true, reset: true) }
                    .disabled(session.busy)
            }
            Text(verbatim: tr("每次需管理员授权，临时禁用系统休眠。过热时自动停止。请保持通风，勿放入包内。"))
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }.font(.system(size: 13))
    }
}
