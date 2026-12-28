import Foundation
import IOKit.ps

// 码头的充电上限助手：以 root 身份由 launchd 启动，每 20 秒读一次电量和
// /Users/Shared/Dockling/charge-limit.json，到上限暂停充电，低于缓冲恢复，
// 并把状态写到 charge-status.json 给码头看。收到 SIGTERM（卸载、关机）或
// 用 --reset 运行时恢复充电后退出，绝不把电池留在不充电的状态。

/// 恢复充电。信号处理里也调用，所以自己开一个新连接。
func allowCharging() {
    if let smc = SMC(), let charge = ChargeSwitch(smc: smc) { charge.set(inhibited: false) }
}

/// 内置电池的电量（0 到 100）和是否插着电源。
func batteryState() -> (percent: Int?, pluggedIn: Bool, charging: Bool?) {
    guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
          let list = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] else {
        return (nil, false, nil)
    }
    for source in list {
        guard let desc = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue() as? [String: Any],
              (desc[kIOPSTypeKey] as? String) == kIOPSInternalBatteryType else { continue }
        let current = desc[kIOPSCurrentCapacityKey] as? Int
        let max = desc[kIOPSMaxCapacityKey] as? Int
        let percent = current.flatMap { c in max.map { m in m > 0 ? Int((Double(c) / Double(m) * 100).rounded()) : c } }
        let plugged = (desc[kIOPSPowerSourceStateKey] as? String) == kIOPSACPowerValue
        return (percent, plugged, desc[kIOPSIsChargingKey] as? Bool)
    }
    return (nil, false, nil)
}

func readConfig() -> ChargeLimitConfig {
    guard let data = FileManager.default.contents(atPath: ChargeHelperFiles.configPath),
          let config = try? ChargeHelperFiles.decoder().decode(ChargeLimitConfig.self, from: data) else {
        return .default
    }
    return config.clamped
}

func writeStatus(_ status: ChargeHelperStatus) {
    guard let data = try? ChargeHelperFiles.encoder().encode(status) else { return }
    let url = URL(fileURLWithPath: ChargeHelperFiles.statusPath)
    try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try? data.write(to: url, options: .atomic)
    // 让普通用户的码头读得到。
    chmod(ChargeHelperFiles.statusPath, 0o644)
}

if CommandLine.arguments.contains("--reset") {
    allowCharging()
    exit(0)
}

for sig in [SIGTERM, SIGINT, SIGHUP] {
    signal(sig) { _ in
        allowCharging()
        exit(0)
    }
}

// 只用通知唤醒，参数仍从原设置文件读取。定时采样作为通知丢失时的兜底。
let wake = DispatchSemaphore(value: 0)
var token: Int32 = 0
notify_register_dispatch(ChargeHelperFiles.changeNotice, &token, DispatchQueue.global()) { _ in
    wake.signal()
}
var session = ChargePauseSession(previous: readConfig().pauseUntil)
var wasManual = false
while true {
    let config = readConfig()
    let state = batteryState()
    let pause = session.update(until: config.pauseUntil, now: Date(),
                               plugged: state.pluggedIn, percent: state.percent)
    // 每轮重新打开连接并探测，启动失败或睡醒后无需重装。沿用原有时钟。
    var errors: [String] = []
    let smc = SMC(diagnose: { errors.append($0) })
    let charge = smc.flatMap { ChargeSwitch(smc: $0) }
    let before = charge?.isInhibited
    let automatic = state.pluggedIn && ChargeLimitPolicy.shouldInhibit(
        percent: state.percent, config: config, currentlyInhibited: before == true && !wasManual)
    let want = automatic || pause != nil
    var writeOK = true
    var changed = false
    if let charge, before != want {
        // 没读到可信状态时禁止暂停，仍允许解除限制。
        if before != nil || !want {
            changed = true
            writeOK = charge.set(inhibited: want)
        } else {
            writeOK = false
        }
    }
    let actual = charge?.isInhibited
    let after = batteryState()
    let verified = ChargeProbe.verified(want: want, readback: actual, writeOK: writeOK,
                                        plugged: after.pluggedIn, charging: after.charging)
    wasManual = pause != nil && !automatic
    var report = ChargeHelperStatus(version: ChargeHelperFiles.helperVersion, supported: charge != nil,
                                    key: charge?.key, inhibited: actual == true, percent: after.percent,
                                    pluggedIn: after.pluggedIn, updated: Date())
    report.probe = smc.map { ChargeProbe.evaluate(sizes: $0.sizes, missingKeys: $0.missingKeys) } ?? .unavailable
    report.details = errors + (smc?.details ?? [])
    if charge != nil && actual == nil { report.details?.append("无法确认控制键读数或双键不一致") }
    if !writeOK { report.details?.append(changed ? "写入失败" : "未取得可信读数，未执行暂停") }
    report.appliedConfig = config
    report.requestedInhibit = want
    report.readback = actual
    report.charging = after.charging
    report.verified = verified
    report.confirmedPauseUntil = verified && want ? pause : nil
    writeStatus(report)
    // 电池状态更新可能晚于芯片回读。只在写入后短暂提前复核一次。
    let interval = changed && writeOK && actual == want && !verified ? 3 : ChargeHelperFiles.interval
    _ = wake.wait(timeout: .now() + interval)
    Thread.sleep(forTimeInterval: 0.25)
}
