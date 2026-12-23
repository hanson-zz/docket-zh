import Foundation
import IOKit.ps
import Observation

/// 常规防空闲休眠不影响合盖。单次授权的监护进程独立计时，应用退出或卡死时也要回滚。
@MainActor @Observable
final class LidSession {
    static let shared = LidSession()
    private static let lock = "/private/var/db/com.dockling.lid-session"
    private(set) var remaining = 0
    private(set) var duration = 1
    private(set) var busy = false
    private(set) var message = ""
    private(set) var recovery = FileManager.default.fileExists(atPath: LidSession.lock)
    private var stopping = false
    private var pulse: URL?
    var running: Bool { remaining > 0 }

    private func obstacle(power: Bool, battery: Bool) -> String? {
        guard ProLicenseGate.canUse(.lidAwake, unlocked: ProAccess.isUnlocked) else { return tr("需要解锁 Pro") }
        let state = batteryState()
        switch LidAwakePolicy.block(level: state.percent, plugged: state.pluggedIn,
                                    hot: ProcessInfo.processInfo.thermalState.rawValue >= ProcessInfo.ThermalState.serious.rawValue,
                                    requiresPower: power, protectBattery: battery) {
        case .unavailable: return tr("无法读取内置电池")
        case .hot: return tr("温度过高，请等待降温")
        case .power: return tr("请先接通电源")
        case .low: return tr("电量不足，请接通电源")
        case nil: return nil
        }
    }

    func stop() {
        guard busy else { return }
        stopping = true
        if let pulse { try? FileManager.default.removeItem(at: pulse) }
        pulse = nil
        remaining = 0
    }

    func start(minutes: Int, power: Bool, battery: Bool, reset: Bool = false) {
        guard !busy else { return }
        if !reset, let reason = obstacle(power: power, battery: battery) {
            message = reason
            return
        }
        let id = UUID().uuidString
        let file = URL(fileURLWithPath: "/private/tmp/dockling-lid-" + id)
        duration = LidAwakePolicy.seconds(minutes)
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        task.arguments = ["-e", """
        on run argv
            with timeout of 16000 seconds
                do shell script (item 1 of argv) with administrator privileges
            end timeout
        end run
        """, Self.command(id: id, seconds: duration, reset: reset)]
        task.standardError = FileHandle.nullDevice
        task.standardOutput = FileHandle.nullDevice
        do {
            if !reset {
                try Data().write(to: file, options: .withoutOverwriting)
                pulse = file
            }
            try task.run()
        } catch {
            if let pulse { try? FileManager.default.removeItem(at: pulse) }
            pulse = nil
            message = tr("无法启动授权")
            return
        }
        busy = true
        stopping = false
        message = ""
        Task { @MainActor in
            let clock = ContinuousClock()
            var end: ContinuousClock.Instant?
            let deadline = clock.now.advanced(by: .seconds(90))
            while task.isRunning {
                if !reset && !stopping {
                    if let reason = obstacle(power: power, battery: battery) {
                        message = reason
                        stop()
                    } else if FileManager.default.fileExists(atPath: Self.lock + "/" + id) {
                        let until = end ?? clock.now.advanced(by: .seconds(duration))
                        end = until
                        remaining = max(0, Int(clock.now.duration(to: until).components.seconds))
                        if remaining == 0 { stop() }
                    } else if end != nil || clock.now >= deadline {
                        message = tr("会话已中断或授权超时")
                        stop()
                    }
                    if let pulse {
                        do { try FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: pulse.path) }
                        catch { stop() }
                    }
                }
                try? await Task.sleep(for: .seconds(1))
            }
            stop()
            recovery = FileManager.default.fileExists(atPath: Self.lock)
            if recovery { message = tr("请检查并恢复系统休眠") }
            else if task.terminationStatus != 0 && message.isEmpty {
                message = tr("授权取消、系统不支持或休眠已被禁用")
            }
            busy = false
        }
    }

    /// 参数均由应用生成。管理员进程只读取心跳时间，不执行用户目录中的任何文件。
    private static func command(id: String, seconds: Int, reset: Bool) -> String {
        """
        export PATH=/usr/bin:/bin:/usr/sbin:/sbin LC_ALL=C
        umask 022
        dir=\(lock)
        state() {
            pmset -g | awk '/Currently in use/{ok=1} $1=="SleepDisabled"{s=$2} END{if(ok) print (s=="" ? "0" : s)}'
        }
        restore() {
            trap '' HUP INT TERM
            rm -f "$dir/\(id)"
            if [ -f "$dir/armed" ]; then
                for n in 1 2 3; do
                    pmset disablesleep 0 && [ "$(state)" = 0 ] && break
                    sleep 1
                done
                [ "$(state)" = 0 ] || exit 6
            fi
            rm -f "$dir"/*
            rmdir "$dir"
        }
        if [ \(reset ? 1 : 0) = 1 ]; then
            [ -d "$dir" ] || exit 0
            pid=$(cat "$dir/pid") || pid=
            if [ -n "$pid" ] && kill -0 "$pid" 2>/dev/null; then exit 2; fi
            restore
            exit $?
        fi
        alive() {
            kill -0 \(ProcessInfo.processInfo.processIdentifier) 2>/dev/null || return 1
            last=$(stat -f %m /private/tmp/dockling-lid-\(id)) || return 1
            age=$(($(date +%s) - last))
            [ "$age" -ge 0 ] && [ "$age" -lt 10 ]
        }
        alive && [ "$(state)" = 0 ] && mkdir "$dir" || exit 3
        trap restore EXIT
        trap 'exit 4' HUP INT TERM
        echo $$ > "$dir/pid" && touch "$dir/armed" || exit 5
        pmset disablesleep 1 && [ "$(state)" = 1 ] && touch "$dir/\(id)" || exit 5
        finish=$(($(date +%s) + \(seconds)))
        while alive && [ "$(date +%s)" -lt "$finish" ] && [ "$(state)" = 1 ]; do
            sleep 3
        done
        """
    }

    private func batteryState() -> (percent: Int?, pluggedIn: Bool) {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] else {
            return (nil, false)
        }
        for source in list {
            guard let desc = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue() as? [String: Any],
                  (desc[kIOPSTypeKey] as? String) == kIOPSInternalBatteryType else { continue }
            let current = desc[kIOPSCurrentCapacityKey] as? Int
            let max = desc[kIOPSMaxCapacityKey] as? Int
            let percent = current.flatMap { c in max.map { m in m > 0 ? Int((Double(c) / Double(m) * 100).rounded()) : c } }
            let plugged = (desc[kIOPSPowerSourceStateKey] as? String) == kIOPSACPowerValue
            return (percent, plugged)
        }
        return (nil, false)
    }
}
