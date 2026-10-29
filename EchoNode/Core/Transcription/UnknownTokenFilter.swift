import Foundation

/// Removes the literal `<unk>` marker Parakeet Ultra writes into transcripts,
/// and nothing else.
///
/// In the harness audition (72 real occurrences) the marker stood in for a
/// character the vocabulary lacks: a dash or bracket between words, an
/// opening or closing quote or bracket against a word (`<unk>Wells<unk>`,
/// `GPP<unk>.`), or a dash between numbers (`1000<unk>1300`). Deleting it is right for all but the last kind, where it
/// would fuse two numbers, so a marker with a letter or digit on both sides
/// becomes a space and every other marker becomes nothing. Other angle-bracket
/// text, such as a dictated `<div>`, is left alone.
///
/// Since FluidAudio 0.18.0 (#1054) the SDK drops the marker's token before it
/// builds Ultra's text, so this filter normally finds nothing. It stays for
/// any path that still emits the marker. The number case can no longer be
/// recovered here: `1000<unk>1300` now arrives as `10001300`. A spaced marker
/// leaves a doubled space, which `TextNormalizer` collapses for dictation and
/// file transcription.
///
/// Compiled into the validation harness too (symlinked), so the audition
/// scores exactly what the app ships.
nonisolated enum UnknownTokenFilter {
    static let marker = "<unk>"

    static func strip(_ text: String) -> String {
        guard text.contains(marker) else { return text }
        var result = ""
        var cursor = text.startIndex
        for range in text.ranges(of: /(?:<unk>)+/) {
            result += text[cursor ..< range.lowerBound]
            let before = result.last
            let after = text[range.upperBound...].first
            if let before, let after, before.isLetterOrNumber, after.isLetterOrNumber {
                result += " "
            }
            cursor = range.upperBound
        }
        result += text[cursor...]
        return result
            .replacingOccurrences(of: " {2,}", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// `true` for a token-timing entry that is the marker itself (the SDK may
    /// carry a leading word-boundary mark on it).
    static func isMarker(_ token: String) -> Bool {
        token.replacingOccurrences(of: "▁", with: "").trimmingCharacters(in: .whitespaces) == marker
    }
}

private extension Character {
    nonisolated var isLetterOrNumber: Bool {
        isLetter || isNumber
    }
}
