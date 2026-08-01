import Darwin
import Foundation

/// One measured target process from a sampling pass.
struct ProcessCPUSample {
    let pid: pid_t
    let name: String
    /// Process start time (pbi_start_tvsec); used to guard against PID reuse.
    let startTime: UInt64
    /// Percent of one core since the previous pass; nil on first sighting.
    let cpuPercent: Double?
}

/// Samples per-process CPU usage for the current user via libproc.
///
/// Everything happens with direct syscalls (microseconds per process), so no
/// helper process is spawned and no pipe can block, unlike the previous
/// `ps`-based implementation.
final class ProcessSampler {
    private struct PreviousSample {
        let startTime: UInt64
        let cpuTimeNanos: UInt64
        let sampledAtNanos: UInt64
    }

    private var previous: [pid_t: PreviousSample] = [:]
    private let uid = getuid()

    /// rusage_info time fields are in Mach time units, not nanoseconds.
    private static let timebase: mach_timebase_info_data_t = {
        var info = mach_timebase_info_data_t()
        mach_timebase_info(&info)
        return info
    }()

    private static let rusageInfoV4: Int32 = 4

    /// Returns CPU samples for current-user processes whose name is in
    /// `targets`. The first sighting of a PID only establishes a baseline
    /// (cpuPercent == nil) and must never trigger enforcement.
    func sample(targets: Set<String>) -> [ProcessCPUSample] {
        let now = DispatchTime.now().uptimeNanoseconds
        var result: [ProcessCPUSample] = []
        var seen = Set<pid_t>()

        for pid in allPids() where pid > 0 {
            guard let info = Self.bsdInfo(for: pid), info.pbi_uid == uid else { continue }

            let name = Self.name(from: info)
            guard targets.contains(name) else { continue }
            guard let cpuTime = Self.cpuTimeNanos(pid: pid) else { continue }

            seen.insert(pid)
            let start = UInt64(info.pbi_start_tvsec)

            var percent: Double?
            if let prev = previous[pid], prev.startTime == start, now > prev.sampledAtNanos {
                let deltaCPU = cpuTime >= prev.cpuTimeNanos ? cpuTime - prev.cpuTimeNanos : 0
                let deltaWall = now - prev.sampledAtNanos
                percent = Double(deltaCPU) / Double(deltaWall) * 100
            }
            previous[pid] = PreviousSample(startTime: start, cpuTimeNanos: cpuTime, sampledAtNanos: now)
            result.append(ProcessCPUSample(pid: pid, name: name, startTime: start, cpuPercent: percent))
        }

        previous = previous.filter { seen.contains($0.key) }
        return result
    }

    /// True if the PID still refers to the same process instance (not reused).
    func isSameProcess(pid: pid_t, startTime: UInt64) -> Bool {
        guard let info = Self.bsdInfo(for: pid) else { return false }
        return UInt64(info.pbi_start_tvsec) == startTime
    }

    /// Drops all baselines, e.g. when monitoring restarts.
    func reset() {
        previous.removeAll()
    }

    // MARK: - libproc helpers

    private func allPids() -> [pid_t] {
        let estimated = proc_listallpids(nil, 0)
        guard estimated > 0 else { return [] }
        var pids = [pid_t](repeating: 0, count: Int(estimated) + 64)
        let filled = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.size))
        guard filled > 0 else { return [] }
        return Array(pids.prefix(Int(filled)))
    }

    private static func bsdInfo(for pid: pid_t) -> proc_bsdinfo? {
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size else { return nil }
        return info
    }

    private static func name(from info: proc_bsdinfo) -> String {
        let long = withUnsafeBytes(of: info.pbi_name) { raw in
            String(cString: raw.bindMemory(to: CChar.self).baseAddress!)
        }
        if !long.isEmpty {
            return long
        }
        return withUnsafeBytes(of: info.pbi_comm) { raw in
            String(cString: raw.bindMemory(to: CChar.self).baseAddress!)
        }
    }

    private static func cpuTimeNanos(pid: pid_t) -> UInt64? {
        var usage = rusage_info_v4()
        let ok = withUnsafeMutablePointer(to: &usage) { ptr in
            ptr.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
                proc_pid_rusage(pid, rusageInfoV4, $0) == 0
            }
        }
        guard ok else { return nil }
        let machTime = usage.ri_user_time + usage.ri_system_time
        return machTime * UInt64(timebase.numer) / UInt64(timebase.denom)
    }
}
