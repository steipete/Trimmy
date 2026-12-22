---
summary: "Headless CLI for trimming text without launching the UI"
read_when:
  - Using Trimmy in scripts or CI
  - Trimming text via stdin or files without the menu bar app
---

# Trimmy CLI

`TrimmyCLI` is a headless trimmer that uses the same heuristics as the app. It reads from a file or stdin and writes the trimmed text to stdout (or JSON).

## Usage

Run the CLI from a checkout with Swift 6.3 or later.

```sh
printf '%s\n' 'echo hello \' '  world' | swift run TrimmyCLI --trim - --force --json
```

The JSON reports `echo hello world` as the trimmed command. To read a file, use `swift run TrimmyCLI --trim notes.txt`.

On macOS, **Settings → Advanced → Install CLI** links the packaged helper to `/usr/local/bin/trimmy` and `/opt/homebrew/bin/trimmy`. After authorization, use `trimmy --help`.

## Options
- `--trim <file>`: input file (use `-` or omit to read stdin)
- `--force, -f`: force High aggressiveness
- `--aggressiveness {low|normal|high}`
- `--preserve-blank-lines` / `--no-preserve-blank-lines`
- `--remove-box-drawing` / `--keep-box-drawing`
- `--json`: emit `{original, trimmed, transformed}`
- `--version, -v`: print Trimmy CLI version
- `--help, -h`: show help

`-` also selects stdin on its own. Qualify a filename that matches an option, such as `./-f`, to treat it as a file. Unknown arguments and invalid sensitivity levels produce an error before input is read.

## Exit codes
- `0`: the cleaner changed the text
- `1`: invalid arguments / no input / read error
- `2`: the cleaner did not change the text
- `3`: JSON encoding error

Text mode preserves an existing line ending, including LF, CRLF and CR. It adds a final LF only when the result has no trailing newline. That added newline does not count as a change. JSON uses the same exit codes.

Read failures identify the input file or stdin and report the underlying error. Input must be valid UTF-8; invalid bytes are a read error, while an empty stdin stream reports that no input was provided.
