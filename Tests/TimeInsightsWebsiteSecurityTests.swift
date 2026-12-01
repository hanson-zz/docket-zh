import Darwin
import Foundation
import XCTest

final class TimeInsightsWebsiteSecurityTests: XCTestCase {
    private static func ownExecutable() throws -> URL {
        let hash = try XCTUnwrap(TimeInsightsPeerIdentity.runningHash(pid: getpid()))
        let candidates = [Bundle.main.executableURL, URL(fileURLWithPath: CommandLine.arguments[0])].compactMap { $0 }
        return try XCTUnwrap(candidates.first { TimeInsightsPeerIdentity.signedHash(of: $0) == hash })
    }

    private static func request(path: String, data: Data) -> Data? {
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.utf8CString)
        guard bytes.count <= MemoryLayout.size(ofValue: address.sun_path) else { return nil }
        withUnsafeMutableBytes(of: &address.sun_path) { target in bytes.withUnsafeBytes { target.copyBytes(from: $0) } }
        address.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return nil }
        defer { close(fd) }
        var timeout = timeval(tv_sec: 1, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
        var enabled: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &enabled, socklen_t(MemoryLayout<Int32>.size))
        let connected = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        guard connected == 0 else { return nil }
        let sent = data.withUnsafeBytes { send(fd, $0.baseAddress, data.count, 0) }
        guard sent == data.count else { return nil }
        var buffer = [UInt8](repeating: 0, count: 100)
        let count = recv(fd, &buffer, buffer.count, 0)
        return count > 0 ? Data(buffer.prefix(count)) : nil
    }

    // 用显式后台队列发送阻塞 socket 请求，避免占用测试的主执行器。
    private static func requestInBackground(path: String, data: Data) async -> Data? {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .utility).async {
                continuation.resume(returning: request(path: path, data: data))
            }
        }
    }

    @MainActor
    func testAuthenticatedSocketRepliesAndStopRemovesItsListener() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("ti-" + UUID().uuidString.prefix(8))
        defer { try? FileManager.default.removeItem(at: directory) }
        let server = TimeInsightsLocalSocketServer()
        server.onMessage = { $0 == Data("request".utf8) ? Data("ok\n".utf8) : nil }
        XCTAssertTrue(server.start(directory: directory, expectedHelper: try Self.ownExecutable()))
        let path = directory.appendingPathComponent("host.sock").path
        let reply = await Self.requestInBackground(path: path, data: Data("request\n".utf8))
        XCTAssertEqual(reply, Data("ok\n".utf8))
        server.stop()
        XCTAssertFalse(server.isRunning)
        XCTAssertFalse(FileManager.default.fileExists(atPath: path))
        let stopped = await Self.requestInBackground(path: path, data: Data("request\n".utf8))
        XCTAssertNil(stopped)
    }

    @MainActor
    func testDifferentSignerCannotReachTheMessageHandler() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("ti-" + UUID().uuidString.prefix(8))
        defer { try? FileManager.default.removeItem(at: directory) }
        let server = TimeInsightsLocalSocketServer()
        var delivered = false
        server.onMessage = { _ in delivered = true; return Data("unsafe\n".utf8) }
        XCTAssertTrue(server.start(directory: directory, expectedHelper: URL(fileURLWithPath: "/usr/bin/true")))
        let path = directory.appendingPathComponent("host.sock").path
        let reply = await Self.requestInBackground(path: path, data: Data("request\n".utf8))
        XCTAssertNil(reply)
        XCTAssertFalse(delivered)
        server.stop()
    }

    func testInvalidSocketCannotImpersonateHelper() {
        XCTAssertFalse(TimeInsightsPeerIdentity.matchesHelper(socket: -1, expectedHash: Data([1, 2, 3])))
    }

    func testWatchdogRequiresExplicitConsentPlacementAndForegroundBrowser() {
        func runs(_ enabled: Bool = true, _ placed: Bool = true, _ recording: Bool = true,
                  _ browser: String? = "com.google.Chrome", _ front: String? = "com.google.Chrome") -> Bool {
            TimeInsightsBrowserWatchdogPolicy.runs(enabled: enabled, placed: placed, recording: recording,
                browserBundleID: browser, foregroundBundleID: front)
        }
        XCTAssertTrue(runs())
        XCTAssertFalse(runs(false))
        XCTAssertFalse(runs(true, false))
        XCTAssertFalse(runs(true, true, false))
        XCTAssertFalse(runs(true, true, true, "com.google.Chrome", "com.apple.finder"))
        XCTAssertFalse(runs(true, true, true, nil, nil))
    }

    func testDomainErasurePreservesLiveAndPendingDurationsAndCheckpointRecovery() throws {
        let start = Date(timeIntervalSince1970: 100)
        var recorder = TimeInsightsRecorder(heartbeatGap: 1000)
        _ = recorder.handle(.foreground(.init(bundleID: "com.google.Chrome", name: "Chrome")), at: start)
        recorder.updateWebsite("example.com", at: start, observedAt: start)
        recorder.updateWebsite("example.org", at: start.addingTimeInterval(5), observedAt: start.addingTimeInterval(5))
        let before = recorder.provisionalSessions(now: start.addingTimeInterval(10))
        recorder.eraseRecordedDomains()
        let after = recorder.provisionalSessions(now: start.addingTimeInterval(10))
        XCTAssertEqual(before.map(\.id), after.map(\.id))
        XCTAssertEqual(before.map(\.duration), after.map(\.duration))
        XCTAssertTrue(after.allSatisfy { $0.domain == nil })
        let snapshot = try XCTUnwrap(recorder.checkpoint)
        XCTAssertNil(snapshot.domain)
        XCTAssertTrue(snapshot.precedingWebsiteSlices?.allSatisfy { $0.domain == nil } == true)
    }

    func testDomainDatabaseErasureKeepsTitlesAndDurationsIncludingPendingRecoverySlices() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let db = try TimeInsightsDatabase(url: directory.appendingPathComponent("activity.sqlite"))
        let start = Date(timeIntervalSince1970: 100)
        let stored = ActivitySession(id: "saved", start: start, end: start.addingTimeInterval(10),
                                    bundleID: "app", appName: "App", windowTitle: "Keep title", domain: "example.com")
        try db.insert([stored])
        var open = TimeInsightsRecorder.Open(bundleID: "app", appName: "App", start: start,
                                            lastSeen: start.addingTimeInterval(20), idle: false,
                                            classification: .learning, windowTitle: "Keep open title", domain: "example.org")
        open.precedingWebsiteSlices = [stored]
        try db.saveOpen(open)
        try db.eraseRecordedDomains()
        let clean = try XCTUnwrap(db.allSessions().first)
        XCTAssertNil(clean.domain)
        XCTAssertEqual(clean.windowTitle, stored.windowTitle)
        XCTAssertEqual(clean.duration, stored.duration)
        let checkpoint = try XCTUnwrap(db.loadOpen())
        XCTAssertNil(checkpoint.domain)
        XCTAssertEqual(checkpoint.windowTitle, open.windowTitle)
        XCTAssertTrue(checkpoint.precedingWebsiteSlices?.allSatisfy { $0.domain == nil } == true)
        XCTAssertEqual(checkpoint.precedingWebsiteSlices?.first?.duration, 10)
    }

    func testInstalledHelpersUpdateByBuildAndBytesWithoutChangingOrigins() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("ti-update-" + UUID().uuidString.prefix(8))
        defer { try? fm.removeItem(at: root) }
        let app = root.appendingPathComponent("Dockling.app")
        let source = app.appendingPathComponent("Contents/MacOS/DocklingBrowserHost")
        try fm.createDirectory(at: source.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(contentsOf: Self.ownExecutable()).write(to: source)
        let support = root.appendingPathComponent("Library/Application Support")
        let host = support.appendingPathComponent("Dockling/BrowserHost/dockling-chrome-host")
        let manifest = support.appendingPathComponent("Google/Chrome/NativeMessagingHosts/com.docket_zh.time_insights.json")
        try fm.createDirectory(at: host.deletingLastPathComponent(), withIntermediateDirectories: true)
        try fm.createDirectory(at: manifest.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("old helper".utf8).write(to: host)
        let origins = ["chrome-extension://" + String(repeating: "a", count: 32) + "/"]
        let metadata: [String: Any] = ["name": "com.docket_zh.time_insights", "type": "stdio", "path": host.path, "allowed_origins": origins]
        let bytes = try JSONSerialization.data(withJSONObject: metadata)
        try bytes.write(to: manifest)
        let result = TimeInsightsHostUpdate.refresh(app: app, build: "28", home: root)
        XCTAssertEqual(result.updated, ["chrome"])
        XCTAssertTrue(result.failed.isEmpty)
        XCTAssertEqual(try Data(contentsOf: host), try Data(contentsOf: source))
        XCTAssertEqual(try Data(contentsOf: manifest), bytes)
        let stamp = try JSONSerialization.jsonObject(with: Data(contentsOf: host.appendingPathExtension("version.json"))) as? [String: String]
        XCTAssertEqual(stamp?["build"], "28")
        XCTAssertTrue(TimeInsightsHostUpdate.refresh(app: app, build: "28", home: root).updated.isEmpty)
        XCTAssertEqual(TimeInsightsHostUpdate.refresh(app: app, build: "29", home: root).updated, ["chrome"])
    }

    func testForeignManifestPathCannotRedirectHelperUpdates() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("ti-update-" + UUID().uuidString.prefix(8))
        defer { try? fm.removeItem(at: root) }
        let app = root.appendingPathComponent("Dockling.app")
        let source = app.appendingPathComponent("Contents/MacOS/DocklingBrowserHost")
        try fm.createDirectory(at: source.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(contentsOf: Self.ownExecutable()).write(to: source)
        let protected = root.appendingPathComponent("keep-me")
        try Data("unchanged".utf8).write(to: protected)
        let manifest = root.appendingPathComponent("Library/Application Support/Google/Chrome/NativeMessagingHosts/com.docket_zh.time_insights.json")
        try fm.createDirectory(at: manifest.deletingLastPathComponent(), withIntermediateDirectories: true)
        let metadata: [String: Any] = ["name": "com.docket_zh.time_insights", "type": "stdio", "path": protected.path,
                                      "allowed_origins": ["chrome-extension://" + String(repeating: "a", count: 32) + "/"]]
        try JSONSerialization.data(withJSONObject: metadata).write(to: manifest)
        let result = TimeInsightsHostUpdate.refresh(app: app, build: "28", home: root)
        XCTAssertEqual(result.failed, ["chrome"])
        XCTAssertEqual(try Data(contentsOf: protected), Data("unchanged".utf8))
    }
}
