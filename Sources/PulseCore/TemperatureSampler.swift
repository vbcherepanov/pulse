import Darwin
import Foundation

/// Which controller keys hold CPU core temperatures. Apple does not document them and they
/// change with every chip generation, so known generations are listed and anything else
/// falls back to a rule on the key name.
public enum CPUSensors {
    /// Readings outside this range come from sensors that are absent or switched off.
    public static let validCelsius: ClosedRange<Double> = 10...130

    private static let keysByGeneration: [String: [String]] = [
        "M1": ["Tp09", "Tp0T", "Tp01", "Tp05", "Tp0D", "Tp0H", "Tp0L", "Tp0P", "Tp0X", "Tp0b"],
        "M2": ["Tp1h", "Tp1t", "Tp1p", "Tp1l", "Tp01", "Tp05", "Tp09", "Tp0D", "Tp0X", "Tp0b", "Tp0f", "Tp0j"],
        "M3": [
            "Te05", "Te0L", "Te0P", "Te0S", "Tf04", "Tf09", "Tf0A", "Tf0B", "Tf0D", "Tf0E",
            "Tf44", "Tf49", "Tf4A", "Tf4B", "Tf4D", "Tf4E",
        ],
        "M4": ["Te05", "Te0S", "Te09", "Te0H", "Tp01", "Tp05", "Tp09", "Tp0D", "Tp0V", "Tp0Y", "Tp0b", "Tp0e"],
        "M5": [
            "Tp00", "Tp04", "Tp08", "Tp0C", "Tp0G", "Tp0K", "Tp0O", "Tp0R", "Tp0U", "Tp0X",
            "Tp0a", "Tp0d", "Tp0g", "Tp0j", "Tp0m", "Tp0p", "Tp0u", "Tp0y",
        ],
        "M6": [
            "Tp0j", "Tp0g", "Tp09", "Tp07", "Tp0m", "Tp0L", "Tp0I", "Tp0d", "Tp0E", "Tp0G",
            "Tp0b", "Tp05", "Te07", "Te08", "Te09", "Te0c", "Te0h", "Te0i",
        ],
        "A18": ["Te05", "Te0S", "Tp05", "Tp0D"],
    ]

    private static let appleBrandPrefix = "Apple "
    private static let appleCorePrefixes = ["Tp", "Te"]
    /// Efficiency cores carry this prefix on every Apple chip that has such keys.
    private static let appleEfficiencyPrefix = "Te"
    private static let intelPrefix = "TC"
    private static let intelDieSuffixes: Set<Character> = ["C", "c", "D", "E", "F"]
    private static let intelGraphicsKey = "TCGC"

    /// "Apple M2 Max" gives "M2", "Apple A18 Pro" gives "A18"; nil for Intel processors.
    public static func generation(chip: String) -> String? {
        guard chip.hasPrefix(appleBrandPrefix) else { return nil }
        let model = chip.dropFirst(appleBrandPrefix.count).prefix { !$0.isWhitespace }
        return model.isEmpty ? nil : String(model)
    }

    /// Core temperature keys of a known chip generation, nil when the generation is not listed.
    public static func knownKeys(chip: String) -> [String]? {
        generation(chip: chip).flatMap { keysByGeneration[$0] }
    }

    /// Which of the controller's keys to read on this chip. A listed generation gives its listed
    /// keys plus every efficiency core key: the lists miss those on some chip variants, and they
    /// are the only sensors left on while the performance cores are powered down. Chips that are
    /// not listed fall back to a rule on the key name.
    public static func keys(among available: [String], chip: String) -> [String] {
        guard let known = knownKeys(chip: chip) else {
            return available.filter { looksLikeCPUKey($0, chip: chip) }
        }
        let listed = Set(known)
        return available.filter { listed.contains($0) || $0.hasPrefix(appleEfficiencyPrefix) }
    }

    /// Rule for chips that are not listed: core sensors on Apple silicon, die and core sensors on Intel.
    public static func looksLikeCPUKey(_ key: String, chip: String) -> Bool {
        if chip.hasPrefix(appleBrandPrefix) {
            return appleCorePrefixes.contains { key.hasPrefix($0) }
        }
        guard key.hasPrefix(intelPrefix), key != intelGraphicsKey, let last = key.last else { return false }
        return intelDieSuffixes.contains(last)
    }

    /// The hottest reading among the working sensors, nil when none of them works.
    public static func hottest(_ readings: [Double]) -> Double? {
        readings.filter { validCelsius.contains($0) }.max()
    }
}

/// Keeps the last working reading for a short time. Sensors of cores that are powered down
/// report nothing for a few seconds; without this the value would flicker in and out.
public struct HeldReading: Equatable {
    public static let holdInterval: TimeInterval = 15

    private var value: Double?
    private var takenAt: Date?

    public init() {}

    /// Feeds one reading, nil when the sensors gave nothing, and returns what to show.
    public mutating func update(_ reading: Double?, at now: Date) -> Double? {
        if let reading {
            value = reading
            takenAt = now
            return reading
        }
        guard let value, let takenAt, now.timeIntervalSince(takenAt) <= Self.holdInterval else {
            self.value = nil
            self.takenAt = nil
            return nil
        }
        return value
    }
}

/// Reads the temperature of the hottest CPU core. Not thread-safe: use from one queue.
public final class TemperatureSampler {
    private let controller: SMCConnection
    private let keys: [String]
    private var held = HeldReading()

    /// Throws `sensorsUnavailable` when the Mac has no sensor controller or no CPU temperature
    /// sensor, and other errors when the controller could not be asked.
    public init() throws {
        let chip = try Self.chipName()
        let controller = try SMCConnection()
        let keys = CPUSensors.keys(among: try controller.allKeys(), chip: chip).filter { key in
            // A key that cannot be read, or holds something other than a temperature, is left out.
            (try? controller.read(key))??.celsius != nil
        }
        self.controller = controller
        self.keys = keys
        guard !keys.isEmpty else { throw SamplerError.sensorsUnavailable }
    }

    /// Degrees Celsius, nil while no sensor reports a plausible value. Sensors that fail to
    /// read are skipped; the call throws only when none of them could be read.
    public func sample(at now: Date = Date()) throws -> Double? {
        var readings: [Double] = []
        var firstError: Error?
        for key in keys {
            do {
                if let celsius = try controller.read(key)?.celsius {
                    readings.append(celsius)
                }
            } catch {
                firstError = firstError ?? error
            }
        }
        if readings.isEmpty, let firstError { throw firstError }
        return held.update(CPUSensors.hottest(readings), at: now)
    }

    private static func chipName() throws -> String {
        let name = "machdep.cpu.brand_string"
        var size = 0
        guard sysctlbyname(name, nil, &size, nil, 0) == 0, size > 0 else {
            throw SamplerError.kernelCall(name: name, code: errno)
        }
        var buffer = [CChar](repeating: 0, count: size)
        guard sysctlbyname(name, &buffer, &size, nil, 0) == 0 else {
            throw SamplerError.kernelCall(name: name, code: errno)
        }
        return String(cString: buffer)
    }
}
