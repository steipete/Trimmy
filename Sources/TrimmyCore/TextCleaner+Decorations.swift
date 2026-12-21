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
        var result = text.replacingOccurrences(of: "│ │", with: " ")
        let lines = result.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
        let nonEmptyLines = lines.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        let leading = #"^\s*\#(boxDrawingCharacterClass)+ ?"#
        let trailing = #" ?\#(boxDrawingCharacterClass)+\s*$"#
        let edges = [leading, trailing].filter { pattern in
            nonEmptyLines.count { $0.range(of: pattern, options: .regularExpression) != nil } > nonEmptyLines.count / 2
        }
        if !edges.isEmpty {
            result = lines.map { line in
                edges.reduce(String(line)) { value, pattern in
                    value.replacingOccurrences(of: pattern, with: "", options: .regularExpression)
                }
            }.joined(separator: "\n")
        }

        // Horizontal whitespace includes NBSP but never a line break.
        let gutter = #"[\t\p{Zs}]*\#(self.boxDrawingCharacterClass)+[\t\p{Zs}]*"#
        result = result.replacingOccurrences(of: #"\|"# + gutter, with: "| ", options: .regularExpression)

        // Preserve the order of joins when a path has more than one gutter.
        let nextCharacter = gutter + #"([A-Za-z0-9])"#
        let remotePath = gutter + #"([A-Za-z0-9._~/-]+)"#
        let remoteCommand = #"\b((?:git[ \t]+clone|scp|rsync)[ \t]+(?:\S+[ \t]+)*[A-Za-z0-9][A-Za-z0-9.-]*:)"#
        for pattern in [
            #"(/)"# + nextCharacter,
            #"(mailto:)"# + nextCharacter,
            #"(@[A-Za-z0-9.-]+:)"# + nextCharacter,
            remoteCommand + remotePath,
            // A title-case label like "Note:" stays spaced unless a command identifies it as a host.
            #"(?<![A-Za-z0-9])([A-Za-z0-9][A-Za-z0-9.-]*\.[A-Za-z0-9.-]*:)"# + remotePath,
            #"(?<![A-Za-z0-9])([a-z0-9][a-z0-9-]*:)"# + remotePath,
            #"(?<![A-Za-z0-9])([A-Z][A-Z0-9-]+:)"# + remotePath,
            #"(\[[0-9A-Fa-f:]+\]:)"# + remotePath,
        ] {
            result = result.replacingOccurrences(of: pattern, with: "$1$2", options: .regularExpression)
        }

        result = result.replacingOccurrences(
            of: #"(\S)"# + gutter + #"(\S)"#,
            with: "$1 $2",
            options: .regularExpression)
        result = result.replacingOccurrences(of: gutter, with: " ", options: .regularExpression)
        let collapsed = result.replacingOccurrences(
            of: #" {2,}"#,
            with: " ",
            options: .regularExpression)
        let trimmed = collapsed.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed == text ? nil : trimmed
    }

    // MARK: - Claude Code prompt stripping

    public func stripClaudeCodeDecoration(_ text: String, enabled: Bool) -> String? {
        guard enabled else { return nil }

        var lines = text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
        guard let first = lines.firstIndex(where: { !$0.trimmingCharacters(in: .whitespaces).isEmpty })
        else { return nil }

        // omp starts in column one. Indented markers are often branches in a copied tree.
        var workingText = text
        if lines[first].hasPrefix("╰─") {
            let rest = lines[first].dropFirst(2)
            if rest.first?.isWhitespace ?? true {
                let prompt = rest.drop(while: \.isWhitespace)
                if prompt.isEmpty {
                    lines.removeSubrange(...first)
                } else {
                    lines[first] = prompt
                }
                workingText = lines.joined(separator: "\n")
            }
        }

        let nonEmptyLines = lines.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        guard !nonEmptyLines.isEmpty else { return workingText == text ? nil : workingText }

        let firstNonEmpty = nonEmptyLines[0].trimmingCharacters(in: .whitespaces)

        if firstNonEmpty.hasPrefix("\u{276F}") {
            let ruleIndex = lines.firstIndex { line in
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                let dashes = trimmed.filter { $0 == "\u{2500}" || $0 == "\u{2501}" }
                return dashes.count >= 10
            }
            if let ruleIndex {
                let contentLines = lines[(ruleIndex + 1)...]
                let content = contentLines.map { String($0) }
                let nonEmptyContent = content.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
                guard !nonEmptyContent.isEmpty else { return nil }
                let result = self.flattenWrappedLines(nonEmptyContent)
                return result == text ? nil : result
            }
            let stripped = firstNonEmpty.drop { $0 == "\u{276F}" || $0.isWhitespace }
            if nonEmptyLines.count == 1 {
                let result = String(stripped)
                return result == text ? nil : result
            }
            var allLines = nonEmptyLines.map { String($0) }
            allLines[0] = String(stripped)
            let result = self.flattenWrappedLines(allLines)
            return result == text ? nil : result
        }

        if nonEmptyLines.count >= 2, Self.isClaudeSlashCommand(firstNonEmpty) {
            let result = self.flattenWrappedLines(nonEmptyLines.map { String($0) })
            return result == text ? nil : result
        }

        // Terminals may quote a slash command and escape its inner quotes.
        //    e.g. "/ralph-loop:ralph-loop \"args here\"" → /ralph-loop:ralph-loop "args here"
        let trimmedText = workingText.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmedText.hasPrefix("\"/"), trimmedText.hasSuffix("\""), trimmedText.contains("\\\"") {
            let unquoted = String(trimmedText.dropFirst().dropLast())
            let unescaped = unquoted.replacingOccurrences(of: "\\\"", with: "\"")
            return unescaped == text ? nil : unescaped
        }

        return workingText == text ? nil : workingText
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
