import AppKit
import SwiftUI

/// 设置 ▸ 小组件 ▸ 桌面宠物：总开关（默认关）、停靠位置、大小、头顶气泡、唤出快捷键
/// 和废纸篓救回（单独默认关）。第一次打开救回时先说明要哪两项权限，同意了才打开。
struct DesktopPetSettingsSection: View {
    @Binding var settings: DesktopPetSettings

    @AppStorage("desktopPet.rescueExplained") private var explained = false
    @State private var explaining = false
    @State private var typingPreviewStart: Date?
    private var trash: TrashMonitor { .shared }

    var body: some View {
        Section {
            Toggle(isOn: $settings.enabled) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("桌面宠物")
                    Text("小熊猫贴在程序坞上沿散步，或者蜷在屏幕边上。点它跳一下并浮出快捷条，按住可以拖到别处，右键有更多选项。把文件拖到它身上就放进文件暂存。全屏 App 时不显示。")
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                }
            }
            if settings.enabled {
                Picker(selection: $settings.anchor) {
                    ForEach(DesktopPetAnchor.allCases, id: \.self) { anchor in
                        Text(verbatim: anchor.title).tag(anchor)
                    }
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("停靠位置")
                        Text(anchorNote)
                            .font(.system(size: 13))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Picker("大小", selection: $settings.size) {
                    ForEach(DesktopPetSize.allCases, id: \.self) { size in
                        Text(verbatim: size.title).tag(size)
                    }
                }
                .pickerStyle(.segmented)
                Toggle(isOn: $settings.bubbles) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("头顶气泡")
                        Text("专注开始、还剩 5 分钟和完成，收音机播放的台，插电、充满和低电量，喝水提醒到点时，小熊猫头顶说一句，几秒后消失。同一类 30 秒内只说一次。")
                            .font(.system(size: 13))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Toggle(isOn: $settings.stretchReminder) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("活动提醒")
                        Text("连续打字约 50 分钟，小熊猫伸个懒腰，提醒你起来活动一下。中间停下超过 5 分钟或离开电脑就重新计时，专注计时进行中不提醒。")
                            .font(.system(size: 13))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Toggle(isOn: $settings.downloadNotice) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("下载完成提示")
                        Text("下载文件夹里有文件下好时，小熊猫叼着纸团过来说一声，单击它在访达中显示。第一次可能要允许码头访问下载文件夹。")
                            .font(.system(size: 13))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Picker("陪伴模式", selection: Binding(
                    get: { settings.pointerCompanion ? 2 : (settings.pointerPeek ? 1 : 0) },
                    set: { mode in
                        var next = settings
                        next.pointerPeek = mode == 1
                        next.pointerCompanion = mode == 2
                        settings = next
                    }
                )) {
                    Text("固定陪伴").tag(0)
                    Text("指针旁探头").tag(1)
                    Text("指针伴侣").tag(2)
                }
                .pickerStyle(.segmented)
                CompanionDemo(follows: settings.pointerCompanion, peeks: settings.pointerPeek)
                if settings.pointerCompanion {
                    Text("小熊猫会跟着指针走跑，点击时挥爪，快速来回移动时翻滚，静止 30 秒后睡觉。拖文件时抱住文件夹，打字或靠近码头时回到停靠处。打字动作需开启打字陪伴和灵动表情。")
                        .font(.system(size: 13)).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                } else if settings.pointerPeek {
                    Text("鼠标约 20 秒没动，所选吉祥物在指针旁探出头，一动鼠标、按键或点按就收起。正在打字时不出来。")
                        .font(.system(size: 13)).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Toggle(isOn: $settings.livelyFace) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("灵动表情")
                        Text("小熊猫正面坐着时，眼睛跟着指针看；单击吃一惊，摸头会害羞，连点会晕乎乎。只用指针位置，不记录。系统打开「减弱动态效果」时不跟随指针，表情只换图不加动效。")
                            .font(.system(size: 13))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                if settings.livelyFace {
                    Toggle(isOn: $settings.headParallax) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("头部立体跟随（实验）")
                            Text("跟着指针轻微倾头。需要开启灵动表情，小熊猫正面坐在程序坞或桌面上时生效。使用现有图片分层，不改变原有脸型；低电量或减弱动态效果时关闭。默认关闭。")
                                .font(.system(size: 13))
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    Toggle(isOn: $settings.typingCompanion) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("打字陪伴")
                            Text("跟着打字节奏点头、前爪轻敲。需要开启灵动表情，小熊猫在程序坞、屏幕底边或随意摆放时会自动坐起。只读取系统提供的“距上次按键时间”，不读取、记录或上传按键内容；低电量或减弱动态效果时不动。默认关闭。")
                                .font(.system(size: 13))
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    if settings.typingCompanion {
                        HStack {
                            Button("预览打字动作（3 秒）") {
                                typingPreviewStart = Date()
                                DesktopPetController.shared.previewTyping()
                            }
                            .disabled(NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
                                      || ProcessInfo.processInfo.isLowPowerModeEnabled)
                            .help("独立播放动作，不依赖系统键盘检测。")
                            Spacer(minLength: 8)
                            if let start = typingPreviewStart, let frames = DesktopPetTypingArt.frames {
                                TimelineView(.animation(minimumInterval: 0.05)) { context in
                                    let elapsed = max(0, context.date.timeIntervalSince(start))
                                    let pose = DesktopPetCompanionState().keyboard(at: context.date,
                                        previewElapsed: elapsed)?.spritePose ?? .ready
                                    Image(decorative: frames[pose.rawValue], scale: 2)
                                        .resizable().scaledToFit()
                                }
                                .frame(width: 114, height: 90)
                                .task(id: start) {
                                    do { try await Task.sleep(for: .seconds(3)) } catch { return }
                                    if typingPreviewStart == start { typingPreviewStart = nil }
                                }
                                .onDisappear { typingPreviewStart = nil }
                            }
                        }
                        TimelineView(.periodic(from: .now, by: 0.5)) { context in
                            Text(DesktopPetController.shared.typingCompanionStatus(at: context.date))
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(.secondary)
                        }
                        Text("点预览查看左右爪交替轻敲。正常输入时，停手约 1.5 秒后小熊猫会抬头，5 秒后收起键盘。")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Toggle(isOn: $settings.mouseButtonCompanion) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("鼠标双爪联动（实验）")
                            Text("按住鼠标左键时左爪轻敲，按住右键时右爪轻敲；两键一起按时双爪同时响应。只在正面小熊猫静坐、没有其他表情时生效。只读鼠标当前是否按住，不记录点击位置或轨迹；减弱动态效果与低电量时停用。默认关闭。")
                                .font(.system(size: 13))
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    Toggle(isOn: $settings.mouseHunt) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("鼠标掠过反应")
                            Text("指针快速经过附近时小熊猫会短暂惊讶，约 7 秒冷却。需要开启灵动表情，小熊猫正面坐在程序坞或桌面上时生效。只使用即时坐标，不记录轨迹。减弱动态效果时不触发。")
                                .font(.system(size: 13))
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                Toggle(isOn: $settings.quietInCalls) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("通话时藏起")
                        Text("麦克风在用（通话、开会）时，桌宠和探头先藏起来，挂断后再出来。只看麦克风开没开，不录音。")
                            .font(.system(size: 13))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                LabeledContent {
                    HStack(spacing: 6) {
                        ShortcutRecorder(combo: settings.hotKey) { settings.hotKey = $0 }
                        if settings.hotKey != nil {
                            Button("清除") { settings.hotKey = nil }
                                .controlSize(.small)
                        }
                    }
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("唤出小熊猫")
                        Text("默认不设。按下时小熊猫跳一下并浮出快捷条（新建快速待办、专注、收音机、展开码头）。")
                            .font(.system(size: 13))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Toggle(isOn: rescueBinding) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("废纸篓救回")
                        Text("刚拖进废纸篓的文件或文件夹（10 秒内），小熊猫跑过去叼回来，放回原处。清空废纸篓不受影响。")
                            .font(.system(size: 13))
                            .foregroundStyle(.secondary)
                    }
                }
                if settings.trashRescue, trash.loaded, trash.needsAccess {
                    LabeledContent {
                        Button("打开设置") { trash.openAccessSettings() }
                    } label: {
                        Text("需要完全磁盘访问权限才看得见废纸篓")
                            .font(.system(size: 13))
                            .foregroundStyle(.secondary)
                    }
                }
            }
        } header: {
            Text("桌面宠物")
        } footer: {
            Text("开着专注计时时小熊猫坐着陪你，完成一轮会欢呼（码头 Pro）。")
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
        }
        .alert(Text("废纸篓救回需要两项权限"), isPresented: $explaining) {
            Button("打开并去授权") {
                turnOnRescue()
                trash.openAccessSettings()
            }
            Button("直接打开") { turnOnRescue() }
            Button("取消", role: .cancel) {}
        } message: {
            Text("完全磁盘访问权限：看见刚放进废纸篓的文件和它原来的位置。自动化里允许码头控制访达：请访达把文件放回原处，第一次放回时系统会问。没有自动化权限时，小熊猫只把文件叼回来，给一个「放回原处」的按钮。")
        }
    }

    /// 停靠位置下面的一行说明，随选项变。
    private var anchorNote: String {
        switch settings.anchor {
        case .dock: tr("在程序坞上沿散步、发呆；程序坞自动隐藏或在侧边时先蜷在屏幕下边缘。")
        case .left, .right: tr("平时趴在边上，偶尔探头、伸懒腰、沿边挪几步，不挡菜单栏和程序坞。")
        case .top: tr("平时趴在菜单栏下方，偶尔探头、伸懒腰、沿边挪几步。")
        case .bottom: tr("平时趴在屏幕底边，偶尔探头、伸懒腰、沿边挪几步。")
        case .free: tr("拖到哪就坐在哪，记住位置。")
        }
    }

    private var rescueBinding: Binding<Bool> {
        Binding(
            get: { settings.trashRescue },
            set: { on in
                if on, !explained {
                    explaining = true
                } else {
                    settings.trashRescue = on
                }
            })
    }

    private func turnOnRescue() {
        explained = true
        settings.trashRescue = true
    }
}

/// 只在设置行里演示，复用真实动作帧。切换模式、重复点击或离开时取消上一次播放。
private struct CompanionDemo: View {
    let follows: Bool
    let peeks: Bool
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var replay = 0
    @State private var step = 0
    @State private var motion = PetPointerMotion()

    private var mascot: FocusMascot {
        FocusMascot.of(TimerStateProvider.shared.state, unlocked: ProAccess.isUnlocked)
    }

    private var image: CGImage? {
        let name: String
        if peeks {
            return DesktopPetPointerPeek.imageCandidates(mascot).compactMap { DesktopPetArt.cgImage($0) }.first
        } else if mascot == .panda {
            name = (step > 5 && step < 23 ? DesktopPetStrip.frontWave : .frontSit).imageName(step / 4)
        } else {
            name = DesktopPetSkin.imageName(mascot, step > 5 && step < 23 ? .cheer : .sit)
        }
        return DesktopPetArt.cgImage(name)
    }

    var body: some View {
        HStack(spacing: 12) {
            if follows && mascot != .panda {
                Text("指针伴侣仅支持小熊猫，请先切换角色。")
                    .foregroundStyle(.secondary)
            } else {
                Button("立即体验") { replay += 1 }
                Spacer()
                if follows {
                    PointerDemoFrame(motion: motion, time: Double(step) / 20)
                        .frame(width: 56, height: 56)
                        .offset(x: CGFloat(min(step, 20) - 20) * 3)
                } else if let image {
                    Image(decorative: image, scale: 2)
                        .resizable().scaledToFit()
                        .frame(width: 56, height: 48)
                        .offset(y: peeks ? max(0, 48 - CGFloat(step) * 4) : 0)
                        .clipped()
                }
            }
        }
        .font(.system(size: 13))
        .frame(minHeight: 56)
        .task(id: "\(follows)-\(peeks)-\(replay)-\(reduced)-\(mascot.rawValue)") {
            let still = reduced || ProcessInfo.processInfo.isLowPowerModeEnabled
            var sample = PetPointerMotion()
            for index in (still ? 36 : 0)...36 {
                guard !Task.isCancelled else { return }
                step = index
                if follows {
                    sample.update(point: CGPoint(x: min(index, 20) * 10, y: 0),
                                  now: Double(index) / 20, leftAge: index == 24 ? 0 : .infinity)
                    motion = sample
                }
                if index < 36 { try? await Task.sleep(for: .milliseconds(50)) }
            }
        }
    }
}

private struct PointerDemoFrame: NSViewRepresentable {
    let motion: PetPointerMotion
    let time: TimeInterval

    func makeNSView(context: Context) -> PetPointerCanvas {
        PetPointerCanvas(frame: CGRect(x: 0, y: 0, width: 56, height: 56))
    }

    func updateNSView(_ view: PetPointerCanvas, context: Context) {
        _ = view.display(motion, now: time)
    }
}
