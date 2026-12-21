import AppKit
import SwiftUI

struct MagneticTile: View {
    let vertical: Bool
    @AppStorage("magnetic.panda") private var showPanda = true

    var body: some View {
        let mac = BatteryMetrics.shared.device(.mac) ?? .absent(.mac)
        let layout = vertical ? AnyLayout(VStackLayout(spacing: 4)) : AnyLayout(HStackLayout(spacing: 8))
        layout {
            if showPanda, let phase = MagneticPandaPhase.current(mac) {
                MagneticPanda(phase: phase, size: 36, compact: true)
                    .frame(width: 38, height: 30)
            } else {
                Image(systemName: mac.onPower ? "bolt.fill" : "powerplug.fill")
                    .font(.system(size: 18, weight: .bold))
                    .foregroundStyle(mac.charging ? Color.orange : Color.secondary)
                    .frame(width: 38, height: 30)
                    .background(.quaternary, in: RoundedRectangle(cornerRadius: 8))
                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(.primary.opacity(0.14)))
            }
            Text(mac.present ? "\(Int((mac.level * 100).rounded()))%" : "–")
                .font(.system(size: vertical ? 14 : 22, weight: .bold)).monospacedDigit()
        }
        .help(tr("磁吸充电站"))
    }
}

struct MagneticStation: View {
    private let service = ChargeLimitService.shared
    private let metrics = BatteryMetrics.shared
    private var mac: BatteryDevice { metrics.device(.mac) ?? .absent(.mac) }
    @AppStorage("magnetic.panda") private var showPanda = true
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
        if !service.unlocked { return tr("手动暂停需要 Pro 和充电助手") }
        if service.state() != .running { return tr("请在下方查看充电助手兼容性") }
        if mac.level < 0.21 { return tr("低电量保护中，无法暂停") }
        if !mac.charging { return tr("当前没有给电池充电") }
        if service.status?.verified == false { return tr("未确认操作结果，请检查充电助手") }
        if !canDrag { return tr("正在核对电池状态…") }
        return tr("向右拖动暂停充电一小时，外接电源继续供电")
    }

    private var status: String {
        if confirmed { return tr("已暂停充电") }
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
            VStack(spacing: 12) {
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
                    Button { sound.toggle() } label: {
                        Image(systemName: sound ? "speaker.wave.2" : "speaker.slash")
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(tr("磁吸音效"))
                    .accessibilityValue(sound ? tr("开") : tr("关"))
                }
                HStack(spacing: 14) {
                    Text(mac.present ? "\(Int((mac.level * 100).rounded()))%" : "–")
                        .font(.system(size: 36, weight: .semibold)).monospacedDigit()
                    ProgressView(value: mac.present ? mac.level : 0)
                        .tint(mac.charging ? .orange : .secondary)
                        .accessibilityHidden(true)
                }
                MagneticConnector(detached: confirmed || !mac.onPower, charging: mac.charging,
                                  panda: showPanda ? MagneticPandaPhase.current(mac) : nil,
                                  enabled: canDrag, action: toggle)
                    .frame(height: 146)
                Text(status).font(.system(size: 16, weight: .semibold)).monospacedDigit()
                Text(hint).font(.system(size: 13)).foregroundStyle(.panelSecondary)
                    .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                if mac.present { ChargeLimitSection(now: Date()) }
            }
        }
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
                    if sound { NSSound(named: NSSound.Name("Tink"))?.play() }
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
        guard canDrag else { return }
        let target = !confirmed
        service.setManualPause(target)
        failed = service.problem != nil || (service.config.pauseUntil != nil) != target
        if !failed { requested = target }
    }
}

private struct MagneticConnector: View {
    let detached: Bool
    let charging: Bool
    let panda: MagneticPandaPhase?
    let enabled: Bool
    let action: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduce
    @GestureState private var drag = CGSize.zero

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let travel = w * 0.23
            let x = min(travel, max(0, (detached ? travel : 0) + drag.width))
            let lift = reduce ? 0 : min(16, max(-16, drag.height * x / travel))
            let origin = CGPoint(x: w * 0.42 + x, y: geo.size.height / 2 + lift)
            ZStack {
                Color.primary.opacity(0.06)
                Board().frame(width: w * 0.42).frame(maxWidth: .infinity, alignment: .leading)
                if let panda {
                    MagneticPanda(phase: panda, size: min(88, w * 0.32))
                        .position(x: w * 0.19, y: geo.size.height / 2)
                        .allowsHitTesting(false)
                }
                Cord(start: CGPoint(x: origin.x + 40, y: origin.y))
                    .stroke(Color.gray.opacity(0.6), lineWidth: 15)
                    .shadow(color: .black.opacity(0.2), radius: 4, y: 5)
                Cord(start: CGPoint(x: origin.x + 40, y: origin.y))
                    .stroke(Color(white: 0.92), lineWidth: 12)
                Cord(start: CGPoint(x: origin.x + 40, y: origin.y))
                    .stroke(Color(white: 0.78), style: StrokeStyle(lineWidth: 11, dash: [1, 3]))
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
            .animation(reduce ? nil : .spring(duration: 0.38, bounce: 0.28), value: detached)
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
            .frame(width: 46, height: 62)
            .overlay {
                Capsule().fill(charging ? Color.orange : Color(white: 0.35))
                    .frame(width: 13, height: 5)
                    .shadow(color: charging ? .orange : .clear, radius: 5)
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
    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(start.x, start.y) }
        set { start = CGPoint(x: newValue.first, y: newValue.second) }
    }
    func path(in rect: CGRect) -> Path {
        let span = rect.width - start.x
        var p = Path()
        p.move(to: start)
        p.addCurve(to: CGPoint(x: rect.maxX + 8, y: rect.midY - 8),
                   control1: CGPoint(x: start.x + span * 0.45, y: start.y + 44),
                   control2: CGPoint(x: rect.maxX - span * 0.26, y: rect.midY - 44))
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
            g.fill(board, with: .color(Color(white: 0.15)))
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
