import Foundation

struct TrackpadEdges: Codable, Equatable, Sendable {
    enum Edge: CaseIterable { case left, right, top }
    enum Control: Equatable { case volume, display, keyboard }
    enum Width: Int, Codable, CaseIterable {
        case narrow, standard, wide

        var fraction: Double { [0.045, 0.09, 0.13][rawValue] }
    }
    enum Sensitivity: Int, Codable, CaseIterable {
        case low, medium, high

        var minimumTravel: Double { [0.035, 0.025, 0.021][rawValue] }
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
    enum Rejection { case outside, multiple, pressed, modifier, direction, cancelled, unavailable }
    private(set) var rejection: Rejection?
    private var blocked: Bool { rejection != nil }
    var activeEdge: TrackpadEdges.Edge? { adjusting ? start?.edge : nil }
    private var lastSampleTime: Double?
    private var previousFine: Bool?
    private var previous: CGPoint = .zero
    private var remainder = 0.0
    private var moved = false
    private(set) var adjusting = false

    // 一旦拒绝，必须等所有手指离开，不能中途重新认作单指。
    mutating func reject(_ reason: Rejection = .cancelled) {
        self = Self()
        rejection = reason
    }

    // 修改设置时只锁住仍未抬起的手指，空闲设备下一次落指应立即可用。
    mutating func cancel() {
        if start != nil || blocked { reject() } else { self = Self() }
    }

    func canSkipSample(count: Int) -> Bool {
        blocked && count > 0
    }

    mutating func sample(_ point: CGPoint?, count: Int, time: Double, settings: TrackpadEdges,
                         fn: Bool = false, fine: Bool = false, pressed: Bool = false) -> Action? {
        // 清洁、丢帧或设备时间异常后，等所有手指抬起再接受下一次落指。
        guard time.isFinite, lastSampleTime.map({ time >= $0 }) ?? true else {
            if count == 0 { self = Self() } else { reject() }
            return nil
        }
        lastSampleTime = time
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
        guard settings.enabled, count == 1, let point, (0...1).contains(point.x), (0...1).contains(point.y),
              !pressed, !settings.requireFn || fn else {
            if count > 1 { reject(.multiple) }
            else if pressed { reject(.pressed) }
            else if settings.requireFn && !fn { reject(.modifier) }
            else { reject() }
            return nil
        }
        guard let start else {
            guard let edge = settings.edge(at: point), let control = settings.control(edge) else {
                reject(.outside)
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
        guard time >= start.time, settings.control(start.edge) == start.control else {
            reject()
            return nil
        }
        let starting = !adjusting
        if starting {
            // 落指时允许指腹轻微横移。真正横穿则整段拒绝，斜向动作等待方向明确。
            guard cross <= max(0.035, distance * 0.65), cross <= settings.width.fraction else {
                reject(.direction)
                return nil
            }
            guard time - start.time >= 0.1, distance >= settings.sensitivity.minimumTravel,
                  cross <= distance * 0.65 else { return nil }
            adjusting = true
            firstTap = nil
        } else if cross > settings.width.fraction + 0.015 {
            reject(.direction)
            return nil
        }
        let travel = horizontal ? point.x - previous.x : point.y - previous.y
        previous = point
        // 细调切换时清除未满一档的位移，避免原地按键就改变音量。
        if previousFine != fine { remainder = 0 }
        previousFine = fine
        let unit = fine ? 0.01 : settings.step.fraction
        remainder += travel * settings.sensitivity.gain * (fine ? 0.25 : 1)
        // 确认手势后立即反馈第一档，不把这段位移重复计入后续步进。
        if starting && unit > 0 && abs(remainder) < unit {
            remainder = 0
            return .adjust(start.control, travel > 0 ? unit : -unit)
        }
        let delta = unit == 0 ? remainder : (remainder / unit).rounded(.towardZero) * unit
        guard abs(delta) >= 0.001 else { return nil }
        remainder -= delta
        return .adjust(start.control, delta)
    }
}
