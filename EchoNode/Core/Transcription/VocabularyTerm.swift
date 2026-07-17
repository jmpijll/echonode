import SwiftData

/// A term to boost during transcription (M22, "ASR-level custom vocabulary")
/// — a name, product, or piece of jargon the ASR backends commonly mishear,
/// distinct from `DictionaryEntry`: a dictionary entry is an exact-text
/// find/replace pair applied *after* transcription, while a vocabulary term
/// is matched *acoustically* (Parakeet/Nemotron, via FluidAudio's CTC
/// rescoring) or used as a soft decode-time hint (Whisper, via
/// `DecodingOptions.promptTokens) — see `docs/RESEARCH.md`'s M22 entries for
/// why the two features don't collapse into one.
@Model
final class VocabularyTerm {
    /// The canonical form — what gets substituted in when a match fires.
    var text: String
    /// Comma-separated alternate spellings/phonetic variants (e.g.
    /// "Haagen-Dazs, Hagen-Das" for "Häagen-Dazs") — a single free-text
    /// field, parsed at read time, rather than a nested relationship,
    /// matching how a user would naturally type this into one field.
    var aliasesText: String
    /// Preserves the user's own arrangement order — SwiftData doesn't
    /// guarantee insertion order for a plain unsorted fetch.
    var sortOrder: Int

    init(text: String, aliasesText: String = "", sortOrder: Int) {
        self.text = text
        self.aliasesText = aliasesText
        self.sortOrder = sortOrder
    }

    /// `aliasesText` split on commas, trimmed, empty entries dropped.
    var aliases: [String] {
        aliasesText
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }
}
