import SwiftUI

/// 磁吸站和码头共享已有采样器，不额外读取硬件，也不启动动画时钟。
extension MagneticPandaPhase {
    @MainActor static func current(_ mac: BatteryDevice) -> Self? {
        resolve(percent: mac.present ? BatteryColorMap.percent(mac.level) : nil,
                onPower: mac.onPower, charging: mac.charging,
                charged: BatteryMetrics.shared.power.charged,
                pulse: BatteryMetrics.shared.fullPulse, now: .now)
    }

    var symbol: String {
        switch self {
        case .charging: "bolt.fill"
        case .resting: "zzz"
        case .full: "checkmark"
        case .low: "exclamationmark"
        case .celebrate: "sparkles"
        case .battery: "powerplug.fill"
        }
    }
}

struct MagneticPanda: View {
    let phase: MagneticPandaPhase
    let size: CGFloat
    var compact = false
    @Environment(\.accessibilityReduceMotion) private var reduce
    @State private var rise = false

    private var accent: Color {
        switch phase {
        case .full, .celebrate: .mint
        case .low: .red
        case .charging: .orange
        case .resting, .battery: .white
        }
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            PandaStateView(phase.pose, size: size, fallbackSymbol: phase.symbol)
                .shadow(color: .black.opacity(0.28), radius: 2, y: 2)
                .offset(y: rise && !reduce ? -size * 0.09 : 0)
            if !compact && phase == .charging {
                // 爪下的小电池与电路板相接，电量数值仍由上方主进度条表达。
                Image(systemName: "battery.100percent.bolt")
                    .symbolRenderingMode(.palette)
                    .foregroundStyle(.orange, .white)
                    .font(.system(size: 16, weight: .bold))
                    .padding(.horizontal, 7).padding(.vertical, 3)
                    .background(.black.opacity(0.85), in: Capsule())
                    .offset(y: 15)
            }
        }
        .frame(width: size, height: size)
        .overlay(alignment: compact ? .bottomTrailing : .topTrailing) {
            Image(systemName: phase.symbol)
                .font(.system(size: compact ? 11 : 15, weight: .bold))
                .foregroundStyle(accent)
                .frame(width: compact ? 16 : 24, height: compact ? 16 : 24)
                .background(Color(white: 0.13), in: Circle())
                .overlay(Circle().stroke(accent.opacity(0.6), lineWidth: 1))
                .shadow(color: accent.opacity(rise && !reduce ? 0.8 : 0), radius: 5)
                .offset(x: compact ? 3 : 0, y: compact ? 1 : -3)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .task(id: reduce ? nil : phase) {
            rise = false
            guard !reduce, phase == .charging || phase == .celebrate else { return }
            // 进入状态才抬头，稳定充电和每次功率刷新都不重复播放。
            withAnimation(.spring(duration: 0.32, bounce: 0.24)) { rise = true }
            do { try await Task.sleep(for: .milliseconds(420)) } catch { return }
            withAnimation(.easeOut(duration: 0.38)) { rise = false }
        }
    }
}
