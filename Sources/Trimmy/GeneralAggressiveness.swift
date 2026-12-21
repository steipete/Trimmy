import Foundation
import TrimmyCore

public enum GeneralAggressiveness: String, CaseIterable, Identifiable, Codable, Sendable {
    case none
    case low
    case normal
    case high

    public var id: String {
        self.rawValue
    }

    public var title: String {
        self.coreAggressiveness?.title ?? "None (no command flattening)"
    }

    public var titleShort: String {
        self.coreAggressiveness?.titleShort ?? "None"
    }

    public var blurb: String {
        self.coreAggressiveness?.blurb
            ?? "Skip command flattening for non-terminal apps. Optional text reflow still applies."
    }

    public var coreAggressiveness: Aggressiveness? {
        switch self {
        case .none:
            nil
        case .low:
            .low
        case .normal:
            .normal
        case .high:
            .high
        }
    }
}
