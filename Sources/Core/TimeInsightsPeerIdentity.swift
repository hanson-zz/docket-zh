import Darwin
import Foundation
import Security

/// 只信任内核提供的对端 PID 和本 App helper 的有效代码签名，不信任请求自报身份。
public enum TimeInsightsPeerIdentity {
    public static func signedHash(of executable: URL) -> Data? {
        var code: SecStaticCode?
        guard SecStaticCodeCreateWithPath(executable as CFURL, [], &code) == errSecSuccess,
              let code, SecStaticCodeCheckValidity(code, SecCSFlags(rawValue: kSecCSStrictValidate), nil) == errSecSuccess else { return nil }
        return hash(code)
    }

    public static func runningHash(pid: pid_t) -> Data? {
        var code: SecCode?
        guard pid > 0, SecCodeCopyGuestWithAttributes(nil, [kSecGuestAttributePid: pid] as CFDictionary, [], &code) == errSecSuccess,
              let code, SecCodeCheckValidity(code, SecCSFlags(rawValue: kSecCSStrictValidate), nil) == errSecSuccess else { return nil }
        var staticCode: SecStaticCode?
        guard SecCodeCopyStaticCode(code, [], &staticCode) == errSecSuccess, let staticCode else { return nil }
        return hash(staticCode)
    }

    public static func matchesHelper(socket: Int32, expectedHash: Data) -> Bool {
        var pid: pid_t = 0
        var count = socklen_t(MemoryLayout<pid_t>.size)
        guard getsockopt(socket, SOL_LOCAL, LOCAL_PEERPID, &pid, &count) == 0,
              count == MemoryLayout<pid_t>.size, pid > 0 else { return false }
        return runningHash(pid: pid) == expectedHash
    }

    private static func hash(_ code: SecStaticCode) -> Data? {
        var info: CFDictionary?
        guard SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess,
              let fields = info as? [String: Any] else { return nil }
        return fields[kSecCodeInfoUnique as String] as? Data
    }
}
