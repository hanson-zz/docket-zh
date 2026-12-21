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
        let layout = vertical ? AnyLayout(VStackLayout(spacing: 3)) : AnyLayout(HStackLayout(spacing: 6))
        layout {
            if showPanda, let phase {
                TilePanda(phase: phase, size: vertical ? 40 : 48, lively: style == .lively)
                    .frame(width: vertical ? 54 : 60, alignment: style == .lively ? .leading : .center)
            } else {
                Image(systemName: mac.charging ? "bolt.fill" : "powerplug.fill")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(mac.charging ? Color.orange : Color.secondary)
                    .frame(width: vertical ? 54 : 60, height: vertical ? 40 : 48)
            }
            VStack(spacing: 4) {
                Text(text)
                    .font(.system(size: vertical ? 15 : 20, weight: .semibold, design: .rounded))
                    .monospacedDigit().lineLimit(1).minimumScaleFactor(0.87)
                if let phase {
                    meter(percent: percent, color: tint(phase))
                }
            }
            .frame(width: vertical ? 48 : 60)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay {
            if style == .mechanical {
                MechanicalRim(vertical: vertical).padding(.horizontal, -7).padding(.vertical, 2)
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
    let vertical: Bool
    var body: some View {
        let edge = RoundedRectangle(cornerRadius: 12, style: .continuous)
        edge.strokeBorder(.linearGradient(colors: [.white.opacity(0.85), .gray.opacity(0.55), .white.opacity(0.7)],
                                          startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 2)
            .overlay(edge.inset(by: 3).stroke(.primary.opacity(0.15), lineWidth: 0.8))
            .overlay {
                VStack {
                    fasteners
                    Spacer()
                    fasteners
                }.padding(5)
            }
            .overlay(alignment: .trailing) {
                Capsule().fill(.orange.gradient).frame(width: 3, height: vertical ? 13 : 10)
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
        Circle().fill(.gray.gradient).frame(width: 4, height: 4)
            .overlay(Rectangle().fill(.black.opacity(0.6)).frame(width: 2, height: 1))
    }
}
