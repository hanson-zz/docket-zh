import Foundation

/// 撤权只隐藏历史敏感字段；原始时长、应用和分类仍可查看。
public enum TimeInsightsHistoryPrivacy {
    public static func redacted(_ sessions: [ActivitySession], includeTitles: Bool,
                                includeDomains: Bool, titleExclusions: Set<String> = []) -> [ActivitySession] {
        sessions.map { original in
            var session = original
            session.windowTitle = includeTitles && !titleExclusions.contains(session.bundleID)
                && TimeInsightsTitlePrivacy.allows(bundleID: session.bundleID, appName: session.appName)
                ? TimeInsightsTitlePrivacy.sanitize(session.windowTitle) : nil
            if !includeDomains { session.domain = nil }
            return session
        }
    }
}
