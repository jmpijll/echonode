import ApplicationServices

/// The two things that read a field back around an insertion: the field just
/// before (so undo and word learning can tell what the insertion changed) and
/// the field right after it. One place decides, in order, whether each read is
/// allowed at all, so nothing is read for a feature that may not read.
///
/// "Undo cleanup" reads only when cleanup changed the text. "Learn words from
/// my corrections" reads only while every one of its gates holds
/// (`CorrectionLearner.mayWatch`): checked before the first read, and again
/// after delivery, which can take long enough for the user to be elsewhere.
@MainActor struct InsertionReadback {
    let undo: CleanupUndoOffer
    let learner: CorrectionLearner

    /// The field as it is just before `capture` is delivered to `destination`.
    func target(for capture: CapturedDictation, to destination: InsertionDestination) -> InsertionTarget {
        undo.targetBeforeInserting(
            capture, element: destination.element, bundleID: destination.bundleID,
            alsoRead: learner.mayWatch(bundleID: destination.bundleID, url: destination.url, element: destination.element)
        )
    }

    /// Reads the field back once (if undo or learning needs it), starts word
    /// learning when it may, and returns the undo offer when there is one.
    func finish(
        _ capture: CapturedDictation, delivery: InsertionDelivery, target: InsertionTarget, to destination: InsertionDestination,
        entry: DictationHistoryEntry?
    ) -> PendingCleanupUndo? {
        let learns = target.before != nil
            && learner.mayWatch(bundleID: destination.bundleID, url: destination.url, element: destination.element)
        let wantsUndo = CleanupUndoOffer.canUndo(capture)
        guard learns || wantsUndo else { return nil }
        let anchor = undo.anchor(for: capture, delivery: delivery, target: target)
        if learns, let anchor {
            learner.begin(watching: anchor, url: destination.url)
        }
        return wantsUndo ? undo.pending(for: capture, delivery: delivery, anchor: anchor, entry: entry) : nil
    }
}
