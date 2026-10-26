import Foundation

/// Nemotron's own tokenizer strips its `<xx-XX>` language-tag tokens before
/// returning text (`NemotronMultilingualTokenizer.decode`, vendored
/// FluidAudio) but leaves any other bracketed special token untouched, e.g.
/// `"...vanochtend<unk> We zijn het eens..."`. In the multilingual
/// vocabulary (`tokenizer.json`) this app uses, 39 of 40 bracketed tokens
/// are language tags already filtered upstream; the exception is `<unk>`
/// (the model's own out-of-vocabulary marker).
///
/// Same class of defensive post-process as `WhisperHallucinationFilter` —
/// decode-time model behavior this app's own code can't reach upstream
/// (FluidAudio is a vendored dependency), filtered on the way out instead.
/// Matches on the general bracketed-token shape rather than hardcoding
/// `<unk>` alone, since a future model/vocab revision could add another
/// special token FluidAudio's tokenizer doesn't know to strip — real
/// dictated speech essentially never contains literal `<...>` tag syntax.
nonisolated enum NemotronArtifactFilter {
    private static let bracketedTokenPattern = "<[^<>\\s]+>"

    static func stripLeakedTokens(_ text: String) -> String {
        guard text.contains("<") else { return text }
        let stripped = text.replacingOccurrences(of: bracketedTokenPattern, with: "", options: .regularExpression)
        return stripped
            .replacingOccurrences(of: " {2,}", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
