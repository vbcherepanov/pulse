import Foundation

/// Folds helper processes into the application they belong to.
public enum AppGrouping {
    public static let topCount = 5

    private static let bundleSuffix = ".app"

    public struct Identity: Equatable {
        public var id: String
        public var name: String
        public var iconPath: String
    }

    /// The outermost .app bundle in the path names the application; anything else is named by its executable.
    public static func identity(path: String, pid: Int32) -> Identity {
        guard !path.isEmpty else {
            let name = "pid \(pid)"
            return Identity(id: name, name: name, iconPath: "")
        }
        let parts = path.split(separator: "/", omittingEmptySubsequences: true)
        if let index = parts.firstIndex(where: { $0.hasSuffix(bundleSuffix) && $0.count > bundleSuffix.count }),
           index < parts.count - 1 {
            let bundlePath = "/" + parts[...index].joined(separator: "/")
            let name = String(parts[index].dropLast(bundleSuffix.count))
            return Identity(id: bundlePath, name: name, iconPath: bundlePath)
        }
        let name = parts.last.map(String.init) ?? path
        return Identity(id: path, name: name, iconPath: path)
    }

    public static func group(_ processes: [ProcessReading]) -> [AppLoad] {
        var byID: [String: AppLoad] = [:]
        for process in processes {
            let identity = identity(path: process.path, pid: process.pid)
            if var existing = byID[identity.id] {
                existing.cpuPercent += process.cpuPercent
                existing.memoryBytes += process.memoryBytes
                existing.processCount += 1
                byID[identity.id] = existing
            } else {
                byID[identity.id] = AppLoad(
                    id: identity.id,
                    name: identity.name,
                    iconPath: identity.iconPath,
                    cpuPercent: process.cpuPercent,
                    memoryBytes: process.memoryBytes,
                    processCount: 1
                )
            }
        }
        return Array(byID.values)
    }

    public static func snapshot(of processes: [ProcessReading]) -> ProcessInfoSnapshot {
        let apps = group(processes)
        let byCPU = apps.sorted { ($0.cpuPercent, $0.name) > ($1.cpuPercent, $1.name) }
        let byMemory = apps.sorted { ($0.memoryBytes, $0.name) > ($1.memoryBytes, $1.name) }
        return ProcessInfoSnapshot(
            processCount: processes.count,
            topByCPU: Array(byCPU.prefix(topCount)),
            topByMemory: Array(byMemory.prefix(topCount))
        )
    }
}
