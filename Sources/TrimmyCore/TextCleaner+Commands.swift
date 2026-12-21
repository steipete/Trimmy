import Foundation

extension TextCleaner {
    private static let commandPrefixes = [
        "sudo", "apt", "pnpm", "npm", "yarn", "cargo", "rails", "xcodebuild", "swift", "kubectl",
        "docker", "podman", "aws", "gcloud", "ruby", "perl", "bash", "zsh", "pwsh",
    ]

    private static let exactCommands: Set<String> = [
        "go", "sh", "cat", "open", "make", "cd", "ls", "az", "java", "echo", "env", "export",
        "node", "fish", "brew", "bundle", "git", "pip", "python",
    ]

    private static let commandAliases: Set<String> = [
        "envsubst", "fish_indent", "lsblk", "nodemon", "shuf",
        "gitk", "gitui", "pipx", "pipenv", "pipdeptree", "pip-compile", "pip-sync",
    ]

    private static func isVersionedExecutable(_ token: String, prefix: String) -> Bool {
        guard token.hasPrefix(prefix), token.count > prefix.count else { return false }
        let version = token.dropFirst(prefix.count)
        let suffix = prefix == "python" && version.hasSuffix("t") ? version.dropLast() : version
        return suffix.split(separator: ".", omittingEmptySubsequences: false).allSatisfy { component in
            !component.isEmpty && component.utf8.allSatisfy { $0 >= 48 && $0 <= 57 }
        }
    }

    private static let proseSecondWords: Set<String> = [
        "a", "an", "the", "my", "your", "our", "their", "this", "that", "these", "those",
        "we", "to", "now", "home", "videos", "video", "me",
    ]

    private static func isKnownCommand(_ token: String, allowPrefix: Bool) -> Bool {
        if self.exactCommands.contains(token) || token.hasPrefix("./") || token.hasPrefix("~/") {
            return true
        }
        guard allowPrefix else { return self.commandPrefixes.contains(token) }
        return self.commandPrefixes.contains(where: token.hasPrefix)
            || self.commandAliases.contains(token)
            || self.isVersionedExecutable(token, prefix: "pip")
            || self.isVersionedExecutable(token, prefix: "python")
    }

    /// Removes shared leading indentation from prose paragraphs while avoiding code, lists, and commands.
    public func dedentParagraphIndent(_ text: String) -> String? {
        guard text.contains(where: \.isNewline) else { return nil }

        let lines = text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
        let nonEmptyLines = lines.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        guard nonEmptyLines.count >= 2,
              !self.isLikelyList(nonEmptyLines),
              !self.isLikelySourceCode(text),
              !self.isLikelyStructuredData(nonEmptyLines),
              !Self.containsYAMLBlockScalar(text),
              !self.hasCommandPunctuation(text)
        else {
            return nil
        }

        let indentedProseLines = nonEmptyLines.compactMap { line -> Int? in
            let indent = line.prefix(while: \.isWhitespace).count
            guard indent > 0 else { return nil }
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard self.isLikelyProseLine(trimmed) else { return nil }
            return indent
        }

        let requiredIndentedLines = max(2, nonEmptyLines.count / 2 + 1)
        guard indentedProseLines.count >= requiredIndentedLines,
              let commonIndent = indentedProseLines.min()
        else {
            return nil
        }

        let dedented = lines.map { line -> Substring in
            let indent = line.prefix(while: \.isWhitespace).count
            guard indent >= commonIndent else { return line }
            return line.dropFirst(commonIndent)
        }.joined(separator: "\n")

        return dedented == text ? nil : dedented
    }

    public static func containsYAMLBlockScalar(_ text: String) -> Bool {
        // Preserve raw scalar contents before cleanup can strip meaningful indentation or glyphs.
        let prefix = #"(?:---\s+)?(?:(?:[^#\s][^\r\n]*)?:\s*)?(?:-\s+)*"#
        let properties = #"(?:(?:!\S*|&\S+)\s+)*"#
        let scalar = #"[|>](?:[1-9][+-]?|[+-][1-9]?)?(?:\s+#.*)?$"#
        return text.split(whereSeparator: \.isNewline).contains { line in
            line.trimmingCharacters(in: .whitespaces)
                .range(of: "^" + prefix + properties + scalar, options: .regularExpression) != nil
        }
    }

    // MARK: - Command detection

    public func transformIfCommand(
        _ text: String,
        config: TrimConfig,
        aggressivenessOverride: Aggressiveness? = nil) -> String?
    {
        let text = text.replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        guard text.contains("\n") else { return nil }

        let lines = text.split(whereSeparator: \.isNewline)
        guard (2...10).contains(lines.count) else { return nil }
        let nonEmptyLines = lines.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        if aggressivenessOverride != .high, lines.count > 4 || self.isLikelyList(nonEmptyLines) {
            return nil
        }

        let aggressiveness = aggressivenessOverride ?? config.aggressiveness
        if aggressiveness != .high, Self.containsYAMLBlockScalar(text) {
            return nil
        }

        let hasLineContinuation = text.contains("\\\n")
        let hasLineJoinerAtEOL = text.range(
            of: #"(?m)(\\|[|&]{1,2}|;)\s*$"#,
            options: .regularExpression) != nil
        let hasIndentedPipeline = text.range(
            of: #"(?m)^\s*[|&]{1,2}\s+\S"#,
            options: .regularExpression) != nil
        let hasExplicitLineJoin = hasLineContinuation || hasLineJoinerAtEOL || hasIndentedPipeline

        if aggressivenessOverride != .high,
           config.aggressiveness != .high,
           !hasExplicitLineJoin,
           nonEmptyLines.allSatisfy(self.isLikelyCommandLine(_:)),
           nonEmptyLines.count >= 3
        {
            return nil
        }

        let hasPipeOrJoiner = text.range(of: #"[|&]{1,2}"#, options: .regularExpression) != nil
        let hasPrompt = text.range(of: #"(^|\n)\s*\$"#, options: .regularExpression) != nil
        let hasPath = text.range(of: #"[A-Za-z0-9._~-]+/[A-Za-z0-9._~-]+"#, options: .regularExpression) != nil
        let strongCommandSignals = hasLineContinuation || hasPipeOrJoiner || hasPrompt || hasPath

        let hasKnownCommandPrefix = self.containsKnownCommandPrefix(in: nonEmptyLines)
        if aggressiveness != .high,
           !strongCommandSignals,
           !hasKnownCommandPrefix,
           !self.hasCommandPunctuation(text)
        {
            return nil
        }

        if aggressiveness != .high,
           self.isLikelySourceCode(text),
           !strongCommandSignals
        {
            return nil
        }

        var score = 0
        if hasLineContinuation {
            score += 1
        }
        if hasPipeOrJoiner {
            score += 1
        }
        if hasPrompt {
            score += 1
        }
        if self.isSingleCommandWithIndentedContinuations(nonEmptyLines) {
            score += 1
        }
        if lines.allSatisfy(self.isLikelyCommandLine(_:)) {
            score += 1
        }
        if text.range(of: #"(?m)^\s*(sudo\s+)?[A-Za-z0-9./~_-]+"#, options: .regularExpression) != nil {
            score += 1
        }
        if hasPath {
            score += 1
        }

        guard score >= aggressiveness.scoreThreshold else { return nil }

        let flattened = self.flatten(text, preserveBlankLines: config.preserveBlankLines)
        return flattened == text ? nil : flattened
    }

    private func isLikelyCommandLine(_ lineSubstr: Substring) -> Bool {
        let line = lineSubstr.trimmingCharacters(in: .whitespaces)
        guard !line.isEmpty else { return false }
        if line.hasPrefix("[[") {
            return true
        }
        if line.last == "." {
            return false
        }
        let pattern = #"^(sudo\s+)?[A-Za-z0-9./~_-]+(?:\s+|\z)"#
        return line.range(of: pattern, options: .regularExpression) != nil
    }

    private func stripPrompt(in line: Substring) -> String? {
        let leadingWhitespace = line.prefix { $0.isWhitespace }
        let remainder = line.dropFirst(leadingWhitespace.count)

        guard let first = remainder.first, first == "#" || first == "$" else { return nil }

        let afterMarker = remainder.dropFirst()
        guard afterMarker.first?.isWhitespace == true else { return nil }
        let afterPrompt = afterMarker.drop { $0.isWhitespace }
        guard self.isLikelyPromptCommand(afterPrompt, marker: first) else { return nil }

        return String(leadingWhitespace) + String(afterPrompt)
    }

    private func isLikelyPromptCommand(_ content: Substring, marker: Character) -> Bool {
        let trimmed = String(content.trimmingCharacters(in: .whitespaces))
        guard !trimmed.isEmpty else { return false }
        if let last = trimmed.last, [".", "?", "!"].contains(last) {
            return false
        }

        let hasCommandPunctuation =
            trimmed.contains(where: { "-./~$".contains($0) }) || trimmed.contains(where: \.isNumber)
        let firstToken = trimmed.split(whereSeparator: \.isWhitespace).first?.lowercased() ?? ""
        // A hash can introduce a Markdown heading; a dollar prompt has no such ambiguity.
        let startsWithKnown = Self.isKnownCommand(firstToken, allowPrefix: marker == "$")
        guard hasCommandPunctuation || startsWithKnown else { return false }
        return self.isLikelyCommandLine(trimmed[...])
    }

    private func isLikelySourceCode(_ text: String) -> Bool {
        let hasBraces = text.contains("{") || text.contains("}") || text.lowercased().contains("begin")
        let keywordPattern =
            #"(?m)^\s*(import|package|namespace|using|template|class|struct|enum|extension|protocol|"#
                + #"interface|func|def|fn|let|var|public|private|internal|open|protected|if|for|while)\b"#
        let hasKeywords = text.range(of: keywordPattern, options: .regularExpression) != nil
        return hasBraces && hasKeywords
    }

    private func isSingleCommandWithIndentedContinuations(_ lines: [Substring]) -> Bool {
        guard lines.count >= 2, self.isLikelyCommandLine(lines[0]) else { return false }

        var sawIndentedLine = false

        for line in lines.dropFirst() {
            if line.first?.isWhitespace == true {
                sawIndentedLine = true
            } else if !["|", "&&", ";", ">", "2>", "<", "-"].contains(where: line.hasPrefix) {
                return false
            }
        }

        return sawIndentedLine
    }

    private func containsKnownCommandPrefix(in lines: [Substring]) -> Bool {
        lines.enumerated().contains { index, line in
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard let firstToken = trimmed.split(separator: " ").first else { return false }
            let lower = firstToken.lowercased()
            guard Self.isKnownCommand(lower, allowPrefix: true) else { return false }
            if Self.exactCommands.contains(lower) {
                // A lowercase exact command on the first line is a shell line.
                // `cat the` and `make build release install` stay commands.
                // `Open the door`, and `go now` later in a sentence, do not.
                if index == 0, firstToken == lower {
                    return true
                }
                return self.lineLooksLikeCommand(trimmed)
            }
            return true
        }
    }

    /// A short command name followed by ordinary words is a sentence, not a shell line.
    private func lineLooksLikeCommand(_ trimmed: String) -> Bool {
        let words = trimmed.split(whereSeparator: \.isWhitespace)
        if words.count >= 4 {
            return false
        }
        if words.count >= 2 {
            let second = String(words[1]).lowercased()
            if Self.proseSecondWords.contains(second) {
                return false
            }
        }
        return true
    }

    private func hasCommandPunctuation(_ text: String) -> Bool {
        if text.contains("@") || text.contains("<") || text.contains(">") { return true }
        let patterns = [
            #"(?m)(?:^|\s)--[A-Za-z0-9][A-Za-z0-9_-]*"#,
            #"(?m)(?:^|\s)-[A-Za-z](?:\s|\z)"#,
            #"(?m)\b[A-Za-z_][A-Za-z0-9_]*="#,
            #"(?m)(?:^|\s)(?:\./|~/|/)"#,
            #"(?m)(?:^|\s)\.[A-Za-z0-9_-]+"#,
        ]
        return patterns.contains { text.range(of: $0, options: .regularExpression) != nil }
    }

    private func isLikelyProseLine(_ line: String) -> Bool {
        guard let first = line.first, first.isLetter || "\"'(".contains(first) else { return false }
        if line.range(of: #"^[-*•]|^[0-9]+[.)]\s|^(?:\$|#|>|[|&;{}])"#, options: .regularExpression) != nil {
            return false
        }
        if line.range(of: #"^["'][^"']+["']\s*:"#, options: .regularExpression) != nil {
            return false
        }
        if line.range(
            of: #"^(?:sudo|git|npm|pnpm|yarn|swift|xcodebuild|docker|kubectl|cd|ls|cat|echo|make)\b"#,
            options: [.regularExpression, .caseInsensitive]) != nil
        {
            return false
        }
        return line.contains(where: \.isWhitespace) || line.range(of: #"[,.!?;:]"#, options: .regularExpression) != nil
    }

    private func isLikelyStructuredData(_ lines: [Substring]) -> Bool {
        lines.contains { line in
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if ["{", "}", "[", "]"].contains(trimmed) {
                return true
            }
            return trimmed.range(of: #"^["'][^"']+["']\s*:"#, options: .regularExpression) != nil
        }
    }

    private func isLikelyList(_ lines: [Substring]) -> Bool {
        guard lines.count >= 2 else { return false }
        let pattern = #"^(?:[-*•]|[0-9]+[.)])\s+\S|^[A-Za-z0-9]{4,}$"#
        let listishCount = lines.count { line in
            line.trimmingCharacters(in: .whitespaces).range(of: pattern, options: .regularExpression) != nil
        }
        return listishCount > lines.count / 2
    }

    private func flatten(_ text: String, preserveBlankLines: Bool) -> String {
        if preserveBlankLines {
            return text.split(separator: /\n\s*\n/, omittingEmptySubsequences: false)
                .map { self.flatten(String($0), preserveBlankLines: false) }
                .joined(separator: "\n\n")
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }
        var result = text
        result = result.replacingOccurrences(
            of: #"(?<=[A-Za-z0-9._~-])-\s*\n\s*([A-Za-z0-9._~-])"#,
            with: "-$1",
            options: .regularExpression)
        // Preserve the known split-assignment case without guessing at argument boundaries.
        result = result.replacingOccurrences(
            of: #"^([A-Z_])[ \t]*\n[ \t]*([A-Z_][A-Z0-9_]*=)"#,
            with: "$1$2",
            options: .regularExpression)
        result = result.replacingOccurrences(
            of: #"(?<=[/~])\s*\n\s*([A-Za-z0-9._-])"#,
            with: "$1",
            options: .regularExpression)
        // An immediate backslash-newline is deleted. Spaces between the backslash and
        // the newline stay, so `echo foo\   ` / `bar` does not become `echofoobar`.
        result = result.replacingOccurrences(of: #"\\[ \t]+\n"#, with: " ", options: .regularExpression)
        result = result.replacingOccurrences(of: #"\\\n"#, with: "", options: .regularExpression)
        result = result.replacingOccurrences(of: #"\n+"#, with: " ", options: .regularExpression)
        result = result.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
        return result.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: - Prompt stripping helpers

    public func stripPromptPrefixes(_ text: String) -> String? {
        let lines = text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
        let nonEmptyLines = lines.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        guard !nonEmptyLines.isEmpty else { return nil }

        var strippedCount = 0
        var rebuilt: [String] = []
        rebuilt.reserveCapacity(lines.count)

        for line in lines {
            if let stripped = self.stripPrompt(in: line) {
                strippedCount += 1
                rebuilt.append(stripped)
            } else {
                rebuilt.append(String(line))
            }
        }

        guard strippedCount > nonEmptyLines.count / 2 else { return nil }
        let result = rebuilt.joined(separator: "\n")
        return result == text ? nil : result
    }
}
