import Darwin
import Foundation

public enum ProcessSampler {
    /// Activity Monitor's Memory column for one process.
    /// `pti_resident_size` is only the uncompressed resident set, so Unity looks far too small.
    public static func physicalFootprintMegabytes(pid: Int32) -> Double? {
        let info = UnsafeMutablePointer<rusage_info_v4>.allocate(capacity: 1)
        defer {
            info.deinitialize(count: 1)
            info.deallocate()
        }
        info.initialize(to: rusage_info_v4())
        let slots = MemoryLayout<rusage_info_v4>.stride / MemoryLayout<rusage_info_t?>.stride
        let result = info.withMemoryRebound(to: rusage_info_t?.self, capacity: slots) { rebound in
            proc_pid_rusage(pid, RUSAGE_INFO_V4, rebound)
        }
        guard result == 0, info.pointee.ri_phys_footprint > 0 else { return nil }
        return Double(info.pointee.ri_phys_footprint) / 1_048_576
    }

    /// Dedicated server, plus the manager and background agent when those processes are running.
    /// The same pid is only counted once.
    public static func commandCenterMegabytes(serverPID: Int32) -> Double? {
        var included: Set<Int32> = [serverPID, Int32(ProcessInfo.processInfo.processIdentifier)]
        included.formUnion(processIDs(named: companionExecutableNames))
        let footprints = included.compactMap(physicalFootprintMegabytes(pid:))
        guard !footprints.isEmpty else { return nil }
        return footprints.reduce(0, +)
    }

    public static let companionExecutableNames: Set<String> = ["ValheimServerAgent", "ValheimServerManager"]

    public static func processIDs(named names: Set<String>) -> [Int32] {
        let needed = proc_listallpids(nil, 0)
        guard needed > 0 else { return [] }
        let capacity = Int(needed) / MemoryLayout<Int32>.size + 8
        var buffer = [Int32](repeating: 0, count: capacity)
        let written = proc_listallpids(&buffer, Int32(capacity * MemoryLayout<Int32>.size))
        guard written > 0 else { return [] }
        let count = min(buffer.count, Int(written) / MemoryLayout<Int32>.size)
        var matches: [Int32] = []
        var nameBuffer = [CChar](repeating: 0, count: 256)
        for pid in buffer.prefix(count) where pid > 0 {
            let length = proc_name(pid, &nameBuffer, UInt32(nameBuffer.count))
            guard length > 0 else { continue }
            let bytes = nameBuffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }
            let name = String(decoding: bytes, as: UTF8.self)
            if names.contains(name) {
                matches.append(pid)
            }
        }
        return matches
    }
}
