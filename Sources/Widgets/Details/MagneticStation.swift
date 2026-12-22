import AppKit
import SwiftUI

struct MagneticStation: View {
    var horizontal = true
    @Environment(\.accessibilityReduceMotion) private var reduce
    @State private var audioOpen = false
    private var style: MagneticTileStyle { .stored(choice) }
    private var steady: MagneticPandaPhase? {
        MagneticPandaPhase.steady(percent: mac.present ? BatteryColorMap.percent(mac.level) : nil,
                                  onPower: mac.onPower, charging: mac.charging, charged: metrics.power.charged)
    }
    private var accent: Color {
        switch steady {
        case .full, .celebrate: .green
        case .charging: .orange
        case .low: .red
        case .battery: .teal
        case .resting: Color(red: 0.45, green: 0.56, blue: 0.68)
        case nil: .secondary
        }
    }

    private let service = ChargeLimitService.shared
    private let metrics = BatteryMetrics.shared
    private var mac: BatteryDevice { metrics.device(.mac) ?? .absent(.mac) }
    @AppStorage("magnetic.panda") private var showPanda = true
    @AppStorage("magnetic.tileStyle") private var choice = MagneticTileStyle.lively.rawValue
    @AppStorage("magnetic.sound") private var sound = true
    @State private var requested: Bool?
    @State private var failed = false

    private var confirmed: Bool {
        guard mac.present, mac.onPower, !mac.charging, service.state() == .running,
              let s = service.status, s.pluggedIn, s.verified == true, s.inhibited,
              let end = s.confirmedPauseUntil, end > Date() else { return false }
        return true
    }

    private var canDrag: Bool {
        if requested != nil { return false }
        if confirmed { return true }
        return service.unlocked && mac.present && mac.onPower && mac.charging && mac.level >= 0.21
            && service.state() == .running && service.status?.verified == true
            && service.status?.pluggedIn == true && service.status?.inhibited == false
    }

    private var hint: String {
        if requested != nil { return tr("正在核对电池状态…") }
        if failed { return tr("未确认操作结果，请检查充电助手") }
        if confirmed { return tr("拖回接头，恢复原充电策略") }
        if !mac.present { return tr("内置电池不可用") }
        if !mac.onPower { return tr("请先连接电源适配器") }
        if service.state() == .unsupported { return tr("此设备无法控制充电，点下方查看诊断") }
        if steady == .full { return tr("正在使用外接电源") }
        if !service.unlocked { return tr("手动暂停需要 Pro 和充电助手") }
        switch service.state() {
        case .notInstalled: return tr("点下方安装充电助手")
        case .needsUpdate: return tr("点下方更新充电助手")
        case .starting: return tr("正在核对电池状态…")
        default: break
        }
        if mac.level < 0.21 { return tr("低电量保护中，无法暂停") }
        if !mac.charging { return tr("正在使用外接电源") }
        if service.status?.verified == false { return tr("未确认操作结果，请检查充电助手") }
        if !canDrag { return tr("正在核对电池状态…") }
        return tr("向右拖动接头，暂停充电一小时")
    }

    private var status: String {
        if confirmed { return tr("已暂停充电") }
        if steady == .full { return tr("已充满") }
        if steady == .charging {
            if let watts = metrics.power.batteryWatts, watts > 0 { return tr("正在充电") + " · \(watts) W" }
            return tr("正在充电")
        }
        let line = BatteryWords.powerLine(level: mac.level, charging: mac.charging,
                                          onPower: mac.onPower, present: mac.present,
                                          charged: metrics.power.charged, unreadable: mac.unreadable)
        guard mac.present, let watts = metrics.power.batteryWatts,
              (mac.charging && watts > 0) || (!mac.onPower && watts < 0) else { return line }
        return line + " · \(abs(watts)) W"
    }

    var body: some View {
        DetailCard {
            MeshBackdrop(color: .orange, fixed: true)
        } content: {
            VStack(spacing: 6) {
                HStack {
                    Image(systemName: "bolt.fill").foregroundStyle(.orange)
                    Text(tr("磁吸充电站")).font(.headline)
                    Spacer()
                    Button { showPanda.toggle() } label: {
                        Image(systemName: showPanda ? "pawprint.fill" : "pawprint")
                            .frame(width: 24, height: 24)
                    }
                    .buttonStyle(.plain)
                    .help(tr("显示充电小熊猫"))
                    .accessibilityLabel(tr("显示充电小熊猫"))
                    .accessibilityValue(showPanda ? tr("开") : tr("关"))
                    Button { withAnimation(reduce ? nil : .easeInOut(duration: 0.2)) { audioOpen.toggle() } } label: {
                        Image(systemName: sound ? "speaker.wave.2" : "speaker.slash")
                    }
                    .buttonStyle(.plain)
                    .help(tr("磁吸音效"))
                    .accessibilityLabel(tr("磁吸音效"))
                    .accessibilityValue(sound ? tr("开") : tr("关"))
                }
                if audioOpen {
                    MagneticSoundSettings()
                        .readableGlass(in: RoundedRectangle(cornerRadius: 12))
                }
                HStack(spacing: 14) {
                    Text(mac.present ? "\(Int((mac.level * 100).rounded()))%" : "–")
                        .font(.system(size: 30, weight: .semibold)).monospacedDigit()
                    ProgressView(value: mac.present ? mac.level : 0)
                        .tint(accent)
                        .accessibilityHidden(true)
                }
                MagneticConnector(detached: confirmed || !mac.onPower, style: style,
                                  light: steady?.lightsTerminal == true ? accent : nil,
                                  panda: showPanda ? MagneticPandaPhase.current(mac) : nil,
                                  enabled: canDrag, action: toggle)
                    .frame(height: style.sceneHeight)
                VStack(spacing: 2) {
                    HStack(spacing: 6) {
                        Circle().fill(accent).frame(width: 10, height: 10)
                        Text(status).font(.system(size: 16, weight: .semibold)).monospacedDigit()
                    }
                    Text(hint).font(.system(size: 13)).foregroundStyle(.panelSecondary)
                        .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                }
                HStack(spacing: 2) {
                    ForEach(MagneticTileStyle.allCases, id: \.rawValue) { item in
                        Button { choice = item.rawValue } label: {
                            Text(item.title).font(.system(size: 13, weight: .medium))
                                .frame(maxWidth: .infinity, minHeight: 24)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .background {
                            if item == style { RoundedRectangle(cornerRadius: 7).fill(.background).shadow(radius: 1) }
                        }
                        .accessibilityAddTraits(item == style ? .isSelected : [])
                    }
                }
                .padding(2)
                .readableGlass(in: RoundedRectangle(cornerRadius: 9))
                .help(tr("码头卡片样式"))
                if mac.present { ChargeLimitSection(now: Date(), compact: true) }
            }
            // 外侧留白 32，玻璃卡净内距 12，横排还要扣除箭头。
            .frame(minHeight: style.panelHeight - 2 * DetailPanelWidth.padding - 12
                   - (horizontal ? PanelShape.arrowDepth : 0))
        }
        .animation(reduce ? nil : .easeInOut(duration: MagneticTileStyle.transition), value: style)
        .onAppear { metrics.start() }
        .task(id: requested) {
            guard let target = requested else { return }
            for _ in 0..<30 {
                do { try await Task.sleep(for: .seconds(1)) } catch { return }
                service.refresh()
                if let s = service.status, s.verified == true, service.state() == .running,
                   target ? confirmed : (s.confirmedPauseUntil == nil && !s.inhibited && mac.onPower) {
                    requested = nil
                    NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
                    MagneticAudio.shared.play(target ? .disconnect : .connect)
                    return
                }
            }
            // 暂停超时后撤回请求，避免助手稍后恢复运行才执行。
            if target { service.setManualPause(false) }
            failed = true
            requested = nil
        }
    }

    private func toggle() {
        guard ProAccess.isUnlocked, canDrag else { return }
        let target = !confirmed
        service.setManualPause(target)
        failed = service.problem != nil || (service.config.pauseUntil != nil) != target
        if !failed { requested = target }
    }
}

private struct MagneticConnector: View {
    let detached: Bool
    let style: MagneticTileStyle
    let light: Color?
    let panda: MagneticPandaPhase?
    let enabled: Bool
    let action: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduce
    @GestureState private var drag = CGSize.zero

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let travel = max(1, w * 0.23)
            let x = min(travel, max(0, (detached ? travel : 0) + drag.width))
            let mechanical = style == .mechanical
            let lift = reduce ? 0 : min(12, max(-12, drag.height * x / travel))
            let face = w * (mechanical ? 0.43 : 0.49)
            let y = geo.size.height * (style == .lively ? 0.68 : 0.5)
            let origin = CGPoint(x: face + x, y: y + lift)
            let cord = Cord(start: CGPoint(x: origin.x + 39, y: origin.y), mechanical: mechanical)
            ZStack {
                Color.primary.opacity(0.045)
                if mechanical {
                    Board().frame(width: face).frame(maxWidth: .infinity, alignment: .leading)
                    if let panda {
                        MagneticPanda(phase: panda, size: min(84, w * 0.3))
                            .position(x: face * 0.45, y: y + 5)
                    }
                } else {
                    BatteryScene(style: style, panda: panda, light: light, width: face)
                        .frame(width: face).frame(maxWidth: .infinity, alignment: .leading)
                }
                cord.stroke(Color.gray.opacity(0.6), lineWidth: mechanical ? 14 : 10)
                    .shadow(color: .black.opacity(0.2), radius: 3, y: 4)
                cord.stroke(Color(white: 0.94), lineWidth: mechanical ? 12 : 8)
                if mechanical {
                    cord.stroke(Color(white: 0.76), style: StrokeStyle(lineWidth: 10, dash: [1, 2.5]))
                    cord.stroke(Color.white.opacity(0.55), lineWidth: 2).offset(y: -4)
                }
                plug.position(x: origin.x + 23, y: origin.y)
                    .gesture(DragGesture(minimumDistance: 4, coordinateSpace: .global)
                        .updating($drag) { value, state, transaction in
                            transaction.animation = nil
                            if enabled { state = value.translation }
                        }.onEnded { value in
                            if enabled && MagneticPower.accepts(dx: value.translation.width,
                                dy: value.translation.height, travel: travel, detached: detached) { action() }
                        })
                    .allowsHitTesting(enabled)
            }
            .clipShape(RoundedRectangle(cornerRadius: 14))
            .animation(reduce ? nil : .spring(duration: 0.48, bounce: 0.34), value: detached)
            .animation(reduce || drag != .zero ? nil : .spring(duration: 0.32), value: drag)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(detached ? tr("恢复原充电策略") : tr("暂停充电一小时"))
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { if enabled { action() } }
        .disabled(!enabled)
    }

    private var plug: some View {
        RoundedRectangle(cornerRadius: 9)
            .fill(LinearGradient(colors: [.gray, .white, Color(white: 0.78), .gray, .white],
                                 startPoint: .top, endPoint: .bottom))
            .frame(width: 46, height: style == .mechanical ? 62 : 40)
            .overlay {
                Capsule().fill(light ?? Color(white: 0.35))
                    .frame(width: 13, height: 5)
                    .shadow(color: light ?? .clear, radius: 5)
            }
            .overlay(alignment: .leading) {
                VStack(spacing: 4) {
                    ForEach(0..<5) { _ in Circle().fill(.yellow).frame(width: 3, height: 3) }
                }.padding(3).background(.black, in: Capsule()).offset(x: -3).opacity(detached ? 1 : 0)
            }
            .shadow(color: .black.opacity(0.28), radius: 4, y: 5)
    }
}

private struct Cord: Shape {
    var start: CGPoint
    let mechanical: Bool
    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(start.x, start.y) }
        set { start = CGPoint(x: newValue.first, y: newValue.second) }
    }
    func path(in rect: CGRect) -> Path {
        let span = rect.width - start.x
        var p = Path()
        p.move(to: start)
        let drop = mechanical ? min(37, span * 0.42) : min(13, span * 0.18)
        let end = rect.midY - (mechanical ? 14 : 0)
        p.addCurve(to: CGPoint(x: rect.maxX + 8, y: end),
                   control1: CGPoint(x: start.x + span * 0.32, y: start.y + drop),
                   control2: CGPoint(x: rect.maxX - span * 0.32, y: end + drop * 0.5))
        return p
    }
}

private struct Board: View {
    var body: some View {
        Canvas { g, size in
            let w = size.width
            let y = size.height / 2
            let shell = Path(roundedRect: CGRect(x: -20, y: 7, width: w + 19, height: size.height - 14), cornerRadius: 19)
            g.fill(shell, with: .linearGradient(Gradient(colors: [.gray, .white, .gray]),
                                               startPoint: .zero, endPoint: CGPoint(x: w, y: y * 2)))
            let board = Path(roundedRect: CGRect(x: -15, y: 12, width: w - 2, height: size.height - 24), cornerRadius: 15)
            g.fill(board, with: .linearGradient(Gradient(colors: [Color(white: 0.28), Color(white: 0.09)]),
                                              startPoint: .zero, endPoint: CGPoint(x: w, y: y * 2)))
            // 铜箔走线和透明上盖的内缘。
            for i in 0..<4 {
                let inset = CGFloat(i * 3)
                var trace = Path()
                trace.move(to: CGPoint(x: 0, y: y + 26 + inset))
                trace.addLine(to: CGPoint(x: w * 0.38 + inset, y: y + 26 + inset))
                trace.addLine(to: CGPoint(x: w * 0.5 + inset, y: y + 14 + inset))
                trace.addLine(to: CGPoint(x: w - 24, y: y + 14 + inset))
                g.stroke(trace, with: .color(.orange.opacity(0.65)), lineWidth: 1)
            }
            g.stroke(shell, with: .color(.white.opacity(0.72)), lineWidth: 1.2)
            g.stroke(board, with: .color(.white.opacity(0.65)), lineWidth: 3)
            for i in 0..<9 {
                let r = CGFloat(8 + 3 * i)
                g.stroke(Path(ellipseIn: CGRect(x: 9 - r, y: y - 14 - r, width: 2*r, height: 2*r)),
                         with: .color(.orange), lineWidth: 1.5)
            }
            for row in [-1, 1] {
                let cy = y + CGFloat(row) * 30
                for i in 0..<7 {
                    let pin = CGRect(x: w * 0.48 + CGFloat(i) * 4, y: cy - 17, width: 2, height: 34)
                    g.fill(Path(pin), with: .color(.orange))
                }
                g.fill(Path(CGRect(x: w * 0.48 - 3, y: cy - 13, width: 32, height: 26)), with: .color(.black))
                let screw = CGRect(x: w - 32, y: y + CGFloat(row) * 47 - 5, width: 10, height: 10)
                g.fill(Path(ellipseIn: screw), with: .color(.gray))
                g.fill(Path(screw.insetBy(dx: 2, dy: 4)), with: .color(.black))
            }
            g.fill(Path(roundedRect: CGRect(x: w - 10, y: y - 30, width: 9, height: 60), cornerRadius: 4), with: .color(.black))
            for i in -2...2 {
                let dot = CGRect(x: w - 7, y: y + CGFloat(i) * 8 - 1.5, width: 3, height: 3)
                g.fill(Path(ellipseIn: dot), with: .color(.yellow))
            }
        }
        .shadow(color: .black.opacity(0.22), radius: 5, y: 5)
    }
}

/// 左侧机身和右侧插头共用相同的接合面，动画不改变接头命中区域。
private struct BatteryScene: View {
    let style: MagneticTileStyle
    let panda: MagneticPandaPhase?
    let light: Color?
    let width: CGFloat

    var body: some View {
        GeometryReader { geo in
            let minimal = style == .minimal
            let y = geo.size.height * (minimal ? 0.5 : 0.68)
            let side = min(96, width * 0.8) * 0.92
            ZStack {
                if !minimal, let panda {
                    PandaStateView(panda.pose, size: side, fallbackSymbol: panda.symbol)
                        .position(x: width * 0.5, y: 49)
                    Image(systemName: panda.symbol)
                        .font(.system(size: 17, weight: .bold))
                        .foregroundStyle(light ?? .secondary)
                        .position(x: width * 0.89, y: 24)
                }
                RoundedRectangle(cornerRadius: minimal ? 17 : 19)
                    .fill(.linearGradient(colors: [.white, Color(white: 0.93), Color(white: 0.78)],
                                          startPoint: .top, endPoint: .bottom))
                    .overlay(RoundedRectangle(cornerRadius: 17).strokeBorder(.white.opacity(0.8), lineWidth: 2))
                    .frame(width: width - 8, height: minimal ? 40 : 44)
                    .shadow(color: .black.opacity(0.18), radius: 3, y: 4)
                    .position(x: width / 2 + 4, y: y)
                if minimal, let panda {
                    PandaStateView(panda.pose, size: 32, fallbackSymbol: panda.symbol)
                        .position(x: width / 2 + 4, y: y)
                } else {
                    Image(systemName: "bolt.fill")
                        .font(.system(size: 24, weight: .bold))
                        .foregroundStyle(light ?? .gray)
                        .shadow(color: light?.opacity(0.45) ?? .clear, radius: 5)
                        .position(x: width / 2 + 4, y: y)
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
