/// Pure prompt/instructions construction for the Foundation Models polish
/// step (M6), kept separate from `FoundationModelsPolisher` so it's
/// unit-testable without a live on-device model.
nonisolated enum PolishPromptBuilder {
    /// Whether AI polish is worth attempting at all — false skips straight
    /// to the rule pipeline's output with no model call.
    static func shouldAttempt(isAvailable: Bool, intensity: CleanupIntensity, text: String) -> Bool {
        isAvailable && intensity != .off && !text.isEmpty
    }

    static func instructions(intensity: CleanupIntensity, tone: ToneStyle) -> String {
        """
        You are a writing assistant polishing dictated text that has already had \
        filler words and self-corrections removed by an earlier pass. Rewrite the \
        given text so it reads naturally in a \(tone.promptDescription) tone, with \
        \(intensity.promptDescription) rewriting. Preserve the original meaning and \
        every factual detail exactly — do not add or remove information. If the text \
        is already formatted as a numbered or bulleted list, keep it as a list with \
        the same items and numbering — rewrite the wording of each item, not the \
        list structure. Output only the rewritten text: no preamble, quotation marks, \
        or explanation.
        """
    }

    /// Embeds `context` (text already present in the target field, if any)
    /// so the model can continue a sentence naturally instead of treating
    /// the dictation as an isolated fragment.
    static func prompt(text: String, context: String?) -> String {
        guard let context, !context.isEmpty else { return text }
        return """
        The following text is already in the field the user is dictating into:
        "\(context)"

        Continue naturally with this newly dictated text:
        "\(text)"
        """
    }
}
