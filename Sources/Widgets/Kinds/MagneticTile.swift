import SwiftUI

struct MagneticTile: View {
    let vertical: Bool
    @AppStorage("magnetic.panda") private var showPanda = true
    @AppStorage("magnetic.tileStyle") private var choice = MagneticTileStyle.lively.rawValue
    @Environment(\.accessibilityReduceMotion) private var reduce
    @Environment(\.colorScheme) private var scheme

    private var style: MagneticTileStyle { .stored(choice) }

    var body: some View {
        let metrics = BatteryMetrics.shared
        let mac = metrics.device(.mac) ?? .absent(.mac)
        let phase = MagneticPandaPhase.current(mac)
        let percent = BatteryColorMap.percent(mac.level)
        let text = BatteryWords.percentText(level: mac.level, present: mac.present)
        let status = BatteryWords.powerLine(level: mac.level, charging: mac.charging,
                                            onPower: mac.onPower, present: mac.present,
                                            charged: metrics.power.charged, unreadable: mac.unreadable)
        let fit = MagneticTileFit(vertical: vertical, mechanical: style == .mechanical)
        let indicator = fit.mechanical
            ? MagneticPandaPhase.steady(percent: mac.present ? percent : nil, onPower: mac.onPower,
                                        charging: mac.charging, charged: metrics.power.charged)
            : phase
        let layout = vertical ? AnyLayout(VStackLayout(spacing: 3)) : AnyLayout(HStackLayout(spacing: 6))
        layout {
            if showPanda, let phase {
                TilePanda(phase: phase, size: fit.panda, lively: style == .lively)
                    .offset(y: -fit.lift(phase))
                    .frame(width: fit.portrait, alignment: style == .lively ? .leading : .center)
            } else {
                Image(systemName: mac.charging ? "bolt.fill" : "powerplug.fill")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(mac.charging ? Color.orange : Color.secondary)
                    .frame(width: fit.portrait, height: fit.panda)
            }
            VStack(spacing: 4) {
                Text(text)
                    .font(.system(size: vertical ? 15 : 20, weight: .semibold, design: .rounded))
                    .monospacedDigit().lineLimit(1).minimumScaleFactor(0.87)
                if let indicator {
                    meter(percent: percent, color: tint(indicator))
                }
            }
            .frame(width: fit.digits)
        }
        .padding(.trailing, fit.trailing)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay {
            if style == .mechanical {
                MechanicalRim(fit: fit, light: indicator.flatMap { $0.lightsTerminal ? tint($0) : nil })
                    // 抵消外层内容留白，外壳四边统一向内收。
                    .padding(.horizontal, fit.rim - WidgetStyle.inset)
                    .padding(.vertical, fit.rim)
                    .allowsHitTesting(false).accessibilityHidden(true)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(tr("磁吸充电站"))
        .accessibilityValue(text + " · " + status)
        .help(status)
    }

    private func tint(_ phase: MagneticPandaPhase) -> Color {
        switch phase {
        case .charging: .orange
        case .full, .celebrate: .green
        case .low: .red
        case .resting where style == .mechanical:
            scheme == .dark ? Color(red: 0.61, green: 0.74, blue: 0.84)
                            : Color(red: 0.31, green: 0.43, blue: 0.54)
        case .resting: scheme == .dark ? Color(red: 0.62, green: 0.7, blue: 1) : .indigo
        case .battery: .teal
        }
    }

    private func meter(percent: Int, color: Color) -> some View {
        let mechanical = style == .mechanical
        return HStack(spacing: 2) {
            ForEach(0..<(mechanical ? 5 : 1), id: \.self) { index in
                let fraction = mechanical ? MagneticTileStyle.segment(index, percent: percent) : Double(percent) / 100
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Color.primary.opacity(0.13)
                        color.frame(width: geo.size.width * fraction)
                    }
                    .clipShape(RoundedRectangle(cornerRadius: mechanical ? 1 : 2))
                }
            }
        }
        .frame(height: mechanical ? 4 : 3.5)
        .animation(reduce ? nil : .easeInOut(duration: 0.35), value: percent)
    }
}

/// 符号单独占右上方留白，不压住眼睛或爪子。仅在状态切换时播放一次。
private struct TilePanda: View {
    let phase: MagneticPandaPhase
    let size: CGFloat
    let lively: Bool
    @Environment(\.accessibilityReduceMotion) private var reduce
    @Environment(\.colorScheme) private var scheme
    @State private var lifted = false

    private var mark: Color {
        switch phase {
        case .charging, .celebrate: scheme == .dark ? .yellow : .orange
        case .resting: scheme == .dark ? Color(red: 0.8, green: 0.74, blue: 1) : .indigo
        case .low: .red
        case .full: .green
        case .battery: .secondary
        }
    }

    var body: some View {
        let animate = lively && !reduce
        let active = lifted && animate
        PandaStateView(phase.pose, size: size, fallbackSymbol: phase.symbol)
            .offset(y: phase == .charging ? (active ? -8 : -5) : 0)
            .overlay(alignment: .topTrailing) {
                if lively && phase != .battery {
                    Image(systemName: phase.symbol)
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(mark)
                        .shadow(color: scheme == .dark ? .black : .white, radius: 1)
                        .scaleEffect(active && phase != .resting ? 1.12 : 1)
                        .offset(x: 11, y: active ? 1 : 5)
                }
            }
            .task(id: animate ? phase : nil) {
                lifted = false
                guard animate, phase == .charging || phase == .resting || phase == .celebrate else { return }
                withAnimation(.easeInOut(duration: 0.55)) { lifted = true }
                do { try await Task.sleep(for: .milliseconds(650)) } catch { return }
                withAnimation(.easeOut(duration: 0.55)) { lifted = false }
            }
            .allowsHitTesting(false)
    }
}

private struct MechanicalRim: View {
    let fit: MagneticTileFit
    let light: Color?

    var body: some View {
        let edge = RoundedRectangle(cornerRadius: WidgetStyle.corner - fit.rim, style: .continuous)
        edge.strokeBorder(.linearGradient(colors: [.white.opacity(0.85), .gray.opacity(0.55), .white.opacity(0.7)],
                                          startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 2)
            .overlay(edge.inset(by: 3).stroke(.primary.opacity(0.22), lineWidth: 0.8))
            .overlay {
                VStack {
                    fasteners
                    Spacer()
                    fasteners
                }.padding(6)
            }
            .padding(.trailing, fit.terminal)
            .overlay(alignment: .trailing) {
                // 横排端子与壳体重叠两点，竖排收进右侧边框。
                terminal
            }
    }

    private var terminal: some View {
        let shell = RoundedRectangle(cornerRadius: 3, style: .continuous)
        return shell
            .fill(.linearGradient(colors: [Color(white: 0.47), .white, Color(white: 0.8),
                                           Color(white: 0.57), Color(white: 0.85)],
                                  startPoint: .top, endPoint: .bottom))
            .overlay(shell.strokeBorder(.black.opacity(0.38), lineWidth: 0.7))
            .overlay(shell.inset(by: 1).strokeBorder(.white.opacity(0.48), lineWidth: 0.6))
            .frame(width: fit.vertical ? 7 : fit.terminal + 2, height: fit.vertical ? 16 : 20)
            .overlay {
                Capsule().fill((light ?? Color(white: 0.38)).gradient)
                    .frame(width: 3, height: 9)
                    .overlay(Capsule().strokeBorder(.black.opacity(0.23), lineWidth: 0.5))
                    .shadow(color: light?.opacity(0.45) ?? .clear, radius: 1.3)
            }
    }

    private var fasteners: some View {
        HStack {
            screw
            Spacer()
            screw
        }
    }

    private var screw: some View {
        Circle().fill(.linearGradient(colors: [.white, .gray], startPoint: .top, endPoint: .bottom))
            .frame(width: 4.5, height: 4.5)
            .overlay(Circle().strokeBorder(.black.opacity(0.55), lineWidth: 0.7))
            .overlay(Capsule().fill(.black.opacity(0.8)).frame(width: 2.7, height: 1))
    }
}
