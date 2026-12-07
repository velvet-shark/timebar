import Foundation
import Testing
@testable import TimebarCore

@Test func functionKeysWorkBareAndWithModifiers() {
    #expect(KeyCombination.functionKeyCodes.count == 20)
    for code in KeyCombination.functionKeyCodes {
        let bare = KeyCombination(keyCode: code)
        let shifted = KeyCombination(keyCode: code, modifiers: .shift)
        let modified = KeyCombination(keyCode: code, modifiers: [.command, .option])
        #expect(bare.isFunctionKey)
        #expect(bare.isValid)
        #expect(shifted.isValid)
        #expect(modified.isValid)
        #expect(bare.specialKeyLabel?.hasPrefix("F") == true)
    }
    #expect(KeyCombination(keyCode: 0x6F).specialKeyLabel == "F12")
}

@Test func regularKeysRequireAPrimaryModifier() {
    let keyA: UInt32 = 0x00
    let space: UInt32 = 0x31

    #expect(!KeyCombination(keyCode: keyA).isValid)
    #expect(!KeyCombination(keyCode: keyA, modifiers: .shift).isValid)
    #expect(!KeyCombination(keyCode: space).isValid)
    #expect(!KeyCombination(keyCode: KeyCombination.escapeKeyCode).isValid)
    #expect(!KeyCombination(keyCode: KeyCombination.deleteKeyCode).isValid)
    #expect(!KeyCombination(keyCode: KeyCombination.forwardDeleteKeyCode).isValid)

    #expect(KeyCombination(keyCode: keyA, modifiers: .command).isValid)
    #expect(KeyCombination(keyCode: keyA, modifiers: .option).isValid)
    #expect(KeyCombination(keyCode: keyA, modifiers: .control).isValid)
    #expect(KeyCombination(keyCode: space, modifiers: [.option, .shift]).isValid)
}

@Test func disallowedAndOutOfRangeKeyCodesAreRejected() {
    let invalidCodes: [UInt32] = [0x36, 0x37, 0x38, 0x39, 0x3A, 0x3B, 0x3C, 0x3D, 0x3E, 0x3F, 0x48, 0x49, 0x4A, 0x80, 999]
    for code in invalidCodes {
        #expect(!KeyCombination(keyCode: code).isValid)
        #expect(!KeyCombination(keyCode: code, modifiers: [.command, .option]).isValid)
    }
}

@Test func modifierSymbolsFollowStandardMacOrder() {
    let all: KeyModifiers = [.command, .shift, .option, .control]
    #expect(all.symbolString == "⌃⌥⇧⌘")
    #expect(KeyModifiers([.command, .option]).symbolString == "⌥⌘")
    #expect(KeyModifiers().symbolString == "")
}

@Test func shortcutsDefaultToEmptyAndMoveDuplicatesCleanly() {
    var settings = ShortcutSettings()
    #expect(settings.togglePopover == nil)
    #expect(settings.restartTimer == nil)
    #expect(settings.pauseOrResume == nil)

    let f12 = KeyCombination(keyCode: 0x6F)
    let optT = KeyCombination(keyCode: 0x11, modifiers: [.control, .option])

    let setToggle = settings.set(f12, for: .togglePopover)
    let setRestart = settings.set(optT, for: .restartTimer)
    #expect(setToggle)
    #expect(setRestart)
    #expect(settings.togglePopover == f12)
    #expect(settings.restartTimer == optT)

    // Assigning F12 to another action clears it from togglePopover.
    let moved = settings.set(f12, for: .restartTimer)
    #expect(moved)
    #expect(settings.togglePopover == nil)
    #expect(settings.restartTimer == f12)

    // Invalid shortcut is ignored without altering existing bindings.
    let invalid = KeyCombination(keyCode: 0x00, modifiers: .shift)
    let rejected = settings.set(invalid, for: .restartTimer)
    #expect(!rejected)
    #expect(settings.restartTimer == f12)

    // Clearing removes the binding.
    let cleared = settings.set(nil, for: .restartTimer)
    #expect(cleared)
    #expect(settings.restartTimer == nil)
}

@Test func shortcutSettingsRoundTripAndRecoverFromCorruptData() throws {
    let f12 = KeyCombination(keyCode: 0x6F)
    let cmdOptR = KeyCombination(keyCode: 0x0F, modifiers: [.command, .option])
    let settings = ShortcutSettings(togglePopover: f12, restartTimer: cmdOptR, pauseOrResume: nil)

    let data = try JSONEncoder().encode(settings)
    #expect(ShortcutSettings.restored(from: data) == settings)

    #expect(ShortcutSettings.restored(from: nil) == ShortcutSettings())
    #expect(ShortcutSettings.restored(from: Data("broken".utf8)) == ShortcutSettings())

    // Unsupported modifier bits fail decoding and fall back safely.
    let badModifiers = Data(#"{"togglePopover":{"keyCode":111,"modifiers":999}}"#.utf8)
    #expect(ShortcutSettings.restored(from: badModifiers) == ShortcutSettings())

    // An invalid individual shortcut is dropped while valid ones survive.
    let mixedValidity = Data(#"{"togglePopover":{"keyCode":0,"modifiers":0},"restartTimer":{"keyCode":111,"modifiers":0}}"#.utf8)
    let restoredMixed = ShortcutSettings.restored(from: mixedValidity)
    #expect(restoredMixed.togglePopover == nil)
    #expect(restoredMixed.restartTimer == f12)

    // Hand-edited duplicates keep only one owner so Carbon registration stays conflict-free.
    let duplicateJSON = Data(#"{"togglePopover":{"keyCode":111,"modifiers":0},"restartTimer":{"keyCode":111,"modifiers":0}}"#.utf8)
    let restoredDupes = ShortcutSettings.restored(from: duplicateJSON)
    let owners = ShortcutAction.allCases.filter { restoredDupes[$0] == f12 }
    #expect(owners.count == 1)
}

@Test func shortcutActionHotKeyIDsAreUniqueAndRoundTrip() {
    let ids = ShortcutAction.allCases.map(\.hotKeyID)
    #expect(Set(ids).count == ShortcutAction.allCases.count)
    for action in ShortcutAction.allCases {
        #expect(ShortcutAction(hotKeyID: action.hotKeyID) == action)
    }
    #expect(ShortcutAction(hotKeyID: 0) == nil)
    #expect(ShortcutAction(hotKeyID: 999) == nil)
}
