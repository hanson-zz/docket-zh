import Foundation

/// 保留已安装卡片的布局值。详情先显示用户选中的指标，再补齐常用读数。
enum SystemOverview: String {
    case numbers, rings, bars, liquid

    init(_ config: WidgetConfig) {
        self = Self(rawValue: config.string("layout", default: "numbers")) ?? .numbers
    }

    /// 每列最多三个 13 点读数，四、五项按原顺序分成两列。
    static func barColumns(_ count: Int) -> Int { count > 3 ? 2 : 1 }

    static func barWidth(_ count: Int) -> Double {
        barColumns(count) == 2 ? 310 : 168
    }

    /// 进程 CPU 以单核为基准，可超过 100%。内存按物理内存比例计算。
    static func highLoad(_ fraction: Double, cpu: Bool) -> Bool {
        fraction >= (cpu ? 0.8 : 0.25)
    }

    var width: CGFloat {
        switch self {
        case .numbers: 320
        case .rings: 380
        case .bars: 400
        case .liquid: 350
        }
    }

    func keys(_ selected: [String], battery: Bool) -> [String] {
        var result: [String] = []
        for key in selected + ["cpu", "memory", "disk", battery ? "battery" : "network"] {
            guard SystemCardMetrics.all.contains(key), !result.contains(key) else { continue }
            result.append(key)
        }
        return result
    }

    static func window(_ samples: [SystemMinuteSample], end: Int, hours: Int) -> [SystemMinuteSample] {
        let start = end - min(24, max(1, hours)) * 60
        return samples.filter { $0.minute > start && $0.minute <= end }
    }
}
