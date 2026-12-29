import Foundation

/// What the user picks in the "keep awake" switch. Raw value is the duration in seconds.
public enum KeepAwakeChoice: Int, CaseIterable, Identifiable {
    case off = 0
    case halfHour = 1800
    case oneHour = 3600
    case twoHours = 7200
    case fourHours = 14_400
    case eightHours = 28_800
    case forever = -1

    public var id: Int { rawValue }

    public var title: String {
        switch self {
        case .off: return "Off"
        case .halfHour: return "30m"
        case .oneHour: return "1h"
        case .twoHours: return "2h"
        case .fourHours: return "4h"
        case .eightHours: return "8h"
        case .forever: return "∞"
        }
    }

    public func mode(from now: Date) -> KeepAwakeMode {
        switch self {
        case .off: return .off
        case .forever: return .forever
        case .halfHour, .oneHour, .twoHours, .fourHours, .eightHours:
            return .until(now.addingTimeInterval(TimeInterval(rawValue)))
        }
    }
}

public enum KeepAwakeMode: Equatable {
    case off
    case forever
    case until(Date)

    public func isActive(at now: Date) -> Bool {
        switch self {
        case .off: return false
        case .forever: return true
        case .until(let deadline): return deadline > now
        }
    }

    /// Time left for a timed mode; nil when off, expired or unlimited.
    public func remaining(at now: Date) -> TimeInterval? {
        guard case .until(let deadline) = self, deadline > now else { return nil }
        return deadline.timeIntervalSince(now)
    }
}

/// The kinds of power assertion Keep Awake can hold.
public enum KeepAwakeAssertion: Equatable {
    case systemSleep
    case displaySleep

    /// The assertions to hold while Keep Awake is on; the display one is dropped when the display may sleep.
    public static func required(allowDisplaySleep: Bool) -> [KeepAwakeAssertion] {
        allowDisplaySleep ? [.systemSleep] : [.systemSleep, .displaySleep]
    }
}

/// What survives a relaunch: the picked choice and, for timed choices, when it ends.
public struct KeepAwakeState: Equatable {
    public var choice: KeepAwakeChoice
    public var mode: KeepAwakeMode

    public static let off = KeepAwakeState(choice: .off, mode: .off)

    public init(choice: KeepAwakeChoice, mode: KeepAwakeMode) {
        self.choice = choice
        self.mode = mode
    }

    public init(choice: KeepAwakeChoice, from now: Date) {
        self.init(choice: choice, mode: choice.mode(from: now))
    }

    /// Rebuilds the state from stored values; a timed choice whose deadline passed comes back as off.
    public static func restore(choiceRaw: Int, deadline: TimeInterval, now: Date) -> KeepAwakeState {
        guard let choice = KeepAwakeChoice(rawValue: choiceRaw) else { return .off }
        switch choice {
        case .off: return .off
        case .forever: return KeepAwakeState(choice: .forever, mode: .forever)
        case .halfHour, .oneHour, .twoHours, .fourHours, .eightHours:
            let end = Date(timeIntervalSince1970: deadline)
            return end > now ? KeepAwakeState(choice: choice, mode: .until(end)) : .off
        }
    }

    public var storedDeadline: TimeInterval {
        if case .until(let deadline) = mode { return deadline.timeIntervalSince1970 }
        return 0
    }
}
