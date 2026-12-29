import Foundation
import IOKit.pwr_mgt
import PulseCore

enum KeepAwakeError: Error {
    case assertionRefused(type: String, code: IOReturn)
}

/// Holds the power assertions that stop the Mac, and optionally its display, from going to sleep on idle.
/// The system drops them by itself if the app quits.
@MainActor
final class KeepAwakeController {
    /// Shown by `pmset -g assertions`, which drops non-ASCII names.
    private static let reason = "Pulse keep awake" as CFString
    private static let choiceKey = "keepAwake.choice"
    private static let deadlineKey = "keepAwake.deadline"
    private static let allowDisplaySleepKey = "keepAwake.allowDisplaySleep"

    private let defaults: UserDefaults
    private var assertions: [IOPMAssertionID] = []
    private var expiry: Timer?
    private(set) var state: KeepAwakeState = .off
    private(set) var allowDisplaySleep: Bool
    /// Called when a timed mode runs out.
    var onExpire: (() -> Void)?

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        allowDisplaySleep = defaults.bool(forKey: Self.allowDisplaySleepKey)
    }

    /// Brings back the mode that was active before the app was closed.
    func restore() throws {
        let saved = KeepAwakeState.restore(
            choiceRaw: defaults.integer(forKey: Self.choiceKey),
            deadline: defaults.double(forKey: Self.deadlineKey),
            now: Date()
        )
        try apply(saved)
    }

    func select(_ choice: KeepAwakeChoice) throws {
        try apply(KeepAwakeState(choice: choice, from: Date()))
    }

    /// Takes effect at once; the timer and the deadline stay as they are.
    func setAllowDisplaySleep(_ allowed: Bool) throws {
        guard allowed != allowDisplaySleep else { return }
        allowDisplaySleep = allowed
        defaults.set(allowed, forKey: Self.allowDisplaySleepKey)
        guard !assertions.isEmpty else { return }
        release()
        do {
            try setHeld(true)
        } catch {
            release()
            expiry?.invalidate()
            expiry = nil
            store(.off)
            throw error
        }
    }

    private func apply(_ newState: KeepAwakeState) throws {
        expiry?.invalidate()
        expiry = nil
        do {
            try setHeld(newState.mode.isActive(at: Date()))
        } catch {
            release()
            store(.off)
            throw error
        }
        store(newState)
        if case .until(let deadline) = newState.mode {
            let timer = Timer(fire: deadline, interval: 0, repeats: false) { [weak self] _ in
                MainActor.assumeIsolated { self?.expire() }
            }
            RunLoop.main.add(timer, forMode: .common)
            expiry = timer
        }
    }

    private func expire() {
        expiry = nil
        release()
        store(.off)
        onExpire?()
    }

    private func store(_ newState: KeepAwakeState) {
        state = newState
        defaults.set(newState.choice.rawValue, forKey: Self.choiceKey)
        defaults.set(newState.storedDeadline, forKey: Self.deadlineKey)
    }

    private func setHeld(_ held: Bool) throws {
        guard held else {
            release()
            return
        }
        guard assertions.isEmpty else { return }
        for kind in KeepAwakeAssertion.required(allowDisplaySleep: allowDisplaySleep) {
            let type = Self.iokitType(for: kind)
            var id = IOPMAssertionID(0)
            let result = IOPMAssertionCreateWithName(
                type as CFString, IOPMAssertionLevel(kIOPMAssertionLevelOn), Self.reason, &id
            )
            guard result == kIOReturnSuccess else {
                throw KeepAwakeError.assertionRefused(type: type, code: result)
            }
            assertions.append(id)
        }
    }

    private static func iokitType(for kind: KeepAwakeAssertion) -> String {
        switch kind {
        case .systemSleep: return kIOPMAssertionTypePreventUserIdleSystemSleep
        case .displaySleep: return kIOPMAssertionTypePreventUserIdleDisplaySleep
        }
    }

    private func release() {
        for id in assertions {
            IOPMAssertionRelease(id)
        }
        assertions.removeAll()
    }
}
