import Darwin
import Foundation

/// Unix 连接只在获准时监听；对端认证与有界读写在后台进行。
@MainActor
final class TimeInsightsLocalSocketServer {
    var onMessage: ((Data) -> Data?)?
    private var source: DispatchSourceRead?
    private var generation: UUID?
    private var socketURL: URL?
    private var requests: Set<UUID> = []
    var isRunning: Bool { source != nil }

    @discardableResult
    func start(directory: URL, expectedHelper: URL) -> Bool {
        guard source == nil else { return true }
        let fm = FileManager.default
        do {
            if !fm.fileExists(atPath: directory.path) {
                try fm.createDirectory(at: directory, withIntermediateDirectories: false,
                                       attributes: [.posixPermissions: 0o700])
            }
            let values = try directory.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            let attributes = try fm.attributesOfItem(atPath: directory.path)
            guard values.isDirectory == true, values.isSymbolicLink == false,
                  (attributes[.ownerAccountID] as? NSNumber)?.uint32Value == getuid(),
                  (attributes[.posixPermissions] as? NSNumber)?.intValue == 0o700,
                  let hash = TimeInsightsPeerIdentity.signedHash(of: expectedHelper) else { return false }
            let socketURL = directory.appendingPathComponent("host.sock")
            guard var address = Self.address(socketURL.path) else { return false }
            if fm.fileExists(atPath: socketURL.path) {
                guard (try fm.attributesOfItem(atPath: socketURL.path)[.type]) as? FileAttributeType == .typeSocket else { return false }
                let probe = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
                guard probe >= 0 else { return false }
                _ = fcntl(probe, F_SETFL, O_NONBLOCK)
                let result = withUnsafePointer(to: &address) {
                    $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.connect(probe, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
                }
                let failure = errno
                Darwin.close(probe)
                guard result < 0, failure == ECONNREFUSED || failure == ENOENT else { return false }
                try fm.removeItem(at: socketURL)
            }
            let fd = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
            guard fd >= 0 else { return false }
            var transferred = false
            var bound = false
            defer {
                if !transferred {
                    Darwin.close(fd)
                    if bound { unlink(socketURL.path) }
                }
            }
            _ = fcntl(fd, F_SETFD, FD_CLOEXEC)
            guard fcntl(fd, F_SETFL, O_NONBLOCK) == 0 else { return false }
            let result = withUnsafePointer(to: &address) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.bind(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
            }
            guard result == 0 else { return false }
            bound = true
            guard chmod(socketURL.path, 0o600) == 0, listen(fd, 8) == 0 else { return false }
            let generation = UUID()
            self.generation = generation
            self.socketURL = socketURL
            let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: .main)
            source.setEventHandler { [weak self] in
                MainActor.assumeIsolated { self?.acceptReady(fd: fd, hash: hash, generation: generation) }
            }
            source.setCancelHandler { Darwin.close(fd) }
            self.source = source
            transferred = true
            source.resume()
            return true
        } catch {
            return false
        }
    }

    func stop() {
        generation = nil
        source?.cancel()
        source = nil
        if let socketURL { unlink(socketURL.path) }
        socketURL = nil
    }

    private func acceptReady(fd: Int32, hash: Data, generation: UUID) {
        guard self.generation == generation else { return }
        for _ in 0..<8 {
            let client = Darwin.accept(fd, nil, nil)
            guard client >= 0 else { return }
            guard requests.count < 8 else { Darwin.close(client); continue }
            _ = fcntl(client, F_SETFD, FD_CLOEXEC)
            _ = fcntl(client, F_SETFL, fcntl(client, F_GETFL) & ~O_NONBLOCK)
            var timeout = timeval(tv_sec: 0, tv_usec: 500_000)
            for option in [SO_RCVTIMEO, SO_SNDTIMEO] {
                setsockopt(client, SOL_SOCKET, option, &timeout, socklen_t(MemoryLayout<timeval>.size))
            }
            var enabled: Int32 = 1
            setsockopt(client, SOL_SOCKET, SO_NOSIGPIPE, &enabled, socklen_t(MemoryLayout<Int32>.size))
            let requestID = UUID()
            requests.insert(requestID)
            Task.detached(priority: .utility) { [weak self] in
                defer {
                    Darwin.close(client)
                    Task { @MainActor [weak self] in self?.requests.remove(requestID) }
                }
                guard TimeInsightsPeerIdentity.matchesHelper(socket: client, expectedHash: hash),
                      let data = Self.readLine(client),
                      let response = await self?.reply(data, generation: generation) else { return }
                Self.write(response, to: client)
            }
        }
    }

    private func reply(_ data: Data, generation: UUID) -> Data? {
        guard self.generation == generation, source != nil else { return nil }
        return onMessage?(data)
    }

    nonisolated private static func address(_ path: String) -> sockaddr_un? {
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.utf8CString)
        guard bytes.count <= MemoryLayout.size(ofValue: address.sun_path) else { return nil }
        withUnsafeMutableBytes(of: &address.sun_path) { target in
            bytes.withUnsafeBytes { target.copyBytes(from: $0) }
        }
        address.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        return address
    }

    nonisolated private static func readLine(_ fd: Int32) -> Data? {
        var result = Data()
        var buffer = [UInt8](repeating: 0, count: 2048)
        let deadline = DispatchTime.now().uptimeNanoseconds + 1_500_000_000
        while result.count < 2048, DispatchTime.now().uptimeNanoseconds < deadline {
            let count = Darwin.recv(fd, &buffer, min(buffer.count, 2048 - result.count), 0)
            if count < 0 && errno == EINTR { continue }
            guard count > 0 else { return nil }
            result.append(contentsOf: buffer.prefix(count))
            if let newline = result.firstIndex(of: 10) { return result.prefix(upTo: newline) }
        }
        return nil
    }

    nonisolated private static func write(_ data: Data, to fd: Int32) {
        data.withUnsafeBytes { bytes in
            guard let pointer = bytes.baseAddress else { return }
            var written = 0
            while written < data.count {
                let count = Darwin.send(fd, pointer.advanced(by: written), data.count - written, 0)
                if count < 0 && errno == EINTR { continue }
                guard count > 0 else { return }
                written += count
            }
        }
    }
}
