import Darwin
import Foundation

/// 仅当前用户的受信任 Native Messaging helper 可以提交域名样本。
@MainActor
final class TimeInsightsChromiumBridge: TimeInsightsBrowserBridge {
    struct Report: Decodable {
        let browser: String
        let sender: UUID
        let status: String
        let lease: UUID?
        let observed: Double?
        let domain: String?
    }

    private struct Presence {
        var status: BrowserBridgeState
        var lastSeen: Date
    }

    private struct Reading {
        let sender: UUID
        let seen: Date
        let tab: BrowserTabSample?
    }

    static let expiry: TimeInterval = 5
    private let server = TimeInsightsLocalSocketServer()
    var isRunning: Bool { server.isRunning }
    private var presence: [String: Presence] = [:]
    private var reading: Reading?
    private var eligibleBrowser: String?
    private var lease = UUID()
    var onRequest: ((Report) -> UUID?)?

    var state: BrowserBridgeState {
        guard let eligibleBrowser else { return .notConnected }
        return state(for: eligibleBrowser, now: .now)
    }

    func state(for bundleID: String, now: Date) -> BrowserBridgeState {
        guard let presence = presence[bundleID] else { return .notConnected }
        let expiry: TimeInterval = eligibleBrowser == bundleID ? Self.expiry : 25
        return now.timeIntervalSince(presence.lastSeen) > expiry ? .offline : presence.status
    }

    func currentTab(for bundleID: String) -> BrowserTabSample? {
        guard bundleID == eligibleBrowser, let reading,
              Date.now.timeIntervalSince(reading.seen) <= Self.expiry else { return nil }
        return reading.tab
    }

    func lastObservation(for bundleID: String) -> Date? {
        eligibleBrowser == bundleID ? reading?.seen : nil
    }

    func authorize(_ bundleID: String?) {
        guard bundleID != eligibleBrowser else { return }
        eligibleBrowser = bundleID
        lease = UUID()
        reading = nil
    }

    func ingest(_ report: Report, now: Date, settings: TimeInsightsSettings, unlocked: Bool) -> UUID? {
        guard TimeInsightsBrowserSamplePolicy.chromiumBrowsers.contains(report.browser) else { return nil }

        switch report.status {
        case "ready":
            presence[report.browser] = Presence(status: .connected, lastSeen: now)
            return eligibleBrowser == report.browser ? lease : nil
        case "permission":
            presence[report.browser] = Presence(status: .permissionRequired, lastSeen: now)
            if reading?.sender == report.sender {
                lease = UUID()
                reading = nil
            }
        case "tab", "unfocused":
            guard eligibleBrowser == report.browser, report.lease == lease,
                  let observed = report.observed, observed.isFinite else { return nil }
            let captured = Date(timeIntervalSince1970: observed / 1000)
            guard captured <= now, now.timeIntervalSince(captured) <= Self.expiry,
                  captured >= (reading?.seen ?? .distantPast) else { return nil }
            if report.status == "unfocused", reading?.sender != report.sender { return nil }
            let tab = (report.status == "tab" ? report.domain : nil).flatMap {
                TimeInsightsBrowserSamplePolicy.acceptDomain(
                    $0, browserBundleID: report.browser, foregroundBundleID: eligibleBrowser,
                    capturedAt: captured, now: now, settings: settings, unlocked: unlocked
                )
            }
            reading = Reading(sender: report.sender, seen: captured, tab: tab)
        default:
            break
        }
        return nil
    }

    @discardableResult
    func start() -> Bool {
        let directory = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("com.docket-zh.time-insights")
        let helper = Bundle.main.bundleURL.appendingPathComponent("Contents/MacOS/DocklingBrowserHost")
        server.onMessage = { [weak self] data in
            guard let self, let report = try? JSONDecoder().decode(Report.self, from: data) else { return nil }
            let grant = self.onRequest?(report)
            return Data(((grant?.uuidString ?? "-") + "\n").utf8)
        }
        return server.start(directory: directory, expectedHelper: helper)
    }

    func stop() {
        server.stop()
        server.onMessage = nil
        presence.removeAll()
        reading = nil
        eligibleBrowser = nil
        lease = UUID()
    }
}
