import Foundation
import XCTest

final class TimeInsightsTitlePrivacyTests: XCTestCase {
    func testKnownAndDynamicallyIdentifiedBrowsersAndSensitiveAppsAreExcluded() {
        for id in ["com.duckduckgo.macos.browser", "com.kagi.kagimacOS", "app.zen-browser.zen",
                   "org.chromium.Chromium", "com.tencent.QQBrowser", "com.qihoo.360browser",
                   "com.sogou.SogouExplorer", "ru.yandex.desktop.yandex-browser", "com.tencent.xinWeChat",
                   "com.apple.iChat", "com.apple.mail", "com.microsoft.Outlook"] {
            XCTAssertFalse(TimeInsightsTitlePrivacy.allows(bundleID: id), id)
        }
        XCTAssertFalse(TimeInsightsTitlePrivacy.allows(bundleID: "org.example.browser", handlesWebURLs: true))
        XCTAssertFalse(TimeInsightsTitlePrivacy.allows(bundleID: "org.example.finance", category: "public.app-category.finance"))
        XCTAssertFalse(TimeInsightsTitlePrivacy.allows(bundleID: "org.example.app", appName: "某某银行"))
        XCTAssertTrue(TimeInsightsTitlePrivacy.allows(bundleID: "com.apple.dt.Xcode", appName: "Xcode"))
    }

    func testTitleOnlyExclusionsAreBackwardCompatibleAndPersistWithoutExcludingDurations() {
        let old = TimeInsightsSettings.decode(Data("{}".utf8))
        XCTAssertTrue(old.titleExcludedBundleIDs.isEmpty)
        var settings = old
        settings.titleExcludedBundleIDs = ["org.example.notes"]
        XCTAssertFalse(settings.isExcluded("org.example.notes"))
        XCTAssertEqual(TimeInsightsSettings.decode(settings.encoded()), settings)
    }

    func testRevocationAndPerAppExclusionsHideHistoryWithoutMutatingFacts() {
        let record = ActivitySession(id: "saved", start: Date(timeIntervalSince1970: 100),
                                     end: Date(timeIntervalSince1970: 200), bundleID: "org.example.notes",
                                     appName: "Notes", windowTitle: "Design", domain: "example.com")
        let revoked = TimeInsightsHistoryPrivacy.redacted([record], includeTitles: false, includeDomains: false)[0]
        XCTAssertNil(revoked.windowTitle)
        XCTAssertNil(revoked.domain)
        XCTAssertEqual(revoked.duration, 100)
        let excluded = TimeInsightsHistoryPrivacy.redacted([record], includeTitles: true, includeDomains: true,
                                                          titleExclusions: ["org.example.notes"])[0]
        XCTAssertNil(excluded.windowTitle)
        XCTAssertEqual(excluded.domain, "example.com")
        XCTAssertEqual(record.windowTitle, "Design")
        XCTAssertEqual(record.domain, "example.com")
    }

    func testFreeTitleErasureClearsDatabaseAndRecoveryCheckpointButPreservesDurationsAndDomains() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("activity.sqlite")
        let start = Date(timeIntervalSince1970: 100)
        do {
            let db = try TimeInsightsDatabase(url: url)
            try db.insert([ActivitySession(id: "saved", start: start, end: start.addingTimeInterval(60),
                                           bundleID: "code", appName: "Code", windowTitle: "Private title",
                                           domain: "example.com")])
            try db.saveOpen(TimeInsightsRecorder.Open(id: "open", bundleID: "code", appName: "Code", start: start,
                         lastSeen: start.addingTimeInterval(10), idle: false, classification: .development,
                         windowTitle: "Open private title"))
            try db.eraseRecordedTitles()
        }
        let reopened = try TimeInsightsDatabase(url: url)
        let record = try XCTUnwrap(reopened.allSessions().first)
        XCTAssertNil(record.windowTitle)
        XCTAssertEqual(record.domain, "example.com")
        XCTAssertEqual(record.duration, 60)
        let open = try XCTUnwrap(reopened.loadOpen())
        XCTAssertNil(open.windowTitle)
        XCTAssertEqual(open.id, "open")
        XCTAssertEqual(open.lastSeen.timeIntervalSince(open.start), 10)
    }

    func testFreeTitleErasureAlsoClearsTheLiveRecorderWithoutLosingTime() {
        let start = Date(timeIntervalSince1970: 100)
        var recorder = TimeInsightsRecorder(heartbeatGap: 1000)
        _ = recorder.handle(.foreground(.init(bundleID: "code", name: "Code")), at: start)
        let first = recorder.updateWindowTitle("Private title", at: start.addingTimeInterval(1))
        let id = recorder.segment?.id
        recorder.eraseRecordedTitles()
        XCTAssertNil(recorder.segment?.windowTitle)
        XCTAssertEqual(recorder.segment?.id, id)
        let rest = recorder.flush(at: start.addingTimeInterval(10))
        XCTAssertEqual((first + rest).reduce(0) { $0 + $1.duration }, 10)
        XCTAssertTrue(rest.allSatisfy { $0.windowTitle == nil })
    }
}
