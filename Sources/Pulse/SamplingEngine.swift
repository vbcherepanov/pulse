import Foundation
import os
import PulseCore

/// Runs the samplers on a background queue. Between panel openings it reads only the
/// per-core load for the menu bar label; the process list is read while the panel is open.
final class SamplingEngine {
    struct Output {
        var system: SystemInfo
        var processes: ProcessInfoSnapshot?
        /// Hottest CPU core in degrees Celsius; nil when the Mac gives no reading.
        var temperature: Double?
    }

    private static let idleInterval: TimeInterval = 3
    private static let idleLeeway: DispatchTimeInterval = .milliseconds(1000)
    private static let detailedInterval: TimeInterval = 1.5
    private static let detailedLeeway: DispatchTimeInterval = .milliseconds(200)
    /// Delay before the first process reading, so that there is CPU time growth to measure.
    private static let primeDelay: TimeInterval = 0.7

    private let queue = DispatchQueue(label: "pulse.sampling", qos: .utility)
    private let timer: DispatchSourceTimer
    private let system = SystemSampler()
    private let processes = ProcessSampler()
    private let log = Logger(subsystem: Bundle.main.bundleIdentifier ?? "Pulse", category: "sampling")
    private var temperature: TemperatureSampler?
    /// Text of the last temperature failure, so that a failure repeating every tick is logged once.
    private var temperatureProblem: String?
    private var temperatureMissing = false
    private var temperatureRetryAt = Date.distantPast
    /// Pause before the sensor controller is opened again after a failure.
    private static let temperatureRetryInterval: TimeInterval = 60
    private var detailed = false
    private let handler: (Result<Output, Error>) -> Void

    /// `handler` is called on the main queue.
    init(handler: @escaping (Result<Output, Error>) -> Void) {
        self.handler = handler
        timer = DispatchSource.makeTimerSource(queue: queue)
        timer.setEventHandler { [weak self] in self?.tick() }
        timer.schedule(deadline: .now(), repeating: Self.idleInterval, leeway: Self.idleLeeway)
        timer.resume()
    }

    deinit {
        timer.cancel()
    }

    func setDetailed(_ enabled: Bool) {
        queue.async { [self] in
            guard detailed != enabled else { return }
            detailed = enabled
            processes.reset()
            if enabled {
                deliver {
                    try self.processes.prime()
                    return Output(
                        system: try self.system.sample(), processes: nil, temperature: self.readTemperature()
                    )
                }
                timer.schedule(
                    deadline: .now() + Self.primeDelay,
                    repeating: Self.detailedInterval,
                    leeway: Self.detailedLeeway
                )
            } else {
                timer.schedule(
                    deadline: .now() + Self.idleInterval,
                    repeating: Self.idleInterval,
                    leeway: Self.idleLeeway
                )
            }
        }
    }

    private func tick() {
        deliver {
            Output(
                system: try self.system.sample(),
                processes: self.detailed ? try self.processes.sample() : nil,
                temperature: self.readTemperature()
            )
        }
    }

    /// The temperature is an extra: a Mac without readable sensors still shows load and memory,
    /// so a failure here is logged and reported as "no reading" instead of failing the whole tick.
    private func readTemperature() -> Double? {
        guard !temperatureMissing, temperature != nil || Date() >= temperatureRetryAt else { return nil }
        do {
            let sampler = try temperature ?? TemperatureSampler()
            temperature = sampler
            let reading = try sampler.sample()
            temperatureProblem = nil
            return reading
        } catch {
            // Without sensors there is nothing to retry; any other failure gets a fresh connection later.
            if case SamplerError.sensorsUnavailable = error {
                temperatureMissing = true
            }
            temperature = nil
            temperatureRetryAt = Date().addingTimeInterval(Self.temperatureRetryInterval)
            let description = String(describing: error)
            if description != temperatureProblem {
                temperatureProblem = description
                log.error("Could not read CPU temperature: \(description, privacy: .public)")
            }
            return nil
        }
    }

    private func deliver(_ work: () throws -> Output) {
        let result = Result(catching: work)
        DispatchQueue.main.async { [handler] in handler(result) }
    }
}
