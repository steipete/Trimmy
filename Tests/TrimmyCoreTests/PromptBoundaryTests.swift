import Testing
import TrimmyCore

struct PromptBoundaryTests {
    private let cleaner = TextCleaner()

    @Test(arguments: ["$HOME/bin/tool", "$PWD/script --help", "$git status", "#include <stdio.h>"])
    func `preserves tokens starting with a prompt character`(text: String) {
        #expect(self.cleaner.stripPromptPrefixes(text) == nil)
        let config = TrimConfig(aggressiveness: .normal, preserveBlankLines: false, removeBoxDrawing: true)
        #expect(self.cleaner.transform(text, config: config).trimmed == text)
    }

    @Test(arguments: ["# GitHub Actions", "# Shell Overview", "# NodeJS Guide"])
    func `preserves headings whose words start with command names`(text: String) {
        #expect(self.cleaner.stripPromptPrefixes(text) == nil)
    }

    @Test(arguments: [
        ("$ go test ./... -v", "go test ./... -v"),
        ("$ cat the", "cat the"),
        ("$ make build release install", "make build release install"),
        ("$ lsblk", "lsblk"),
        ("$ shuf words", "shuf words"),
        ("$ nodemon server", "nodemon server"),
        ("$ envsubst", "envsubst"),
        ("$ fish_indent source", "fish_indent source"),
    ])
    func `strips a prompt from a real command with several arguments`(text: String, expected: String) {
        #expect(self.cleaner.stripPromptPrefixes(text) == expected)
    }

    @Test(arguments: ["$ show me the docs", "$ going home now"])
    func `does not strip a dollar prompt from an ordinary word`(text: String) {
        #expect(self.cleaner.stripPromptPrefixes(text) == nil)
    }

    @Test(arguments: [
        ("$ echo hello", "echo hello"),
        ("$ java -version", "java -version"),
        ("$ node server.js", "node server.js"),
        ("$ brew upgrade", "brew upgrade"),
        ("$ bundle exec fastlane", "bundle exec fastlane"),
        ("$ env", "env"),
        ("$ export PATH", "export PATH"),
        ("$ fish", "fish"),
    ])
    func `still strips a prompt from the exact command name`(text: String, expected: String) {
        #expect(self.cleaner.stripPromptPrefixes(text) == expected)
    }

    @Test(arguments: [
        "$ javascript tutorial",
        "$ echoing hello",
        "$ NodeJS Guide",
        "$ environment variables",
        "$ exported names",
        "$ fishy story",
        "$ brewery tour",
        "$ bundles of joy",
    ])
    func `does not strip a dollar prompt from a longer word that starts with a command`(text: String) {
        #expect(self.cleaner.stripPromptPrefixes(text) == nil)
    }

    @Test
    func `normal aggressiveness keeps two prose lines that share a command stem`() {
        let text = "javascript errors\nkeep happening"
        let normal = TrimConfig(aggressiveness: .normal, preserveBlankLines: false, removeBoxDrawing: true)
        let low = TrimConfig(aggressiveness: .low, preserveBlankLines: false, removeBoxDrawing: true)
        #expect(self.cleaner.transform(text, config: normal).trimmed == text)
        #expect(self.cleaner.transform(text, config: low).trimmed == text)
    }

    @Test(arguments: [
        "github errors\nkeep happening",
        "pipeline failed\nretry the job",
        "pythonic style\nis preferred",
    ])
    func `normal aggressiveness keeps prose that only shares a longer command stem`(text: String) {
        let normal = TrimConfig(aggressiveness: .normal, preserveBlankLines: false, removeBoxDrawing: true)
        let low = TrimConfig(aggressiveness: .low, preserveBlankLines: false, removeBoxDrawing: true)
        #expect(self.cleaner.transform(text, config: normal).trimmed == text)
        #expect(self.cleaner.transform(text, config: low).trimmed == text)
    }

    @Test(arguments: ["python٣", "pipⅣ"])
    func `non ASCII versions remain ordinary words`(word: String) {
        #expect(self.cleaner.stripPromptPrefixes("$ \(word) tutorial") == nil)
    }

    @Test(arguments: [
        "pipx install black",
        "pipenv install requests",
        "pip-compile requirements.in",
        "pip-sync requirements.txt",
    ])
    func `Python installer commands keep prompt and wrapped command cleanup`(command: String) {
        #expect(self.cleaner.stripPromptPrefixes("$ " + command) == command)
        let config = TrimConfig(aggressiveness: .normal, preserveBlankLines: false, removeBoxDrawing: false)
        let wrapped = command.split(separator: " ", maxSplits: 1).joined(separator: "\n")
        #expect(self.cleaner.transformIfCommand(wrapped, config: config) == command)
    }

    @Test(arguments: ["gitui", "pipdeptree"])
    func `bare executable aliases keep prompt cleanup`(command: String) {
        #expect(self.cleaner.stripPromptPrefixes("$ " + command) == command)
    }

    @Test(arguments: ["git-sizer --verbose", "python3-config --includes"])
    func `hyphenated executables with flags retain prompt and wrapped cleanup`(command: String) {
        #expect(self.cleaner.stripPromptPrefixes("$ " + command) == command)
        let config = TrimConfig(aggressiveness: .normal, preserveBlankLines: false, removeBoxDrawing: false)
        let wrapped = command.split(separator: " ", maxSplits: 1).joined(separator: "\n")
        #expect(self.cleaner.transformIfCommand(wrapped, config: config) == command)
    }

    @Test(arguments: Aggressiveness.allCases)
    func `does not strip a dollar prompt from a longer git pip or python word`(level: Aggressiveness) {
        for text in ["$ github tutorial", "$ pipeline retry", "$ pythonic style"] {
            #expect(self.cleaner.stripPromptPrefixes(text) == nil)
            let config = TrimConfig(aggressiveness: level, preserveBlankLines: false, removeBoxDrawing: true)
            #expect(self.cleaner.transform(text, config: config).trimmed == text)
        }
    }

    @Test
    func `still flattens an exact git pip or python command`() {
        let config = TrimConfig(aggressiveness: .normal, preserveBlankLines: false, removeBoxDrawing: false)
        #expect(self.cleaner.transformIfCommand("git status\n--short", config: config) == "git status --short")
        #expect(self.cleaner.transformIfCommand("pip install\n--upgrade", config: config) == "pip install --upgrade")
        #expect(self.cleaner
            .transformIfCommand("python script.py\n--help", config: config) == "python script.py --help")
        #expect(self.cleaner.transformIfCommand("pip3 install\nrequests", config: config) == "pip3 install requests")
        #expect(self.cleaner
            .transformIfCommand("python3.11 script.py\nargument", config: config) == "python3.11 script.py argument")
        #expect(self.cleaner
            .transformIfCommand("python3.14t script.py\nargument", config: config) == "python3.14t script.py argument")
        #expect(self.cleaner.stripPromptPrefixes("$ gitk") == "gitk")
        #expect(self.cleaner.stripPromptPrefixes("$ pipx install black") == "pipx install black")
        #expect(self.cleaner.stripPromptPrefixes("$ python3 --version") == "python3 --version")
        #expect(self.cleaner.stripPromptPrefixes("$ pip install requests") == "pip install requests")
    }

    @Test(arguments: [
        ("$ git status", "git status"),
        ("$ gitk", "gitk"),
        ("$ GIT status", "GIT status"),
        ("# Make clean", "Make clean"),
        ("# brew upgrade", "brew upgrade"),
        ("$\tpython3 --version", "python3 --version"),
        ("  $ ./script", "  ./script"),
    ])
    func `strips separated shell prompts`(text: String, expected: String) {
        #expect(self.cleaner.stripPromptPrefixes(text) == expected)
    }
}
