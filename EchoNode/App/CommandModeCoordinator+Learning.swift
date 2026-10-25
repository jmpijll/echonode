/// Split out of `CommandModeCoordinator` to keep that file under the
/// file-length ceiling.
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
        guard inserted, let selection,
              CorrectionHeuristic.isLikelyCorrection(selection: selection, result: result.text)
        else {
            return false
        }
        dictionary.learn(phrase: selection, correction: result.text)
        Log.ai.info("Learned a personal dictionary correction from Command Mode")
        return true
    }
}
