import Foundation

struct TrackpadEdges: Codable, Equatable, Sendable {
    enum Edge: CaseIterable { case left, right, top }
    enum Control: Equatable { case volume, display, keyboard }
    enum Width: Int, Codable, CaseIterable {
        case narrow, standard, wide

        var fraction: Double { [0.045, 0.075, 0.11][rawValue] }
    }
    enum Sensitivity: Int, Codable, CaseIterable {
        case low, medium, high

        var gain: Double { [0.8, 1.4, 2.1][rawValue] }
    }
    enum Step: Int, Codable, CaseIterable {
        case smooth = 0, one = 1, five = 5, ten = 10

        var fraction: Double { Double(rawValue) / 100 }
    }

    var enabled = false
    var left = true
    var right = true
    var top = true
    var swapped = false
    var doubleTap = true
    var requireFn = false
    var haptics = true
    var width = Width.standard
    var sensitivity = Sensitivity.medium
    var step = Step.smooth

    func effective(unlocked: Bool, backlight: Bool) -> Self {
        var result = self
        if !ProLicenseGate.canUse(.trackpadEdges, unlocked: unlocked) {
            result.left = false
            result.swapped = false
            result.doubleTap = false
            result.requireFn = false
            result.step = .smooth
            result.top = false
        }
        result.top = result.top && backlight
        return result
    }

    func control(_ edge: Edge) -> Control? {
        switch edge {
        case .top: top ? .keyboard : nil
        case .left: left ? (swapped ? .volume : .display) : nil
        case .right: right ? (swapped ? .display : .volume) : nil
        }
    }

    // 触控板坐标原点在左下角。顶角优先归左右两边，预览沿用同一规则。
    func edge(at point: CGPoint) -> Edge? {
        guard enabled, (0...1).contains(point.x), (0...1).contains(point.y) else { return nil }
        if left && point.x <= width.fraction { return .left }
        if right && point.x >= 1 - width.fraction { return .right }
        if top && point.y >= 1 - width.fraction { return .top }
        return nil
    }
}

struct EdgeGesture {
    enum Action: Equatable {
        case adjust(TrackpadEdges.Control, Double)
        case mute
    }

    private struct Start {
        let point: CGPoint
        let time: Double
        let edge: TrackpadEdges.Edge
        let control: TrackpadEdges.Control
    }

    private var start: Start?
    private var firstTap: Start?
    private var blocked = false
    private var previous: CGPoint = .zero
    private var remainder = 0.0
    private var moved = false
    private(set) var adjusting = false

    // 一旦拒绝，必须等所有手指离开，不能中途重新认作单指。
    mutating func reject() {
        self = Self()
        blocked = true
    }

    mutating func sample(_ point: CGPoint?, count: Int, time: Double, settings: TrackpadEdges,
                         fn: Bool = false, fine: Bool = false, pressed: Bool = false) -> Action? {
        if count == 0 {
            guard start != nil || blocked else { return nil }
            let tap = start
            let prior = firstTap
            let eligible = !blocked && !moved && !adjusting && !pressed && settings.enabled
                && settings.doubleTap && (!settings.requireFn || fn)
            self = Self()
            guard eligible, let tap, tap.control == .volume,
                  (0...0.22).contains(time - tap.time) else { return nil }
            if let prior, prior.edge == tap.edge, (0.05...0.38).contains(tap.time - prior.time),
               hypot(prior.point.x - tap.point.x, prior.point.y - tap.point.y) < 0.06 {
                return .mute
            }
            firstTap = tap
            return nil
        }
        guard !blocked else { return nil }
        guard settings.enabled, count == 1, let point, point.x.isFinite, point.y.isFinite,
              !pressed, !settings.requireFn || fn else {
            reject()
            return nil
        }
        guard let start else {
            guard let edge = settings.edge(at: point), let control = settings.control(edge) else {
                reject()
                return nil
            }
            self.start = Start(point: point, time: time, edge: edge, control: control)
            previous = point
            return nil
        }
        let horizontal = start.edge == .top
        let dx = point.x - start.point.x
        let dy = point.y - start.point.y
        let distance = abs(horizontal ? dx : dy)
        let cross = abs(horizontal ? dy : dx)
        if max(distance, cross) > 0.018 { moved = true }
        guard time >= start.time, settings.control(start.edge) == start.control,
              cross <= settings.width.fraction, cross <= max(0.02, distance * 0.55) || adjusting else {
            reject()
            return nil
        }
        if !adjusting {
            guard time - start.time >= 0.1, distance >= 0.035 else { return nil }
            adjusting = true
            firstTap = nil
        }
        let travel = horizontal ? point.x - previous.x : point.y - previous.y
        previous = point
        let unit = fine ? 0.01 : settings.step.fraction
        remainder += travel * settings.sensitivity.gain * (fine ? 0.25 : 1)
        let delta = unit == 0 ? remainder : (remainder / unit).rounded(.towardZero) * unit
        guard abs(delta) >= 0.001 else { return nil }
        remainder -= delta
        return .adjust(start.control, delta)
    }
}
