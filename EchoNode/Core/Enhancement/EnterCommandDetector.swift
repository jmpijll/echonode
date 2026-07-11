import Foundation

/// Result of scanning a transcript for the "press enter" spoken command.
nonisolated struct EnterCommandExtraction: Equatable {
    let text: String
    let shouldPressEnter: Bool
}

/// Detects and strips the "press enter" / "press return" spoken command so
/// `DictationCoordinator` can synthesize a Return keystroke after insertion
/// instead of typing the phrase itself.
nonisolated enum EnterCommandDetector {
    private static let regex: NSRegularExpression = {
        let pattern = "\\b(?:press enter|press return)\\b[,.!]?\\s*"
        // The pattern is a fixed literal alternation, so it is always valid.
        // swiftlint:disable:next force_try
        return try! NSRegularExpression(pattern: pattern, options: .caseInsensitive)
    }()

    static func extract(from text: String) -> EnterCommandExtraction {
        let range = NSRange(text.startIndex..., in: text)
        guard regex.firstMatch(in: text, range: range) != nil else {
            return EnterCommandExtraction(text: text, shouldPressEnter: false)
        }
        let stripped = regex.stringByReplacingMatches(in: text, range: range, withTemplate: "")
        return EnterCommandExtraction(text: stripped.trimmingCharacters(in: .whitespaces), shouldPressEnter: true)
    }
}
