import CryptoKit
import Foundation

public struct TimeInsightsHostUpdateResult: Equatable, Sendable {
    public var updated: [String] = []
    public var failed: [String] = []
}

/// 只更新已经由用户安装到固定位置的主机；不代装扩展，不改 allowed_origins。
public enum TimeInsightsHostUpdate {
    public static func refresh(app: URL, build: String, home: URL) -> TimeInsightsHostUpdateResult {
        var result = TimeInsightsHostUpdateResult()
        let fm = FileManager.default
        let source = app.appendingPathComponent("Contents/MacOS/DocklingBrowserHost")
        guard let expectedHash = TimeInsightsPeerIdentity.signedHash(of: source),
              let bytes = try? Data(contentsOf: source, options: .mappedIfSafe) else { return result }
        let digest = SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
        let support = home.appendingPathComponent("Library/Application Support")
        let directory = support.appendingPathComponent("Dockling/BrowserHost")
        for (browser, browserDirectory) in [("chrome", "Google/Chrome"), ("edge", "Microsoft Edge")] {
            if Task.isCancelled { break }
            let manifest = support.appendingPathComponent(browserDirectory + "/NativeMessagingHosts/com.docket_zh.time_insights.json")
            guard fm.fileExists(atPath: manifest.path) else { continue }
            let helper = directory.appendingPathComponent("dockling-" + browser + "-host")
            let stamp = helper.appendingPathExtension("version.json")
            do {
                let metadata = try JSONSerialization.jsonObject(with: Data(contentsOf: manifest)) as? [String: Any]
                let origins = metadata?["allowed_origins"] as? [String] ?? []
                guard metadata?["name"] as? String == "com.docket_zh.time_insights",
                      metadata?["type"] as? String == "stdio",
                      let path = metadata?["path"] as? String,
                      URL(fileURLWithPath: path).standardizedFileURL == helper.standardizedFileURL,
                      origins.count == 1,
                      origins.allSatisfy({ $0.range(of: #"^chrome-extension://[a-p]{32}/$"#, options: .regularExpression) != nil }) else {
                    result.failed.append(browser)
                    continue
                }
                if !fm.fileExists(atPath: directory.path) {
                    try fm.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
                }
                let values = try directory.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
                let attributes = try fm.attributesOfItem(atPath: directory.path)
                guard values.isDirectory == true, values.isSymbolicLink == false,
                      (attributes[.ownerAccountID] as? NSNumber)?.uint32Value == getuid() else {
                    result.failed.append(browser)
                    continue
                }
                try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path)
                for file in [helper, stamp] where fm.fileExists(atPath: file.path) {
                    let info = try fm.attributesOfItem(atPath: file.path)
                    guard info[.type] as? FileAttributeType == .typeRegular,
                          (info[.ownerAccountID] as? NSNumber)?.uint32Value == getuid() else {
                        throw CocoaError(.fileWriteNoPermission)
                    }
                }
                let saved = (try? Data(contentsOf: stamp)).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: String] }
                let sameFile = (try? Data(contentsOf: helper, options: .mappedIfSafe)) == bytes
                if saved?["build"] == build, saved?["sha256"] == digest, sameFile { continue }
                if Task.isCancelled { break }
                let temporary = directory.appendingPathComponent(".upgrade-" + UUID().uuidString)
                defer { try? fm.removeItem(at: temporary) }
                // 写入字节而非复制扩展属性，避免把 App 的隔离属性传播到已安装主机。
                try bytes.write(to: temporary, options: .withoutOverwriting)
                try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: temporary.path)
                guard TimeInsightsPeerIdentity.signedHash(of: temporary) == expectedHash else { throw CocoaError(.fileReadCorruptFile) }
                if fm.fileExists(atPath: helper.path) {
                    _ = try fm.replaceItemAt(helper, withItemAt: temporary)
                } else {
                    try fm.moveItem(at: temporary, to: helper)
                }
                try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: helper.path)
                let info = ["build": build, "sha256": digest]
                try JSONSerialization.data(withJSONObject: info, options: [.sortedKeys]).write(to: stamp, options: .atomic)
                result.updated.append(browser)
            } catch {
                result.failed.append(browser)
            }
        }
        return result
    }
}
