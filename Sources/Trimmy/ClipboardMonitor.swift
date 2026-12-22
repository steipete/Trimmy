import AppKit
import Carbon.HIToolbox
import Foundation
import TrimmyCore

@MainActor
final class ClipboardMonitor: ObservableObject {
    typealias RestoreScheduler = @MainActor (@escaping @MainActor @Sendable () -> Void) -> Void

    private let settings: AppSettings
    private let pasteboard: NSPasteboard
    private let trimmyMarker = NSPasteboard.PasteboardType("com.steipete.trimmy")
    private let accessibilityPermission: AccessibilityPermissionChecking
    private let sourceTracker: ClipboardSourceTracker
    private let browserLocationProvider: BrowserLocationProviding
    private var timer: DispatchSourceTimer?
    private var lastSeenChangeCount: Int
    private var detector: CommandDetector {
        CommandDetector(settings: self.settings)
    }

    private let pollInterval: DispatchTimeInterval = .milliseconds(150)
    private let pollLeeway: DispatchTimeInterval = .milliseconds(50)
    private let graceDelay: DispatchTimeInterval = .milliseconds(80)
    private let scheduleRestore: RestoreScheduler
    private let pasteIntoFrontmostApp: () -> Void
    private var cachedChangeCount: Int?
    private var pendingRestore: (changeCount: Int, snapshot: PasteboardSnapshot)?
    private var lastOriginalText: String?
    private var lastTrimmedText: String?

    @Published var lastSummary: String = ""
    @Published var frontmostAppName: String = "current app"
    @Published var trimPulseID: Int = 0

    init(
        settings: AppSettings,
        pasteboard: NSPasteboard = NSPasteboard.general,
        pasteRestoreDelay: DispatchTimeInterval = .milliseconds(200),
        pasteAction: (() -> Void)? = nil,
        accessibilityPermission: AccessibilityPermissionChecking = AccessibilityPermissionManager(),
        browserLocationProvider: BrowserLocationProviding = BrowserLocationProvider(),
        restoreScheduler: RestoreScheduler? = nil)
    {
        self.settings = settings
        self.pasteboard = pasteboard
        self.accessibilityPermission = accessibilityPermission
        self.browserLocationProvider = browserLocationProvider
        self.sourceTracker = ClipboardSourceTracker(
            settings: settings,
            pasteboard: pasteboard,
            accessibilityPermission: accessibilityPermission)
        self.scheduleRestore = restoreScheduler ?? { action in
            DispatchQueue.main.asyncAfter(deadline: .now() + pasteRestoreDelay) { action() }
        }
        self.pasteIntoFrontmostApp = pasteAction ?? ClipboardMonitor.sendPasteCommand
        self.lastSeenChangeCount = self.pasteboard.changeCount
        self.updateFrontmostAppName(NSWorkspace.shared.frontmostApplication)
        NSWorkspace.shared.notificationCenter.addObserver(
            self,
            selector: #selector(self.handleAppActivation(_:)),
            name: NSWorkspace.didActivateApplicationNotification,
            object: nil)
    }

    deinit {
        NSWorkspace.shared.notificationCenter.removeObserver(self)
    }

    func start() {
        self.stop()
        self.sourceTracker.updateIfNeeded()
        let t = DispatchSource.makeTimerSource(queue: DispatchQueue.main)
        t.schedule(deadline: .now(), repeating: self.pollInterval, leeway: self.pollLeeway)
        t.setEventHandler { [weak self] in
            self?.tick()
        }
        t.resume()
        self.timer = t
    }

    func stop() {
        self.timer?.cancel()
        self.timer = nil
        self.sourceTracker.stop()
    }

    @discardableResult
    func trimClipboardIfNeeded(force: Bool = false, sourceContext: ClipboardSourceContext? = nil) -> Bool {
        self.lastSeenChangeCount = self.pasteboard.changeCount
        guard self.settings.autoTrimEnabled || force else {
            self.logTrimSkip(reason: "autoTrimDisabled", force: force)
            return false
        }

        if !force, let sourceContext, self.shouldSkipAutoTrim(for: sourceContext) {
            self.logTrimSkip(reason: "excludedSource", force: force)
            return false
        }

        guard let variants = self.makeVariants(force: force, sourceContext: sourceContext) else {
            // Promised data may become available on a second read.
            if force, let raw = self.clipboardText() {
                self.updateSummary(with: raw)
                return true
            }
            return false
        }

        self.writeTrimmed(variants.trimmed)
        self.updateSummary(with: variants.trimmed)
        Telemetry.clipboard.debug(
            """
            Trim applied transformed=\(variants.wasTransformed, privacy: .public) \
            force=\(force, privacy: .public) \
            lengths=\(variants.original.count, privacy: .public)->\(variants.trimmed.count, privacy: .public).
            """)
        self.registerTrimEvent()
        return true
    }

    private func tick() {
        self.sourceTracker.updateIfNeeded()
        let observed = self.pasteboard.changeCount
        guard observed != self.lastSeenChangeCount else { return }

        let sourceContext = self.sourceTracker.recordObservedChangeCount(observed)
        Telemetry.clipboard.debug(
            """
            Clipboard observed src=\(sourceContext.debugLabel, privacy: .public) \
            terminal=\(sourceContext.isTerminal, privacy: .public) \
            changeCount=\(observed, privacy: .public).
            """)
        // Grace delay lets promised pasteboard data settle before we read/transform.
        DispatchQueue.main.asyncAfter(deadline: .now() + self.graceDelay) { [weak self] in
            guard let self else { return }
            guard observed == self.pasteboard.changeCount else {
                Telemetry.clipboard.debug(
                    "Skipping observed changeCount=\(observed, privacy: .public) (changed again).")
                return
            }
            self.trimClipboardIfNeeded(sourceContext: sourceContext)
            self.lastSeenChangeCount = self.pasteboard.changeCount
        }
    }

    private func readTextFromPasteboard(ignoreMarker: Bool = false) -> String? {
        if !ignoreMarker, self.pasteboard.types?.contains(self.trimmyMarker) == true {
            Telemetry.clipboard.debug("Pasteboard read skipped due to Trimmy marker.")
            return nil
        }

        if let direct = self.pasteboard.string(forType: .string) {
            self.logPasteboardRead(type: .string)
            return self.normalizeLineEndings(direct)
        }

        guard self.settings.usePasteboardFallbacks else { return nil }

        // Fall back to scanning pasteboard items for any text-like representation.
        let preferredTypes: [NSPasteboard.PasteboardType] = [
            .init("public.utf8-plain-text"),
            .init("public.utf16-external-plain-text"),
            .init("public.text"),
            .init("public.rtf"),
        ]

        for item in self.pasteboard.pasteboardItems ?? [] {
            for type in preferredTypes {
                if let value = item.string(forType: type) {
                    self.logPasteboardRead(type: type)
                    return self.normalizeLineEndings(value)
                }
            }
        }
        return nil
    }

    /// Reads clipboard text, including Trimmy's own writes.
    func clipboardText() -> String? {
        self.readTextFromPasteboard(ignoreMarker: true)
    }

    private func writeTrimmed(_ text: String) {
        self.pasteboard.declareTypes([.string, self.trimmyMarker], owner: nil)
        self.pasteboard.setString(text, forType: .string)
        self.pasteboard.setData(Data(), forType: self.trimmyMarker)
        self.recordOwnWrite()
    }

    private func updateSummary(with text: String) {
        let singleLine = text.replacingOccurrences(of: "\n", with: " ")
        self.lastSummary = ClipboardMonitor.ellipsize(singleLine, limit: 90)
    }

    static func ellipsize(_ text: String, limit: Int) -> String {
        guard limit >= 3, text.count > limit else { return text }
        let keep = limit - 1 // account for ellipsis
        let headCount = keep / 2
        let tailCount = keep - headCount
        let head = text.prefix(headCount)
        let tail = text.suffix(tailCount)
        return "\(head)…\(tail)"
    }

    private func normalizeLineEndings(_ text: String) -> String {
        text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
    }

    @objc
    private func handleAppActivation(_ notification: Notification) {
        let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
        self.updateFrontmostAppName(app)
    }

    private func updateFrontmostAppName(_ app: NSRunningApplication?) {
        guard let app else {
            self.frontmostAppName = "current app"
            return
        }
        if app.bundleIdentifier == Bundle.main.bundleIdentifier {
            return
        }
        self.frontmostAppName = app.localizedName ?? "current app"
    }

    private func shouldSkipAutoTrim(for sourceContext: ClipboardSourceContext) -> Bool {
        let sourceName: String
        if self.settings.excludesAutoTrimApp(sourceContext: sourceContext) {
            sourceName = sourceContext.appName ?? sourceContext.bundleIdentifier ?? "this app"
        } else {
            guard self.settings.hasAutoTrimSiteExclusions,
                  BrowserLocationProvider.supports(sourceContext) else { return false }
            let host = self.browserLocationProvider.currentHost(for: sourceContext)
            if let host {
                guard self.settings.excludesAutoTrimSite(host: host) else { return false }
                sourceName = host
            } else {
                sourceName = sourceContext.appName ?? sourceContext.bundleIdentifier ?? "this browser"
            }
        }

        let currentText = self.readTextFromPasteboard(ignoreMarker: false)
        self.cache(original: currentText, trimmed: nil)
        self.lastSummary = "Auto-trim skipped for \(sourceName)."
        return true
    }

    private func logPasteboardRead(type: NSPasteboard.PasteboardType) {
        Telemetry.clipboard.debug("Pasteboard read type=\(type.rawValue, privacy: .public)")
    }

    private func logTrimSkip(reason: String, force: Bool) {
        Telemetry.clipboard.debug(
            "Trim skipped reason=\(reason, privacy: .public) force=\(force, privacy: .public)")
    }
}

// MARK: - On-demand pasting

extension ClipboardMonitor {
    private func canPaste() -> Bool {
        guard self.accessibilityPermission.isTrusted else {
            self.lastSummary = "Enable Accessibility to let Trimmy paste (System Settings "
                + "→ Privacy & Security → Accessibility)."
            return false
        }
        return true
    }

    private func pastePreservingOriginal(_ original: String, text: String) -> Bool {
        // The current pasteboard may already contain an automatic cleanup of this copy.
        if self.lastOriginalText == nil {
            self.lastOriginalText = original
        }
        self.lastTrimmedText = nil
        self.updateSummary(with: text)
        self.performPaste(with: text)
        return true
    }

    @discardableResult
    func pasteTrimmed() -> Bool {
        guard self.canPaste() else { return false }
        guard let variants = self.cachedOrCurrentVariantsForPaste() else {
            self.lastSummary = "Nothing to paste."
            return false
        }
        self.updateSummary(with: variants.trimmed)
        self.registerTrimEvent()
        self.performPaste(with: variants.trimmed)
        return true
    }

    @discardableResult
    func pasteOriginal() -> Bool {
        guard self.canPaste() else { return false }
        self.refreshCacheIfNeeded()
        guard let original = self.lastOriginalText ?? self.clipboardText() else {
            self.lastSummary = "Nothing to paste."
            return false
        }
        return self.pastePreservingOriginal(original, text: original)
    }

    @discardableResult
    func pasteReformattedMarkdown() -> Bool {
        guard self.settings.showMarkdownReformatOption else {
            self.lastSummary = "Text reflow disabled."
            return false
        }
        guard self.canPaste() else { return false }
        guard let reformat = self.currentMarkdownReformat() else {
            self.lastSummary = "No text to reflow."
            return false
        }
        return self.pastePreservingOriginal(reformat.original, text: reformat.text)
    }

    @discardableResult
    func pasteStrippingURLQueryParams() -> Bool {
        guard self.settings.showURLQueryParamStripOption else {
            self.lastSummary = "URL strip option disabled."
            return false
        }
        guard self.canPaste() else { return false }
        guard let stripped = self.currentURLQueryParamStrip() else {
            self.lastSummary = "No query params to strip."
            return false
        }
        return self.pastePreservingOriginal(stripped.original, text: stripped.text)
    }

    func urlQueryParamStripPreviewSource() -> String? {
        self.settings.showURLQueryParamStripOption ? self.currentURLQueryParamStrip()?.text : nil
    }

    func struckOriginalPreview() -> AttributedString {
        guard let original = self.lastOriginalText else {
            return AttributedString(self.lastSummary.isEmpty ? "No actions yet" : self.lastSummary)
        }
        let trimmed = self.lastTrimmedText ?? original
        return ClipboardMonitor.struck(original: original, trimmed: trimmed)
    }

    func trimmedPreviewText() -> String {
        self.trimmedPreviewSource().map(PreviewMetrics.displayString) ?? "No trimmed text yet"
    }

    func trimmedPreviewSource() -> String? {
        self.lastTrimmedText ?? (self.lastSummary.isEmpty ? nil : self.lastSummary)
    }

    func originalPreviewSource() -> String? {
        self.lastOriginalText
    }

    func markdownReformatPreviewSource() -> String? {
        self.settings.showMarkdownReformatOption ? self.currentMarkdownReformat()?.text : nil
    }
}

// MARK: - Helpers

extension ClipboardMonitor {
    private struct PasteContent {
        let original: String
        let text: String
    }

    private struct ClipboardVariants {
        let original: String
        let trimmed: String
        let wasTransformed: Bool
    }

    private func cachedOrCurrentVariantsForPaste() -> ClipboardVariants? {
        self.refreshCacheIfNeeded()
        if let cachedOriginal = self.lastOriginalText {
            let variants = self.transform(text: cachedOriginal, force: true, sourceContext: nil)
            self.cache(original: cachedOriginal, trimmed: variants.trimmed)
            return variants
        }

        return self.makeVariants(force: true, sourceContext: nil)
    }

    private func makeVariants(force: Bool, sourceContext: ClipboardSourceContext?) -> ClipboardVariants? {
        guard let text = self.readTextFromPasteboard(ignoreMarker: force) else {
            self.refreshCacheIfNeeded()
            self.logTrimSkip(reason: "emptyClipboard", force: force)
            return nil
        }

        let variants = self.transform(text: text, force: force, sourceContext: sourceContext)
        self.cache(original: variants.original, trimmed: variants.trimmed)

        if force || variants.wasTransformed { return variants }
        self.logTrimSkip(reason: "noTransform", force: force)
        return nil
    }

    private func transform(text: String, force: Bool, sourceContext: ClipboardSourceContext?) -> ClipboardVariants {
        // Reflow the original document before command cleanup can alter fenced examples.
        if !force, self.settings.autoReflowTextEnabled, MarkdownReformatter.isLikelyReflowable(text) {
            let reflowed = MarkdownReformatter.reformat(
                text,
                trimLeadingBlankLines: self.settings.trimLeadingBlankLinesOnReflow)
            return ClipboardVariants(original: text, trimmed: reflowed, wasTransformed: reflowed != text)
        }
        let isTerminal = sourceContext?.isTerminal == true
        let useTerminalAggressiveness = isTerminal && self.settings.contextAwareTrimmingEnabled
        let baseAggressiveness = useTerminalAggressiveness
            ? self.settings.terminalAggressiveness
            : self.settings.generalAggressiveness.coreAggressiveness
        let overrideAggressiveness: Aggressiveness? = force ? .high : nil
        let commandAggressiveness = overrideAggressiveness ?? baseAggressiveness
        Telemetry.clipboard.debug(
            "Command sensitivity=\(commandAggressiveness?.titleShort ?? "None", privacy: .public)")

        let result = self.detector.transform(
            text,
            aggressiveness: commandAggressiveness,
            aggressivenessOverride: overrideAggressiveness)
        var currentText = result.trimmed
        var wasTransformed = result.wasTransformed

        let preserveCodeIndentation = !force && self.settings.autoReflowTextEnabled
            && MarkdownReformatter.containsIndentedCode(currentText)
        if !preserveCodeIndentation, let dedentedParagraph = self.detector.dedentParagraphIndent(currentText) {
            currentText = dedentedParagraph
            wasTransformed = true
        }

        return ClipboardVariants(
            original: text,
            trimmed: currentText,
            wasTransformed: wasTransformed)
    }

    private func currentURLQueryParamStrip() -> PasteContent? {
        self.refreshCacheIfNeeded()
        guard let text = self.clipboardText() ?? self.lastOriginalText,
              let stripped = self.detector.stripURLQueryParams(text) else { return nil }
        return PasteContent(original: text, text: stripped)
    }

    private func currentMarkdownReformat() -> PasteContent? {
        self.refreshCacheIfNeeded()
        guard let text = self.clipboardText() ?? self.lastOriginalText,
              MarkdownReformatter.isLikelyReflowable(text) else { return nil }
        let reformatted = MarkdownReformatter.reformat(
            text,
            trimLeadingBlankLines: self.settings.trimLeadingBlankLinesOnReflow)
        return PasteContent(original: text, text: reformatted)
    }

    private func cache(original: String?, trimmed: String?) {
        self.lastOriginalText = original
        self.lastTrimmedText = trimmed
        self.cachedChangeCount = self.pasteboard.changeCount
    }

    private func refreshCacheIfNeeded() {
        guard self.cachedChangeCount != self.pasteboard.changeCount else { return }
        self.cache(original: self.clipboardText(), trimmed: nil)
    }

    private func recordOwnWrite() {
        self.lastSeenChangeCount = self.pasteboard.changeCount
        self.cachedChangeCount = self.lastSeenChangeCount
    }

    private func performPaste(with text: String) {
        let snapshot: PasteboardSnapshot = if let pending = self.pendingRestore,
                                              pending.changeCount == self.pasteboard.changeCount
        {
            // Repeated paste actions share the clipboard that preceded the first temporary write.
            pending.snapshot
        } else {
            PasteboardSnapshot(self.pasteboard)
        }

        self.writeTrimmed(text)
        let changeCount = self.pasteboard.changeCount
        self.pendingRestore = (changeCount, snapshot)
        self.pasteIntoFrontmostApp()
        self.scheduleRestore { [weak self] in
            self?.restorePasteboard(ifOwnedAt: changeCount)
        }
    }

    private func restorePasteboard(ifOwnedAt changeCount: Int) {
        guard let pending = self.pendingRestore, pending.changeCount == changeCount else { return }
        self.pendingRestore = nil
        guard self.pasteboard.changeCount == changeCount else { return }
        pending.snapshot.restore(to: self.pasteboard)
        self.recordOwnWrite()
    }

    fileprivate static func sendPasteCommand() {
        guard let source = CGEventSource(stateID: .combinedSessionState) else { return }
        let keyCode = CGKeyCode(kVK_ANSI_V)

        let down = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: true)
        down?.flags = .maskCommand
        down?.post(tap: .cghidEventTap)

        let up = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: false)
        up?.flags = .maskCommand
        up?.post(tap: .cghidEventTap)
    }

    private func registerTrimEvent() {
        self.trimPulseID &+= 1
    }
}

#if DEBUG
extension ClipboardMonitor {
    func triggerTrimPulse() {
        self.registerTrimEvent()
    }

    func debugSetPreview(original: String, trimmed: String) {
        self.lastOriginalText = original
        self.lastTrimmedText = trimmed
        self.updateSummary(with: trimmed)
    }
}
#endif
