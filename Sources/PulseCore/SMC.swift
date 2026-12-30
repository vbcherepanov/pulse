import Foundation
import IOKit

/// One value as the System Management Controller returns it: a four-character type and raw bytes.
public struct SMCValue: Equatable {
    public var type: String
    public var bytes: [UInt8]

    public init(type: String, bytes: [UInt8]) {
        self.type = type
        self.bytes = bytes
    }

    /// Temperature in degrees Celsius, or nil when the value is not a temperature format.
    public var celsius: Double? {
        switch type {
        case "flt ":
            guard bytes.count == MemoryLayout<Float32>.size else { return nil }
            let bits = bytes.reversed().reduce(UInt32(0)) { $0 << 8 | UInt32($1) }
            let value = Double(Float32(bitPattern: bits))
            return value.isFinite ? value : nil
        case "sp78":
            // Signed fixed point, big-endian: 8 integer bits, 8 fraction bits.
            guard bytes.count == MemoryLayout<Int16>.size else { return nil }
            let raw = Int16(bitPattern: UInt16(bytes[0]) << 8 | UInt16(bytes[1]))
            return Double(raw) / 256
        default:
            return nil
        }
    }
}

/// Four ASCII characters packed the way the controller names its keys and types.
enum SMCCode {
    static let length = 4

    static func pack(_ text: String) -> UInt32? {
        let bytes = Array(text.utf8)
        guard bytes.count == length, bytes.allSatisfy({ $0 < 0x80 }) else { return nil }
        return bytes.reduce(UInt32(0)) { $0 << 8 | UInt32($1) }
    }

    static func unpack(_ code: UInt32) -> String {
        let bytes = (0..<length).map { UInt8(truncatingIfNeeded: code >> UInt32(8 * (length - 1 - $0))) }
        return String(decoding: bytes, as: UTF8.self)
    }
}

/// Read-only connection to the System Management Controller, where the Mac keeps its sensor
/// readings. Needs no extra privileges. Not thread-safe: use from one queue.
public final class SMCConnection {
    /// Byte offsets inside the 80-byte structure the AppleSMC driver takes and returns.
    private enum Layout {
        static let size = 80
        static let key = 0
        static let dataSize = 28
        static let dataType = 32
        static let result = 40
        static let command = 42
        static let index = 44
        static let data = 48
        static let dataCapacity = 32
    }

    private enum Command: UInt8 {
        case readBytes = 5
        case readKeyAtIndex = 8
        case readKeyInfo = 9
    }

    private static let serviceName = "AppleSMC"
    private static let callSelector: UInt32 = 2
    private static let resultSuccess: UInt8 = 0
    private static let resultKeyNotFound: UInt8 = 0x84
    private static let keyCountKey = "#KEY"

    private var connection: io_connect_t = 0

    public init() throws {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching(Self.serviceName))
        guard service != 0 else { throw SamplerError.sensorsUnavailable }
        defer { IOObjectRelease(service) }
        let result = IOServiceOpen(service, mach_task_self_, 0, &connection)
        guard result == kIOReturnSuccess else {
            throw SamplerError.kernelCall(name: "IOServiceOpen(\(Self.serviceName))", code: result)
        }
    }

    deinit {
        IOServiceClose(connection)
    }

    /// Value of `key`, or nil when this Mac has no such key.
    public func read(_ key: String) throws -> SMCValue? {
        guard let code = SMCCode.pack(key) else { throw SamplerError.sensorKey(key) }
        return try read(code: code)
    }

    /// Names of all keys the controller has.
    public func allKeys() throws -> [String] {
        guard let countValue = try read(Self.keyCountKey), countValue.bytes.count == MemoryLayout<UInt32>.size else {
            throw SamplerError.sensorKey(Self.keyCountKey)
        }
        let count = countValue.bytes.reduce(UInt32(0)) { $0 << 8 | UInt32($1) }
        var keys: [String] = []
        keys.reserveCapacity(Int(count))
        for index in 0..<count {
            var input = [UInt8](repeating: 0, count: Layout.size)
            Self.store(index, in: &input, at: Layout.index)
            input[Layout.command] = Command.readKeyAtIndex.rawValue
            let output = try call(input)
            guard output[Layout.result] == Self.resultSuccess else { continue }
            keys.append(SMCCode.unpack(Self.load(from: output, at: Layout.key)))
        }
        return keys
    }

    private func read(code: UInt32) throws -> SMCValue? {
        var infoInput = [UInt8](repeating: 0, count: Layout.size)
        Self.store(code, in: &infoInput, at: Layout.key)
        infoInput[Layout.command] = Command.readKeyInfo.rawValue
        let info = try call(infoInput)
        if info[Layout.result] == Self.resultKeyNotFound { return nil }
        guard info[Layout.result] == Self.resultSuccess else {
            throw SamplerError.sensorRead(key: SMCCode.unpack(code), result: info[Layout.result])
        }
        let dataSize = Self.load(from: info, at: Layout.dataSize)
        guard dataSize <= UInt32(Layout.dataCapacity) else {
            throw SamplerError.sensorKey(SMCCode.unpack(code))
        }

        var readInput = [UInt8](repeating: 0, count: Layout.size)
        Self.store(code, in: &readInput, at: Layout.key)
        Self.store(dataSize, in: &readInput, at: Layout.dataSize)
        readInput[Layout.command] = Command.readBytes.rawValue
        let output = try call(readInput)
        if output[Layout.result] == Self.resultKeyNotFound { return nil }
        guard output[Layout.result] == Self.resultSuccess else {
            throw SamplerError.sensorRead(key: SMCCode.unpack(code), result: output[Layout.result])
        }
        return SMCValue(
            type: SMCCode.unpack(Self.load(from: info, at: Layout.dataType)),
            bytes: Array(output[Layout.data..<Layout.data + Int(dataSize)])
        )
    }

    private func call(_ input: [UInt8]) throws -> [UInt8] {
        var output = [UInt8](repeating: 0, count: Layout.size)
        var outputSize = Layout.size
        let result = IOConnectCallStructMethod(
            connection, Self.callSelector, input, Layout.size, &output, &outputSize
        )
        guard result == kIOReturnSuccess else {
            throw SamplerError.kernelCall(name: "IOConnectCallStructMethod(\(Self.serviceName))", code: result)
        }
        return output
    }

    /// Integer fields of the structure are in the byte order of the machine.
    private static func store(_ value: UInt32, in buffer: inout [UInt8], at offset: Int) {
        withUnsafeBytes(of: value) { source in
            for index in 0..<source.count { buffer[offset + index] = source[index] }
        }
    }

    private static func load(from buffer: [UInt8], at offset: Int) -> UInt32 {
        buffer.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: offset, as: UInt32.self) }
    }
}
