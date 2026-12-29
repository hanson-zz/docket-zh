import Foundation

/// 拖放只保留动作时间，不保留文件路径。废纸篓请求只在下一次松手时消费。
struct DesktopPetFileInteraction {
    enum Frame: Int {
        case wink, approach, reach, hug, success, nibble
        var asset: String { "pet-sprite-file-\(rawValue)" }
    }

    enum Event {
        case hover, stored, recycled
    }

    private var started = Date.distantPast
    private var event: Event?
    private var armedUntil = Date.distantPast

    func armed(at now: Date) -> Bool { now < armedUntil }

    mutating func toggleTrash(at now: Date) {
        armedUntil = armed(at: now) ? .distantPast : now.addingTimeInterval(30)
    }

    mutating func consumeTrash(at now: Date) -> Bool {
        defer { armedUntil = .distantPast }
        return armed(at: now)
    }

    mutating func begin(_ event: Event, at now: Date) {
        self.event = event
        started = now
    }

    mutating func leave() {
        if event == .hover { event = nil }
    }

    func frame(at now: Date) -> Frame? {
        let elapsed = now.timeIntervalSince(started)
        guard elapsed >= 0 else { return nil }
        switch event {
        case .hover: return elapsed < 0.18 ? .approach : .reach
        case .stored:
            if elapsed < 0.45 { return .hug }
            if elapsed < 1.05 { return .success }
        case .recycled:
            if elapsed < 0.95 { return .nibble }
        case nil: return nil
        }
        return elapsed < 1.35 ? .wink : nil
    }

    func pose(at now: Date, animated: Bool) -> DesktopPetPose? {
        guard let frame = frame(at: now) else { return nil }
        let t = now.timeIntervalSince(started)
        let pulse = animated ? sin(t * 19) : 0
        switch frame {
        case .nibble:
            return DesktopPetPose(image: frame.asset, height: 70, scaleY: 1 + pulse * 0.035, wobble: pulse * 2)
        case .success:
            return DesktopPetPose(image: frame.asset, lift: animated ? 4 * abs(pulse) : 0, height: 70)
        case .hug, .approach:
            return DesktopPetPose(image: frame.asset, height: 70, wobble: pulse * 2)
        case .wink, .reach:
            return DesktopPetPose(image: frame.asset, height: 70)
        }
    }
}
