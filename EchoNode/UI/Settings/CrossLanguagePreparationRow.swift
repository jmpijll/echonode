import Foundation
import SwiftUI
@preconcurrency import Translation

/// Exact `(source, target)` language pair for cross-language translation
/// preparation, used to discard stale completions when the user switches
/// languages mid-prepare.
nonisolated struct CrossLanguagePair: Equatable, Hashable {
    let sourceCode: String
    let targetCode: String
}

/// Unique identity of one translation-preparation attempt, binding both its
/// `TranslationSession.Configuration` and completion callback to an immutable
/// `(id, pair)` so an older attempt for the same pair can never clobber a newer one.
nonisolated struct CrossLanguagePreparationAttempt: Equatable, Hashable {
    let id: UUID
    let pair: CrossLanguagePair
}

/// Terminal outcome of one `session.prepareTranslation()` attempt.
nonisolated enum CrossLanguagePreparationOutcome: Equatable {
    case completed(LanguageAvailability.Status)
    case cancelled
    case failed(LanguageAvailability.Status?)
}

/// Pure state machine behind `CrossLanguagePreparationRow`: binds status
/// checks and download preparation to the exact active `(attemptID, pair)`,
/// ignores stale completions (including older attempts for the same pair),
/// and distinguishes failure from cancellation.
nonisolated struct CrossLanguagePreparationState: Equatable {
    var currentPair: CrossLanguagePair
    var status: LanguageAvailability.Status?
    var activeAttempt: CrossLanguagePreparationAttempt?
    var failedToPrepare = false

    var isPreparing: Bool {
        activeAttempt?.pair == currentPair
    }

    mutating func selectPair(_ pair: CrossLanguagePair) {
        guard pair != currentPair else { return }
        currentPair = pair
        status = nil
        activeAttempt = nil
        failedToPrepare = false
    }

    mutating func applyCheckedStatus(_ newStatus: LanguageAvailability.Status, for pair: CrossLanguagePair) {
        guard pair == currentPair else { return }
        status = newStatus
        if newStatus == .installed {
            failedToPrepare = false
        }
    }

    mutating func beginPreparation(
        for pair: CrossLanguagePair,
        id: UUID = UUID()
    ) -> CrossLanguagePreparationAttempt? {
        guard pair == currentPair, status == .supported, activeAttempt == nil else { return nil }
        let attempt = CrossLanguagePreparationAttempt(id: id, pair: pair)
        activeAttempt = attempt
        failedToPrepare = false
        return attempt
    }

    @discardableResult
    mutating func finishPreparation(
        _ outcome: CrossLanguagePreparationOutcome,
        for attempt: CrossLanguagePreparationAttempt
    ) -> Bool {
        guard activeAttempt == attempt else { return false }
        activeAttempt = nil
        guard attempt.pair == currentPair else { return false }
        switch outcome {
        case let .completed(newStatus):
            status = newStatus
            failedToPrepare = false
        case .cancelled:
            failedToPrepare = false
        case let .failed(newStatus):
            if let newStatus {
                status = newStatus
            }
            failedToPrepare = true
        }
        return true
    }

    /// Distinguishes user/task cancellation from an actual download or system failure.
    static func isCancellation(_ error: Error, taskCancelled: Bool) -> Bool {
        if taskCancelled || error is CancellationError {
            return true
        }
        let nsError = error as NSError
        if nsError.domain == NSCocoaErrorDomain, nsError.code == NSUserCancelledError {
            return true
        }
        if nsError.domain == NSURLErrorDomain, nsError.code == NSURLErrorCancelled {
            return true
        }
        return false
    }
}

/// The one place in this app that touches SwiftUI's `.translationTask`
/// modifier — Apple's only path to prompt the user for a language-pack
/// download (there is no headless way to trigger that first-time download).
/// `DictationTranslator`'s own runtime translate calls are otherwise fully
/// headless; this view exists purely to anchor that one system UI, and to
/// show whether the current source/target pair is ready.
///
/// `activeTask` starts `nil` (task inactive) and is only set when the
/// user taps Prepare — checking status alone (the `.task(id:)` below)
/// never triggers a download on its own, so opening Settings never
/// surprises the user with a system download prompt they didn't ask for.
struct CrossLanguagePreparationRow: View {
    private struct ActiveTranslationTask {
        let attempt: CrossLanguagePreparationAttempt
        let configuration: TranslationSession.Configuration
    }

    let sourceCode: String
    let targetCode: String

    @State private var activeTask: ActiveTranslationTask?
    @State private var state: CrossLanguagePreparationState

    init(sourceCode: String, targetCode: String) {
        self.sourceCode = sourceCode
        self.targetCode = targetCode
        _state = State(initialValue: CrossLanguagePreparationState(
            currentPair: CrossLanguagePair(sourceCode: sourceCode, targetCode: targetCode)
        ))
    }

    private var pair: CrossLanguagePair {
        CrossLanguagePair(sourceCode: sourceCode, targetCode: targetCode)
    }

    var body: some View {
        HStack {
            statusLabel
            Spacer()
            if state.isPreparing {
                ProgressView()
                    .controlSize(.small)
            }
            if state.status == .supported {
                Button("Prepare") {
                    startPreparation()
                }
                .disabled(state.isPreparing)
            }
        }
        .background {
            if let activeTask {
                TranslationPreparationTaskHost(
                    attempt: activeTask.attempt,
                    configuration: activeTask.configuration
                ) { outcome in
                    if state.finishPreparation(outcome, for: activeTask.attempt),
                       self.activeTask?.attempt.id == activeTask.attempt.id {
                        self.activeTask = nil
                    }
                }
                .id(activeTask.attempt.id)
            }
        }
        .onChange(of: pair) { _, newPair in
            state.selectPair(newPair)
            activeTask = nil
        }
        .task(id: pair) {
            let checkedPair = pair
            let checkedStatus = await LanguageAvailability().status(
                from: Locale.Language(identifier: checkedPair.sourceCode),
                to: Locale.Language(identifier: checkedPair.targetCode)
            )
            guard !Task.isCancelled else { return }
            state.applyCheckedStatus(checkedStatus, for: checkedPair)
        }
    }

    private func startPreparation() {
        let targetPair = pair
        guard let attempt = state.beginPreparation(for: targetPair) else { return }
        let configuration = TranslationSession.Configuration(
            source: Locale.Language(identifier: targetPair.sourceCode),
            target: Locale.Language(identifier: targetPair.targetCode)
        )
        activeTask = ActiveTranslationTask(attempt: attempt, configuration: configuration)
    }

    private var statusLabel: some View {
        Group {
            if state.failedToPrepare {
                Label("Couldn't download language pack", systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
            } else if let status = state.status {
                switch status {
                case .installed:
                    Label("Ready", systemImage: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                case .supported:
                    Text("Language pack not downloaded yet")
                        .foregroundStyle(.secondary)
                case .unsupported:
                    Text("This language pair isn't supported")
                        .foregroundStyle(.secondary)
                @unknown default:
                    Text("Checking…")
                        .foregroundStyle(.secondary)
                }
            } else {
                Text("Checking…")
                    .foregroundStyle(.secondary)
            }
        }
        .font(.callout)
    }
}

/// Hosts one immutable `(attempt, configuration)` pair so `.translationTask`
/// never reads mutable state from the parent row and switching back to the
/// same language pair always mounts a fresh host with a distinct `attempt.id`.
private struct TranslationPreparationTaskHost: View {
    let attempt: CrossLanguagePreparationAttempt
    let configuration: TranslationSession.Configuration
    let onFinish: (CrossLanguagePreparationOutcome) -> Void

    var body: some View {
        Color.clear
            .frame(width: 0, height: 0)
            .accessibilityHidden(true)
            .translationTask(configuration) { session in
                let resolvedSource = session.sourceLanguage ?? Locale.Language(identifier: attempt.pair.sourceCode)
                let resolvedTarget = session.targetLanguage ?? Locale.Language(identifier: attempt.pair.targetCode)
                do {
                    try await session.prepareTranslation()
                    let newStatus = await LanguageAvailability().status(from: resolvedSource, to: resolvedTarget)
                    onFinish(.completed(newStatus))
                } catch {
                    if CrossLanguagePreparationState.isCancellation(error, taskCancelled: Task.isCancelled) {
                        onFinish(.cancelled)
                    } else {
                        let newStatus = await LanguageAvailability().status(from: resolvedSource, to: resolvedTarget)
                        onFinish(.failed(newStatus))
                    }
                }
            }
    }
}
