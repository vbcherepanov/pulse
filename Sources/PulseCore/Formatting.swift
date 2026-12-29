import Foundation

public enum Formatting {
    private static let bytesPerMegabyte = 1024.0 * 1024.0
    private static let bytesPerGigabyte = 1024.0 * 1024.0 * 1024.0
    private static let secondsPerDay = 86_400

    public static func bytes(_ value: UInt64) -> String {
        let number = Double(value)
        if number >= bytesPerGigabyte {
            return String(format: "%.1f GB", number / bytesPerGigabyte)
        }
        return String(format: "%.0f MB", number / bytesPerMegabyte)
    }

    public static func gigabytes(_ value: UInt64) -> String {
        String(format: "%.1f", Double(value) / bytesPerGigabyte)
    }

    /// Fraction 0...1 as whole percent.
    public static func percent(_ fraction: Double) -> String {
        "\(Int((max(0, min(1, fraction)) * 100).rounded()))%"
    }

    public static func uptime(_ interval: TimeInterval) -> String {
        let total = Int(max(0, interval))
        let days = total / secondsPerDay
        let rest = total % secondsPerDay
        let clock = String(format: "%02d:%02d:%02d", rest / 3600, rest % 3600 / 60, rest % 60)
        return days > 0 ? "\(days)d \(clock)" : clock
    }

    public static func loadAverage(_ values: [Double]) -> String {
        values.map { String(format: "%.2f", $0) }.joined(separator: "  ")
    }
}
