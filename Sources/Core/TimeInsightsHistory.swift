import Foundation

/// 历史页只由真实活动段产生，不补空白日期或演示数字。
public struct TimeInsightsHistoryDay: Identifiable, Equatable, Sendable {
    public var date: Date
    public var active: TimeInterval
    public var topApp: TimeInsightsAppUsage?
    public var id: Date { date }
}

public enum TimeInsightsHistory {
    public static func make(_ sessions: [ActivitySession], calendar: Calendar = .current) -> [TimeInsightsHistoryDay] {
        let counted = sessions.filter { !TimeInsightsDefaults.alwaysSkipped.contains($0.bundleID) }
        let slices = TimeInsightsMath.normalized(counted).flatMap { TimeInsightsMath.splitByDay($0, calendar: calendar) }
        let groups = Dictionary(grouping: slices) { calendar.startOfDay(for: $0.start) }
        return groups.keys.sorted(by: >).map { date in
            let day = TimeInsightsDay.make(groups[date] ?? [], day: date, calendar: calendar)
            return TimeInsightsHistoryDay(date: date, active: day.active, topApp: day.apps.first)
        }
    }
}
