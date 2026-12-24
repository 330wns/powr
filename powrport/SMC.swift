import Foundation
import IOKit

/// Direct AppleSMC access (per-port voltage/current/power sensors)
final class SMC {
    private struct KeyInfo { var dataSize: UInt32 = 0; var dataType: UInt32 = 0; var dataAttributes: UInt8 = 0; var pad: (UInt8, UInt8, UInt8) = (0, 0, 0) }  // 12 bytes, matching the C struct
    private struct Vers { var major: UInt8 = 0, minor: UInt8 = 0, build: UInt8 = 0, reserved: UInt8 = 0; var release: UInt16 = 0 }
    private struct PLimit { var version: UInt16 = 0, length: UInt16 = 0; var cpu: UInt32 = 0, gpu: UInt32 = 0, mem: UInt32 = 0 }
    private struct KeyData {
        var key: UInt32 = 0
        var vers = Vers()
        var pLimit = PLimit()
        var keyInfo = KeyInfo()
        var result: UInt8 = 0, status: UInt8 = 0, data8: UInt8 = 0
        var data32: UInt32 = 0
        var bytes: (UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8,
                    UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8,
                    UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8,
                    UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8) =
            (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0)
    }

    private var conn: io_connect_t = 0
    private var infoCache: [UInt32: KeyInfo] = [:]

    init?() {
        precondition(MemoryLayout<KeyData>.stride == 80)
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"))
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }
        guard IOServiceOpen(service, mach_task_self_, 0, &conn) == KERN_SUCCESS else { return nil }
    }

    deinit { IOServiceClose(conn) }

    private func call(_ input: inout KeyData) -> KeyData? {
        var output = KeyData()
        var size = MemoryLayout<KeyData>.stride
        let r = IOConnectCallStructMethod(conn, 2, &input, MemoryLayout<KeyData>.stride, &output, &size)
        return (r == KERN_SUCCESS && output.result == 0) ? output : nil
    }

    private static func code(_ s: String) -> UInt32 { s.utf8.reduce(0) { $0 << 8 | UInt32($1) } }

    /// Raw bytes
    func bytes(_ key: String) -> [UInt8]? {
        let k = Self.code(key)
        var info = infoCache[k]
        if info == nil {
            var input = KeyData(); input.key = k; input.data8 = 9
            guard let out = call(&input) else { return nil }
            info = out.keyInfo
            infoCache[k] = info
        }
        var input = KeyData(); input.key = k; input.keyInfo.dataSize = info!.dataSize; input.data8 = 5
        guard let out = call(&input) else { return nil }
        let all = withUnsafeBytes(of: out.bytes) { Array($0) }
        return Array(all.prefix(Int(info!.dataSize)))
    }

    func float(_ key: String) -> Double? {
        guard let b = bytes(key), b.count == 4 else { return nil }
        return Double(Float(bitPattern: UInt32(b[0]) | UInt32(b[1]) << 8 | UInt32(b[2]) << 16 | UInt32(b[3]) << 24))
    }

    func uintLE(_ key: String) -> UInt64? {
        guard let b = bytes(key), !b.isEmpty else { return nil }
        return b.enumerated().reduce(0) { $0 | UInt64($1.element) << (8 * UInt64($1.offset)) }
    }

    func uintBE(_ key: String) -> UInt64? {
        guard let b = bytes(key), !b.isEmpty else { return nil }
        return b.reduce(0) { $0 << 8 | UInt64($1) }
    }

    func int16LE(_ key: String) -> Int? {
        guard let b = bytes(key), b.count == 2 else { return nil }
        return Int(Int16(bitPattern: UInt16(b[0]) | UInt16(b[1]) << 8))
    }
}
