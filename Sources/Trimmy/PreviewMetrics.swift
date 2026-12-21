import Foundation

enum PreviewMetrics {
    static func prettyBadge(count: Int) -> String {
        " · \(self.formattedChars(count))"
    }

    static func displayString(_ text: String) -> String {
        text
            .replacingOccurrences(of: "\n", with: "⏎ ")
            .replacingOccurrences(of: "\t", with: "⇥ ")
    }

    static func visibleWhitespace(_ text: String) -> String {
        String(text.map { character in
            switch character {
            case " ": "·"
            case "\t": "⇥"
            case "\n": "⏎"
            default: character
            }
        })
    }

    private static func formattedChars(_ count: Int) -> String {
        count >= 1000 ? "\(self.kString(count)) chars" : "\(count) chars"
    }

    private static func kString(_ count: Int) -> String {
        let k = Double(count) / 1000.0
        return k >= 10 ? String(format: "%.0f", k) + "k" : String(format: "%.1f", k) + "k"
    }
}
