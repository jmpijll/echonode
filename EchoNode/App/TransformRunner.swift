import ApplicationServices
import Foundation

/// The selection-rewrite tail of `CommandModeCoordinator`'s `runTransform`
/// and `runCasing`: computing the rewritten text, then
/// inserting + recording it. `CommandModeCoordinator` owns all state
/// (`lastOutcome`, the `AppState` phase transitions around insertion) and
/// calls through this only for the actual work, so the ordering — compute
/// the outcome, transition to `.inserting` only if it succeeded, then
/// insert — stays in one place.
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
    /// that only happens for a successful `.transformCompleted` outcome. A
    /// failure keeps the selection untouched and names what actually went
    /// wrong instead of blaming availability for all of them.
    func presetOutcome(_ preset: TransformPreset, selection: String, commandSession: any CommandModelRunning) async -> CommandOutcome {
        switch await commandSession.run(instruction: preset.instruction, selectedText: selection) {
        case let .succeeded(text): .transformCompleted(presetName: preset.name, text: text)
        case .unavailable: .unavailable
        case .contextTooLong: .contextTooLong
        case .cancelled: .cancelled
        case .emptyOutput: .emptyOutput
        case let .failed(detail): .generationFailed(detail)
        }
    }

    /// Inserts a Transform/casing result into the frontmost app and
    /// records it to history. Deliberately skips `CorrectionHeuristic`:
    /// that heuristic detects "the user spoke the right word to fix a
    /// mishearing," which doesn't apply to a deliberate preset rewrite or
    /// a casing conversion. `engineTag` distinguishes a saved Transform
    /// ("transform") from a deterministic casing conversion ("casing") in
    /// the Library's engine attribution — neither is a real
    /// `TranscriptionEngineKind`, so `HistoryRow`'s
    /// `TranscriptionEngineKind(rawValue:)` lookup already handles either
    /// gracefully (no badge shown).
    @discardableResult
    func insertAndRecord(
        _ text: String, rawText: String, targeting bundleID: String?, element: AXUIElement?, engineTag: String
    ) async -> HUDFlash? {
        let delivery = await insertion.insert(text, targeting: bundleID, element: element)
        if !delivery.succeeded {
            Log.insertion.warning("Could not insert Transform result into the focused app")
        }
        history.record(text: text, rawText: rawText, targetAppBundleID: bundleID, duration: 0, engine: engineTag)
        if !history.lastSaveSucceeded {
            return delivery == .failed ? .insertionAndHistorySaveFailed : .historySaveFailed
        }
        return delivery == .copiedToClipboard ? .copiedToClipboard : nil
    }
}
