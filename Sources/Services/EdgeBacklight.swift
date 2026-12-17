import Foundation
import ObjectiveC

/// 只使用系统报告的可读背光设备。调用私有方法前核对参数和返回值。
@MainActor
final class EdgeBacklight {
    private let client: NSObject
    private let keyboard: UInt64
    private let get = NSSelectorFromString("brightnessForKeyboard:")
    private let setLevel = NSSelectorFromString("setBrightness:forKeyboard:")

    init?() {
        guard let bundle = Bundle(path: "/System/Library/PrivateFrameworks/CoreBrightness.framework"),
              bundle.load(),
              let type = NSClassFromString("KeyboardBrightnessClient") as? NSObject.Type else { return nil }
        let ids = NSSelectorFromString("copyKeyboardBacklightIDs")
        for (selector, signature) in [(ids, "@@:"), (get, "f@:Q"), (setLevel, "B@:fQ")] {
            guard let method = class_getInstanceMethod(type, selector),
                  let encoding = method_getTypeEncoding(method),
                  String(cString: encoding).filter({ !$0.isNumber }) == signature else { return nil }
        }
        let make = NSSelectorFromString("new")
        guard let constructor = class_getClassMethod(type, make) else { return nil }
        typealias Make = @convention(c) (AnyClass, Selector) -> Unmanaged<NSObject>
        let object = unsafeBitCast(method_getImplementation(constructor), to: Make.self)(type, make).takeRetainedValue()
        guard let list = object.perform(ids)?.takeRetainedValue() as? [NSNumber],
              let id = list.first else { return nil }
        client = object
        keyboard = id.uint64Value
        guard read() != nil else { return nil }
    }

    func read() -> Double? {
        typealias Get = @convention(c) (NSObject, Selector, UInt64) -> Float
        let value = unsafeBitCast(client.method(for: get), to: Get.self)(client, get, keyboard)
        return (0...1).contains(value) ? Double(value) : nil
    }

    func write(_ value: Double) -> Bool {
        typealias SetLevel = @convention(c) (NSObject, Selector, Float, UInt64) -> Bool
        return unsafeBitCast(client.method(for: setLevel), to: SetLevel.self)(
            client, setLevel, Float(value), keyboard)
    }
}
