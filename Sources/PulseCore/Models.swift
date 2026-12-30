import Foundation

public struct CoreTicks: Equatable {
    public var user: UInt32
    public var system: UInt32
    public var idle: UInt32
    public var nice: UInt32

    public init(user: UInt32, system: UInt32, idle: UInt32, nice: UInt32) {
        self.user = user
        self.system = system
        self.idle = idle
        self.nice = nice
    }
}

/// Fractions of one core in 0...1.
public struct CoreLoad: Equatable {
    public var user: Double
    public var system: Double

    public var total: Double { min(1, user + system) }

    public init(user: Double, system: Double) {
        self.user = user
        self.system = system
    }

    public static let idle = CoreLoad(user: 0, system: 0)

    /// Tick counters are 32-bit and wrap, so the difference is taken with wrapping arithmetic.
    public static func between(_ previous: CoreTicks, _ current: CoreTicks) -> CoreLoad {
        let user = Double(current.user &- previous.user) + Double(current.nice &- previous.nice)
        let system = Double(current.system &- previous.system)
        let idle = Double(current.idle &- previous.idle)
        let all = user + system + idle
        guard all > 0 else { return .idle }
        return CoreLoad(user: user / all, system: system / all)
    }

    public static func average(_ cores: [CoreLoad]) -> Double {
        guard !cores.isEmpty else { return 0 }
        return cores.reduce(0) { $0 + $1.total } / Double(cores.count)
    }
}

public struct MemoryInfo: Equatable {
    public var usedBytes: UInt64
    public var totalBytes: UInt64
    public var swapUsedBytes: UInt64
    public var swapTotalBytes: UInt64

    public var usedFraction: Double {
        totalBytes == 0 ? 0 : min(1, Double(usedBytes) / Double(totalBytes))
    }

    public init(usedBytes: UInt64, totalBytes: UInt64, swapUsedBytes: UInt64, swapTotalBytes: UInt64) {
        self.usedBytes = usedBytes
        self.totalBytes = totalBytes
        self.swapUsedBytes = swapUsedBytes
        self.swapTotalBytes = swapTotalBytes
    }
}

public struct SystemInfo: Equatable {
    public var cores: [CoreLoad]
    public var memory: MemoryInfo
    public var loadAverage: [Double]
    public var uptime: TimeInterval

    public var totalCPU: Double { CoreLoad.average(cores) }
}

/// One running process as read from the system.
public struct ProcessReading: Equatable {
    public var pid: Int32
    public var path: String
    /// Percent of one core; 100 means one core fully busy.
    public var cpuPercent: Double
    public var memoryBytes: UInt64

    public init(pid: Int32, path: String, cpuPercent: Double, memoryBytes: UInt64) {
        self.pid = pid
        self.path = path
        self.cpuPercent = cpuPercent
        self.memoryBytes = memoryBytes
    }
}

/// All processes of one application summed together.
public struct AppLoad: Equatable, Identifiable {
    public var id: String
    public var name: String
    /// Path to show an icon for: the .app bundle, or the executable itself.
    public var iconPath: String
    public var cpuPercent: Double
    public var memoryBytes: UInt64
    public var processCount: Int
}

public struct ProcessInfoSnapshot: Equatable {
    public var processCount: Int
    public var topByCPU: [AppLoad]
    public var topByMemory: [AppLoad]

    public static let empty = ProcessInfoSnapshot(processCount: 0, topByCPU: [], topByMemory: [])
}

public enum SamplerError: Error, Equatable {
    case kernelCall(name: String, code: Int32)
    case processList(errno: Int32)
    case psFailed(status: Int32)
    case psUnreadable
    /// The Mac has no sensor controller, or none of its CPU temperature sensors could be found.
    case sensorsUnavailable
    case sensorKey(String)
    case sensorRead(key: String, result: UInt8)
}

public enum TemperatureScale: Equatable {
    case celsius
    case fahrenheit
}
