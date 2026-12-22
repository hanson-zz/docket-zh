import SwiftUI

struct TrackpadEdgeSettings: View {
    @Bindable private var controller = EdgeController.shared
    @AppStorage(ProAccess.licenseKey) private var activated = false
    @AppStorage(Supporter.key) private var supporter = false
    @State private var preview = false
    private var pro: Bool { ProLicenseGate.canUse(.trackpadEdges, unlocked: activated || supporter) }

    var body: some View {
        Section {
            Toggle(tr("启用边缘滑动"), isOn: $controller.settings.enabled)
            if controller.settings.enabled {
                if !controller.supported {
                    Text(tr("这台 Mac 不支持"))
                } else {
                    if controller.needsPermission {
                        Text(tr("需要辅助功能权限，才能在调节时固定指针。触点仅在内存中处理，不保存或上传。"))
                        Button(tr("去授权")) {
                            _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
                            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
                                NSWorkspace.shared.open(url)
                            }
                        }
                    } else if !controller.connected {
                        Text(tr("等待连接触控板"))
                    }
                    controls
                    Toggle(tr("预览边缘区域"), isOn: $preview)
                    if preview && controller.connected { EdgeDiagram(config: effective) }
                }
            }
        } header: {
            Text(tr("触控板边缘"))
        } footer: {
            if controller.settings.enabled && controller.supported {
                Text(tr("单指从边缘沿边滑动。亮度只调节指针所在的内建屏幕。Pro 支持按住 ⇧ 临时细调。"))
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
            }
        }
        .font(.system(size: 13))
        .onAppear { controller.checkPermission() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            controller.checkPermission()
        }
    }

    private var effective: TrackpadEdges {
        controller.settings.effective(unlocked: pro, backlight: controller.backlight != nil)
    }

    @ViewBuilder private var controls: some View {
        Toggle(effective.swapped ? tr("右边缘调亮度") : tr("右边缘调音量"), isOn: $controller.settings.right)
        Toggle(effective.swapped ? tr("左边缘调音量") : tr("左边缘调亮度"), isOn: $controller.settings.left)
            .disabled(!pro)
        if controller.backlight != nil {
            Toggle(tr("上边缘调键盘背光"), isOn: $controller.settings.top).disabled(!pro)
        }
        Picker(tr("边缘宽度"), selection: $controller.settings.width) {
            Text(tr("窄")).tag(TrackpadEdges.Width.narrow)
            Text(tr("标准")).tag(TrackpadEdges.Width.standard)
            Text(tr("宽")).tag(TrackpadEdges.Width.wide)
        }
        Picker(tr("滑动灵敏度"), selection: $controller.settings.sensitivity) {
            Text(tr("低")).tag(TrackpadEdges.Sensitivity.low)
            Text(tr("中")).tag(TrackpadEdges.Sensitivity.medium)
            Text(tr("高")).tag(TrackpadEdges.Sensitivity.high)
        }
        Toggle(tr("触感反馈"), isOn: $controller.settings.haptics)
        if !pro {
            Text(tr("Pro 可使用左侧和上侧边缘、互换、双击、fn 和步长。已保存的高级设置将在解锁后生效。"))
                .foregroundStyle(.secondary)
        }
        Group {
            Toggle(tr("左右互换"), isOn: $controller.settings.swapped)
            Toggle(tr("双击音量边缘切换静音"), isOn: $controller.settings.doubleTap)
            Toggle(tr("只在按住 fn 时生效"), isOn: $controller.settings.requireFn)
            Picker(tr("调节步长"), selection: $controller.settings.step) {
                Text(tr("平滑")).tag(TrackpadEdges.Step.smooth)
                ForEach([TrackpadEdges.Step.one, .five, .ten], id: \.self) { step in
                    Text(verbatim: "\(step.rawValue)%").tag(step)
                }
            }
        }
        .disabled(!pro)
    }

}

private struct EdgeDiagram: View {
    let config: TrackpadEdges
    @State private var sample = EdgePreview()

    var body: some View {
        VStack(spacing: 6) {
            diagram
            Text(message).font(.system(size: 13)).monospacedDigit()
                .multilineTextAlignment(.center)
        }
        .onAppear {
            sample.reset()
            EdgeController.shared.preview = sample
        }
        .onDisappear {
            if EdgeController.shared.preview === sample { EdgeController.shared.preview = nil }
            sample.reset()
        }
    }

    private var message: String {
        switch sample.reason {
        case .outside: return tr("请从已开启的边缘起滑")
        case .multiple: return tr("请抬起所有手指，再用单指滑动")
        case .pressed: return tr("请轻触滑动，不要按下触控板")
        case .modifier: return tr("请先按住 fn 再滑动")
        case .direction: return tr("请沿边缘滑动，避免横穿")
        case .cancelled: return tr("请抬手后重新滑动")
        case .unavailable: return tr("当前设备无法调节此项")
        case nil: break
        }
        if let level = sample.level, let control = sample.control {
            let percent = level.formatted(.percent.precision(.fractionLength(0)))
            switch control {
            case .volume: return tr("音量 \(percent)")
            case .display: return tr("内屏亮度 \(percent)")
            case .keyboard: return tr("键盘背光 \(percent)")
            }
        }
        return sample.point == nil ? tr("在触控板边缘单指滑动以测试") : tr("请继续沿边缘滑动")
    }

    private var diagram: some View {
        GeometryReader { proxy in
            let width = proxy.size.width * config.width.fraction
            let height = proxy.size.height * config.width.fraction
            ZStack {
                if config.left {
                    Rectangle().fill(sample.edge == .left ? Color.green : Color.orange.opacity(0.55)).frame(width: width)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                if config.right {
                    Rectangle().fill(sample.edge == .right ? Color.green : Color.teal.opacity(0.55)).frame(width: width)
                        .frame(maxWidth: .infinity, alignment: .trailing)
                }
                if config.top {
                    Rectangle().fill(sample.edge == .top ? Color.green : Color.purple.opacity(0.55)).frame(height: height)
                        .padding(.leading, config.left ? width : 0)
                        .padding(.trailing, config.right ? width : 0)
                        .frame(maxHeight: .infinity, alignment: .top)
                }
                HStack {
                    if config.left { Image(systemName: config.swapped ? "speaker.wave.2" : "sun.max") }
                    Spacer()
                    if config.top { Image(systemName: "keyboard") }
                    Spacer()
                    if config.right { Image(systemName: config.swapped ? "sun.max" : "speaker.wave.2") }
                }
                .padding(.horizontal, width + 6)
                if let point = sample.point {
                    Circle().fill(sample.reason == nil ? Color.primary : Color.orange)
                        .overlay(Circle().stroke(.background, lineWidth: 2))
                        .frame(width: 12, height: 12)
                        .position(x: min(proxy.size.width - 9, max(9, point.x * proxy.size.width)),
                                  y: min(proxy.size.height - 9, max(9, (1 - point.y) * proxy.size.height)))
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 12))
            .readableGlass(in: RoundedRectangle(cornerRadius: 12))
        }
        .frame(width: 230, height: 145)
        .frame(maxWidth: .infinity)
    }
}
