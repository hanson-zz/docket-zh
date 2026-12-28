import Foundation
import IOKit

/// 和电池控制芯片（AppleSMC）说话的最小实现：读键信息、读、写。
///
/// 结构体按 C 的 SMCKeyData_t 内存布局手工摆放（80 字节），不用 Swift
/// 结构体，免得 Swift 把字段塞进嵌套结构体的尾部填充、和内核对不上。
/// 写入要 root，所以只在助手里用。
final class SMC {
    private var connection: io_connect_t = 0

    private enum Offset {
        static let key = 0
        static let dataSize = 28
        static let dataType = 32
        static let result = 40
        static let data8 = 42
        static let bytes = 48
        static let total = 80
    }

    private enum Command: UInt8 {
        case read = 5
        case write = 6
        case keyInfo = 9
    }

    private(set) var details: [String] = []
    private(set) var missingKeys: Set<String> = []
    private(set) var sizes: [String: UInt32] = [:]

    init?(diagnose: (String) -> Void = { _ in }) {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"))
        guard service != 0 else { diagnose("AppleSMC 服务未找到"); return nil }
        defer { IOObjectRelease(service) }
        let result = IOServiceOpen(service, mach_task_self_, 0, &connection)
        guard result == kIOReturnSuccess else {
            diagnose("IOServiceOpen 0x" + String(UInt32(bitPattern: result), radix: 16))
            return nil
        }
        for key in ["CHTE", "CH0B", "CH0C"] {
            if let length = size(of: key) {
                sizes[key] = length
                details.append(key + " bytes=" + String(length))
            }
        }
    }

    deinit {
        if connection != 0 { IOServiceClose(connection) }
    }

    static func code(_ key: String) -> UInt32 {
        key.utf8.prefix(4).reduce(UInt32(0)) { ($0 << 8) | UInt32($1) }
    }

    /// 发一条命令，返回 80 字节的回复；IOKit 出错或 SMC 报错时是 nil。
    private func call(_ key: String, _ command: Command, size: UInt32 = 0,
                      bytes: [UInt8] = []) -> [UInt8]? {
        var input = [UInt8](repeating: 0, count: Offset.total)
        var output = [UInt8](repeating: 0, count: Offset.total)
        put(Self.code(key), into: &input, at: Offset.key)
        put(size, into: &input, at: Offset.dataSize)
        input[Offset.data8] = command.rawValue
        for (i, b) in bytes.prefix(32).enumerated() { input[Offset.bytes + i] = b }
        var outSize = Offset.total
        let status = input.withUnsafeBytes { inPtr in
            output.withUnsafeMutableBytes { outPtr in
                IOConnectCallStructMethod(connection, 2, inPtr.baseAddress, Offset.total,
                                          outPtr.baseAddress, &outSize)
            }
        }
        guard status == kIOReturnSuccess, outSize == Offset.total, output[Offset.result] == 0 else {
            let code = output[Offset.result]
            if status == kIOReturnSuccess, outSize == Offset.total, command == .keyInfo, code == 0x84 {
                missingKeys.insert(key)
            }
            details.append("\(key) \(command) IOKit=0x\(String(UInt32(bitPattern: status), radix: 16)) SMC=0x\(String(code, radix: 16)) bytes=\(outSize)")
            return nil
        }
        return output
    }

    /// 键的大小；这台 Mac 没有这个键时是 nil。
    func size(of key: String) -> UInt32? {
        guard let out = call(key, .keyInfo) else { return nil }
        let size = get(out, at: Offset.dataSize)
        if size == 0 || size > 32 { details.append("\(key) 异常长度 \(size)") }
        return size > 0 && size <= 32 ? size : nil
    }

    func read(_ key: String) -> [UInt8]? {
        guard let size = size(of: key), let out = call(key, .read, size: size) else { return nil }
        return Array(out[Offset.bytes..<(Offset.bytes + Int(size))])
    }

    @discardableResult
    func write(_ key: String, _ bytes: [UInt8]) -> Bool {
        guard let size = size(of: key), Int(size) == bytes.count else { return false }
        return call(key, .write, size: size, bytes: bytes) != nil
    }

    private func put(_ value: UInt32, into buffer: inout [UInt8], at offset: Int) {
        withUnsafeBytes(of: value.littleEndian) { raw in
            for i in 0..<4 { buffer[offset + i] = raw[i] }
        }
    }

    private func get(_ buffer: [UInt8], at offset: Int) -> UInt32 {
        var value: UInt32 = 0
        for i in 0..<4 { value |= UInt32(buffer[offset + i]) << (8 * UInt32(i)) }
        return value
    }
}

/// 暂停或恢复充电。新固件（macOS 15 以后的 Apple 芯片）用 CHTE，旧固件
/// 用 CH0B 和 CH0C。都没有（比如 Intel Mac）就不支持。
struct ChargeSwitch {
    let smc: SMC
    let key: String

    init?(smc: SMC) {
        self.smc = smc
        if smc.sizes["CHTE"] == 4 {
            key = "CHTE"
        } else if smc.sizes["CH0B"] == 1, smc.sizes["CH0C"] == 1 {
            key = "CH0B"
        } else {
            return nil
        }
    }

    @discardableResult
    func set(inhibited: Bool) -> Bool {
        if key == "CHTE" {
            return smc.write("CHTE", inhibited ? [1, 0, 0, 0] : [0, 0, 0, 0])
        }
        let value: [UInt8] = [inhibited ? 0x02 : 0x00]
        let b = smc.write("CH0B", value)
        let c = smc.write("CH0C", value)
        if inhibited && !(b && c) {
            // 双键暂停只成功一半时撤销，避免把硬件留在矛盾状态。
            _ = smc.write("CH0B", [0])
            _ = smc.write("CH0C", [0])
        }
        return b && c
    }

    /// 芯片里现在是不是暂停着（助手重启后接着上次的状态判断）。
    var isInhibited: Bool? {
        guard let bytes = smc.read(key) else { return nil }
        return ChargeProbe.inhibited(key: key, bytes: bytes,
                                     other: key == "CH0B" ? smc.read("CH0C") : nil)
    }
}
