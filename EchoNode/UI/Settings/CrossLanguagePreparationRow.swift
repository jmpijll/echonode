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

/// Terminal outcome of one `session.prepareTranslation()` attempt.
nonisolated enum CrossLanguagePreparationOutcome: Equatable {
    case completed(LanguageAvailability.Status)
    case cancelled
    case failed(LanguageAvailability.Status?)
}

/// Pure state machine behind `CrossLanguagePreparationRow`: binds status
/// checks and download preparation to the exact active `(source, target)` pair,
/// ignores stale completions, and distinguishes failure from cancellation.
nonisolated struct CrossLanguagePreparationState: Equatable {
    var currentPair: CrossLanguagePair
    var status: LanguageAvailability.Status?
    var activePair: CrossLanguagePair?
    var failedToPrepare = false

    var isPreparing: Bool {
        activePair == currentPair
    }

    mutating func selectPair(_ pair: CrossLanguagePair) {
        guard pair != currentPair else { return }
        currentPair = pair
        status = nil
        activePair = nil
        failedToPrepare = false
    }

    mutating func applyCheckedStatus(_ newStatus: LanguageAvailability.Status, for pair: CrossLanguagePair) {
        guard pair == currentPair else { return }
        status = newStatus
        if newStatus == .installed {
            failedToPrepare = false
        }
    }

    mutating func beginPreparation(for pair: CrossLanguagePair) -> Bool {
        guard pair == currentPair, status == .supported, activePair == nil else { return false }
        activePair = pair
        failedToPrepare = false
        return true
    }

    mutating func finishPreparation(_ outcome: CrossLanguagePreparationOutcome, for pair: CrossLanguagePair) {
        if activePair == pair {
            activePair = nil
        }
        guard pair == currentPair else { return }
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
/// `configuration` starts `nil` (task inactive) and is only set when the
/// user taps Prepare — checking status alone (the `.task(id:)` below)
/// never triggers a download on its own, so opening Settings never
/// surprises the user with a system download prompt they didn't ask for.
struct CrossLanguagePreparationRow: View {
    let sourceCode: String
    let targetCode: String

    @State private var configuration: TranslationSession.Configuration?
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
                    let targetPair = pair
                    guard state.beginPreparation(for: targetPair) else { return }
                    configuration = TranslationSession.Configuration(
                        source: Locale.Language(identifier: targetPair.sourceCode),
                        target: Locale.Language(identifier: targetPair.targetCode)
                    )
                }
                .disabled(state.isPreparing)
            }
        }
        .onChange(of: pair) { _, newPair in
            state.selectPair(newPair)
            configuration = nil
        }
        .translationTask(configuration) { session in
            guard let preparedPair = state.activePair else { return }
            let resolvedSource = session.sourceLanguage ?? Locale.Language(identifier: preparedPair.sourceCode)
            let resolvedTarget = session.targetLanguage ?? Locale.Language(identifier: preparedPair.targetCode)
            do {
                try await session.prepareTranslation()
                let newStatus = await LanguageAvailability().status(from: resolvedSource, to: resolvedTarget)
                state.finishPreparation(.completed(newStatus), for: preparedPair)
            } catch {
                if CrossLanguagePreparationState.isCancellation(error, taskCancelled: Task.isCancelled) {
                    state.finishPreparation(.cancelled, for: preparedPair)
                } else {
                    let newStatus = await LanguageAvailability().status(from: resolvedSource, to: resolvedTarget)
                    state.finishPreparation(.failed(newStatus), for: preparedPair)
                }
            }
            if state.activePair == nil {
                configuration = nil
            }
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
