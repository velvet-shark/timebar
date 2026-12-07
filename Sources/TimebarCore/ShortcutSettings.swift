import Foundation

public struct KeyModifiers: OptionSet, Codable, Hashable, Sendable {
    public let rawValue: UInt32

    public init(rawValue: UInt32) {
        self.rawValue = rawValue & Self.supportedMask
    }

    public static let command = Self(rawValue: 1 << 0)
    public static let option = Self(rawValue: 1 << 1)
    public static let control = Self(rawValue: 1 << 2)
    public static let shift = Self(rawValue: 1 << 3)

    private static let supportedMask: UInt32 = (1 << 0) | (1 << 1) | (1 << 2) | (1 << 3)

    public var hasPrimaryModifier: Bool {
        !intersection([.command, .option, .control]).isEmpty
    }

    /// Standard macOS menu order: Control, Option, Shift, Command.
    public var symbolString: String {
        var result = ""
        if contains(.control) { result.append("⌃") }
        if contains(.option) { result.append("⌥") }
        if contains(.shift) { result.append("⇧") }
        if contains(.command) { result.append("⌘") }
        return result
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let raw = try container.decode(UInt32.self)
        guard raw & ~Self.supportedMask == 0 else {
            throw DecodingError.dataCorruptedError(
                in: container,
                debugDescription: "Unsupported keyboard modifier bits"
            )
        }
        self.rawValue = raw
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }
}

public struct KeyCombination: Codable, Hashable, Sendable {
    public static let maximumKeyCode: UInt32 = 0x7F
    public static let deleteKeyCode: UInt32 = 0x33
    public static let escapeKeyCode: UInt32 = 0x35
    public static let forwardDeleteKeyCode: UInt32 = 0x75

    public static let functionKeyCodes: Set<UInt32> = [
        0x7A, // F1
        0x78, // F2
        0x63, // F3
        0x76, // F4
        0x60, // F5
        0x61, // F6
        0x62, // F7
        0x64, // F8
        0x65, // F9
        0x6D, // F10
        0x67, // F11
        0x6F, // F12
        0x69, // F13
        0x6B, // F14
        0x71, // F15
        0x6A, // F16
        0x40, // F17
        0x4F, // F18
        0x50, // F19
        0x5A, // F20
    ]

    private static let disallowedKeyCodes: Set<UInt32> = [
        0x36, // Right Command
        0x37, // Command
        0x38, // Shift
        0x39, // Caps Lock
        0x3A, // Option
        0x3B, // Control
        0x3C, // Right Shift
        0x3D, // Right Option
        0x3E, // Right Control
        0x3F, // Function
        0x48, // Volume Up
        0x49, // Volume Down
        0x4A, // Mute
    ]

    private static let specialKeyLabels: [UInt32: String] = [
        0x24: "↩",
        0x30: "⇥",
        0x31: "Space",
        0x33: "⌫",
        0x35: "⎋",
        0x40: "F17",
        0x47: "⌧",
        0x4C: "⌤",
        0x4F: "F18",
        0x50: "F19",
        0x5A: "F20",
        0x60: "F5",
        0x61: "F6",
        0x62: "F7",
        0x63: "F3",
        0x64: "F8",
        0x65: "F9",
        0x67: "F11",
        0x69: "F13",
        0x6A: "F16",
        0x6B: "F14",
        0x6D: "F10",
        0x6F: "F12",
        0x71: "F15",
        0x72: "Help",
        0x73: "↖",
        0x74: "⇞",
        0x75: "⌦",
        0x76: "F4",
        0x77: "↘",
        0x78: "F2",
        0x79: "⇟",
        0x7A: "F1",
        0x7B: "←",
        0x7C: "→",
        0x7D: "↓",
        0x7E: "↑",
    ]

    public var keyCode: UInt32
    public var modifiers: KeyModifiers

    public init(keyCode: UInt32, modifiers: KeyModifiers = []) {
        self.keyCode = keyCode
        self.modifiers = modifiers
    }

    public var isFunctionKey: Bool {
        Self.functionKeyCodes.contains(keyCode)
    }

    /// Function keys F1-F20 may be bound without modifiers; all other keys require Command, Option, or Control.
    public var isValid: Bool {
        guard keyCode <= Self.maximumKeyCode, !Self.disallowedKeyCodes.contains(keyCode) else {
            return false
        }
        if isFunctionKey {
            return true
        }
        return modifiers.hasPrimaryModifier
    }

    /// Layout-independent display label for function and navigation keys.
    public var specialKeyLabel: String? {
        Self.specialKeyLabels[keyCode]
    }
}

public enum ShortcutAction: String, CaseIterable, Codable, Hashable, Sendable {
    case togglePopover
    case restartTimer
    case pauseOrResume

    public var hotKeyID: UInt32 {
        switch self {
        case .togglePopover: return 1
        case .restartTimer: return 2
        case .pauseOrResume: return 3
        }
    }

    public var title: String {
        switch self {
        case .togglePopover: return "Open Timebar"
        case .restartTimer: return "Go again"
        case .pauseOrResume: return "Pause or resume"
        }
    }

    public init?(hotKeyID: UInt32) {
        guard let match = Self.allCases.first(where: { $0.hotKeyID == hotKeyID }) else { return nil }
        self = match
    }
}

public struct ShortcutSettings: Codable, Equatable, Sendable {
    public var togglePopover: KeyCombination?
    public var restartTimer: KeyCombination?
    public var pauseOrResume: KeyCombination?

    public init(
        togglePopover: KeyCombination? = nil,
        restartTimer: KeyCombination? = nil,
        pauseOrResume: KeyCombination? = nil
    ) {
        self.togglePopover = nil
        self.restartTimer = nil
        self.pauseOrResume = nil
        if let togglePopover { _ = set(togglePopover, for: .togglePopover) }
        if let restartTimer { _ = set(restartTimer, for: .restartTimer) }
        if let pauseOrResume { _ = set(pauseOrResume, for: .pauseOrResume) }
    }

    public subscript(action: ShortcutAction) -> KeyCombination? {
        get {
            switch action {
            case .togglePopover: return togglePopover
            case .restartTimer: return restartTimer
            case .pauseOrResume: return pauseOrResume
            }
        }
        set {
            switch action {
            case .togglePopover: togglePopover = newValue
            case .restartTimer: restartTimer = newValue
            case .pauseOrResume: pauseOrResume = newValue
            }
        }
    }

    /// Assigns a validated shortcut to an action and clears any duplicate on other actions.
    /// Returns false without changing state if a non-nil combination is invalid.
    @discardableResult
    public mutating func set(_ combination: KeyCombination?, for action: ShortcutAction) -> Bool {
        guard let combination else {
            self[action] = nil
            return true
        }
        guard combination.isValid else { return false }
        for other in ShortcutAction.allCases where other != action && self[other] == combination {
            self[other] = nil
        }
        self[action] = combination
        return true
    }

    public static func restored(from data: Data?) -> Self {
        guard let data, let decoded = try? JSONDecoder().decode(Self.self, from: data) else {
            return Self()
        }
        var sanitized = Self()
        for action in ShortcutAction.allCases {
            if let combo = decoded[action], combo.isValid {
                _ = sanitized.set(combo, for: action)
            }
        }
        return sanitized
    }
}
