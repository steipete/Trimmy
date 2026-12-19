import Testing
import TrimmyCore

struct LinePrefixTests {
    private let cleaner = TextCleaner()

    @Test
    func `strips configured prefix and following spaces from each line`() {
        let result = self.cleaner.stripLinePrefixes("λ ls -la\nλ   pwd\nplain line", prefixes: ["λ"])
        #expect(result == "ls -la\npwd\nplain line")
    }

    @Test
    func `requires whitespace or line end after the prefix`() {
        let result = self.cleaner.stripLinePrefixes("$HOME/bin\n$ ls\n$", prefixes: ["$"])
        #expect(result == "$HOME/bin\nls\n")
    }

    @Test
    func `keeps indentation and prefers the longest prefix`() {
        let result = self.cleaner.stripLinePrefixes("  > > nested quote", prefixes: [">", "> >"])
        #expect(result == "  nested quote")
    }

    @Test
    func `leaves text unchanged when nothing matches`() {
        #expect(self.cleaner.stripLinePrefixes("λ ls", prefixes: []) == nil)
        #expect(self.cleaner.stripLinePrefixes("ls", prefixes: ["λ"]) == nil)
    }

    @Test
    func `pipeline strips prefixes before other cleanup`() {
        let config = TrimConfig(
            aggressiveness: .normal,
            preserveBlankLines: false,
            removeBoxDrawing: true,
            linePrefixes: ["PS>"])
        let result = self.cleaner.transform("PS> Get-ChildItem", config: config)
        #expect(result.wasTransformed)
        #expect(result.trimmed == "Get-ChildItem")
    }
}
