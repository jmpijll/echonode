/// Dictionary auto-learning for `CommandModeCoordinator`.
extension CommandModeCoordinator {
    /// Auto-learns a personal dictionary correction when the rewrite looks
    /// like one — but only once the text actually reached the field. A failed
    /// insertion is not evidence the user accepted the correction, and
    /// learning it would change later dictations for a rewrite that never
    /// happened. Returns whether an entry was learned.
    @discardableResult
    static func learnCorrection(
        from result: CommandResult, replacing selection: String?, inserted: Bool, into dictionary: DictionaryStore
    ) -> Bool {
        guard inserted, let selection else { return false }
        // A double-click selection can include the following space; storing it
        // verbatim would make `PhraseReplacer` consume that space at every
        // later match ("I saw jimmy today" → "I saw Jamietoday").
        let phrase = selection.trimmingCharacters(in: .whitespacesAndNewlines)
        let correction = result.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !phrase.isEmpty, !correction.isEmpty,
              CorrectionHeuristic.isLikelyCorrection(selection: phrase, result: correction),
              dictionary.learn(phrase: phrase, correction: correction) != nil
        else {
            return false
        }
        Log.ai.info("Learned a personal dictionary correction from Command Mode")
        return true
    }
}
