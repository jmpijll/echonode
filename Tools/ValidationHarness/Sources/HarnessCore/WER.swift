import Foundation

/// Word Error Rate — the benchmark metric Harness 2.0 (M46) adds on top of
/// M44's transcript-collection gauntlet. Classic Levenshtein over normalized
/// word tokens: WER = (substitutions + insertions + deletions) / reference length.
///
/// Normalization deliberately keeps diacritics (Dutch/German/French/Spanish
/// need them to distinguish real words) and strips only case + punctuation —
/// FLEURS references arrive already lowercased/unpunctuated, and engine
/// output arrives cased/punctuated, so both sides normalize to the same shape.
public enum WER {
    static func tokens(_ text: String) -> [String] {
        text.lowercased()
            .map { $0.isLetter || $0.isNumber ? $0 : " " }
            .reduce(into: "") { $0.append($1) }
            .split(separator: " ")
            .map(String.init)
    }

    /// WER in [0, ∞) — can exceed 1.0 when the hypothesis inserts more words
    /// than the reference contains. An empty reference with a non-empty
    /// hypothesis counts as 1.0 per inserted word against a floor of 1.
    public static func compute(reference: String, hypothesis: String) -> Double {
        let ref = tokens(reference)
        let hyp = tokens(hypothesis)
        if ref.isEmpty, hyp.isEmpty {
            return 0
        }
        return Double(levenshtein(ref, hyp)) / Double(max(ref.count, 1))
    }

    /// Two-row dynamic-programming edit distance over word tokens.
    static func levenshtein(_ a: [String], _ b: [String]) -> Int {
        if a.isEmpty {
            return b.count
        }
        if b.isEmpty {
            return a.count
        }
        var previous = Array(0 ... b.count)
        var current = [Int](repeating: 0, count: b.count + 1)
        for i in 1 ... a.count {
            current[0] = i
            for j in 1 ... b.count {
                let cost = a[i - 1] == b[j - 1] ? 0 : 1
                current[j] = min(previous[j] + 1, current[j - 1] + 1, previous[j - 1] + cost)
            }
            swap(&previous, &current)
        }
        return previous[b.count]
    }
}

/// Deterministic RNG (SplitMix64) for reproducible corpus sampling — the
/// same seed always selects the same FLEURS subset, so two benchmark runs
/// are comparable and the regression gate is stable.
struct SplitMix64: RandomNumberGenerator {
    private var state: UInt64
    init(seed: UInt64) {
        state = seed
    }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}
