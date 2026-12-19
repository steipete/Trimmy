import Foundation

extension TextCleaner {
    private static let boxDrawingCharacterClass = "[│┃╎╏┆┇┊┋╽╿￨｜]"

    public func cleanBoxDrawingCharacters(_ text: String, enabled: Bool) -> String? {
        guard enabled else { return nil }
        return Self.stripBoxDrawingCharacters(in: text)
    }

    // MARK: - Box drawing cleanup (shared)

    public static func stripBoxDrawingCharacters(in text: String) -> String? {
        guard text.range(of: self.boxDrawingCharacterClass, options: .regularExpression) != nil else {
            return nil
        }
        var result = text

        if result.contains("│ │") {
            result = result.replacingOccurrences(of: "│ │", with: " ")
        }

        let lines = result.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
        let nonEmptyLines = lines.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        if !nonEmptyLines.isEmpty {
            let leadingPattern =
                #"^\s*\#(boxDrawingCharacterClass)+ ?"#
            let trailingPattern =
                #" ?\#(boxDrawingCharacterClass)+\s*$"#
            let majorityThreshold = nonEmptyLines.count / 2 + 1

            let leadingMatches = nonEmptyLines.count(where: {
                $0.range(of: leadingPattern, options: .regularExpression) != nil
            })
            let trailingMatches = nonEmptyLines.count(where: {
                $0.range(of: trailingPattern, options: .regularExpression) != nil
            })

            let stripLeading = leadingMatches >= majorityThreshold
            let stripTrailing = trailingMatches >= majorityThreshold

            if stripLeading || stripTrailing {
                var rebuilt: [String] = []
                rebuilt.reserveCapacity(lines.count)

                for line in lines {
                    var lineStr = String(line)
                    if stripLeading {
                        lineStr = lineStr.replacingOccurrences(
                            of: leadingPattern,
                            with: "",
                            options: .regularExpression)
                    }
                    if stripTrailing {
                        lineStr = lineStr.replacingOccurrences(
                            of: trailingPattern,
                            with: "",
                            options: .regularExpression)
                    }
                    rebuilt.append(lineStr)
                }

                result = rebuilt.joined(separator: "\n")
            }
        }

        // Horizontal whitespace includes NBSP, and excludes line breaks.
        let boxAfterPipePattern = #"\|[\t\p{Zs}]*\#(boxDrawingCharacterClass)+[\t\p{Zs}]*"#
        result = result.replacingOccurrences(
            of: boxAfterPipePattern,
            with: "| ",
            options: .regularExpression)

        // Join a wrapped URL path (`releases/ │ download`). A colon joins only for
        // `mailto:` or `user@host:`, not for a label such as `Note:`.
        let boxPathJoinPattern = #"(/)[\t\p{Zs}]*\#(boxDrawingCharacterClass)+[\t\p{Zs}]*([A-Za-z0-9])"#
        result = result.replacingOccurrences(
            of: boxPathJoinPattern,
            with: "$1$2",
            options: .regularExpression)
        let boxMailtoJoinPattern = #"(mailto:)[\t\p{Zs}]*\#(boxDrawingCharacterClass)+[\t\p{Zs}]*([A-Za-z0-9])"#
        result = result.replacingOccurrences(
            of: boxMailtoJoinPattern,
            with: "$1$2",
            options: .regularExpression)
        let boxRemoteJoinPattern = #"(@[A-Za-z0-9.-]+:)[\t\p{Zs}]*"#
            + self.boxDrawingCharacterClass + #"+[\t\p{Zs}]*([A-Za-z0-9])"#
        result = result.replacingOccurrences(
            of: boxRemoteJoinPattern,
            with: "$1$2",
            options: .regularExpression)
        // Dotted hosts join in any case. Lowercase and all-caps hosts join
        // without a dot. Title case such as `Note:` stays spaced.
        // `git@[2001:db8::1]:repo` joins at the colon after the bracket.
        let boxDottedHostJoinPattern = [
            #"(?<![A-Za-z0-9])([A-Za-z0-9][A-Za-z0-9.-]*\.[A-Za-z0-9.-]*:)[\t\p{Zs}]*"#,
            boxDrawingCharacterClass,
            #"+[\t\p{Zs}]*([A-Za-z0-9._~/-]+)"#,
        ].joined()
        let boxPlainHostJoinPattern = [
            #"(?<![A-Za-z0-9])([a-z0-9][a-z0-9-]*:)[\t\p{Zs}]*"#,
            boxDrawingCharacterClass,
            #"+[\t\p{Zs}]*([A-Za-z0-9._~/-]+)"#,
        ].joined()
        let boxUpperHostJoinPattern = [
            #"(?<![A-Za-z0-9])([A-Z][A-Z0-9-]+:)[\t\p{Zs}]*"#,
            boxDrawingCharacterClass,
            #"+[\t\p{Zs}]*([A-Za-z0-9._~/-]+)"#,
        ].joined()
        let boxIPv6JoinPattern = [
            #"(\[[0-9A-Fa-f:]+\]:)[\t\p{Zs}]*"#,
            boxDrawingCharacterClass,
            #"+[\t\p{Zs}]*([A-Za-z0-9._~/-]+)"#,
        ].joined()
        let boxCommandRemoteJoinPattern = #"\b((?:git[ \t]+clone|scp|rsync)[ \t]+(?:\S+[ \t]+)*"#
            + #"[A-Za-z0-9][A-Za-z0-9.-]*:)[\t\p{Zs}]*"#
            + self.boxDrawingCharacterClass + #"+[\t\p{Zs}]*([A-Za-z0-9._~/-]+)"#
        for pattern in [
            boxCommandRemoteJoinPattern,
            boxDottedHostJoinPattern,
            boxPlainHostJoinPattern,
            boxUpperHostJoinPattern,
            boxIPv6JoinPattern,
        ] {
            result = result.replacingOccurrences(
                of: pattern,
                with: "$1$2",
                options: .regularExpression)
        }

        let boxMidTokenPattern = #"(\S)[\t\p{Zs}]*\#(boxDrawingCharacterClass)+[\t\p{Zs}]*(\S)"#
        result = result.replacingOccurrences(
            of: boxMidTokenPattern,
            with: "$1 $2",
            options: .regularExpression)

        result = result.replacingOccurrences(
            of: #"[\t\p{Zs}]*\#(self.boxDrawingCharacterClass)+[\t\p{Zs}]*"#,
            with: " ",
            options: .regularExpression)

        let collapsed = result.replacingOccurrences(
            of: #" {2,}"#,
            with: " ",
            options: .regularExpression)
        let trimmed = collapsed.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed == text ? nil : trimmed
    }

    // MARK: - User-defined line prefixes

    /// Removes the longest matching prefix, plus the spaces after it, from the start of each line.
    /// A prefix counts only when whitespace or the line end follows it, so `$` leaves `$HOME` alone.
    public func stripLinePrefixes(_ text: String, prefixes: [String]) -> String? {
        guard !prefixes.isEmpty else { return nil }
        let longestFirst = prefixes.sorted { $0.count > $1.count }
        var changed = false
        let lines = text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).map { line in
            let indent = line.prefix { $0 == " " || $0 == "\t" }
            let rest = line.dropFirst(indent.count)
            let match = longestFirst.first { prefix in
                rest.hasPrefix(prefix) && rest.dropFirst(prefix.count).first.map(\.isWhitespace) ?? true
            }
            guard let match else { return String(line) }
            changed = true
            return String(indent) + String(rest.dropFirst(match.count).drop(while: \.isWhitespace))
        }
        return changed ? lines.joined(separator: "\n") : nil
    }

    // MARK: - Claude Code prompt stripping

    public func stripClaudeCodeDecoration(_ text: String, enabled: Bool) -> String? {
        guard enabled else { return nil }

        let lines = text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
        let nonEmptyLines = lines.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        guard !nonEmptyLines.isEmpty else { return nil }

        let firstNonEmpty = nonEmptyLines[0].trimmingCharacters(in: .whitespaces)

        // A. Full decoration: first line starts with ❯, a horizontal rule line follows
        if firstNonEmpty.hasPrefix("\u{276F}") {
            let ruleIndex = lines.firstIndex { line in
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                let dashes = trimmed.filter { $0 == "\u{2500}" || $0 == "\u{2501}" }
                return dashes.count >= 10
            }
            if let ruleIndex {
                // Take content after the rule, flatten
                let contentLines = lines[(ruleIndex + 1)...]
                let content = contentLines.map { String($0) }
                let nonEmptyContent = content.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
                guard !nonEmptyContent.isEmpty else { return nil }
                let result = self.flattenWrappedLines(nonEmptyContent)
                return result == text ? nil : result
            }
            // B. ❯ prefix only: first line starts with ❯, no rule
            let stripped = firstNonEmpty.drop { $0 == "\u{276F}" || $0.isWhitespace }
            if nonEmptyLines.count == 1 {
                let result = String(stripped)
                return result == text ? nil : result
            }
            // Multi-line with ❯ prefix, no rule → strip ❯ from first line, flatten all
            var allLines = nonEmptyLines.map { String($0) }
            allLines[0] = String(stripped)
            let result = self.flattenWrappedLines(allLines)
            return result == text ? nil : result
        }

        // C. Slash command: /commit or /skill:name, not a filesystem directory such as /etc or /Users.
        if nonEmptyLines.count >= 2, Self.isClaudeSlashCommand(firstNonEmpty) {
            let result = self.flattenWrappedLines(nonEmptyLines.map { String($0) })
            return result == text ? nil : result
        }

        // E. Outer-quoted slash command: terminal wraps the command in quotes and escapes inner quotes
        //    e.g. "/ralph-loop:ralph-loop \"args here\"" → /ralph-loop:ralph-loop "args here"
        let trimmedText = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmedText.hasPrefix("\"/"), trimmedText.hasSuffix("\""), trimmedText.contains("\\\"") {
            let unquoted = String(trimmedText.dropFirst().dropLast())
            let unescaped = unquoted.replacingOccurrences(of: "\\\"", with: "\"")
            return unescaped == text ? nil : unescaped
        }

        return nil
    }

    private static let filesystemDirectoryNames: Set<String> = [
        "Applications", "Library", "System", "Users", "Volumes",
        "bin", "boot", "cores", "dev", "etc", "home", "mnt", "net",
        "nix", "opt", "private", "proc", "root", "run", "sbin",
        "srv", "tmp", "usr", "var",
    ]

    private static func isClaudeSlashCommand(_ line: String) -> Bool {
        guard line.range(
            of: #"^/[A-Za-z0-9_-]+(:[A-Za-z0-9_-]+)?($|[\s"])"#,
            options: .regularExpression) != nil
        else {
            return false
        }
        let token = line.split(whereSeparator: \.isWhitespace).first.map(String.init) ?? line
        // `/run:test` is a namespaced slash command. Only a bare `/run` is a directory.
        if token.contains(":") {
            return true
        }
        let name = token.dropFirst()
        return !Self.filesystemDirectoryNames.contains(String(name))
    }

    private func flattenWrappedLines(_ lines: [String]) -> String {
        lines
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .joined(separator: " ")
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
