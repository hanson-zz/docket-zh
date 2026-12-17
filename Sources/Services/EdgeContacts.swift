import AppKit
import IOKit
import os

private typealias EdgeFrame = @convention(c) (UnsafeRawPointer, UnsafeRawPointer?, Int32, Double, Int32) -> Int32

/// 回调线程只拷贝单指位置。切换设备后，丢弃仍在主队列里的旧帧。
private let edgeGeneration = OSAllocatedUnfairLock(initialState: 0)

private func edgeFrame(_ device: UnsafeRawPointer, _ buffer: UnsafeRawPointer?, _ count: Int32,
                       _ timestamp: Double, _ frame: Int32) -> Int32 {
    let id = UInt(bitPattern: device)
    let generation = edgeGeneration.withLock { $0 }
    var point: CGPoint?
    var fingers = Int(count)
    if count == 1, let buffer {
        // MTContact 的状态、归一化坐标。忽略悬浮和接近阶段。
        let state = buffer.loadUnaligned(fromByteOffset: 20, as: Int32.self)
        if state == 3 || state == 4 {
            let x = buffer.loadUnaligned(fromByteOffset: 32, as: Float.self)
            let y = buffer.loadUnaligned(fromByteOffset: 36, as: Float.self)
            point = CGPoint(x: CGFloat(x), y: CGFloat(y))
        } else {
            if state < 3 { return 0 }
            fingers = 0
        }
    }
    DispatchQueue.main.async { [point, fingers] in
        guard generation == edgeGeneration.withLock({ $0 }) else { return }
        EdgeController.shared.receive(device: id, point: point, count: fingers, time: timestamp)
    }
    return 0
}

private func edgeHardwareChanged(_ context: UnsafeMutableRawPointer?, _ iterator: io_iterator_t) {
    while true {
        let service = IOIteratorNext(iterator)
        guard service != 0 else { break }
        IOObjectRelease(service)
    }
    DispatchQueue.main.async { EdgeController.shared.scheduleReload() }
}

@MainActor
final class EdgeContacts {
    private typealias List = @convention(c) () -> Unmanaged<CFArray>?
    private typealias Attach = @convention(c) (UnsafeRawPointer, EdgeFrame) -> Void
    private typealias Run = @convention(c) (UnsafeRawPointer, Int32) -> Void
    private typealias Dimensions = @convention(c) (UnsafeRawPointer, UnsafeMutablePointer<Int32>,
                                                   UnsafeMutablePointer<Int32>) -> Int32
    private let list: List
    private let register: Attach
    private let unregister: Attach
    private let start: Run
    private let stop: Run
    private let dimensions: Dimensions
    private var retainedList: CFArray?
    private var devices = Set<UInt>()
    private var port: IONotificationPortRef?
    private var iterators: [io_iterator_t] = []

    init?() {
        let path = "/System/Library/PrivateFrameworks/MultitouchSupport.framework/MultitouchSupport"
        guard let handle = dlopen(path, RTLD_LAZY | RTLD_LOCAL),
              let create = dlsym(handle, "MTDeviceCreateList"),
              let attach = dlsym(handle, "MTRegisterContactFrameCallback"),
              let detach = dlsym(handle, "MTUnregisterContactFrameCallback"),
              let begin = dlsym(handle, "MTDeviceStart"),
              let end = dlsym(handle, "MTDeviceStop"),
              let size = dlsym(handle, "MTDeviceGetSensorSurfaceDimensions") else { return nil }
        list = unsafeBitCast(create, to: List.self)
        register = unsafeBitCast(attach, to: Attach.self)
        unregister = unsafeBitCast(detach, to: Attach.self)
        start = unsafeBitCast(begin, to: Run.self)
        stop = unsafeBitCast(end, to: Run.self)
        dimensions = unsafeBitCast(size, to: Dimensions.self)
    }

    func contains(_ id: UInt) -> Bool { devices.contains(id) }

    func watch() {
        guard port == nil, let port = IONotificationPortCreate(kIOMainPortDefault) else { return }
        self.port = port
        IONotificationPortSetDispatchQueue(port, .main)
        for event in [kIOFirstMatchNotification, kIOTerminatedNotification] {
            var iterator: io_iterator_t = 0
            guard let match = IOServiceMatching("IOHIDDevice"),
                  IOServiceAddMatchingNotification(port, event, match, edgeHardwareChanged,
                                                   nil, &iterator) == KERN_SUCCESS else { continue }
            iterators.append(iterator)
            // 排空已有设备，后续变化才会触发通知。
            while true {
                let service = IOIteratorNext(iterator)
                if service == 0 { break }
                IOObjectRelease(service)
            }
        }
    }

    func reload() -> Bool {
        disconnect()
        guard let array = list()?.takeRetainedValue() else { return false }
        retainedList = array
        for index in 0..<CFArrayGetCount(array) {
            guard let device = CFArrayGetValueAtIndex(array, index) else { continue }
            var width: Int32 = 0
            var height: Int32 = 0
            // 排除纵向的触控鼠标表面。
            guard dimensions(device, &width, &height) == 0, width > height, height > 0,
                  devices.insert(UInt(bitPattern: device)).inserted else { continue }
            register(device, edgeFrame)
            start(device, 0)
        }
        return !devices.isEmpty
    }

    private func disconnect() {
        for id in devices {
            guard let device = UnsafeRawPointer(bitPattern: id) else { continue }
            unregister(device, edgeFrame)
            stop(device, 0)
        }
        edgeGeneration.withLock { $0 &+= 1 }
        devices.removeAll()
        retainedList = nil
    }

    func close() {
        disconnect()
        for iterator in iterators { IOObjectRelease(iterator) }
        iterators.removeAll()
        if let port { IONotificationPortDestroy(port) }
        port = nil
    }
}
