import AppKit
import KeyboardShortcuts

@MainActor
extension KeyboardShortcuts.Name {
    // Keep the trimClipboard name for existing saved shortcuts.
    static let pasteTrimmed = Self("trimClipboard", initial: .init(.t, modifiers: [.command, .option]))
    static let pasteOriginal = Self("pasteOriginal", initial: .init(.t, modifiers: [.command, .option, .shift]))
    static let toggleAutoTrim = Self("toggleAutoTrim")
}

@MainActor
final class HotkeyManager: ObservableObject {
    private let settings: AppSettings
    private let monitor: ClipboardMonitor

    init(settings: AppSettings, monitor: ClipboardMonitor) {
        self.settings = settings
        self.monitor = monitor
        KeyboardShortcuts.onKeyUp(for: .pasteTrimmed) { [weak self] in
            self?.monitor.pasteTrimmed()
        }
        KeyboardShortcuts.onKeyUp(for: .pasteOriginal) { [weak self] in
            self?.monitor.pasteOriginal()
        }
        KeyboardShortcuts.onKeyUp(for: .toggleAutoTrim) { [weak self] in
            self?.settings.autoTrimEnabled.toggle()
        }
        self.settings.hotkeySettingsChanged = { [weak self] in
            self?.refreshRegistration()
        }
        self.refreshRegistration()
    }

    private func refreshRegistration() {
        self.setEnabled(.pasteTrimmed, self.settings.pasteTrimmedHotkeyEnabled)
        self.setEnabled(.pasteOriginal, self.settings.pasteOriginalHotkeyEnabled)
        self.setEnabled(.toggleAutoTrim, self.settings.autoTrimHotkeyEnabled)
    }

    private func setEnabled(_ name: KeyboardShortcuts.Name, _ enabled: Bool) {
        if enabled {
            KeyboardShortcuts.enable(name)
        } else {
            KeyboardShortcuts.disable(name)
        }
    }
}
