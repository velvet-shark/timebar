import AppKit
import SwiftUI
import TimebarCore

@MainActor
final class ShortcutRecorderSession: ObservableObject {
    @Published private(set) var recordingAction: ShortcutAction?
    @Published private(set) var pendingModifiers: KeyModifiers = []
    @Published private(set) var feedback: String?
    @Published private(set) var feedbackIsError = false

    private var monitor: Any?
    private var onRecordingChange: ((Bool) -> Void)?
    private var onCommit: ((ShortcutAction, KeyCombination?) -> Void)?

    func configure(
        onRecordingChange: @escaping (Bool) -> Void,
        onCommit: @escaping (ShortcutAction, KeyCombination?) -> Void
    ) {
        self.onRecordingChange = onRecordingChange
        self.onCommit = onCommit
    }

    func toggleRecording(for action: ShortcutAction) {
        if recordingAction == action {
            stop()
            return
        }
        start(for: action)
    }

    func start(for action: ShortcutAction) {
        let wasRecording = recordingAction != nil
        recordingAction = action
        pendingModifiers = []
        feedback = nil
        feedbackIsError = false
        NSApp.keyWindow?.makeFirstResponder(nil)

        if !wasRecording {
            onRecordingChange?(true)
            monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .flagsChanged]) { [weak self] event in
                let isFlagsChanged = event.type == .flagsChanged
                let isKeyDown = event.type == .keyDown
                let isRepeat = isKeyDown && event.isARepeat
                let modifierRawValue = event.modifierFlags.rawValue
                let keyCode = isKeyDown ? UInt32(event.keyCode) : 0
                let shouldConsume: Bool = MainActor.assumeIsolated {
                    self?.handleEvent(
                        isFlagsChanged: isFlagsChanged,
                        isKeyDown: isKeyDown,
                        isRepeat: isRepeat,
                        modifierRawValue: modifierRawValue,
                        keyCode: keyCode
                    ) ?? false
                }
                return shouldConsume ? nil : event
            }
        }
    }

    func stop() {
        let wasRecording = recordingAction != nil
        recordingAction = nil
        pendingModifiers = []
        if let monitor {
            NSEvent.removeMonitor(monitor)
            self.monitor = nil
        }
        if wasRecording {
            onRecordingChange?(false)
        }
    }

    func setNotice(_ text: String?) {
        feedback = text
        feedbackIsError = false
    }

    private func handleEvent(
        isFlagsChanged: Bool,
        isKeyDown: Bool,
        isRepeat: Bool,
        modifierRawValue: UInt,
        keyCode: UInt32
    ) -> Bool {
        guard let action = recordingAction else { return false }

        let modifiers = KeyModifiers(nsFlags: NSEvent.ModifierFlags(rawValue: modifierRawValue))

        if isFlagsChanged {
            pendingModifiers = modifiers
            return false
        }

        guard isKeyDown else { return false }
        if isRepeat { return true }

        if modifiers.isEmpty && keyCode == KeyCombination.escapeKeyCode {
            feedback = nil
            feedbackIsError = false
            stop()
            return true
        }

        if modifiers.isEmpty && (keyCode == KeyCombination.deleteKeyCode || keyCode == KeyCombination.forwardDeleteKeyCode) {
            feedback = nil
            feedbackIsError = false
            onCommit?(action, nil)
            stop()
            return true
        }

        let candidate = KeyCombination(keyCode: keyCode, modifiers: modifiers)
        guard candidate.isValid else {
            feedback = "Include ⌘, ⌥, or ⌃ — or press F1–F20."
            feedbackIsError = true
            return true
        }

        onCommit?(action, candidate)
        stop()
        return true
    }
}

@MainActor
struct ShortcutSettingsSection: View {
    @Binding var shortcuts: ShortcutSettings
    let accent: Color
    let onRecordingChange: (Bool) -> Void
    let registerCancel: ((() -> Void)?) -> Void

    @StateObject private var recorder = ShortcutRecorderSession()
    @State private var layoutRevision = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            Text("Keyboard shortcuts")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)

            VStack(spacing: 9) {
                ForEach(ShortcutAction.allCases, id: \.self) { action in
                    ShortcutRow(
                        action: action,
                        combination: shortcuts[action],
                        isRecording: recorder.recordingAction == action,
                        pendingModifiers: recorder.pendingModifiers,
                        accent: accent,
                        layoutRevision: layoutRevision,
                        onToggleRecord: { recorder.toggleRecording(for: action) },
                        onClear: {
                            if recorder.recordingAction == action {
                                recorder.stop()
                            }
                            shortcuts.set(nil, for: action)
                            recorder.setNotice(nil)
                        }
                    )
                }
            }

            if let feedback = recorder.feedback {
                Text(feedback)
                    .font(.system(size: 10))
                    .foregroundStyle(recorder.feedbackIsError ? Color.orange : Color.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Text("Work from any app. Press Delete to clear or Esc to cancel.")
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .onAppear {
            let session = recorder
            session.configure(
                onRecordingChange: onRecordingChange,
                onCommit: commitShortcut
            )
            registerCancel { [weak session] in session?.stop() }
        }
        .onDisappear {
            recorder.stop()
            registerCancel(nil)
        }
        .onReceive(NotificationCenter.default.publisher(for: NSTextInputContext.keyboardSelectionDidChangeNotification)) { _ in
            layoutRevision &+= 1
        }
    }

    private func commitShortcut(action: ShortcutAction, combination: KeyCombination?) {
        let displaced = combination.flatMap { candidate in
            ShortcutAction.allCases.first { $0 != action && shortcuts[$0] == candidate }
        }
        if shortcuts.set(combination, for: action) {
            if let displaced {
                recorder.setNotice("Moved from \(displaced.title).")
            } else {
                recorder.setNotice(nil)
            }
        }
    }
}

@MainActor
private struct ShortcutRow: View {
    let action: ShortcutAction
    let combination: KeyCombination?
    let isRecording: Bool
    let pendingModifiers: KeyModifiers
    let accent: Color
    let layoutRevision: Int
    let onToggleRecord: () -> Void
    let onClear: () -> Void

    private var pillLabel: String {
        _ = layoutRevision
        if isRecording {
            return pendingModifiers.isEmpty ? "Press shortcut…" : "\(pendingModifiers.symbolString)…"
        }
        if let combination {
            return KeyLabelFormatter.string(for: combination)
        }
        return "Record shortcut"
    }

    private var accessibilityValue: String {
        if isRecording { return "Recording shortcut" }
        if let combination { return KeyLabelFormatter.spoken(for: combination) }
        return "Not set"
    }

    var body: some View {
        HStack(spacing: 8) {
            Text(action.title)
                .font(.system(size: 12))
            Spacer(minLength: 8)
            HStack(spacing: 4) {
                Button(action: onToggleRecord) {
                    Text(pillLabel)
                        .font(.system(size: 11, weight: combination != nil || isRecording ? .medium : .regular))
                        .foregroundStyle(isRecording ? Color.primary : (combination != nil ? Color.primary : Color.secondary))
                        .lineLimit(1)
                        .frame(maxWidth: .infinity, alignment: .center)
                        .padding(.horizontal, 8)
                        .frame(height: 26)
                        .background(pillBackground, in: RoundedRectangle(cornerRadius: 7))
                        .overlay {
                            RoundedRectangle(cornerRadius: 7)
                                .strokeBorder(pillBorder, lineWidth: 1)
                        }
                        .contentShape(RoundedRectangle(cornerRadius: 7))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(action.title) shortcut")
                .accessibilityValue(accessibilityValue)
                .help(isRecording ? "Press a shortcut, Delete to clear, or Esc to cancel" : "Click to set a global shortcut")

                if combination != nil && !isRecording {
                    Button(action: onClear) {
                        Image(systemName: "xmark")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(.secondary)
                            .frame(width: 22, height: 26)
                            .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 7))
                            .overlay {
                                RoundedRectangle(cornerRadius: 7)
                                    .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
                            }
                            .contentShape(RoundedRectangle(cornerRadius: 7))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Clear \(action.title) shortcut")
                    .help("Clear shortcut")
                }
            }
            .frame(width: 132)
        }
    }

    private var pillBackground: Color {
        if isRecording { return accent.opacity(0.16) }
        if combination != nil { return Color.primary.opacity(0.065) }
        return Color.primary.opacity(0.04)
    }

    private var pillBorder: Color {
        if isRecording { return accent.opacity(0.55) }
        if combination != nil { return Color.primary.opacity(0.10) }
        return Color.primary.opacity(0.06)
    }
}
