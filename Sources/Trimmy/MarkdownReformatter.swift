import Foundation
import TrimmyCore

struct MarkdownReformatter {
    private struct FenceState {
        let character: Character
        let count: Int
    }

    private struct ListItem {
        let indent: String
        let marker: String
        var parts: [String]
    }

    static func isLikelyReflowable(_ text: String) -> Bool {
        guard !self.hasLikelyStructuredSyntax(text) else { return false }
        var markers = 0
        var paragraph: [String] = []
        var fence: FenceState?

        func looksHardWrapped() -> Bool {
            let wrapped = paragraph.dropLast()
            return wrapped.contains { $0.count >= 40 }
                && wrapped.allSatisfy { $0.split(whereSeparator: \.isWhitespace).count >= 4 }
        }

        for slice in text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline) {
            let line = String(slice)
            let fenced = self.isFenced(line, state: &fence)
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if !fenced, !trimmed.isEmpty {
                if !self.isHeadingLine(line), self.listItem(for: line) == nil {
                    paragraph.append(trimmed)
                    continue
                }
                markers += 1
            }
            if markers >= 2 || looksHardWrapped() { return true }
            paragraph.removeAll(keepingCapacity: true)
        }
        return looksHardWrapped()
    }

    static func reformat(_ text: String, trimLeadingBlankLines: Bool = false) -> String {
        let lines = text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
        var output: [String] = []
        var paragraphParts: [String] = []
        var listItem: ListItem?
        var fence: FenceState?

        func flushParagraph() {
            guard !paragraphParts.isEmpty else { return }
            output.append(self.joinParts(paragraphParts))
            paragraphParts.removeAll(keepingCapacity: true)
        }

        func flushListItem() {
            guard let item = listItem else { return }
            let merged = self.joinParts(item.parts)
            output.append("\(item.indent)\(item.marker) \(merged)")
            listItem = nil
        }

        for lineSlice in lines {
            let line = String(lineSlice)
            if self.isFenced(line, state: &fence) {
                flushParagraph()
                flushListItem()
                output.append(line)
                continue
            }

            if line.trimmingCharacters(in: CharacterSet.whitespaces).isEmpty {
                flushParagraph()
                flushListItem()
                output.append("")
                continue
            }

            if self.isHeadingLine(line) {
                flushParagraph()
                flushListItem()
                output.append(self.trimTrailingWhitespace(line))
                continue
            }

            if let item = self.listItem(for: line) {
                flushParagraph()
                flushListItem()
                listItem = item
            } else if let indent = listItem?.indent, self.leadingWhitespace(in: line).count > indent.count {
                listItem?.parts.append(line)
            } else {
                flushListItem()
                paragraphParts.append(line)
            }
        }

        flushListItem()
        flushParagraph()

        if trimLeadingBlankLines {
            return output.drop(while: \.isEmpty).joined(separator: "\n")
        }
        return output.joined(separator: "\n")
    }

    private static func hasLikelyStructuredSyntax(_ text: String) -> Bool {
        let unfenced = self.unfencedLines(text)
        if self.containsIndentedCode(in: unfenced) {
            return true
        }
        if zip(unfenced, unfenced.dropFirst()).contains(where: { line, next in
            !next.trimmingCharacters(in: .whitespaces).isEmpty
                && line.trimmingCharacters(in: .whitespaces).range(
                    of: #"(?:[A-Za-z][A-Za-z0-9+.-]*://|\]\()[^\s]+$"#,
                    options: .regularExpression) != nil
        }) {
            return true
        }
        let lines = unfenced
            .map { $0.trimmingCharacters(in: CharacterSet.whitespaces) }
            .filter { !$0.isEmpty }
        if TextCleaner.containsYAMLBlockScalar(lines.joined(separator: "\n"))
            || lines.contains(where: self.isSourceOrConfigurationLine)
            || self.containsDelimitedRecords(lines)
        {
            return true
        }

        let structuredLineCount = lines.count(where: self.isLikelyStructuredLine)
        return structuredLineCount >= 2
    }

    private static func containsDelimitedRecords(_ lines: [String]) -> Bool {
        for separator: Character in [",", "\t"] {
            var fields: [String] = []
            var field = ""
            var quoted = false
            var multiline = false
            var previousCount = 0
            var previousExplicit = false
            var previousHeader = false
            for character in lines.joined(separator: "\n") + "\n" {
                if character == "\"" {
                    quoted.toggle()
                }
                if character == "\n", quoted {
                    multiline = true
                }
                if character == separator, !quoted {
                    fields.append(field)
                    field = ""
                    continue
                }
                guard character == "\n", !quoted else {
                    field.append(character)
                    continue
                }
                fields.append(field)
                let trimmed = fields.map { $0.trimmingCharacters(in: .whitespaces) }
                let shortFieldCount = trimmed.count { field in
                    !field.isEmpty && field.split(whereSeparator: \.isWhitespace).count < 4
                }
                let explicit = separator == "\t"
                    || shortFieldCount > 0
                    || trimmed.contains { $0.hasPrefix("\"") && $0.hasSuffix("\"") }
                    || fields.dropFirst().contains { $0.first?.isWhitespace == false }
                let header = shortFieldCount == trimmed.count
                if fields.count > 1,
                   multiline && explicit
                   || fields.count == previousCount && (explicit && previousExplicit || header || previousHeader)
                {
                    return true
                }
                previousCount = fields.count
                previousExplicit = explicit
                previousHeader = header
                fields.removeAll(keepingCapacity: true)
                field = ""
                multiline = false
            }
            if quoted, multiline, !fields.isEmpty {
                return true
            }
        }
        return false
    }

    private static func unfencedLines(_ text: String) -> [String] {
        var fence: FenceState?
        return self.normalizeLineEndings(text).components(separatedBy: "\n").map { line in
            self.isFenced(line, state: &fence) ? "" : line
        }
    }

    static func containsIndentedCode(_ text: String) -> Bool {
        self.containsIndentedCode(in: self.unfencedLines(text))
    }

    private static func containsIndentedCode(in lines: [String]) -> Bool {
        var startsBlock = true
        var listContentIndent: Int?
        for line in lines {
            if line.trimmingCharacters(in: .whitespaces).isEmpty {
                startsBlock = true
                continue
            }
            let indent = self.leadingWhitespace(in: line).count
            if indent < 4, self.isHeadingLine(line) {
                startsBlock = true
                listContentIndent = nil
                continue
            }
            if let list = self.listItem(for: line) {
                listContentIndent = list.indent.count + list.marker.count + 1
                startsBlock = false
                continue
            }
            if let contentIndent = listContentIndent, indent < contentIndent {
                listContentIndent = nil
            }
            if startsBlock, indent >= (listContentIndent ?? 0) + 4 || line.hasPrefix("\t") {
                return true
            }
            startsBlock = false
        }
        return false
    }

    private static func isSourceOrConfigurationLine(_ line: String) -> Bool {
        let patterns = [
            #"^[rRuUfFbB#]*(?:\"{3}|'{3})"#,
            #"^\|?\s*:?-+:?\s*(?:\|\s*:?-+:?\s*)+\|?$"#,
            #"^>|^[-=]{3,}$"#,
            #"^[│┃╭╮╰╯┌┐└┘├┤┬┴┼─━]"#,
            #"^(?://|--|/\*|\*/|[{}\[\]])"#,
            #"^(?:import|from|package|namespace|using|class|struct|enum|extension|protocol|interface|"#
                + #"func|function|def|fn|let|var|const|public|private|internal|protected)\s"#,
            #"^[A-Za-z_][A-Za-z0-9_.]*\s*\("#,
            #"^(?:if|for|while|with|try|except|elif|else)\b.*[:{]$"#,
            #"^(?:sudo|git|npm|pnpm|yarn|swift|docker|kubectl|cd|ls|cat|echo|printf|curl|wget|export)\s"#,
            #"^(?:\$\s|--[A-Za-z])|(?:\\|\||&&)\s*$"#,
            #"[;{}]$"#,
            #"^(?:\"[^\"]+\"|'[^']+'|[\p{L}\p{N}_][\p{L}\p{N}_. -]*)\s*[:=]"#,
        ]
        return patterns.contains { line.range(of: $0, options: .regularExpression) != nil }
    }

    private static func isLikelyStructuredLine(_ line: String) -> Bool {
        let patterns = [
            #"^(?:-\s+)?(?:\"[^\"]+\"|'[^']+'|[A-Za-z_][A-Za-z0-9_.-]*)\s*:"#,
            #"^[A-Za-z_][A-Za-z0-9_.-]*\s*=\s*\S+"#,
            #"^\[[^\]]+\]\s*$"#,
            #"^<[/!?]?[A-Za-z][^>]*>"#,
        ]
        return patterns.contains { pattern in
            line.range(of: pattern, options: .regularExpression) != nil
        }
    }

    private static func normalizeLineEndings(_ text: String) -> String {
        text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
    }

    // MARK: - Markdown detection helpers

    private static func isFenced(_ line: String, state: inout FenceState?) -> Bool {
        let trimmed = line.drop(while: { $0 == " " || $0 == "\t" })
        if let fence = state {
            let run = trimmed.prefix { $0 == fence.character }
            if run.count >= fence.count, trimmed[run.endIndex...].allSatisfy({ $0 == " " || $0 == "\t" }) {
                state = nil
            }
            return true
        }
        guard let first = trimmed.first, first == "`" || first == "~" else { return false }
        let count = trimmed.prefix(while: { $0 == first }).count
        guard count >= 3 else { return false }
        state = FenceState(character: first, count: count)
        return true
    }

    private static func isHeadingLine(_ line: String) -> Bool {
        let trimmed = line.drop(while: { $0 == " " || $0 == "\t" })
        guard trimmed.first == "#" else { return false }
        let hashes = trimmed.prefix(while: { $0 == "#" })
        guard hashes.count >= 1, hashes.count <= 6, hashes.endIndex < trimmed.endIndex else { return false }
        let next = trimmed[hashes.endIndex]
        return next == " " || next == "\t"
    }

    private static func listItem(for line: String) -> ListItem? {
        let indent = self.leadingWhitespace(in: line)
        let rest = line[indent.endIndex...]
        guard let first = rest.first else { return nil }
        let marker: Substring
        let body: Substring
        if first == "-" || first == "*" || first == "+" || first == "•" {
            marker = rest.prefix(1)
            body = rest.dropFirst()
            guard body.first?.isWhitespace == true else { return nil }
        } else {
            let digits = rest.prefix { $0.isASCII && $0.isNumber }
            guard (1...9).contains(digits.count), digits.endIndex < rest.endIndex,
                  rest[digits.endIndex] == "." || rest[digits.endIndex] == ")" else { return nil }
            marker = rest[...digits.endIndex]
            let suffix = rest[marker.endIndex...]
            guard suffix.first == " " || suffix.first == "\t" else { return nil }
            body = suffix.drop(while: \.isWhitespace)
        }
        let content = body.trimmingCharacters(in: .whitespaces)
        guard !content.isEmpty else { return nil }
        return ListItem(indent: String(indent), marker: String(marker), parts: [content])
    }

    private static func leadingWhitespace(in line: String) -> Substring {
        line.prefix { $0 == " " || $0 == "\t" }
    }

    private static func trimTrailingWhitespace(_ text: String) -> String {
        text.replacingOccurrences(of: #"[ \t]+$"#, with: "", options: .regularExpression)
    }

    private static func joinParts(_ parts: [String]) -> String {
        var result = ""
        for part in parts {
            let trimmed = part.trimmingCharacters(in: CharacterSet.whitespaces)
            guard !trimmed.isEmpty else { continue }
            if result.isEmpty {
                result = trimmed
                continue
            }
            let attachedHyphen = self.hyphenIsAttachedToPreviousWord(result)
                && self.startsWithAlphaNumeric(trimmed)
            let splitLink = self.isSplitMarkdownLink(previous: result, next: trimmed)
                && !self.inlineCodeIsOpen(atEndOf: result)
            let shouldElideSpace = attachedHyphen || splitLink
            result += shouldElideSpace ? "" : " "
            result += trimmed
        }
        return self.collapseWhitespace(result)
    }

    /// A hyphen with no space before it stays attached (`well-`, `C++-`, `C#-`).
    /// A hyphen that is its own token (`dash -`) does not.
    private static func hyphenIsAttachedToPreviousWord(_ text: String) -> Bool {
        guard text.hasSuffix("-"), let previous = text.dropLast().last else { return false }
        return !previous.isWhitespace
    }

    /// True when `text` ends inside a backtick span, so a later `](` is literal.
    /// The closing run has to match the opening run. A backslash escapes the next
    /// character only outside a span.
    private static func inlineCodeIsOpen(atEndOf text: String) -> Bool {
        var index = text.startIndex
        while index < text.endIndex {
            if text[index] == "\\" {
                let next = text.index(after: index)
                guard next < text.endIndex else { return false }
                index = text.index(after: next)
                continue
            }
            guard text[index] == "`" else {
                index = text.index(after: index)
                continue
            }
            let runEnd = text[index...].prefix(while: { $0 == "`" }).endIndex
            let length = text.distance(from: index, to: runEnd)
            var cursor = runEnd
            var closed = false
            while cursor < text.endIndex {
                if text[cursor] != "`" {
                    cursor = text.index(after: cursor)
                    continue
                }
                let closeEnd = text[cursor...].prefix(while: { $0 == "`" }).endIndex
                if text.distance(from: cursor, to: closeEnd) == length {
                    index = closeEnd
                    closed = true
                    break
                }
                cursor = closeEnd
            }
            if !closed {
                return true
            }
        }
        return false
    }

    /// Join `]` and `(` only when they are a real link, not a literal bracket
    /// followed by a parenthetical sentence.
    private static func isSplitMarkdownLink(previous: String, next: String) -> Bool {
        guard previous.hasSuffix("]"), next.hasPrefix("(") else { return false }
        let closeBracket = previous.index(before: previous.endIndex)
        if closeBracket > previous.startIndex, previous[previous.index(before: closeBracket)] == "\\" {
            return false
        }
        guard let open = previous.lastIndex(of: "[") else { return false }
        if open > previous.startIndex, previous[previous.index(before: open)] == "\\" {
            return false
        }
        let labelStart = previous.index(after: open)
        let labelEnd = previous.index(before: previous.endIndex)
        guard labelStart < labelEnd else { return false }
        let label = previous[labelStart..<labelEnd]
        guard !label.isEmpty, !label.contains("]"), !label.contains("[") else { return false }
        let destination = next.dropFirst()
        guard let close = Self.matchingLinkClose(in: destination) else { return false }
        return Self.markdownLinkInteriorIsValid(String(destination[..<close]))
    }

    /// The closing `)` matches the link, not a parenthesis inside the URL.
    private static func matchingLinkClose(in text: Substring) -> String.Index? {
        var depth = 0
        var quote: Character?
        var index = text.startIndex
        while index < text.endIndex {
            let character = text[index]
            if let active = quote {
                if character == active {
                    quote = nil
                }
            } else if character == "\"" || character == "'" {
                quote = character
            } else if character == "(" {
                depth += 1
            } else if character == ")" {
                if depth == 0 {
                    return index
                }
                depth -= 1
            }
            index = text.index(after: index)
        }
        return nil
    }

    /// The text inside `()` is a destination, or a destination plus a quoted title.
    /// `https://example.com is only an example` is prose.
    private static func markdownLinkInteriorIsValid(_ interior: String) -> Bool {
        let trimmed = interior.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return false }
        if trimmed.hasPrefix("<") {
            guard let end = trimmed.firstIndex(of: ">") else { return false }
            let after = trimmed[trimmed.index(after: end)...].drop(while: \.isWhitespace)
            if after.isEmpty {
                return true
            }
            return Self.isQuotedTitle(String(after))
        }
        let parts = trimmed.split(separator: " ", maxSplits: 1, omittingEmptySubsequences: true)
        guard let destination = parts.first, Self.isMarkdownDestination(String(destination)) else {
            return false
        }
        if parts.count == 1 {
            return true
        }
        return Self.isQuotedTitle(String(parts[1]))
    }

    private static func isQuotedTitle(_ text: String) -> Bool {
        guard text.count >= 2, let first = text.first, first == "\"" || first == "'" else { return false }
        return text.last == first
    }

    private static func isMarkdownDestination(_ destination: String) -> Bool {
        guard !destination.isEmpty, !destination.contains(" ") else { return false }
        if destination.hasPrefix("http://") || destination.hasPrefix("https://")
            || destination.hasPrefix("/") || destination.hasPrefix("#")
        {
            return true
        }
        return destination.contains(".") || destination.contains("/")
    }

    private static func startsWithAlphaNumeric(_ text: String) -> Bool {
        guard let first = text.unicodeScalars.first else { return false }
        return CharacterSet.alphanumerics.contains(first)
    }

    private static func collapseWhitespace(_ text: String) -> String {
        text
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: CharacterSet.whitespaces)
    }
}
