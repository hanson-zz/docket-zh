import SwiftUI

/// 玻璃、水面和气泡由同一水位驱动。只在读数改变时插值，静止时不启动动画时钟。
struct LiquidWaterGlass: View {
    let day: WaterDay
    let showPanda: Bool
    let still: Bool
    @State private var splash = 0

    var body: some View {
        let level = CGFloat(WaterIntake.progress(total: day.total, goal: day.goal))
        let panda = showPanda ? PanelArtwork.water.image : nil
        ZStack(alignment: .top) {
            KeyframeAnimator(initialValue: CGFloat(1), trigger: splash) { phase in
                GlassDrawing(level: level, phase: still ? 1 : phase)
                    .animation(still ? nil : .easeInOut(duration: 0.55), value: level)
            } keyframes: { _ in
                MoveKeyframe(CGFloat.zero)
                LinearKeyframe(CGFloat(1), duration: 0.85)
            }
            if let panda {
                panda.scaledToFit()
                    .frame(width: 172, height: 86)
                    .shadow(color: .black.opacity(0.15), radius: 2, y: 2)
                    .offset(x: -12)
            }
        }
        .frame(width: 244, height: 218)
        .frame(height: panda != nil ? 218 : 158, alignment: .bottom)
        .frame(maxWidth: .infinity)
        .clipped()
        .accessibilityHidden(true)
        .onChange(of: day) { old, new in
            guard !still, old.key == new.key, new.total > old.total else { return }
            splash += 1
        }
    }
}

private struct GlassDrawing: View, Animatable {
    nonisolated var level: CGFloat
    nonisolated var phase: CGFloat
    nonisolated var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(level, phase) }
        set { level = newValue.first; phase = newValue.second }
    }

    var body: some View {
        Canvas { context, _ in
            let rim = CGRect(x: 24, y: 68, width: 196, height: 24)
            let floor = CGRect(x: 24, y: 180, width: 196, height: 26)
            let shell = cylinder(rim, bottom: floor.midY)
            let light = Color.white
            let ink = Color(red: 0.07, green: 0.29, blue: 0.48)
            let shine = Gradient(colors: [
                ink.opacity(0.38), light.opacity(0.76), .clear, light.opacity(0.12),
                .clear, light.opacity(0.45), ink.opacity(0.38)
            ])
            let horizontal = GraphicsContext.Shading.linearGradient(shine,
                startPoint: CGPoint(x: 24, y: 0), endPoint: CGPoint(x: 220, y: 0))
            context.drawLayer { shadow in
                shadow.addFilter(.blur(radius: 5))
                shadow.fill(Path(ellipseIn: floor.offsetBy(dx: 0, dy: 4)), with: .color(ink.opacity(0.25)))
            }
            context.fill(shell, with: .color(light.opacity(0.15)))
            context.fill(Path(ellipseIn: floor), with: horizontal)
            context.stroke(Path(ellipseIn: floor), with: .color(light.opacity(0.85)), lineWidth: 2)
            if level > 0 { drawWater(&context) }
            context.fill(shell, with: horizontal)
            context.stroke(shell, with: .color(light.opacity(0.8)), lineWidth: 1.6)
            for x: CGFloat in [32, 38, 207, 213] {
                let strip = CGRect(x: x, y: 89, width: 2, height: 96)
                context.fill(Path(roundedRect: strip, cornerRadius: 1), with: .color(light.opacity(0.68)))
            }
            context.stroke(Path(ellipseIn: rim), with: .color(ink.opacity(0.48)), lineWidth: 3)
            context.stroke(Path(ellipseIn: rim), with: .color(light.opacity(0.96)), lineWidth: 1.6)
        }
        .frame(width: 244, height: 218)
    }

    private func cylinder(_ top: CGRect, bottom: CGFloat) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: top.minX, y: top.midY))
        path.addLine(to: CGPoint(x: top.minX, y: bottom))
        path.addCurve(to: CGPoint(x: top.maxX, y: bottom),
                      control1: CGPoint(x: top.minX, y: bottom + 16),
                      control2: CGPoint(x: top.maxX, y: bottom + 16))
        path.addLine(to: CGPoint(x: top.maxX, y: top.midY))
        path.closeSubpath()
        return path
    }

    private func drawWater(_ g: inout GraphicsContext) {
        let y = 184 - 91 * level
        let surface = CGRect(x: 29, y: y - 10, width: 186, height: 20)
        let water = cylinder(surface, bottom: 184)
        let blue = Color(red: 0, green: 0.52, blue: 0.93)
        let aqua = Color(red: 0.12, green: 0.88, blue: 1)
        g.fill(water, with: .linearGradient(Gradient(colors: [blue.opacity(0.94), aqua.opacity(0.74), blue.opacity(0.84)]),
            startPoint: CGPoint(x: 0, y: y), endPoint: CGPoint(x: 0, y: 196)))
        g.drawLayer { bubbles in
            bubbles.clip(to: water)
            for i in 0..<14 {
                let x = CGFloat(48 + (i * 41) % 146)
                let cy = CGFloat(191 - (i * 23) % 89) - 7 * sin(phase * .pi)
                let d = CGFloat(2 + i % 5)
                let bubble = Path(ellipseIn: CGRect(x: x, y: cy, width: d, height: d))
                bubbles.fill(bubble, with: .color(.white.opacity(0.2)))
                bubbles.stroke(bubble, with: .color(.white.opacity(0.76)), lineWidth: 0.9)
            }
        }
        g.fill(Path(ellipseIn: surface), with: .linearGradient(Gradient(colors: [aqua, blue, aqua]),
            startPoint: CGPoint(x: 29, y: y), endPoint: CGPoint(x: 215, y: y)))
        g.stroke(Path(ellipseIn: surface), with: .color(.white.opacity(0.96)), lineWidth: 1.6)
        let ripple = max(0, (phase - 0.32) / 0.68)
        if phase < 0.32 {
            let drop = CGRect(x: 118, y: 86 + (y - 91) * (phase / 0.32) * (phase / 0.32), width: 8, height: 10)
            g.fill(Path(ellipseIn: drop), with: .color(blue))
            g.stroke(Path(ellipseIn: drop), with: .color(.white), lineWidth: 1)
        }
        for radius: CGFloat in [14, 32] {
            let r = radius + 48 * ripple
            let ring = CGRect(x: 122 - r, y: y - r / 9, width: r * 2, height: r * 2 / 9)
            g.stroke(Path(ellipseIn: ring), with: .color(.white.opacity(0.8 - 0.48 * ripple)), lineWidth: 1)
        }
    }
}
