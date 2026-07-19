import Foundation

/// Nemotron's own tokenizer strips its `<xx-XX>` language-tag tokens before
/// returning text (`NemotronMultilingualTokenizer.decode`, vendored
/// FluidAudio) but leaves any other bracketed special token untouched — a
/// real, reproduced leak during M33 research (`docs/RESEARCH.md`):
/// `"...vanochtend<unk> We zijn het eens..."`. Auditing the real downloaded
/// vocabulary (`tokenizer.json`, the "multilingual" ship this app actually
/// uses) confirmed the scope: of 40 bracketed tokens, 39 are language tags
/// already filtered upstream, and exactly one, `<unk>` (the model's own
/// out-of-vocabulary marker), is not.
///
/// Same class of defensive post-process as `WhisperHallucinationFilter`
/// (M31) — decode-time model behavior this app's own code can't reach
/// upstream (FluidAudio is a vendored dependency), filtered on the way out
/// instead. Matches on the general bracketed-token shape rather than
/// hardcoding `<unk>` alone, since a future model/vocab revision could add
/// another special token FluidAudio's own tokenizer doesn't yet know to
/// strip — real dictated speech essentially never legitimately contains
/// literal `<...>` tag syntax, so this is a safe general heuristic, not
/// just a narrow fix for the one instance found.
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
