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
        cursor = flagsWidthAndPrecisionEnd(characters, from: cursor)
        // The length modifier is part of the conversion: `%lld` and `%d` take
        // different argument types, so they must not compare equal.
        var end = cursor
        if end + 1 < characters.count, ["hh", "ll"].contains(String(characters[end ... end + 1])) {
            end += 2
        } else if end < characters.count, "hlqLjzt".contains(characters[end]) {
            end += 1
        }
        guard end < characters.count else { return (nil, end) }
        return (FormatPlaceholder(position: position, conversion: String(characters[cursor ... end])), end + 1)
    }

    /// Skips flags, field width and precision, stopping at the length modifier.
    private static func flagsWidthAndPrecisionEnd(_ characters: [Character], from start: Int) -> Int {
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
        return cursor
    }

    /// Positional arguments must map to the same conversion everywhere, so a
    /// translation may reorder them (naming them explicitly) but never swap
    /// their types, point outside the source's range or reuse one index for
    /// two arguments.
    static func agree(key: [FormatPlaceholder], translation: [FormatPlaceholder]) -> Bool {
        guard key.map(\.conversion).sorted() == translation.map(\.conversion).sorted() else { return false }
        return positions(key) == positions(translation)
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
