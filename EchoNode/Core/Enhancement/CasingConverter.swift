import Foundation

/// A code identifier casing convention (M24). Deliberately **not** wrapped
/// in `String(localized:)` — like `TranscriptionEngineKind.technicalName`,
/// these are universal programming terms (a Dutch developer says
/// "camelCase" too, not a translation of it), and `displayName` is always
/// read from a variable here, never a literal, so SwiftUI never routes it
/// through the String Catalog regardless.
nonisolated enum CasingStyle: String, CaseIterable, Identifiable {
    case camelCase
    case snakeCase
    case pascalCase
    case kebabCase

    var id: String {
        rawValue
    }

    var displayName: String {
        switch self {
        case .camelCase: "camelCase"
        case .snakeCase: "snake_case"
        case .pascalCase: "PascalCase"
        case .kebabCase: "kebab-case"
        }
    }
}

/// Deterministic casing conversion for the M24 "Code-aware dictation"
/// Transforms menu — camelCase/snake_case/PascalCase/kebab-case each have
/// exactly one correct answer per input, so this is built as a pure,
/// tested function the same way the rest of the enhancement pipeline is,
/// rather than left to an on-device model's probabilistic instruction
/// following (`CommandModeCoordinator.runCasing` calls this directly,
/// with no Foundation Models call at all — it even works when Apple
/// Intelligence is unavailable, unlike every other Command-Mode-adjacent
/// action in this codebase).
nonisolated enum CasingConverter {
    static func convert(_ text: String, to style: CasingStyle) -> String {
        let words = tokenize(text)
        guard !words.isEmpty else { return text }
        switch style {
        case .camelCase:
            return ([words[0].lowercased()] + words.dropFirst().map(\.capitalized)).joined()
        case .pascalCase:
            return words.map(\.capitalized).joined()
        case .snakeCase:
            return words.map { $0.lowercased() }.joined(separator: "_")
        case .kebabCase:
            return words.map { $0.lowercased() }.joined(separator: "-")
        }
    }

    /// Splits on whitespace/underscores/hyphens (dictated words, or an
    /// already-`snake_case`/`kebab-case` identifier), and on camelCase/
    /// PascalCase word boundaries — a lowercase-or-digit-to-uppercase
    /// transition, or an acronym-to-word transition ("HTTPServer" →
    /// "HTTP", "Server") — so re-casing an already-cased identifier works
    /// too, not just space-separated dictated words. `.capitalized`
    /// lowercases the rest of each word, which means converting *to*
    /// PascalCase/camelCase always normalizes an input acronym's casing
    /// ("HTTP" → "Http") rather than preserving it — a deliberate,
    /// documented simplification for this "light version first" milestone,
    /// not a bug.
    private static func tokenize(_ text: String) -> [String] {
        var words: [String] = []
        var current = ""
        let chars = Array(text)
        for (index, char) in chars.enumerated() {
            if char == "_" || char == "-" || char.isWhitespace {
                if !current.isEmpty {
                    words.append(current)
                    current = ""
                }
                continue
            }
            if char.isUppercase, !current.isEmpty, index > 0 {
                let previous = chars[index - 1]
                let nextIsLower = index + 1 < chars.count && chars[index + 1].isLowercase
                let isBoundary = previous.isLowercase || previous.isNumber || (previous.isUppercase && nextIsLower)
                if isBoundary {
                    words.append(current)
                    current = ""
                }
            }
            current.append(char)
        }
        if !current.isEmpty {
            words.append(current)
        }
        return words
    }
}
