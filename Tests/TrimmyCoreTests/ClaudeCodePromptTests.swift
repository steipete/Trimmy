import Foundation
import Testing
import TrimmyCore

struct ClaudeCodePromptTests {
    private let cleaner = TextCleaner()

    // MARK: - Scenario A: Full decoration (❯ + rule + duplicate content)

    @Test
    func `strips full decoration`() {
        let text = """
        ❯ /skill:cmd "some args"
        ──────────────────────
        /skill:cmd "some args"
          --flag value
        """
        let result = self.cleaner.stripClaudeCodeDecoration(text, enabled: true)
        #expect(result == "/skill:cmd \"some args\" --flag value")
    }

    @Test
    func `flattens full decoration with wrapped args`() {
        let text = """
        ❯ /my-skill:run-task "Analyze the dataset
          for patterns and report
          findings" --max-iterations 10
        ────────────────────────────────────────
        /my-skill:run-task "Analyze the dataset
          for patterns and report
          findings" --max-iterations 10
        """
        let result = self.cleaner.stripClaudeCodeDecoration(text, enabled: true)
        #expect(result ==
            "/my-skill:run-task \"Analyze the dataset for patterns and report findings\" --max-iterations 10")
    }

    // MARK: - Scenario B: Raw slash command (multi-line, no decoration)

    @Test
    func `flattens raw slash command`() {
        let text = """
        /skill:cmd "args
          wrapped" --flag
        """
        let result = self.cleaner.stripClaudeCodeDecoration(text, enabled: true)
        #expect(result == "/skill:cmd \"args wrapped\" --flag")
    }

    @Test
    func `flattens raw slash command with arguments on continuation line`() {
        let text = """
        /commit
          --amend --no-edit
        """
        let result = self.cleaner.stripClaudeCodeDecoration(text, enabled: true)
        #expect(result == "/commit --amend --no-edit")
    }

    // MARK: - Scenario A/C hybrid: short prompt with decoration

    @Test
    func `strips short prompt with decoration`() {
        let text = """
        ❯ /commit
        ──────────
        /commit
        """
        let result = self.cleaner.stripClaudeCodeDecoration(text, enabled: true)
        #expect(result == "/commit")
    }

    // MARK: - Scenario C: ❯ prefix only (single line)

    @Test
    func `strips partial prompt prefix`() {
        let text = "❯ /commit"
        let result = self.cleaner.stripClaudeCodeDecoration(text, enabled: true)
        #expect(result == "/commit")
    }

    // MARK: - Scenario E: Outer-quoted slash command

    @Test
    func `strips outer quotes and unescapes`() {
        let text = #""/my-skill:run-task \"Analyze the data for anomalies\" --max-iterations=50""#
        let result = self.cleaner.stripClaudeCodeDecoration(text, enabled: true)
        #expect(result == #"/my-skill:run-task "Analyze the data for anomalies" --max-iterations=50"#)
    }

    @Test
    func `strips outer quotes long prompt`() {
        let text = #""/my-skill:run-task \"Run a full analysis on the dataset. Check for patterns and outliers. "# +
            #"Verify all results against baseline. Continue iterating until confidence is high enough to report.\" "# +
            #"--max-iterations=100""#
        let result = self.cleaner.stripClaudeCodeDecoration(text, enabled: true)
        #expect(result != nil)
        #expect(result?.hasPrefix("/my-skill:run-task \"Run a full") == true)
        #expect(result?.hasSuffix("--max-iterations=100") == true)
        #expect(result?.contains("\\\"") == false)
    }

    // MARK: - Negative cases

    @Test
    func `flattens a namespaced slash command that shares a directory name`() {
        let text = "/run:test\n--verbose"
        #expect(self.cleaner.stripClaudeCodeDecoration(text, enabled: true) == "/run:test --verbose")
    }

    @Test(arguments: [
        "/etc hosts file notes\nDo not delete it.",
        "/Users\nsebastien",
    ])
    func `does not flatten a filesystem path as a slash command`(text: String) {
        #expect(self.cleaner.stripClaudeCodeDecoration(text, enabled: true) == nil)
        let config = TrimConfig(
            aggressiveness: .low,
            preserveBlankLines: false,
            removeBoxDrawing: false,
            flattenClaudeCodePrompts: true)
        let result = self.cleaner.transform(text, config: config)
        #expect(result.wasTransformed == false)
        #expect(result.trimmed == text)
    }

    @Test
    func `does not flatten plain terminal wrapped text`() {
        let text = """
        This is a long paragraph that got
          wrapped by the terminal to the
          next line automatically
        """
        let result = self.cleaner.stripClaudeCodeDecoration(text, enabled: true)
        #expect(result == nil)
    }

    @Test
    func `does not flatten code`() {
        let text = """
        func hello() {
            print("world")
        }
        """
        let result = self.cleaner.stripClaudeCodeDecoration(text, enabled: true)
        #expect(result == nil)
    }

    @Test
    func `does not flatten lists`() {
        let text = """
        - item one
        - item two
        - item three
        """
        let result = self.cleaner.stripClaudeCodeDecoration(text, enabled: true)
        #expect(result == nil)
    }

    @Test
    func `does not flatten multi paragraph`() {
        let text = """
        First paragraph that is
          long enough.

        Second paragraph here
          also wrapped.
        """
        let result = self.cleaner.stripClaudeCodeDecoration(text, enabled: true)
        #expect(result == nil)
    }

    @Test
    func `does not strip plain single line`() {
        let text = "just a single line of text"
        let result = self.cleaner.stripClaudeCodeDecoration(text, enabled: true)
        #expect(result == nil)
    }

    // MARK: - omp editor prompt (╰─)

    @Test
    func `strips omp prompt prefix`() {
        let result = self.cleaner.stripClaudeCodeDecoration("╰─ /goal keep working", enabled: true)
        #expect(result == "/goal keep working")
    }

    @Test
    func `strips empty omp prompt copied without trailing space`() {
        #expect(self.cleaner.stripClaudeCodeDecoration("╰─", enabled: true)?.isEmpty == true)
        #expect(self.cleaner.stripClaudeCodeDecoration("╰─\nexplain this file", enabled: true) == "explain this file")
    }

    @Test
    func `keeps box borders and nested tree branches`() {
        #expect(self.cleaner.stripClaudeCodeDecoration("╰──────────╯", enabled: true) == nil)
        #expect(self.cleaner.stripClaudeCodeDecoration("├─ a\n│  ╰─ b\n└─ c", enabled: true) == nil)
    }

    @Test(arguments: ["    ╰─ child", "\t╰─ child", "\n  ╰─ nested", "╰─attached"])
    func `preserves tree indentation and attached text`(_ text: String) {
        let config = TrimConfig(aggressiveness: .normal, preserveBlankLines: false, removeBoxDrawing: true)
        let result = self.cleaner.transform(text, config: config)
        #expect(result.trimmed == text)
        #expect(!result.wasTransformed)
    }

    @Test
    func `recognizes an omp prompt after blank lines`() {
        #expect(self.cleaner.stripClaudeCodeDecoration("\n╰─ /goal keep working", enabled: true)
            == "\n/goal keep working")
        #expect(self.cleaner.stripClaudeCodeDecoration("╰─ /goal keep working", enabled: false) == nil)
    }

    // MARK: - Setting respect

    @Test
    func `respects disabled setting`() {
        let text = """
        ❯ /commit
        ──────────
        /commit
        """
        let result = self.cleaner.stripClaudeCodeDecoration(text, enabled: false)
        #expect(result == nil)
    }

    // MARK: - Full pipeline integration

    @Test
    func `full pipeline integration`() {
        let text = """
        ❯ /commit
        ──────────
        /commit
        """
        let config = TrimConfig(
            aggressiveness: .normal,
            preserveBlankLines: false,
            removeBoxDrawing: true,
            flattenClaudeCodePrompts: true)
        let result = self.cleaner.transform(text, config: config)
        #expect(result.wasTransformed)
        #expect(result.trimmed == "/commit")
    }

    @Test
    func `pipeline disabled setting`() {
        let text = """
        ❯ /commit
        ──────────
        /commit
        """
        let config = TrimConfig(
            aggressiveness: .normal,
            preserveBlankLines: false,
            removeBoxDrawing: true,
            flattenClaudeCodePrompts: false)
        let result = self.cleaner.transform(text, config: config)
        #expect(result.trimmed == "❯ /commit\n──────────\n/commit")
    }
}
