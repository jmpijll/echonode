import Foundation

/// A parsed `Localizable.xcstrings`, kept independent of the test host's
/// bundle so `LocalizationIntegrityTests` can inspect the source-tree copy.
struct LocalizationCatalog {
    enum Value: Equatable {
        case unit(String)
        /// Plural categories (`one`, `other`, …) to their translated text.
        case plural([String: String])

        var texts: [String] {
            switch self {
            case let .unit(value): [value]
            case let .plural(values): [String](values.values)
            }
        }
    }

    private enum ReadError: Error, CustomStringConvertible {
        case notACatalog(URL)

        var description: String {
            switch self {
            case let .notACatalog(url): "\(url.lastPathComponent) is not a String Catalog object"
            }
        }
    }

    let sourceLanguage: String
    let entries: [String: [String: Value]]
    /// Keys or language entries that are not a readable string unit or plural.
    let malformed: [String]

    init(url: URL) throws {
        let object = try JSONSerialization.jsonObject(with: Data(contentsOf: url))
        guard let root = object as? [String: Any], let strings = root["strings"] as? [String: Any] else {
            throw ReadError.notACatalog(url)
        }
        sourceLanguage = root["sourceLanguage"] as? String ?? ""
        var entries: [String: [String: Value]] = [:]
        var malformed: [String] = []
        for (key, rawEntry) in strings {
            guard let entry = rawEntry as? [String: Any],
                  let localizations = entry["localizations"] as? [String: Any]
            else {
                malformed.append(key)
                continue
            }
            var byLanguage: [String: Value] = [:]
            for (language, rawLocalization) in localizations {
                if let value = Self.value(rawLocalization) {
                    byLanguage[language] = value
                } else {
                    malformed.append("\(key) [\(language)]")
                }
            }
            entries[key] = byLanguage
        }
        self.entries = entries
        self.malformed = malformed
    }

    private static func value(_ raw: Any) -> Value? {
        guard let localization = raw as? [String: Any] else { return nil }
        if let unit = localization["stringUnit"] as? [String: Any], let value = unit["value"] as? String {
            return value.isEmpty ? nil : .unit(value)
        }
        guard let variations = localization["variations"] as? [String: Any],
              let plural = variations["plural"] as? [String: Any]
        else { return nil }
        var values: [String: String] = [:]
        for (category, rawVariation) in plural {
            guard let variation = rawVariation as? [String: Any],
                  let unit = variation["stringUnit"] as? [String: Any],
                  let value = unit["value"] as? String, !value.isEmpty
            else { return nil }
            values[category] = value
        }
        return values.isEmpty ? nil : .plural(values)
    }
}

// MARK: - Format specifiers

struct FormatPlaceholder: Equatable {
    /// `%1$@`'s explicit index; `nil` for the implicit `%@` form.
    let position: Int?
    let conversion: String
}

/// Parses printf-style placeholders (`%@`, `%lld`, `%1$@`, `%.2f`, …) so a
/// translation cannot silently add, drop, retype or renumber an argument.
enum FormatSpecifiers {
    /// Escaped `%%` is a literal percent, never an argument.
    static func parse(_ text: String) -> [FormatPlaceholder] {
        let characters = Array(text)
        var placeholders: [FormatPlaceholder] = []
        var index = 0
        while index < characters.count {
            let scanned = scan(characters, at: index)
            if let placeholder = scanned.placeholder {
                placeholders.append(placeholder)
            }
            index = scanned.end
        }
        return placeholders
    }

    /// Reads the `%` at `index`, if it starts one. `end` is always past it, so
    /// a `%%` escape is consumed without becoming a placeholder.
    private static func scan(_ characters: [Character], at index: Int) -> (placeholder: FormatPlaceholder?, end: Int) {
        guard characters[index] == "%", index + 1 < characters.count else { return (nil, index + 1) }
        if characters[index + 1] == "%" {
            return (nil, index + 2)
        }
        var cursor = index + 1
        var position: Int?
        var digits = ""
        while cursor < characters.count, characters[cursor].isNumber {
            digits.append(characters[cursor])
            cursor += 1
        }
        if !digits.isEmpty, cursor < characters.count, characters[cursor] == "$" {
            position = Int(digits)
            cursor += 1
        } else {
            cursor = index + 1
        }
        cursor = skipFlagsWidthAndLength(characters, from: cursor)
        guard cursor < characters.count else { return (nil, cursor) }
        return (FormatPlaceholder(position: position, conversion: String(characters[cursor])), cursor + 1)
    }

    private static func skipFlagsWidthAndLength(_ characters: [Character], from start: Int) -> Int {
        var cursor = start
        while cursor < characters.count, "-+ 0#'".contains(characters[cursor]) {
            cursor += 1
        }
        while cursor < characters.count, characters[cursor].isNumber {
            cursor += 1
        }
        if cursor < characters.count, characters[cursor] == "." {
            cursor += 1
            while cursor < characters.count, characters[cursor].isNumber {
                cursor += 1
            }
        }
        if cursor + 1 < characters.count, ["hh", "ll"].contains(String(characters[cursor ... cursor + 1])) {
            return cursor + 2
        }
        if cursor < characters.count, "hlqLjzt".contains(characters[cursor]) {
            return cursor + 1
        }
        return cursor
    }

    /// A translation may reorder arguments only by naming them explicitly;
    /// otherwise the ordered conversions must match the source exactly.
    static func agree(key: [FormatPlaceholder], translation: [FormatPlaceholder]) -> Bool {
        let keyConversions = key.map(\.conversion)
        let translationConversions = translation.map(\.conversion)
        guard keyConversions.sorted() == translationConversions.sorted() else { return false }
        guard keyConversions != translationConversions else { return true }
        let namesArguments = key.contains { $0.position != nil } || translation.contains { $0.position != nil }
        return namesArguments && positions(key) == positions(translation)
    }

    static func describe(_ placeholders: [FormatPlaceholder]) -> String {
        guard !placeholders.isEmpty else { return "no arguments" }
        return placeholders
            .map { ($0.position.map { "\($0)$" } ?? "") + "%" + $0.conversion }
            .joined(separator: " ")
    }

    /// Position to conversion, filling in implicit ordering for a mixed list.
    private static func positions(_ placeholders: [FormatPlaceholder]) -> [Int: String] {
        var positions: [Int: String] = [:]
        var implicit = 1
        for placeholder in placeholders {
            let position: Int
            if let explicit = placeholder.position {
                position = explicit
            } else {
                while positions[implicit] != nil {
                    implicit += 1
                }
                position = implicit
            }
            positions[position] = placeholder.conversion
            implicit = position + 1
        }
        return positions
    }
}
