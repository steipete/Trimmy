import AppKit
import KeyboardShortcuts
import Observation
import SwiftUI

@MainActor
struct MenuContentView: View {
    @ObservedObject var monitor: ClipboardMonitor
    @ObservedObject var settings: AppSettings
    @ObservedObject var permissions: AccessibilityPermissionManager
    let updater: UpdaterProviding
    @Bindable private var updateStatus: UpdateStatus

    @Environment(\.openSettings) private var openSettings

    init(
        monitor: ClipboardMonitor,
        settings: AppSettings,
        permissions: AccessibilityPermissionManager,
        updater: UpdaterProviding)
    {
        self._monitor = ObservedObject(wrappedValue: monitor)
        self._settings = ObservedObject(wrappedValue: settings)
        self._permissions = ObservedObject(wrappedValue: permissions)
        self.updater = updater
        self._updateStatus = Bindable(wrappedValue: updater.updateStatus)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !self.permissions.isTrusted {
                AccessibilityPermissionCallout(permissions: self.permissions, compactButtons: true)
            }
            self.pasteButtons
            Divider()
            Toggle(isOn: self.$settings.autoTrimEnabled) {
                Text("Auto-Trim")
            }
            .toggleStyle(.checkbox)
            Button("Settings…") {
                SettingsTabRouter.open(.general, using: self.openSettings)
            }
            .keyboardShortcut(",", modifiers: [.command])
            Button("About Trimmy") {
                SettingsTabRouter.open(.about, using: self.openSettings)
            }
            if self.updater.isAvailable, self.updateStatus.isUpdateReady {
                Button("Update ready, restart now?") { self.updater.checkForUpdates(nil) }
            }
        }
        .padding(.vertical, 6)
        .padding(.horizontal, 10)
    }

    private var targetAppLabel: String {
        ClipboardMonitor.ellipsize(self.monitor.frontmostAppName, limit: 30)
    }
}

extension MenuContentView {
    private var pasteButtons: some View {
        VStack(alignment: .leading, spacing: 4) {
            Button("Paste Trimmed to \(self.targetAppLabel)\(self.trimmedStatsSuffix)") {
                self.monitor.pasteTrimmed()
            }
            .applyKeyboardShortcut(self.pasteTrimmedKeyboardShortcut)
            Text(self.trimmedPreviewLine)
                .pastePreview()

            if let markdownPreviewSource = self.monitor.markdownReformatPreviewSource() {
                let markdownStatsSuffix = self.statsSuffix(for: markdownPreviewSource)
                Button("Paste Reflowed Text to \(self.targetAppLabel)\(markdownStatsSuffix)") {
                    self.monitor.pasteReformattedMarkdown()
                }
                Text(self.previewLine(for: markdownPreviewSource))
                    .pastePreview()
            }

            if let strippedURLPreviewSource = self.monitor.urlQueryParamStripPreviewSource() {
                let strippedStatsSuffix = self.statsSuffix(for: strippedURLPreviewSource)
                Button("Paste without Query Params to \(self.targetAppLabel)\(strippedStatsSuffix)") {
                    self.monitor.pasteStrippingURLQueryParams()
                }
                Text(self.previewLine(for: strippedURLPreviewSource))
                    .font(.caption2).monospaced()
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .frame(maxWidth: 260, alignment: .leading)
            }

            Button("Paste Original to \(self.targetAppLabel)\(self.originalStatsSuffix)") {
                self.monitor.pasteOriginal()
            }
            .applyKeyboardShortcut(self.pasteOriginalKeyboardShortcut)
            Text(self.monitor.struckOriginalPreview())
                .pastePreview()
        }
    }

    var pasteTrimmedKeyboardShortcut: KeyboardShortcut? {
        guard self.settings.pasteTrimmedHotkeyEnabled,
              let shortcut = KeyboardShortcuts.getShortcut(for: .pasteTrimmed) else { return nil }
        return shortcut.toSwiftUI
    }

    private var pasteOriginalKeyboardShortcut: KeyboardShortcut? {
        guard self.settings.pasteOriginalHotkeyEnabled,
              let shortcut = KeyboardShortcuts.getShortcut(for: .pasteOriginal) else { return nil }
        return shortcut.toSwiftUI
    }

    private var trimmedPreviewLine: String {
        ClipboardMonitor.ellipsize(self.monitor.trimmedPreviewText(), limit: MenuPreview.limit)
    }

    private var trimmedStatsSuffix: String {
        self.statsSuffix(for: self.monitor.trimmedPreviewSource())
    }

    private var originalStatsSuffix: String {
        self.statsSuffix(for: self.monitor.originalPreviewSource())
    }

    private func statsSuffix(for text: String?) -> String {
        guard let text else { return "" }
        return PreviewMetrics.prettyBadge(count: text.count)
    }

    private func previewLine(for text: String) -> String {
        ClipboardMonitor.ellipsize(PreviewMetrics.displayString(text), limit: MenuPreview.limit)
    }
}

extension View {
    fileprivate func pastePreview() -> some View {
        self.font(.caption2).monospaced()
            .foregroundStyle(.secondary)
            .lineLimit(2)
            .fixedSize(horizontal: false, vertical: true)
            .truncationMode(.middle)
            .frame(maxWidth: 260, alignment: .leading)
    }

    @ViewBuilder
    fileprivate func applyKeyboardShortcut(_ shortcut: KeyboardShortcut?) -> some View {
        if let shortcut {
            self.keyboardShortcut(shortcut)
        } else {
            self
        }
    }
}

private enum MenuPreview {
    static let limit = 30
}
