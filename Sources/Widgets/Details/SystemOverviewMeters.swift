import SwiftUI

enum ActivityInk {
    static func color(_ key: String) -> Color {
        switch key {
        case "cpu": Color(hex: "#27BB80")
        case "memory": Color(hex: "#8973EE")
        case "disk": Color(hex: "#F5A623")
        case "battery": Color(hex: "#21BFC7")
        default: Color(hex: MetricColor.netDownload)
        }
    }
}

struct ActivityDial: View {
    let level: Double
    let tint: Color
    var small = false

    var body: some View {
        let stroke: CGFloat = small ? 4 : 7
        ZStack {
            Circle().stroke(tint.opacity(0.16), lineWidth: stroke)
            Circle().trim(from: 0, to: min(1, max(0, level)))
                .stroke(tint, style: StrokeStyle(lineWidth: stroke, lineCap: .round))
                .rotationEffect(.degrees(-90))
            if !small {
                Canvas { context, size in
                    let radius = min(size.width, size.height) / 2 - 6
                    context.translateBy(x: size.width / 2, y: size.height / 2)
                    for i in 0..<40 {
                        var tick = Path()
                        tick.move(to: CGPoint(x: 0, y: radius))
                        tick.addLine(to: CGPoint(x: 0, y: radius - (i % 5 == 0 ? 5 : 2)))
                        context.stroke(tick, with: .color(.secondary.opacity(0.55)), lineWidth: 1)
                        context.rotate(by: .degrees(9))
                    }
                }
            }
        }
        .padding(stroke / 2)
        .aspectRatio(1, contentMode: .fit)
        .accessibilityHidden(true)
    }
}

/// 与喝水共用水面绘制与节能逻辑，玻璃反光不参与每帧计算。
struct ActivityOrb: View {
    @State private var windowShown = false
    let level: Double
    let tint: Color
    let visible: Bool

    var body: some View {
        LiquidWater(level: level, tint: tint, shape: .circle, visible: visible && windowShown,
                    still: ProcessInfo.processInfo.isLowPowerModeEnabled,
                    speed: LiquidMotion.busySpeed(level), shine: true, bubbles: 4)
            .trackingWindowShown($windowShown)
            .background(Circle().fill(.panelFill))
            .overlay {
                Circle().fill(.radialGradient(colors: [.clear, .white.opacity(0.06), .white.opacity(0.38)],
                                             center: .center, startRadius: 0, endRadius: 80))
                Circle().strokeBorder(.linearGradient(colors: [.white, .white.opacity(0.12), tint.opacity(0.8)],
                                                       startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 1.5)
                Circle().trim(from: 0.58, to: 0.71).stroke(.white.opacity(0.78), lineWidth: 2).padding(5)
            }
            .shadow(color: tint.opacity(0.22), radius: 4, y: 3)
            .aspectRatio(1, contentMode: .fit)
            .accessibilityHidden(true)
    }
}

struct ActivityTrends: View {
    let samples: [SystemMinuteSample]
    let end: Int
    var compact = false
    @State private var hours = 24
    @State private var cursor: CGFloat?

    private func trace(_ data: [SystemMinuteSample], key: KeyPath<SystemMinuteSample, Double>,
                       size: CGSize) -> Path {
        var path = Path()
        var previous: Int?
        for item in data {
            let x = 1 - Double(end - item.minute) / Double(hours * 60)
            let p = CGPoint(x: x * size.width, y: (1 - item[keyPath: key]) * size.height)
            if previous == item.minute - 1 { path.addLine(to: p) }
            else { path.move(to: p); path.addLine(to: CGPoint(x: p.x + 0.5, y: p.y)) }
            previous = item.minute
        }
        return path
    }

    var body: some View {
        let data = SystemOverview.window(samples, end: end, hours: hours)
        VStack(spacing: 6) {
            if !compact {
                DetailSegmented(pages: [1, 6, 24], title: { tr("\($0) 小时") }, selected: hours) {
                    hours = $0
                    cursor = nil
                }
            }
            GeometryReader { geo in
                let size = geo.size
                ZStack {
                    if data.isEmpty {
                        Text(verbatim: tr("暂无历史数据")).font(.system(size: 13)).foregroundStyle(.secondary)
                    } else {
                        if !compact {
                            VStack(spacing: 0) {
                                ForEach(0..<5, id: \.self) { i in
                                    Rectangle().fill(.panelSeparator).frame(height: 0.5)
                                    if i < 4 { Spacer() }
                                }
                            }
                        }
                        trace(data, key: \.cpu, size: size).stroke(ActivityInk.color("cpu"), lineWidth: 1.6)
                        trace(data, key: \.memory, size: size).stroke(ActivityInk.color("memory"), lineWidth: 1.6)
                        if let cursor, size.width > 0 {
                            let minute = end - Int(((1 - cursor / size.width) * CGFloat(hours * 60)).rounded())
                            if let item = data.min(by: { abs($0.minute - minute) < abs($1.minute - minute) }),
                               abs(item.minute - minute) <= max(1, hours / 6) {
                                marker(item, size: size)
                            }
                        }
                    }
                }
                .frame(width: size.width, height: size.height)
                .contentShape(Rectangle())
                .onContinuousHover { phase in
                    if case .active(let point) = phase { cursor = point.x } else { cursor = nil }
                }
            }
            .frame(height: compact ? 70 : 94)
            if !compact {
                HStack {
                    ForEach(0..<5, id: \.self) { i in
                        if i > 0 { Spacer() }
                        Text(SystemActivityHistory.date(ofMinute: end - (4-i) * hours * 15), format: .dateTime.hour().minute())
                    }
                }
                .font(.system(size: 13)).monospacedDigit().foregroundStyle(.panelSecondary)
            }
        }
    }

    private func marker(_ item: SystemMinuteSample, size: CGSize) -> some View {
        let x = size.width * (1 - CGFloat(end - item.minute) / CGFloat(hours * 60))
        return ZStack {
            Rectangle().fill(.secondary.opacity(0.5)).frame(width: 1)
                .position(x: x, y: size.height / 2)
            VStack(alignment: .leading, spacing: 1) {
                Text(SystemActivityHistory.date(ofMinute: item.minute), format: .dateTime.hour().minute())
                Text(verbatim: "CPU \(SystemReadout.percent(item.cpu))%")
                Text(verbatim: tr("内存") + " \(SystemReadout.percent(item.memory))%")
            }
            .font(.system(size: 13, weight: .medium)).monospacedDigit()
            .padding(5).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8))
            .position(x: min(size.width - 60, max(60, x)), y: size.height / 2)
        }.allowsHitTesting(false)
    }
}
