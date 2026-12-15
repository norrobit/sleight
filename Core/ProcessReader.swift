import Darwin
import Foundation

/// Reads another process's arguments and working folder: how Sleight learns a game's launch
/// details from its normal run (decision N2). Both need no permission for a process of the same
/// user, also under hardened runtime (spike 2, docs/decisions.md 2026-12-15).
///
/// What the spike found for Wine games: `argv[0]` is the game's Windows path and the rest are its
/// arguments (Steam's launch options included); the working folder is readable; the environment
/// reads back empty (Wine reuses that memory), so the bottle comes from the working folder.
enum ProcessReader {
    /// The process's arguments, `argv[0]` first, or nil if it can't be read (gone, another user).
    static func arguments(of pid: pid_t) -> [String]? {
        var mib: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid]
        var size = 0
        guard sysctl(&mib, 3, nil, &size, nil, 0) == 0, size > 0 else { return nil }
        var buffer = [UInt8](repeating: 0, count: size)
        guard sysctl(&mib, 3, &buffer, &size, nil, 0) == 0 else { return nil }
        return parseProcArgs(Array(buffer.prefix(size)))
    }

    /// The process's current working folder (a Mac path), or nil.
    static func workingFolder(of pid: pid_t) -> String? {
        var info = proc_vnodepathinfo()
        let size = Int32(MemoryLayout<proc_vnodepathinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDVNODEPATHINFO, 0, &info, size) == size else { return nil }
        return withUnsafeBytes(of: info.pvi_cdir.vip_path) { raw in
            let bytes = raw.bindMemory(to: CChar.self)
            return bytes.baseAddress.map { String(cString: $0) }
        }.flatMap { $0.isEmpty ? nil : $0 }
    }

    /// `KERN_PROCARGS2`'s layout: a 32-bit argument count, the executable's path, padding NULs,
    /// then that many NUL-ended arguments (then the environment, which isn't read). Pure.
    static func parseProcArgs(_ bytes: [UInt8]) -> [String]? {
        guard bytes.count >= 4 else { return nil }
        let argc = Int(bytes.withUnsafeBytes { $0.loadUnaligned(as: Int32.self) })
        guard argc > 0 else { return nil }
        var index = 4
        // Skip the executable path, then the NUL padding after it.
        while index < bytes.count, bytes[index] != 0 { index += 1 }
        while index < bytes.count, bytes[index] == 0 { index += 1 }

        var arguments: [String] = []
        while arguments.count < argc, index < bytes.count {
            let start = index
            while index < bytes.count, bytes[index] != 0 { index += 1 }
            arguments.append(String(decoding: bytes[start..<index], as: UTF8.self))
            index += 1
        }
        return arguments.count == argc ? arguments : nil
    }
}
