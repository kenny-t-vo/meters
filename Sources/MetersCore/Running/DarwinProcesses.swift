import Darwin
import Foundation

struct ProcessStart: Codable, Equatable {
    var seconds: UInt64
    var microseconds: UInt64

    init(_ info: proc_bsdinfo) {
        seconds = info.pbi_start_tvsec
        microseconds = info.pbi_start_tvusec
    }
}

// codexbar (mit), darwinprocessenumerator.swift: libproc and kern_procargs2 layouts
enum DarwinProcesses {
    static func list() -> [pid_t] {
        let type = UInt32(PROC_UID_ONLY)
        let uid = getuid()
        let bytes = proc_listpids(type, uid, nil, 0)
        guard bytes > 0 else { return [] }
        let stride = MemoryLayout<pid_t>.stride
        var pids = [pid_t](repeating: 0, count: Int(bytes) / stride + 32)
        let actual = pids.withUnsafeMutableBytes { proc_listpids(type, uid, $0.baseAddress, Int32($0.count)) }
        guard actual > 0 else { return [] }
        return pids.prefix(Int(actual) / stride).filter { $0 > 0 }
    }

    static func executable(_ pid: pid_t) -> String? {
        var bytes = [UInt8](repeating: 0, count: 4 * Int(MAXPATHLEN))
        let count = bytes.withUnsafeMutableBytes { proc_pidpath(pid, $0.baseAddress, UInt32($0.count)) }
        guard count > 0 else { return nil }
        return String(bytes: bytes.prefix { $0 != 0 }, encoding: .utf8)
    }

    static func info(_ pid: pid_t) -> proc_bsdinfo? {
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout.size(ofValue: info))
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size else { return nil }
        return info
    }

    static func directory(_ pid: pid_t) -> String? {
        var info = proc_vnodepathinfo()
        let size = Int32(MemoryLayout.size(ofValue: info))
        guard proc_pidinfo(pid, PROC_PIDVNODEPATHINFO, 0, &info, size) == size else { return nil }
        return withUnsafeBytes(of: info.pvi_cdir.vip_path) { raw in
            let path = raw.prefix { $0 != 0 }
            return path.isEmpty ? nil : String(bytes: path, encoding: .utf8)
        }
    }

    static func arguments(_ pid: pid_t) -> [String]? {
        var mib = [CTL_KERN, KERN_PROCARGS2, pid]
        var count = 0
        guard sysctl(&mib, u_int(mib.count), nil, &count, nil, 0) == 0, count > 0 else { return nil }
        var data = Data(count: count)
        let result = data.withUnsafeMutableBytes {
            sysctl(&mib, u_int(mib.count), $0.baseAddress, &count, nil, 0)
        }
        guard result == 0 else { return nil }
        return parseArguments(data.prefix(count))
    }

    static func parseArguments(_ data: Data) -> [String]? {
        let size = MemoryLayout<Int32>.size
        guard data.count >= size else { return nil }
        return data.withUnsafeBytes { bytes in
            let argc = Int(bytes.loadUnaligned(as: Int32.self))
            guard argc >= 0, argc <= bytes.count - size else { return nil }
            if argc == 0 { return [] }

            guard let executableEnd = bytes[size...].firstIndex(of: 0) else { return nil }
            var offset = executableEnd + 1
            while offset < bytes.count && bytes[offset] == 0 { offset += 1 }

            var arguments: [String] = []
            for _ in 0..<argc {
                guard offset < bytes.count, let end = bytes[offset...].firstIndex(of: 0) else { return nil }
                arguments.append(String(decoding: bytes[offset..<end], as: UTF8.self))
                offset = end + 1
            }
            return arguments
        }
    }

    static func executableName(_ pid: pid_t) -> String? {
        executable(pid).map { URL(fileURLWithPath: $0).lastPathComponent }
    }

    static func argumentZeroName(_ pid: pid_t) -> String? {
        arguments(pid)?.first.map { URL(fileURLWithPath: $0).lastPathComponent }
    }
}
