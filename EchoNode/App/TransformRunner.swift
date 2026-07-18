import ApplicationServices
import Foundation

/// The selection-rewrite tail of `CommandModeCoordinator`'s `runTransform`
/// (M16) and `runCasing` (M24): computing the rewritten text, then
/// inserting + recording it. Extracted out of `CommandModeCoordinator`
/// (M24) purely to stay under SwiftLint's file-length limit — the same
/// reasoning `DictationEnhancer` (M19) already used for
/// `DictationCoordinator`. `CommandModeCoordinator` still owns all state
/// (`lastOutcome`, `isRunningTransform`, the `AppState` phase transitions
/// around insertion) and calls through this only for the actual work, so
/// the original ordering — compute the outcome, transition to
/// `.inserting` only if it succeeded, then insert — is unchanged.
@MainActor
final class TransformRunner {
    private let insertion: InsertionService
    private let history: HistoryStore

    init(insertion: InsertionService, history: HistoryStore) {
        self.insertion = insertion
        self.history = history
    }

    /// Runs a saved Transform preset's instruction via Foundation Models.
    /// Does not insert/record — the caller decides whether/when to, since
    /// that only happens for a successful `.transformCompleted` outcome.
    func presetOutcome(_ preset: TransformPreset, selection: String, commandSession: CommandModelSession) async -> CommandOutcome {
        guard let result = await commandSession.run(instruction: preset.instruction, selectedText: selection) else {
            return .unavailable
        }
        return .transformCompleted(presetName: preset.name, text: result)
    }

    /// Inserts a Transform/casing result into the frontmost app and
    /// records it to history. Deliberately skips `CorrectionHeuristic`:
    /// that heuristic detects "the user spoke the right word to fix a
    /// mishearing," which doesn't apply to a deliberate preset rewrite or
    /// a casing conversion. `engineTag` distinguishes a saved Transform
    /// ("transform") from a deterministic casing conversion ("casing") in
    /// the History tab's engine attribution — neither is a real
    /// `TranscriptionEngineKind`, so `HistorySettingsTab`'s
    /// `TranscriptionEngineKind(rawValue:)` lookup already handles either
    /// gracefully (no badge shown).
    func insertAndRecord(_ text: String, rawText: String, targeting bundleID: String?, element: AXUIElement?, engineTag: String) async {
        let method = await insertion.insert(text, targeting: bundleID, element: element)
        if method == nil {
            Log.insertion.warning("Could not insert Transform result into the focused app")
        }
        history.record(text: text, rawText: rawText, targetAppBundleID: bundleID, duration: 0, engine: engineTag)
    }
}
