import Darwin
import Foundation

/// Reads per-core load, memory, swap, load average and uptime. Not thread-safe: use from one queue.
public final class SystemSampler {
    private let host: mach_port_t
    private var previousTicks: [CoreTicks] = []

    public init() {
        host = mach_host_self()
    }

    deinit {
        mach_port_deallocate(mach_task_self_, host)
    }

    public func sample() throws -> SystemInfo {
        let ticks = try readTicks()
        let cores: [CoreLoad]
        if previousTicks.count == ticks.count {
            cores = zip(previousTicks, ticks).map { CoreLoad.between($0, $1) }
        } else {
            cores = Array(repeating: .idle, count: ticks.count)
        }
        previousTicks = ticks
        return SystemInfo(
            cores: cores,
            memory: try readMemory(),
            loadAverage: readLoadAverage(),
            uptime: try readUptime()
        )
    }

    private func readTicks() throws -> [CoreTicks] {
        var coreCount: natural_t = 0
        var info: processor_info_array_t?
        var infoCount: mach_msg_type_number_t = 0
        let result = host_processor_info(host, PROCESSOR_CPU_LOAD_INFO, &coreCount, &info, &infoCount)
        guard result == KERN_SUCCESS, let info else {
            throw SamplerError.kernelCall(name: "host_processor_info", code: result)
        }
        defer {
            let size = vm_size_t(Int(infoCount) * MemoryLayout<integer_t>.stride)
            vm_deallocate(mach_task_self_, vm_address_t(bitPattern: info), size)
        }
        let stride = Int(CPU_STATE_MAX)
        return (0..<Int(coreCount)).map { core in
            let base = core * stride
            return CoreTicks(
                user: UInt32(bitPattern: info[base + Int(CPU_STATE_USER)]),
                system: UInt32(bitPattern: info[base + Int(CPU_STATE_SYSTEM)]),
                idle: UInt32(bitPattern: info[base + Int(CPU_STATE_IDLE)]),
                nice: UInt32(bitPattern: info[base + Int(CPU_STATE_NICE)])
            )
        }
    }

    private func readMemory() throws -> MemoryInfo {
        var stats = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.stride / MemoryLayout<integer_t>.stride)
        let result = withUnsafeMutablePointer(to: &stats) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(host, HOST_VM_INFO64, $0, &count)
            }
        }
        guard result == KERN_SUCCESS else {
            throw SamplerError.kernelCall(name: "host_statistics64", code: result)
        }
        var pageSize: vm_size_t = 0
        let pageResult = host_page_size(host, &pageSize)
        guard pageResult == KERN_SUCCESS else {
            throw SamplerError.kernelCall(name: "host_page_size", code: pageResult)
        }

        // Same sum Activity Monitor shows as "Memory Used": app memory + wired + compressed.
        let appPages = UInt64(stats.internal_page_count) &- UInt64(stats.purgeable_count)
        let usedPages = appPages + UInt64(stats.wire_count) + UInt64(stats.compressor_page_count)

        var swap = xsw_usage()
        var swapSize = MemoryLayout<xsw_usage>.size
        guard sysctlbyname("vm.swapusage", &swap, &swapSize, nil, 0) == 0 else {
            throw SamplerError.kernelCall(name: "vm.swapusage", code: errno)
        }

        return MemoryInfo(
            usedBytes: usedPages * UInt64(pageSize),
            totalBytes: ProcessInfo.processInfo.physicalMemory,
            swapUsedBytes: swap.xsu_used,
            swapTotalBytes: swap.xsu_total
        )
    }

    private func readLoadAverage() -> [Double] {
        var values = [Double](repeating: 0, count: 3)
        let read = getloadavg(&values, 3)
        return read == 3 ? values : []
    }

    private func readUptime() throws -> TimeInterval {
        var boot = timeval()
        var size = MemoryLayout<timeval>.size
        guard sysctlbyname("kern.boottime", &boot, &size, nil, 0) == 0 else {
            throw SamplerError.kernelCall(name: "kern.boottime", code: errno)
        }
        let bootTime = TimeInterval(boot.tv_sec) + TimeInterval(boot.tv_usec) / 1_000_000
        return max(0, Date().timeIntervalSince1970 - bootTime)
    }
}
