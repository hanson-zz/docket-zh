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
                if style != .minimal {
                    HStack(spacing: 14) {
                        Text(mac.present ? "\(Int((mac.level * 100).rounded()))%" : "–")
                            .font(.system(size: 24, weight: .semibold)).monospacedDigit()
                        ProgressView(value: mac.present ? mac.level : 0)
                            .tint(accent)
                            .accessibilityHidden(true)
                    }
                }
                MagneticConnector(detached: confirmed || !mac.onPower, style: style,
                                  light: steady?.lightsTerminal == true ? accent : nil,
                                  panda: showPanda ? MagneticPandaPhase.current(mac) : nil,
                                  enabled: canDrag, action: toggle)
                    .frame(height: style.sceneHeight + (style == .minimal ? 34 : 0))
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
            let layout = MagneticSceneLayout(style: style, size: geo.size, showsPanda: panda != nil)
            let travel = layout.travel
            let x = min(travel, max(0, (detached ? travel : 0) + drag.width))
            let mechanical = style == .mechanical
            let lift = reduce ? 0 : min(12, max(-12, drag.height * x / travel))
            let origin = CGPoint(x: layout.socket.x + x, y: layout.socket.y + lift)
            let cord = Cord(start: CGPoint(x: origin.x + layout.plug.width - 4, y: origin.y),
                            mechanical: mechanical)
            ZStack {
                Color.primary.opacity(0.045)
                if style == .lively && panda != nil {
                    RadialGradient(colors: [.orange.opacity(0.19), .clear],
                                   center: .center, startRadius: 0, endRadius: 165)
                }
                ChargerBody(layout: layout, style: style, panda: panda, light: light)
                cord.stroke(Color.gray.opacity(0.6), lineWidth: mechanical ? 14 : 7)
                    .shadow(color: .black.opacity(0.2), radius: 3, y: 4)
                cord.stroke(Color(white: 0.94), lineWidth: mechanical ? 12 : 5.5)
                if mechanical {
                    cord.stroke(Color(white: 0.76), style: StrokeStyle(lineWidth: 10, dash: [1, 2.5]))
                    cord.stroke(Color.white.opacity(0.55), lineWidth: 2).offset(y: -4)
                }
                plug(layout.plug)
                    .frame(width: layout.dragWidth, alignment: .leading)
                    .frame(minWidth: 40, minHeight: 44)
                    .contentShape(Rectangle())
                    .position(x: origin.x + layout.dragWidth / 2, y: origin.y)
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
        .accessibilityValue(style == .minimal ? batteryText : "")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { if enabled { action() } }
        .disabled(!enabled)
    }

    private var batteryText: String {
        let device = BatteryMetrics.shared.device(.mac) ?? .absent(.mac)
        return BatteryWords.percentText(level: device.level, present: device.present)
    }

    private func plug(_ size: CGSize) -> some View {
        let mechanical = style == .mechanical
        let silver: [Color] = [Color.gray, .white, Color(white: 0.78), .gray, .white]
        let satin: [Color] = [Color(white: 0.60), .white, Color(white: 0.87), Color(white: 0.56), Color(white: 0.95)]
        return RoundedRectangle(cornerRadius: mechanical ? 9 : 6)
            .fill(LinearGradient(colors: mechanical ? silver : satin,
                                 startPoint: .top, endPoint: .bottom))
            .frame(width: size.width, height: size.height)
            .overlay {
                Capsule().fill(light ?? Color(white: 0.35))
                    .frame(width: mechanical ? 13 : 10, height: mechanical ? 5 : 4)
                    .shadow(color: light ?? .clear, radius: mechanical ? 5 : 3)
            }
            .overlay(alignment: .leading) {
                VStack(spacing: mechanical ? 4 : 2) {
                    ForEach(0..<5) { _ in Circle().fill(.yellow).frame(width: 3, height: 3) }
                }.padding(mechanical ? 3 : 2).background(.black, in: Capsule()).offset(x: -3).opacity(detached ? 1 : 0)
            }
            .shadow(color: .black.opacity(mechanical ? 0.28 : 0.2), radius: mechanical ? 4 : 2, y: mechanical ? 5 : 3)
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
        let end = mechanical ? rect.midY - 14 : start.y - min(9, span * 0.1)
        p.addCurve(to: CGPoint(x: rect.maxX + 8, y: end),
                   control1: CGPoint(x: start.x + span * 0.32, y: start.y + drop),
                   control2: CGPoint(x: rect.maxX - span * 0.32, y: end + drop * 0.5))
        return p
    }
}

private struct ChargerBody: View {
    let layout: MagneticSceneLayout
    let style: MagneticTileStyle
    let panda: MagneticPandaPhase?
    let light: Color?
    @Environment(\.accessibilityReduceMotion) private var reduce

    var body: some View {
        let rect = layout.body
        ZStack {
            if style == .minimal {
                MinimalMagneticFace(vertical: false, showPanda: panda != nil, panel: true)
            } else if style == .mechanical {
                if let board = PanelArtwork.board.image {
                    board.frame(width: rect.width, height: rect.height)
                } else {
                    RoundedRectangle(cornerRadius: 18)
                        .fill(.black.opacity(0.8))
                        .overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(.gray, lineWidth: 5))
                }
                if let panda {
                    MagneticPanda(phase: panda, size: rect.width * 0.62)
                        .position(x: rect.width * 0.57, y: rect.height * 0.60)
                } else {
                    bolt
                }
            } else if style == .lively, let panda {
                let art: PanelArtwork = panda == .resting ? .sleep : .awake
                if let pose = art.image {
                    pose.frame(width: rect.width, height: rect.height)
                        .id(art)
                        .transition(.opacity)
                } else {
                    PandaStateView(panda.pose, size: rect.height * 0.58, fallbackSymbol: panda.symbol)
                        .position(x: rect.width / 2, y: rect.height * 0.30)
                    RoundedRectangle(cornerRadius: 14)
                        .fill(.white)
                        .frame(width: rect.width * 0.7, height: rect.height * 0.32)
                        .position(x: rect.width * 0.62, y: rect.height * 0.72)
                }
                bolt.position(x: rect.width * 0.64, y: rect.height * 0.72)
                Image(systemName: panda.symbol)
                    .font(.system(size: 17, weight: .bold))
                    .foregroundStyle(panda == .low ? Color.red : light ?? .secondary)
                    .symbolEffect(.bounce, value: reduce ? false : panda == .celebrate)
                    .position(x: rect.width + 10, y: rect.height * 0.18)
                if panda == .charging {
                    Image(systemName: "bolt.fill")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundStyle(.orange)
                        .rotationEffect(.degrees(-22))
                        .position(x: rect.width * 0.18, y: rect.height * 0.2)
                }
            } else {
                RoundedRectangle(cornerRadius: 19)
                    .fill(.linearGradient(colors: [.white, Color(white: 0.91), Color(white: 0.76)],
                                          startPoint: .top, endPoint: .bottom))
                    .overlay(RoundedRectangle(cornerRadius: 17).inset(by: 4)
                        .stroke(.white.opacity(0.8), lineWidth: 1.5))
                if panda != nil, let badge = PanelArtwork.badge.image {
                    badge.scaledToFit().frame(height: 23)
                } else {
                    bolt
                }
            }
        }
        .frame(width: rect.width, height: rect.height)
        .animation(reduce ? nil : .easeInOut(duration: 0.2), value: panda)
        .shadow(color: .black.opacity(0.19), radius: 3, y: 4)
        .position(x: rect.midX, y: rect.midY)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private var bolt: some View {
        Image(systemName: "bolt.fill")
            .font(.system(size: 23, weight: .bold))
            .foregroundStyle(light ?? .gray)
            .shadow(color: light ?? .clear, radius: 4)
            .symbolEffect(.pulse, options: .repeating, isActive: !reduce && panda == .charging)
    }
}
