import AppKit
import Carbon.HIToolbox
import TimebarCore

extension KeyModifiers {
    init(nsFlags: NSEvent.ModifierFlags) {
        let flags = nsFlags.intersection(.deviceIndependentFlagsMask)
        var result: KeyModifiers = []
        if flags.contains(.command) { result.insert(.command) }
        if flags.contains(.option) { result.insert(.option) }
        if flags.contains(.control) { result.insert(.control) }
        if flags.contains(.shift) { result.insert(.shift) }
        self = result
    }

    var carbonFlags: UInt32 {
        var flags: UInt32 = 0
        if contains(.command) { flags |= UInt32(cmdKey) }
        if contains(.option) { flags |= UInt32(optionKey) }
        if contains(.control) { flags |= UInt32(controlKey) }
        if contains(.shift) { flags |= UInt32(shiftKey) }
        return flags
    }

    var spokenDescription: String {
        var parts: [String] = []
        if contains(.control) { parts.append("Control") }
        if contains(.option) { parts.append("Option") }
        if contains(.shift) { parts.append("Shift") }
        if contains(.command) { parts.append("Command") }
        return parts.joined(separator: " ")
    }
}

@MainActor
enum KeyLabelFormatter {
    static func string(for combination: KeyCombination) -> String {
        "\(combination.modifiers.symbolString)\(keyLabel(for: combination))"
    }

    static func spoken(for combination: KeyCombination) -> String {
        let modifiers = combination.modifiers.spokenDescription
        let key = keyLabel(for: combination)
        return modifiers.isEmpty ? key : "\(modifiers) \(key)"
    }

    private static func keyLabel(for combination: KeyCombination) -> String {
        if let special = combination.specialKeyLabel {
            return special
        }
        if let translated = translateKeyCode(combination.keyCode), !translated.isEmpty {
            return translated
        }
        return "Key \(combination.keyCode)"
    }

    private static func translateKeyCode(_ keyCode: UInt32) -> String? {
        guard let layoutData = currentKeyboardLayoutData(),
              let bytePtr = CFDataGetBytePtr(layoutData) else {
            return nil
        }

        var deadKeyState: UInt32 = 0
        var chars = [UniChar](repeating: 0, count: 4)
        var actualLength = 0

        let status = bytePtr.withMemoryRebound(to: UCKeyboardLayout.self, capacity: 1) { keyboardLayout in
            UCKeyTranslate(
                keyboardLayout,
                UInt16(keyCode),
                UInt16(kUCKeyActionDisplay),
                0,
                UInt32(LMGetKbdType()),
                OptionBits(kUCKeyTranslateNoDeadKeysMask),
                &deadKeyState,
                chars.count,
                &actualLength,
                &chars
            )
        }

        guard status == noErr, actualLength > 0 else { return nil }
        let raw = String(utf16CodeUnits: chars, count: actualLength)
            .trimmingCharacters(in: .controlCharacters)
        guard !raw.isEmpty else { return nil }
        return raw.uppercased()
    }

    private static func currentKeyboardLayoutData() -> CFData? {
        if let source = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue(),
           let rawPtr = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) {
            return Unmanaged<CFData>.fromOpaque(rawPtr).takeUnretainedValue()
        }
        if let source = TISCopyCurrentASCIICapableKeyboardLayoutInputSource()?.takeRetainedValue(),
           let rawPtr = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) {
            return Unmanaged<CFData>.fromOpaque(rawPtr).takeUnretainedValue()
        }
        return nil
    }
}

/// Registers system-wide keyboard shortcuts via Carbon's RegisterEventHotKey API,
/// which requires no Accessibility or Input Monitoring permissions and consumes keystrokes cleanly.
@MainActor
final class HotKeyManager {
    private nonisolated static let signature: OSType = 0x54424152 // "TBAR"

    var onTrigger: ((ShortcutAction) -> Void)?
    private var eventHandler: EventHandlerRef?
    private var registrations: [ShortcutAction: EventHotKeyRef] = [:]
    private var currentSettings = ShortcutSettings()
    private var suspended = false

    init() {
        installHandler()
    }

    func apply(_ settings: ShortcutSettings) {
        currentSettings = settings
        if !suspended {
            registerAll()
        }
    }

    func suspend() {
        guard !suspended else { return }
        suspended = true
        unregisterAll()
    }

    func resume() {
        guard suspended else { return }
        suspended = false
        registerAll()
    }

    func invalidate() {
        unregisterAll()
        if let eventHandler {
            RemoveEventHandler(eventHandler)
            self.eventHandler = nil
        }
        onTrigger = nil
    }

    private func installHandler() {
        var eventSpec = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )
        let callback: EventHandlerUPP = { _, event, userData in
            guard let event, let userData else { return OSStatus(eventNotHandledErr) }
            var hotKeyID = EventHotKeyID()
            let status = GetEventParameter(
                event,
                EventParamName(kEventParamDirectObject),
                EventParamType(typeEventHotKeyID),
                nil,
                MemoryLayout<EventHotKeyID>.size,
                nil,
                &hotKeyID
            )
            guard status == noErr, hotKeyID.signature == HotKeyManager.signature else {
                return OSStatus(eventNotHandledErr)
            }
            let manager = Unmanaged<HotKeyManager>.fromOpaque(userData).takeUnretainedValue()
            let id = hotKeyID.id
            MainActor.assumeIsolated {
                manager.handleHotKey(id: id)
            }
            return noErr
        }

        InstallEventHandler(
            GetApplicationEventTarget(),
            callback,
            1,
            &eventSpec,
            Unmanaged.passUnretained(self).toOpaque(),
            &eventHandler
        )
    }

    private func registerAll() {
        unregisterAll()
        for action in ShortcutAction.allCases {
            guard let combo = currentSettings[action], combo.isValid else { continue }
            let hotKeyID = EventHotKeyID(signature: Self.signature, id: action.hotKeyID)
            var ref: EventHotKeyRef?
            let status = RegisterEventHotKey(
                combo.keyCode,
                combo.modifiers.carbonFlags,
                hotKeyID,
                GetApplicationEventTarget(),
                0,
                &ref
            )
            if status == noErr, let ref {
                registrations[action] = ref
            }
        }
    }

    private func unregisterAll() {
        for ref in registrations.values {
            UnregisterEventHotKey(ref)
        }
        registrations.removeAll()
    }

    private func handleHotKey(id: UInt32) {
        guard !suspended, let action = ShortcutAction(hotKeyID: id) else { return }
        onTrigger?(action)
    }
}
