import Foundation

/// Finds the static `String(localized:)` literals in a Swift source file so
/// `LocalizationIntegrityTests` can prove every runtime key has a catalog
/// entry. Interpolations become the `%@` they produce at runtime; expressions
/// the compiler resolves dynamically (`String(localized: someValue)`) are
/// deliberately skipped, and a literal this parser cannot read is reported
/// instead of silently ignored.
enum SwiftSourceScanner {
    struct Literal {
        let key: String
        let file: String
        let line: Int
    }

    static func localizedKeys(in source: String, file: String) -> (keys: [Literal], unparseable: [String]) {
        let characters = Array(source)
        let needle = Array("String(localized:")
        var keys: [Literal] = []
        var unparseable: [String] = []
        var search = 0
        while let match = firstIndex(of: needle, in: characters, from: search) {
            let line = characters[..<match].reduce(1) { $1 == "\n" ? $0 + 1 : $0 }
            var cursor = match + needle.count
            while cursor < characters.count, characters[cursor].isWhitespace {
                cursor += 1
            }
            if isTripleQuote(characters, at: cursor) {
                guard let literal = multilineLiteral(characters, from: cursor + 3) else {
                    unparseable.append("\(file):\(line) multiline literal")
                    search = cursor + 3
                    continue
                }
                keys.append(Literal(key: literal.text, file: file, line: line))
                search = literal.end
            } else if cursor < characters.count, characters[cursor] == "\"" {
                guard let literal = singleLineLiteral(characters, from: cursor) else {
                    unparseable.append("\(file):\(line) string literal")
                    search = cursor + 1
                    continue
                }
                keys.append(Literal(key: literal.text, file: file, line: line))
                search = literal.end
            } else {
                search = cursor
            }
        }
        return (keys, unparseable)
    }

    private struct Parsed {
        let text: String
        let end: Int
    }

    private static func isTripleQuote(_ characters: [Character], at index: Int) -> Bool {
        index + 2 < characters.count
            && characters[index] == "\"" && characters[index + 1] == "\"" && characters[index + 2] == "\""
    }

    private static func firstIndex(of needle: [Character], in characters: [Character], from start: Int) -> Int? {
        guard !needle.isEmpty, start <= characters.count - needle.count else { return nil }
        for candidate in start ... characters.count - needle.count
            where Array(characters[candidate ..< candidate + needle.count]) == needle {
            return candidate
        }
        return nil
    }

    private static func singleLineLiteral(_ characters: [Character], from quote: Int) -> Parsed? {
        var cursor = quote + 1
        var body: [Character] = []
        while cursor < characters.count {
            if characters[cursor] == "\\", cursor + 1 < characters.count {
                let end = characters[cursor + 1] == "("
                    ? endOfInterpolation(characters, from: cursor + 2)
                    : min(cursor + 2, characters.count)
                body.append(contentsOf: characters[cursor ..< end])
                cursor = end
                continue
            }
            if characters[cursor] == "\"" {
                return Parsed(text: decode(body), end: cursor + 1)
            }
            body.append(characters[cursor])
            cursor += 1
        }
        return nil
    }

    private static func multilineLiteral(_ characters: [Character], from content: Int) -> Parsed? {
        var close = content
        while !isTripleQuote(characters, at: close) {
            guard close + 2 < characters.count else { return nil }
            close += 1
        }
        let raw = String(characters[content ..< close]).components(separatedBy: "\n")
        guard raw.count >= 2, raw[0].isEmpty, let closingIndent = raw.last,
              closingIndent.allSatisfy({ $0 == " " || $0 == "\t" })
        else { return nil }
        // The closing delimiter's indentation is stripped from every line; a
        // trailing `\` joins with the next line and contributes no newline.
        var body = ""
        for line in raw.dropFirst().dropLast() {
            let stripped = line.hasPrefix(closingIndent) ? String(line.dropFirst(closingIndent.count)) : line
            if stripped.hasSuffix("\\"), stripped.filter({ $0 == "\\" }).count % 2 == 1 {
                body += stripped.dropLast()
            } else {
                body += stripped + "\n"
            }
        }
        if body.hasSuffix("\n") {
            body.removeLast()
        }
        return Parsed(text: decode(Array(body)), end: close + 3)
    }

    /// Decodes Swift literal escapes and turns each interpolation into the
    /// `%@` the String Catalog key uses at runtime.
    private static func decode(_ body: [Character]) -> String {
        var text = ""
        var cursor = 0
        while cursor < body.count {
            guard body[cursor] == "\\", cursor + 1 < body.count else {
                text.append(body[cursor])
                cursor += 1
                continue
            }
            let escape = body[cursor + 1]
            if escape == "u", cursor + 2 < body.count, body[cursor + 2] == "{",
               let closing = body[(cursor + 3)...].firstIndex(of: "}"),
               let scalar = UInt32(String(body[(cursor + 3) ..< closing]), radix: 16),
               let unicode = UnicodeScalar(scalar) {
                text.unicodeScalars.append(unicode)
                cursor = closing + 1
            } else if escape == "(" {
                text += "%@"
                cursor = endOfInterpolation(body, from: cursor + 2)
            } else {
                text.append(escaped(escape))
                cursor += 2
            }
        }
        return text
    }

    private static func escaped(_ escape: Character) -> Character {
        switch escape {
        case "n": "\n"
        case "t": "\t"
        case "r": "\r"
        case "0": "\0"
        default: escape
        }
    }

    /// Consumes a balanced `(…)` interpolation body, skipping any string
    /// literal inside it so a paren in that string cannot end it early.
    private static func endOfInterpolation(_ body: [Character], from start: Int) -> Int {
        var cursor = start
        var depth = 1
        var inString = false
        while cursor < body.count, depth > 0 {
            let character = body[cursor]
            if inString {
                if character == "\\" {
                    cursor += 1
                } else if character == "\"" {
                    inString = false
                }
            } else if character == "\"" {
                inString = true
            } else if character == "(" {
                depth += 1
            } else if character == ")" {
                depth -= 1
            }
            cursor += 1
        }
        return cursor
    }
}
