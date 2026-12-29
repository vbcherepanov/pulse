import Darwin
import Foundation

public enum ProcessMath {
    /// Percent of one core used between two readings of a process's CPU time.
    public static func cpuPercent(previousNs: UInt64, currentNs: UInt64, elapsedNs: UInt64) -> Double {
        guard elapsedNs > 0, currentNs >= previousNs else { return 0 }
        return Double(currentNs - previousNs) / Double(elapsedNs) * 100
    }
}

/// Values the system `ps` reports for processes this user may not inspect directly.
public struct PSEntry: Equatable {
    public var cpuPercent: Double
    public var memoryBytes: UInt64
}

public enum PSOutput {
    private static let bytesPerKilobyte: UInt64 = 1024

    /// Parses lines of "pid %cpu rss-in-kilobytes"; lines that do not fit are skipped.
    public static func parse(_ text: String) -> [Int32: PSEntry] {
        var entries: [Int32: PSEntry] = [:]
        for line in text.split(whereSeparator: \.isNewline) {
            let fields = line.split(separator: " ", omittingEmptySubsequences: true)
            guard fields.count == 3,
                  let pid = Int32(fields[0]),
                  let cpu = Double(fields[1]),
                  let rss = UInt64(fields[2]) else { continue }
            entries[pid] = PSEntry(cpuPercent: cpu, memoryBytes: rss * bytesPerKilobyte)
        }
        return entries
    }
}

/// Reads CPU and memory of every process. Not thread-safe: use from one queue.
///
/// Own processes are measured exactly, from the growth of their CPU time between two readings.
/// The system refuses those numbers for other users' processes, so they come from `ps`,
/// which is allowed to read them.
public final class ProcessSampler {
    private static let psPath = "/bin/ps"
    private static let psArguments = ["-Ao", "pid=,pcpu=,rss="]
    private static let pathBufferSize = 4 * Int(MAXPATHLEN)
    private static let nameBufferSize = 2 * Int(MAXCOMLEN) + 1
    private static let pidListSlack = 64

    private var previousCPU: [Int32: UInt64] = [:]
    private var previousTime: UInt64 = 0
    private var timebase = mach_timebase_info_data_t()
    private var pathBuffer = [CChar](repeating: 0, count: ProcessSampler.pathBufferSize)

    public init() {
        mach_timebase_info(&timebase)
    }

    /// Records current CPU times so that the next `sample()` has something to compare with.
    public func prime() throws {
        _ = try readOwn()
    }

    /// Forgets earlier readings; call when sampling stops for a while.
    public func reset() {
        previousCPU.removeAll(keepingCapacity: true)
        previousTime = 0
    }

    public func sample() throws -> ProcessInfoSnapshot {
        let (measured, unreadable) = try readOwn()
        var readings = measured
        if !unreadable.isEmpty {
            let entries = try runPS()
            for (pid, path) in unreadable {
                guard let entry = entries[pid] else { continue }
                readings.append(ProcessReading(
                    pid: pid, path: path, cpuPercent: entry.cpuPercent, memoryBytes: entry.memoryBytes
                ))
            }
        }
        return AppGrouping.snapshot(of: readings)
    }

    private func readOwn() throws -> (measured: [ProcessReading], unreadable: [(Int32, String)]) {
        let pids = try listPIDs()
        let now = DispatchTime.now().uptimeNanoseconds
        let elapsed = previousTime == 0 ? 0 : now - previousTime

        var measured: [ProcessReading] = []
        var unreadable: [(Int32, String)] = []
        var currentCPU: [Int32: UInt64] = [:]
        measured.reserveCapacity(pids.count)
        currentCPU.reserveCapacity(pids.count)

        for pid in pids {
            let path = executablePath(of: pid)
            var usage = rusage_info_v4()
            let result = withUnsafeMutablePointer(to: &usage) { pointer in
                pointer.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
                    proc_pid_rusage(pid, RUSAGE_INFO_V4, $0)
                }
            }
            guard result == 0 else {
                unreadable.append((pid, path))
                continue
            }
            let cpuNs = toNanoseconds(usage.ri_user_time &+ usage.ri_system_time)
            currentCPU[pid] = cpuNs
            let percent = previousCPU[pid].map {
                ProcessMath.cpuPercent(previousNs: $0, currentNs: cpuNs, elapsedNs: elapsed)
            } ?? 0
            measured.append(ProcessReading(
                pid: pid, path: path, cpuPercent: percent, memoryBytes: usage.ri_phys_footprint
            ))
        }

        previousCPU = currentCPU
        previousTime = now
        return (measured, unreadable)
    }

    private func listPIDs() throws -> [Int32] {
        let expected = proc_listallpids(nil, 0)
        guard expected > 0 else { throw SamplerError.processList(errno: errno) }
        var pids = [Int32](repeating: 0, count: Int(expected) + Self.pidListSlack)
        let filled = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<Int32>.stride))
        guard filled > 0 else { throw SamplerError.processList(errno: errno) }
        return Array(pids.prefix(Int(filled)))
    }

    private func executablePath(of pid: Int32) -> String {
        if proc_pidpath(pid, &pathBuffer, UInt32(pathBuffer.count)) > 0 {
            return String(cString: pathBuffer)
        }
        var name = [CChar](repeating: 0, count: Self.nameBufferSize)
        if proc_name(pid, &name, UInt32(name.count)) > 0 {
            return String(cString: name)
        }
        return ""
    }

    private func toNanoseconds(_ machTime: UInt64) -> UInt64 {
        guard timebase.denom != 0, timebase.numer != timebase.denom else { return machTime }
        return machTime / UInt64(timebase.denom) * UInt64(timebase.numer)
            + machTime % UInt64(timebase.denom) * UInt64(timebase.numer) / UInt64(timebase.denom)
    }

    private func runPS() throws -> [Int32: PSEntry] {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: Self.psPath)
        process.arguments = Self.psArguments
        // Fixed locale keeps the decimal separator a dot.
        process.environment = ["LC_ALL": "C"]
        let output = Pipe()
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        try process.run()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            throw SamplerError.psFailed(status: process.terminationStatus)
        }
        guard let text = String(data: data, encoding: .utf8) else {
            throw SamplerError.psUnreadable
        }
        return PSOutput.parse(text)
    }
}
