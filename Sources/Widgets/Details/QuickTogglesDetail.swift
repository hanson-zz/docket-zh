import SwiftUI

/// 快捷控制与原有的卡片开关编辑器共用面板。
struct QuickTogglesDetail: View {
    var instance: WidgetInstance
    var context: WidgetContext

    @State private var cleaningPage = false
    @State private var lidPage = false
    @State private var editing = false

    @AppStorage(ProAccess.licenseKey) private var licenseUnlocked = false
    @AppStorage(Supporter.key) private var supporter = false
    @Environment(\.panelTint) private var panelTint

    static let accentHex = "#FFB547"
    static let accentInkHex = "#2E1A00"

    private var accent: Color { panelTint.accent(or: Color(hex: Self.accentHex)) }
    private var ink: Color { panelTint.ink(or: Color(hex: Self.accentInkHex)) }
    private var unlocked: Bool { licenseUnlocked || supporter || context.isPreview }

    private var current: WidgetInstance { WidgetWriter.current(instance.id) ?? instance }
    private var actions: QuickActions { QuickActions.shared }
    private var chosen: [QuickToggle] { QuickToggle.chosen(current.config) }
    private var awakeMinutes: Int { KeepAwakeTimer.minutes(current.config) }

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 6), count: 3)

    var body: some View {
        // 每 30 秒重画一次，保持唤醒的剩余时间跟着走。
        TimelineView(.periodic(from: .now, by: 30)) { tick in
            DetailCard {
                // 液态玻璃跟随浅色/深色：原来这里铺了一层固定的深色实心底，
                // 浅色模式下文字变深色，整块看不见。只留角上一抹主题色。
                ZStack {
                    RadialGradient(colors: [accent.opacity(0.13), .clear],
                                   center: UnitPoint(x: 0.95, y: 0), startRadius: 0, endRadius: 200)
                }
            } content: {
                VStack(alignment: .leading, spacing: 12) {
                    if cleaningPage {
                        CleaningDetail(back: { cleaningPage = false }, start: {
                            cleaningPage = false
                            actions.perform(.cleanScreen)
                        })
                    } else if lidPage {
                        LidSessionDetail { lidPage = false }
                    } else {
                        header
                        if editing { edit } else { browse(now: tick.date) }
                    }
                }
            }
        }
    }

    // MARK: 头部

    private var header: some View {
        HStack(alignment: .center, spacing: 12) {
            Image(systemName: "bolt.fill").foregroundStyle(.orange)
            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: editing ? tr("快速开关") : tr("快捷控制"))
                    .font(.system(size: 19, weight: .bold))
                    .foregroundStyle(.panelPrimary)
                if editing {
                    Text(verbatim: tr("勾选 + 拖动排序 · \(QuickToggle.allCases.count) 个可选"))
                        .font(.system(size: 13)).foregroundStyle(.panelSecondary)
                }
            }
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            Spacer(minLength: 0)
            if !context.isPreview {
                Button {
                    withAnimation(.easeInOut(duration: 0.2)) { editing.toggle() }
                } label: {
                    Group {
                        if editing { Text(verbatim: tr("完成")) }
                        else { Image(systemName: "gearshape").accessibilityLabel(tr("编辑")) }
                    }
                        .font(.system(size: 13, weight: editing ? .bold : .semibold))
                        .foregroundStyle(editing ? ink : .panelPrimary)
                        .padding(.horizontal, editing ? 15 : 13)
                        .frame(height: 28)
                        .background(Capsule().fill(editing ? accent : .panelFill))
                        .overlay(Capsule().strokeBorder(.panelStroke.opacity(editing ? 0 : 1), lineWidth: 0.6))
                        .contentShape(.capsule)
                }
                .buttonStyle(.plain)
            }
        }
    }

    // MARK: 浏览

    private func browse(now: Date) -> some View {
        let extras = chosen.filter { $0 != .keepAwake && $0 != .hideDesktop }
        return VStack(alignment: .leading, spacing: 12) {
            controls(now: now)
            if !extras.isEmpty {
                ScrollView(.vertical) {
                    LazyVGrid(columns: columns, spacing: 6) {
                        ForEach(extras) { toggle in bigButton(toggle, now: now) }
                    }
                }.frame(height: extras.count > 3 ? 170 : 82)
            }
            VStack(alignment: .leading, spacing: 8) {
                Text(verbatim: tr("保持唤醒多久"))
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.panelSecondary)
                HStack(spacing: 6) {
                    ForEach(KeepAwakeTimer.choices, id: \.self) { minutes in durationChip(minutes) }
                }
            }
        }
    }

    private func bigButton(_ toggle: QuickToggle, now: Date) -> some View {
        let on = !context.isPreview && toggle.hasState && actions.isOn(toggle)
        let locked = !ProLicenseGate.canUseTool(toggle, isOn: on, unlocked: unlocked)
        let state = toggle == .cleanScreen ? tr("设置时长") : locked ? ProFeatures.label
            : (toggle == .keepAwake && on ? KeepAwakeTimer.remaining(until: actions.keepAwakeUntil, now: now, minutesOnly: true)
               : toggle.caption(on: on))
        return Button {
            guard !context.isPreview else { return }
            if locked {
                PaywallWindow.shared.show()
            } else if toggle == .cleanScreen {
                cleaningPage = true
            } else if toggle == .keepAwake {
                actions.toggleKeepAwake(minutes: awakeMinutes)
            } else {
                actions.perform(toggle)
            }
        } label: {
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .top) {
                    Image(systemName: toggle.symbol)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(on ? ink : .panelPrimary.opacity(locked ? 0.5 : 0.95))
                        .frame(width: 26, height: 26)
                        .background(Circle().fill(on ? accent : .panelSelected))
                    Spacer(minLength: 0)
                    if ProFeatures.isProTool(toggle.rawValue) { ProBadge(compact: true) }
                }
                Spacer(minLength: 6)
                Text(verbatim: toggle.panelTitle)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.panelPrimary.opacity(locked ? 0.6 : 1))
                    .lineLimit(1)
                    // 中文在 13pt 下放得下（见 `panelTitle`），英文名字长时才缩一点。
                    .minimumScaleFactor(0.85)
                Text(verbatim: state)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(on ? accent.panelReadable : .panelSecondary)
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
            }
            .padding(10)
            .frame(maxWidth: .infinity, minHeight: 82, maxHeight: 82, alignment: .topLeading)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(on ? accent.opacity(0.2) : .panelFill))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(on ? accent.opacity(0.75) : .panelStroke, lineWidth: on ? 1 : 0.6))
            .contentShape(.rect(cornerRadius: 14))
        }
        .buttonStyle(.plain)
        .help(locked ? tr("\(toggle.title)：码头 Pro 专属，点一下解锁") : tr("\(toggle.title)：\(toggle.help)"))
        .accessibilityLabel(toggle.title)
        .accessibilityValue(state)
    }

    private func durationChip(_ minutes: Int) -> some View {
        let selected = awakeMinutes == minutes
        return Button {
            guard !context.isPreview, !selected else { return }
            WidgetWriter.write(current) { $0.set(KeepAwakeTimer.key, .string(String(minutes))) }
            actions.changeKeepAwakeDuration(minutes: minutes)
        } label: {
            Text(verbatim: KeepAwakeTimer.title(minutes))
                .font(.system(size: 13, weight: selected ? .bold : .semibold))
                .foregroundStyle(selected ? ink : .panelPrimary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .frame(maxWidth: .infinity)
                .frame(height: 30)
                .background(Capsule().fill(selected ? accent : .panelFill))
                .overlay(Capsule().strokeBorder(.panelStroke.opacity(selected ? 0 : 1), lineWidth: 0.6))
                .contentShape(.capsule)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    // MARK: 编辑

    private var edit: some View {
        VStack(alignment: .leading, spacing: 10) {
            ScrollView(.vertical) {
                ReorderableChecklist(
                    choices: QuickToggle.allCases.map {
                        ReorderableChecklist.Choice(value: $0.rawValue, title: $0.title,
                                                    isPro: ProFeatures.isProTool($0.rawValue))
                    },
                    saved: chosen.map(\.rawValue),
                    look: .panel(accent: accent, ink: ink),
                    canEnable: { value in
                        guard ProLicenseGate.canEnableListChoice(key: QuickToggle.key, value: value, unlocked: unlocked) else {
                            PaywallWindow.shared.show()
                            return false
                        }
                        return true
                    },
                    write: { list in
                        WidgetWriter.write(current) { $0.set(QuickToggle.key, .list(list.map { .string($0) })) }
                    })
            }
            .frame(height: 340)

            Toggle(isOn: Binding(
                get: { QuickToggle.showsNames(current.config) },
                set: { on in WidgetWriter.write(current) { $0.set(QuickToggle.showNamesKey, .bool(on)) } })) {
                Text(verbatim: tr("卡片圆钮下显示名字"))
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.panelPrimary)
            }
            .toggleStyle(.switch)
            .tint(accent)
            .padding(.horizontal, 14)
            .frame(height: 40)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(.panelFill))
        }
    }
    private func controls(now: Date) -> some View {
        let service = LidSession.shared
        let metrics = SystemMetrics.shared
        let awake = actions.isOn(.keepAwake)
        let desktop = actions.isOn(.hideDesktop)
        return VStack(spacing: 10) {
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                tile("cup.and.saucer.fill", tr("保持唤醒"), awake
                     ? KeepAwakeTimer.remaining(until: actions.keepAwakeUntil, now: now, minutesOnly: true)
                     : QuickToggle.keepAwake.caption(on: false), .orange, awake) {
                    actions.toggleKeepAwake(minutes: awakeMinutes)
                }
                tile("laptopcomputer", tr("合盖运行"), service.recovery ? tr("恢复系统休眠")
                     : service.running ? tr("运行中") : tr("合盖保持运行"), .mint, service.running, "chevron.right") {
                    lidPage = true
                }
                tile("desktopcomputer", tr("隐藏桌面"), QuickToggle.hideDesktop.caption(on: desktop), .blue, desktop) {
                    actions.perform(.hideDesktop)
                }
                shortcut("dock.rectangle", tr("隐藏 Dock"), .purple, "com.apple.Desktop-Settings.extension")
                shortcut("menubar.rectangle", tr("隐藏菜单栏"), .teal, "com.apple.ControlCenter-Settings.extension")
                shortcut("moon.fill", tr("专注模式"), .indigo, "com.apple.Focus-Settings.extension")
            }
            Divider()
            HStack(spacing: 14) {
                meter("CPU", metrics.cpu, .teal)
                meter(tr("内存"), metrics.memory, .purple)
                meter(tr("磁盘"), metrics.disk, .blue)
            }
        }
    }

    private func shortcut(_ icon: String, _ title: String, _ color: Color, _ pane: String) -> some View {
        tile(icon, title, tr("系统设置"), color, false, "arrow.up.right") {
            if let url = URL(string: "x-apple.systempreferences:" + pane) {
                NSWorkspace.shared.open(url)
            }
        }
    }

    private func tile(_ icon: String, _ title: String, _ detail: String, _ color: Color,
                      _ active: Bool, _ arrow: String? = nil, action: @escaping () -> Void) -> some View {
        Button {
            if !context.isPreview { action() }
        } label: {
            HStack(spacing: 7) {
                Image(systemName: icon).foregroundStyle(color)
                    .frame(width: 30, height: 30).background(color.opacity(0.14), in: Circle())
                VStack(alignment: .leading, spacing: 3) {
                    Text(verbatim: title).fontWeight(.semibold)
                    Text(verbatim: detail).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                if let arrow { Image(systemName: arrow).foregroundStyle(.secondary) }
            }
            .font(.system(size: 13)).padding(9)
            .frame(maxWidth: .infinity, minHeight: 60)
            .background(color.opacity(active ? 0.14 : 0), in: RoundedRectangle(cornerRadius: 15))
            .readableGlass(in: RoundedRectangle(cornerRadius: 15))
            .contentShape(Rectangle())
        }.buttonStyle(.plain)
    }

    private func meter(_ title: String, _ fraction: Double, _ color: Color) -> some View {
        VStack(spacing: 5) {
            HStack(spacing: 2) {
                Text(verbatim: title)
                Spacer(minLength: 0)
                Text(fraction, format: .percent.precision(.fractionLength(0))).monospacedDigit()
            }.font(.system(size: 13))
            ProgressView(value: min(1, max(0, fraction))).tint(color)
        }
    }

}
