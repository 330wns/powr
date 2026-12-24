import Foundation
import IOKit
import IOKit.ps
import Combine

enum PortRole: Equatable {
    case input      // receiving power from a charger
    case output     // supplying power to a connected device
    case standby    // charger attached, but the Mac picked another charger
    case idle
}

struct PortInfo: Identifiable, Equatable {
    let id: Int              // SMC port index (D1…D4)
    let name: String
    var role: PortRole
    var watts: Double?       // current power (W). nil = no sensor
    var volts: Double        // voltage (V)
    var amps: Double?        // current (A)
    var maxWatts: Double     // max power (W)

    /// input is +, output is −
    var signedWatts: Double {
        switch role {
        case .input: return watts ?? 0
        case .output: return -(watts ?? 0)
        case .idle, .standby: return 0
        }
    }
}

struct PowerSnapshot: Equatable {
    var ports: [PortInfo] = []
    var systemWatts: Double = 0      // Mac system power draw (PSTR)
    var batteryWatts: Double = 0     // +charging / −discharging
    var batteryMilliAmps = 0         // +charging / −discharging (SMC measured)
    var batteryPercent: Int?
    var isCharging = false
    var onAC = false
    var minutesToEmpty: Int?         // nil = calculating / not applicable
    var minutesToFull: Int?
    var fullIsEstimate = false       // computed by the app because OS/gauge gave no value
    var chargeTooLow = false         // charging, but current into the battery is ≤ 0

    /// port total (input − output)
    var netPortWatts: Double { ports.reduce(0) { $0 + $1.signedWatts } }
}

@MainActor
final class PowerReader: ObservableObject {
    @Published var snapshot = PowerSnapshot()
    private var thread: Thread?

    /// Reads continuously on a dedicated thread with no sleep; pushes to the UI only when values change
    func start() {
        guard thread == nil else { return }
        let t = Thread {
            guard let smc = SMC() else { return }
            var last = PowerSnapshot()
            while !Thread.current.isCancelled {
                // drain temporaries each pass; this loop never returns to a run loop
                autoreleasepool {
                    let snap = PowerReader.read(smc)
                    if snap != last {
                        last = snap
                        DispatchQueue.main.async { [weak self] in self?.snapshot = snap }
                    }
                }
            }
        }
        t.qualityOfService = .userInteractive
        t.start()
        thread = t
    }

    /// SMC D1~D3 = USB-C 1~3, D4 = MagSafe (verified on Mac16,8)
    private nonisolated static let portNames = [1: "USB-C 1", 2: "USB-C 2", 3: "USB-C 3", 4: "MagSafe"]

    nonisolated static func read(_ smc: SMC) -> PowerSnapshot {
        var snap = PowerSnapshot()

        // battery: B0AV (mV), B0AC (mA, +charging)
        if let mV = smc.uintLE("B0AV"), let mA = smc.int16LE("B0AC") {
            snap.batteryWatts = Double(mV) * Double(mA) / 1_000_000
            snap.batteryMilliAmps = mA
        }
        snap.systemWatts = smc.float("PSTR") ?? 0
        Self.readPowerSource(into: &snap)

        // measured DC input (total of all inputs)
        let inWatts = smc.float("PDTR") ?? 0
        let inVolts = smc.float("VD0R") ?? 0
        let inAmps = smc.float("ID0R") ?? 0

        for n in 1...4 {
            guard let name = portNames[n] else { continue }
            let state = smc.uintLE("D\(n)ST") ?? 0            // PD contract state (≠0 when a charger is attached)
            let powerIn = (smc.uintLE("D\(n)pi") ?? 0) != 0      // power input
            // Mac is sourcing power: power role = source (PR == 1), or a measured output voltage.
            // (D?Vb is not reliable: it was 1 for one output device and 2 for another.)
            let outV = smc.float("D\(n)JV") ?? 0
            let vbusOut = (smc.uintLE("D\(n)PR") ?? 0) == 1 || outV > 0.5
            let contractV = Double(smc.uintLE("D\(n)VR") ?? 0) / 1000
            let contractA = Double(smc.uintLE("D\(n)IR") ?? 0) / 1000
            let maxInW = Double(smc.uintBE("D\(n)MP") ?? 0) / 1000

            var port = PortInfo(id: n, name: name, role: .idle, watts: nil, volts: 0, amps: nil, maxWatts: 0)
            let fetOn = (smc.uintLE("D\(n)FS") ?? 0) != 0       // input FET on = the port actually supplying power
            if state != 0 && powerIn && fetOn {
                // input: the Mac draws from only one charger, so all measured DC input (VD0R / ID0R / PDTR) belongs to this port
                port.role = .input
                port.volts = inVolts
                port.amps = inAmps
                port.watts = inWatts
                port.maxWatts = maxInW > 0 ? maxInW : contractV * contractA
            } else if state != 0 && powerIn {
                // standby: charger attached but not selected
                port.role = .standby
                port.volts = contractV
                port.watts = 0
                port.maxWatts = maxInW > 0 ? maxInW : contractV * contractA
            } else if vbusOut {
                // output: per-port measurement (D?JV voltage, D?JI current), max D?JA (mW)
                let v = smc.float("D\(n)JV") ?? 0
                let a = smc.float("D\(n)JI") ?? 0
                port.role = .output
                port.volts = v
                port.amps = a
                port.watts = v * a
                port.maxWatts = Double(smc.uintLE("D\(n)JA") ?? 0) / 1000
            }
            snap.ports.append(port)
        }

        return snap
    }

    /// System API (IOPowerSources) — same values as the menu bar battery
    private nonisolated static func readPowerSource(into snap: inout PowerSnapshot) {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] else { return }
        for ps in list {
            guard let d = IOPSGetPowerSourceDescription(info, ps)?.takeUnretainedValue() as? [String: Any],
                  (d[kIOPSTypeKey] as? String) == kIOPSInternalBatteryType else { continue }
            snap.batteryPercent = d[kIOPSCurrentCapacityKey] as? Int
            snap.isCharging = d[kIOPSIsChargingKey] as? Bool ?? false
            snap.onAC = (d[kIOPSPowerSourceStateKey] as? String) == kIOPSACPowerValue
            if let m = d[kIOPSTimeToEmptyKey] as? Int, m > 0 { snap.minutesToEmpty = m }
            if let m = d[kIOPSTimeToFullChargeKey] as? Int, m > 0, snap.isCharging { snap.minutesToFull = m }
        }

        // when macOS gives no estimate (-1), use the battery gauge chip's own estimate (65535 = none)
        let s = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
        guard s != 0 else { return }
        defer { IOObjectRelease(s) }
        func gauge(_ key: String) -> Int? {
            guard let v = (IORegistryEntryCreateCFProperty(s, key as CFString, kCFAllocatorDefault, 0)?
                .takeRetainedValue() as? NSNumber)?.intValue, v > 0, v < 65535 else { return nil }
            return v
        }
        // pick by macOS charging state rather than instantaneous current sign (so text doesn't flip when current hovers near 0)
        // macOS charging state lags by seconds to tens of seconds, so measured SMC battery power > 1 W also counts as charging
        if snap.batteryWatts > 1 { snap.isCharging = true }
        // time to empty is always shown regardless of charging (macOS first, then gauge chip)
        if snap.minutesToEmpty == nil { snap.minutesToEmpty = gauge("AvgTimeToEmpty") }
        if snap.isCharging {
            if snap.minutesToFull == nil { snap.minutesToFull = gauge("AvgTimeToFull") }
            if snap.minutesToFull == nil {
                // compute directly: (max capacity − current capacity) mAh ÷ current charge mA
                func raw(_ key: String) -> Int? {
                    (IORegistryEntryCreateCFProperty(s, key as CFString, kCFAllocatorDefault, 0)?
                        .takeRetainedValue() as? NSNumber).map { Int($0.int64Value) }
                }
                let mA = snap.batteryMilliAmps
                if let maxC = raw("AppleRawMaxCapacity"), let curC = raw("AppleRawCurrentCapacity") {
                    if mA > 0 {
                        snap.minutesToFull = max(1, (maxC - curC) * 60 / mA)
                        snap.fullIsEstimate = true
                    } else {
                        snap.chargeTooLow = true
                    }
                }
            }
        } else {
            snap.minutesToFull = nil
        }
    }
}
