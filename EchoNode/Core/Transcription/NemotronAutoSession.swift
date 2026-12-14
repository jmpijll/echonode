import FluidAudio
import Foundation
import Synchronization

/// The SDK boundary permits behavior tests without loading speech models.
nonisolated protocol NemotronAutoBackend: Sendable {
    func reset(language: NemotronUnifiedLanguage) async throws
    func appendSamples(_ samples: [Float]) async throws
    func setPartialTranscriptCallback(_ callback: @escaping @Sendable (String) -> Void) async
    func finish() async throws -> String
    func consumeTokenTimings() async -> [TokenTiming]
    func cleanup() async
}

/// Auto remains the sole live-text source. A confident opening-language signal
/// can start an explicit final decoder, replaying at most six seconds of audio.
/// The final transcript is delivered after the controller has hidden live text.
actor NemotronAutoSession {
    nonisolated struct Result {
        let text: String
        let timings: [TokenTiming]
    }

    private let primary: any NemotronAutoBackend
    private let loadCandidate: @Sendable (NemotronUnifiedLanguage) async throws -> any NemotronAutoBackend
    private let detect: @Sendable (String) -> TranscriptLanguageDetector.Hypothesis?
    private let onLoadFailure: @Sendable (Error) -> Void
    private let partials = NemotronAutoPartials()
    private var candidate: (backend: any NemotronAutoBackend, language: NemotronUnifiedLanguage)?
    private var retained: [Float] = []
    private var sampleCount = 0
    private var attempted = false
    private var lastExaminedText = ""
    private var cancelled = false
    private var finished = false

    init(
        primary: any NemotronAutoBackend,
        loadCandidate: @escaping @Sendable (NemotronUnifiedLanguage) async throws -> any NemotronAutoBackend,
        detect: @escaping @Sendable (String) -> TranscriptLanguageDetector.Hypothesis? = { TranscriptLanguageDetector.hypothesis($0) },
        onLoadFailure: @escaping @Sendable (Error) -> Void = { _ in }
    ) {
        self.primary = primary
        self.loadCandidate = loadCandidate
        self.detect = detect
        self.onLoadFailure = onLoadFailure
    }

    func begin() async throws {
        try checkActive()
        try await primary.reset(language: .auto)
        let partials = partials
        await primary.setPartialTranscriptCallback { partials.receive($0) }
        try checkActive()
    }

    func setPartialCallback(_ callback: @escaping @Sendable (String) -> Void) {
        partials.setCallback(callback)
    }

    func appendSamples(_ samples: [Float]) async throws {
        // Batch/queued input uses the same decision points as live 160 ms input.
        for start in stride(from: 0, to: samples.count, by: 2560) {
            try checkActive()
            let chunk = Array(samples[start ..< min(start + 2560, samples.count)])
            sampleCount += chunk.count
            try await primary.appendSamples(chunk)
            try checkActive()
            if let candidate {
                do {
                    try await candidate.backend.appendSamples(chunk)
                } catch {
                    try checkActive()
                    if error is CancellationError {
                        throw error
                    }
                    self.candidate = nil
                    await candidate.backend.cleanup()
                    try checkActive()
                    onLoadFailure(error)
                }
            } else if !attempted, sampleCount <= 6 * 16000 {
                retained += chunk
                if let language = openingLanguage() {
                    try await startCandidate(language)
                }
            } else {
                attempted = true
                retained = []
            }
        }
    }

    private func openingLanguage() -> NemotronUnifiedLanguage? {
        let text = partials.text
        guard text != lastExaminedText else { return nil }
        lastExaminedText = text
        // Explicit prompts improved these three languages in the reference run.
        guard text.split(whereSeparator: \.isWhitespace).filter({ $0.contains(where: \.isLetter) }).count >= 5,
              let hypothesis = detect(text), hypothesis.confidence >= 0.9,
              ["en", "fr", "es"].contains(hypothesis.languageCode)
        else { return nil }
        return NemotronUnified.language(hypothesis.languageCode)
    }

    private func startCandidate(_ language: NemotronUnifiedLanguage) async throws {
        attempted = true
        defer { retained = [] }
        do {
            let backend = try await loadCandidate(language)
            do {
                try checkActive()
                try await backend.reset(language: language)
                try checkActive()
                try await backend.appendSamples(retained)
                try checkActive()
                candidate = (backend, language)
            } catch {
                await backend.cleanup()
                throw error
            }
        } catch {
            try checkActive()
            if error is CancellationError {
                throw error
            }
            // A failed optional decoder must never lose working Auto text.
            onLoadFailure(error)
        }
    }

    func finish() async throws -> Result {
        try checkActive()
        finished = true
        partials.close()
        let shortAudio = sampleCount <= NemotronUnified.shortClipLimit ? retained : []
        retained = []
        // Transfer cleanup ownership to this invocation. Cancellation can close
        // publication while an SDK finish is suspended, without double cleanup.
        let finalCandidate = candidate
        candidate = nil
        if let finalCandidate {
            var result: Result?
            var failure: Error?
            do {
                result = try await collect(finalCandidate.backend, language: finalCandidate.language)
            } catch {
                failure = error
            }
            await finalCandidate.backend.cleanup()
            try checkUncancelled()
            if let failure {
                if failure is CancellationError {
                    throw failure
                }
                onLoadFailure(failure)
            }
            if let result, !result.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return result
            }
        }
        return try await collect(primary, language: .auto, shortAudio: shortAudio)
    }

    private func collect(
        _ backend: any NemotronAutoBackend, language: NemotronUnifiedLanguage, shortAudio: [Float] = []
    ) async throws -> Result {
        let result = try await NemotronUnified.finish(backend, language: language, shortAudio: shortAudio)
        try checkUncancelled()
        return result
    }

    func cancel() async {
        cancelled = true
        partials.close()
        retained = []
        let abandoned = candidate
        candidate = nil
        await abandoned?.backend.cleanup()
    }

    private func checkActive() throws {
        try checkUncancelled()
        guard !finished else { throw CancellationError() }
    }

    private func checkUncancelled() throws {
        try Task.checkCancellation()
        guard !cancelled else { throw CancellationError() }
    }
}

/// SDK callbacks run on its actor. Store evidence synchronously so it is
/// available immediately after append, forwarding outside the short lock.
private final nonisolated class NemotronAutoPartials: Sendable {
    private struct State {
        var text = ""
        var callback: (@Sendable (String) -> Void)?
        var closed = false
    }

    private let state = Mutex(State())
    var text: String {
        state.withLock { $0.text }
    }

    func setCallback(_ callback: @escaping @Sendable (String) -> Void) {
        state.withLock { $0.callback = callback }
    }

    func receive(_ text: String) {
        let callback = state.withLock {
            guard !$0.closed else { return (@Sendable (String) -> Void)?.none }
            $0.text = text
            return $0.callback
        }
        callback?(text)
    }

    func close() {
        state.withLock {
            $0.closed = true
            $0.callback = nil
        }
    }
}

extension StreamingUnifiedAsrManager: NemotronAutoBackend {
    func reset(language: NemotronUnifiedLanguage) async throws {
        try await NemotronUnified.reset(self, language: language)
    }

    func appendSamples(_ samples: [Float]) async throws {
        try await NemotronUnified.append(samples, to: self)
    }
}
