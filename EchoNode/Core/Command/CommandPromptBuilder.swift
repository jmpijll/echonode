/// Pure prompt/instructions construction for Command Mode (M7), kept
/// separate from `CommandModelSession` so it's unit-testable without a
/// live on-device model.
nonisolated enum CommandPromptBuilder {
    static func instructions() -> String {
        """
        You follow a single spoken instruction about text: either rewriting \
        text the user has selected, or generating new text from scratch when \
        nothing is selected. Output only the resulting text: no preamble, \
        quotation marks, or explanation of what you did.
        """
    }

    /// `selectedText` nil or empty means "generate inline" rather than
    /// "rewrite the selection" — the two Command Mode behaviors per ADR 0006.
    static func prompt(instruction: String, selectedText: String?) -> String {
        guard let selectedText, !selectedText.isEmpty else {
            return "Generate text for this instruction: \"\(instruction)\""
        }
        return """
        Selected text: "\(selectedText)"

        Instruction: \(instruction)

        Rewrite the selected text according to the instruction.
        """
    }
}
