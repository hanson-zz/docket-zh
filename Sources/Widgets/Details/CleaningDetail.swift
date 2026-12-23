import ApplicationServices
import SwiftUI

struct CleaningDetail: View {
    let back: () -> Void
    let start: () -> Void
    @AppStorage(CleaningTimer.selectionKey) private var selection = 60
    @AppStorage(CleaningTimer.customKey) private var custom = 90
    @AppStorage(CleaningTimer.pointerKey) private var pointer = false

    var body: some View {
        VStack(spacing: 16) {
            HStack {
                Button(action: back) { Image(systemName: "chevron.left") }
                    .buttonStyle(.plain).accessibilityLabel(tr("返回"))
                Label(tr("屏幕清洁"), systemImage: "sparkles")
                    .font(.system(size: 18, weight: .bold))
                Spacer()
            }
            VStack(spacing: 4) {
                Text(verbatim: CleaningTimer.label(CleaningTimer.duration(selection: selection, custom: custom)))
                    .font(.system(size: 42, weight: .semibold, design: .rounded)).monospacedDigit()
                Text(verbatim: tr("清洁时长")).foregroundStyle(.secondary)
            }
            Picker(tr("清洁时长"), selection: $selection) {
                Text(verbatim: tr("30 秒")).tag(30)
                Text(verbatim: tr("1 分钟")).tag(60)
                Text(verbatim: tr("2 分钟")).tag(120)
                Text(verbatim: tr("5 分钟")).tag(300)
                Text(verbatim: tr("自定义")).tag(0)
            }.labelsHidden().pickerStyle(.segmented)
            if selection == 0 {
                HStack {
                    Slider(value: Binding(get: { Double(custom) }, set: { custom = Int($0) }),
                           in: 10...Double(CleaningTimer.maximum), step: 5)
                        .accessibilityLabel(tr("清洁时长"))
                    Stepper(tr("清洁时长"), value: $custom, in: 10...CleaningTimer.maximum, step: 5)
                        .labelsHidden()
                }
            }
            VStack(alignment: .leading, spacing: 8) {
                Toggle(tr("同时锁定触控板和鼠标"), isOn: $pointer).toggleStyle(.switch)
                Text(verbatim: pointer ? tr("长按 Esc 2 秒退出，长按空格 2 秒延长 30 秒")
                     : tr("长按 Esc 2 秒或点击完成退出"))
                .foregroundStyle(.secondary)
                if !AXIsProcessTrusted() {
                    Text(verbatim: tr("未授权辅助功能时仅黑屏，键盘和指针不会锁定。"))
                        .foregroundStyle(.orange)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12).readableGlass(in: RoundedRectangle(cornerRadius: 14))
            Button(action: start) {
                Text(verbatim: tr("开始清洁")).frame(maxWidth: .infinity)
            }.buttonStyle(.borderedProminent).controlSize(.large)
        }.font(.system(size: 13))
    }
}
