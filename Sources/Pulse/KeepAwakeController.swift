import Foundation
import IOKit.pwr_mgt
import PulseCore

enum KeepAwakeError: Error {
    case assertionRefused(type: String, code: IOReturn)
}

/// Holds the power assertions that stop the Mac and its display from going to sleep on idle.
/// The system drops them by itself if the app quits.
@MainActor
final class KeepAwakeController {
    /// Shown by `pmset -g assertions`, which drops non-ASCII names.
    private static let reason = "Pulse keep awake" as CFString
    private static let assertionTypes = [
        kIOPMAssertionTypePreventUserIdleSystemSleep,
        kIOPMAssertionTypePreventUserIdleDisplaySleep,
    ]
    private static let choiceKey = "keepAwake.choice"
    private static let deadlineKey = "keepAwake.deadline"

    private let defaults: UserDefaults
    private var assertions: [IOPMAssertionID] = []
    private var expiry: Timer?
    private(set) var state: KeepAwakeState = .off
    /// Called when a timed mode runs out.
    var onExpire: (() -> Void)?

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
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
        for type in Self.assertionTypes {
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

    private func release() {
        for id in assertions {
            IOPMAssertionRelease(id)
        }
        assertions.removeAll()
    }
}
