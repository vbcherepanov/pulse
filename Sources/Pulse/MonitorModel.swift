import Foundation
import os
import PulseCore
import ServiceManagement

enum SortKey: String, CaseIterable, Identifiable {
    case cpu
    case memory

    var id: String { rawValue }

    var title: String {
        switch self {
        case .cpu: return "CPU"
        case .memory: return "Memory"
        }
    }
}

@MainActor
final class MonitorModel: ObservableObject {
    @Published private(set) var system: SystemInfo?
    @Published private(set) var processes: ProcessInfoSnapshot?
    @Published private(set) var problem: String?
    @Published private(set) var launchAtLogin: Bool
    @Published private(set) var keepAwake: KeepAwakeState = .off
    @Published private(set) var allowDisplaySleep = false
    /// Hottest CPU core in degrees Celsius, refreshed while the panel is open.
    @Published private(set) var temperature: Double?
    /// False on Macs that give no CPU temperature reading.
    @Published private(set) var temperatureAvailable = false
    @Published private(set) var temperatureInMenuBar: Bool
    @Published var sort: SortKey = .cpu
    @Published var pinned = false

    /// Total CPU load 0...1, the temperature text when it goes into the menu bar, and whether
    /// keep-awake is on; called for every reading, panel open or not.
    var onLabelChange: ((_ cpu: Double, _ temperature: String?, _ awake: Bool) -> Void)?

    private let log = Logger(subsystem: Bundle.main.bundleIdentifier ?? "Pulse", category: "monitor")
    private let keepAwakeController = KeepAwakeController()
    private var engine: SamplingEngine?
    private var panelVisible = false
    private var lastCPU = 0.0
    private var lastTemperature: Double?
    private let defaults = UserDefaults.standard
    /// Set once the app has put itself into login items, so that a later "off" by the user stays off.
    private static let loginConfiguredKey = "launchAtLogin.configured"
    private static let temperatureInMenuBarKey = "menuBar.showTemperature"

    /// Celsius or Fahrenheit as chosen in System Settings.
    var temperatureScale: TemperatureScale {
        UnitTemperature(forLocale: .current) == .fahrenheit ? .fahrenheit : .celsius
    }

    init() {
        temperatureInMenuBar = defaults.bool(forKey: Self.temperatureInMenuBarKey)
        launchAtLogin = SMAppService.mainApp.status == .enabled
    }

    func start() {
        keepAwakeController.onExpire = { [weak self] in self?.syncKeepAwake() }
        do {
            try keepAwakeController.restore()
        } catch {
            report("Could not keep the Mac awake", error)
        }
        allowDisplaySleep = keepAwakeController.allowDisplaySleep
        syncKeepAwake()
        if !defaults.bool(forKey: Self.loginConfiguredKey) {
            setLaunchAtLogin(true)
            defaults.set(launchAtLogin, forKey: Self.loginConfiguredKey)
        }
        engine = SamplingEngine { [weak self] result in
            MainActor.assumeIsolated { self?.receive(result) }
        }
    }

    func setPanelVisible(_ visible: Bool) {
        guard panelVisible != visible else { return }
        panelVisible = visible
        if visible {
            processes = nil
            temperature = lastTemperature
            launchAtLogin = SMAppService.mainApp.status == .enabled
        }
        engine?.setDetailed(visible)
    }

    func selectKeepAwake(_ choice: KeepAwakeChoice) {
        do {
            try keepAwakeController.select(choice)
            problem = nil
        } catch {
            report("Could not keep the Mac awake", error)
        }
        syncKeepAwake()
    }

    func setAllowDisplaySleep(_ allowed: Bool) {
        do {
            try keepAwakeController.setAllowDisplaySleep(allowed)
            problem = nil
        } catch {
            report("Could not keep the Mac awake", error)
        }
        allowDisplaySleep = keepAwakeController.allowDisplaySleep
        syncKeepAwake()
    }

    func setTemperatureInMenuBar(_ shown: Bool) {
        temperatureInMenuBar = shown
        defaults.set(shown, forKey: Self.temperatureInMenuBarKey)
        updateLabel()
    }

    func setLaunchAtLogin(_ enabled: Bool) {
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            problem = nil
        } catch {
            report("Could not change launch at login", error)
        }
        launchAtLogin = SMAppService.mainApp.status == .enabled
    }

    private func syncKeepAwake() {
        keepAwake = keepAwakeController.state
        updateLabel()
    }

    private func updateLabel() {
        let shownTemperature = temperatureInMenuBar ? lastTemperature : nil
        let text = shownTemperature.map {
            Formatting.temperature(celsius: $0, scale: temperatureScale, compact: true)
        }
        onLabelChange?(lastCPU, text, keepAwake.mode.isActive(at: Date()))
    }

    private func receive(_ result: Result<SamplingEngine.Output, Error>) {
        switch result {
        case .success(let output):
            lastCPU = output.system.totalCPU
            lastTemperature = output.temperature
            if output.temperature != nil, !temperatureAvailable {
                temperatureAvailable = true
            }
            updateLabel()
            guard panelVisible else { return }
            system = output.system
            temperature = output.temperature
            if let snapshot = output.processes {
                processes = snapshot
            }
        case .failure(let error):
            report("Could not read system load", error)
        }
    }

    private func report(_ message: String, _ error: Error) {
        log.error("\(message, privacy: .public): \(String(describing: error), privacy: .public)")
        problem = "\(message): \(error.localizedDescription)"
    }
}
