@testable import EchoNode
import FluidAudio
import Foundation
import Synchronization
import Testing

struct NemotronAutoSessionTests {
    @Test func emptyShortFinalRetriesOnceAndKeepsTimingsWithinTheRecording() async throws {
        let backend = AutoSessionBackend(partial: "", final: "")
        await backend.setRetryResult("Hi.", timing: TokenTiming(
            token: "Hi", tokenId: 1, startTime: 0.4, endTime: 0.9, confidence: 0.8
        ))
        let samples = Array(repeating: Float(0.1), count: 8000)
        let result = try await NemotronUnified.finish(backend, language: .en, shortAudio: samples)
        #expect(result.text == "Hi.")
        #expect(result.timings.first?.startTime == 0.4)
        #expect(result.timings.first?.endTime == 0.5)
        #expect(await backend.audio == samples + Array(repeating: 0, count: 2560))
        #expect(await backend.finishCount == 2)
    }

    @Test func aNonemptyFinalAndSilentOrLongAudioSkipReplay() async throws {
        let audible = AutoSessionBackend(partial: "", final: "Yes")
        _ = try await NemotronUnified.finish(audible, language: .en, shortAudio: [1])
        #expect(await audible.finishCount == 1)
        let tooLong = Array(repeating: Float(1), count: NemotronUnified.shortClipLimit + 1)
        for samples: [Float] in [[], [0], [-0.001, 0.001], tooLong] {
            let backend = AutoSessionBackend(partial: "", final: "")
            _ = try await NemotronUnified.finish(backend, language: .auto, shortAudio: samples)
            #expect(await backend.finishCount == 1)
        }
    }

    @Test func failedOptionalShortReplayPreservesTheOriginalEmptyResult() async throws {
        let backend = AutoSessionBackend(partial: "", final: "", failAppendAt: 1)
        let result = try await NemotronUnified.finish(backend, language: .fr, shortAudio: [1])
        #expect(result.text.isEmpty)
        #expect(await backend.finishCount == 1)
    }

    @Test func replayKeepsOpeningAudioAndAutoPartialsWhileUsingTheExplicitFinal() async throws {
        let primary = AutoSessionBackend(partial: "one two three four five", final: "auto final")
        let explicit = AutoSessionBackend(partial: "different explicit partial", final: "explicit final")
        let displayed = AutoSessionDisplay()
        await primary.setTimings([TokenTiming(token: "auto", tokenId: 1, startTime: 0.55, endTime: 0.95, confidence: 0.99)])
        await explicit.setTimings([TokenTiming(token: "explicit", tokenId: 2, startTime: 0.2, endTime: 0.6, confidence: 0.42)])
        let session = NemotronAutoSession(primary: primary, loadCandidate: { language in
            #expect(language == .fr)
            return explicit
        }, detect: { _ in .init(languageCode: "fr", confidence: 0.99) })
        try await session.begin()
        await session.setPartialCallback { displayed.receive($0) }
        let audio = (0 ..< 7680).map(Float.init)
        try await session.appendSamples(audio)
        let result = try await session.finish()
        #expect(result.text == "explicit final")
        #expect(result.timings.first?.token == "explicit")
        #expect(result.timings.first?.startTime == 0.2)
        #expect(result.timings.first?.confidence == 0.42)
        #expect(await primary.audio == audio)
        #expect(await explicit.audio == audio)
        #expect(displayed.values == Array(repeating: "one two three four five", count: 3))
        #expect(await explicit.cleanups == 1)
        #expect(await primary.cleanups == 0)
    }

    @Test func unsureOrUnsupportedEvidenceKeepsAuto() async throws {
        let hypotheses: [TranscriptLanguageDetector.Hypothesis?] = [
            .init(languageCode: "fr", confidence: 0.8), .init(languageCode: "nl", confidence: 0.99), nil
        ]
        for hypothesis in hypotheses {
            let primary = AutoSessionBackend(partial: "one two three four five", final: "auto final")
            let session = NemotronAutoSession(primary: primary, loadCandidate: { _ in
                Issue.record("Uncertain or unsupported evidence must not load an explicit decoder")
                return AutoSessionBackend(partial: "", final: "wrong")
            }, detect: { _ in hypothesis })
            try await session.begin()
            try await session.appendSamples([1, 2, 3])
            #expect(try await session.finish().text == "auto final")
        }
    }

    @Test func shortTextDoesNotBecomeALanguageLockEvenAtHighConfidence() async throws {
        let primary = AutoSessionBackend(partial: "one two three four", final: "auto final")
        let session = NemotronAutoSession(primary: primary, loadCandidate: { _ in
            Issue.record("Short text must not load an explicit decoder")
            return AutoSessionBackend(partial: "", final: "wrong")
        }, detect: { _ in .init(languageCode: "en", confidence: 1) })
        try await session.begin()
        try await session.appendSamples([1, 2, 3])
        #expect(try await session.finish().text == "auto final")
    }

    @Test func evidenceAfterTheOpeningWindowKeepsAuto() async throws {
        let primary = AutoSessionBackend(partial: "short", final: "auto final")
        let session = NemotronAutoSession(primary: primary, loadCandidate: { _ in
            Issue.record("Late evidence must not start a replay")
            return AutoSessionBackend(partial: "", final: "wrong")
        }, detect: { _ in .init(languageCode: "en", confidence: 1) })
        try await session.begin()
        try await session.appendSamples([Float](repeating: 1, count: 96000))
        await primary.setPartial("one two three four five")
        try await session.appendSamples([1, 2, 3])
        #expect(try await session.finish().text == "auto final")
    }

    @Test func failedOptionalLoadKeepsTheCompleteAutoRecording() async throws {
        let primary = AutoSessionBackend(partial: "one two three four five", final: "auto final")
        let session = NemotronAutoSession(
            primary: primary,
            loadCandidate: { _ in throw AutoSessionFailure.injected },
            detect: { _ in .init(languageCode: "en", confidence: 1) }
        )
        try await session.begin()
        let audio = (0 ..< 7680).map(Float.init)
        try await session.appendSamples(audio)
        #expect(try await session.finish().text == "auto final")
        #expect(await primary.audio == audio)
    }

    @Test func failedCandidateAppendKeepsAllAutoAudio() async throws {
        let primary = AutoSessionBackend(partial: "one two three four five", final: "auto final")
        let candidate = AutoSessionBackend(partial: "candidate", final: "candidate final", failAppendAt: 2)
        let session = NemotronAutoSession(
            primary: primary,
            loadCandidate: { _ in candidate },
            detect: { _ in .init(languageCode: "en", confidence: 1) }
        )
        try await session.begin()
        let audio = (0 ..< 7680).map(Float.init)
        do {
            try await session.appendSamples(audio)
        } catch {
            Issue.record("An optional decoder failure must not interrupt Auto")
        }
        #expect(try await session.finish().text == "auto final")
        #expect(await primary.audio == audio)
        #expect(await candidate.cleanups == 1)
    }

    @Test func failedOrEmptyCandidateFinalKeepsAuto() async throws {
        for fail in [false, true] {
            let primary = AutoSessionBackend(partial: "one two three four five", final: "auto final")
            let candidate = AutoSessionBackend(partial: "candidate", final: "", failFinish: fail)
            let session = NemotronAutoSession(
                primary: primary,
                loadCandidate: { _ in candidate },
                detect: { _ in .init(languageCode: "en", confidence: 1) }
            )
            try await session.begin()
            try await session.appendSamples([1, 2, 3])
            let result = try? await session.finish()
            #expect(result?.text == "auto final")
            #expect(await candidate.cleanups == 1)
        }
    }

    @Test func cancellingAHeldLoadNeverPublishesOrReplaysItsCandidate() async throws {
        let primary = AutoSessionBackend(partial: "one two three four five", final: "auto final")
        let candidate = AutoSessionBackend(partial: "candidate", final: "candidate final")
        let gate = AutoSessionLoadGate()
        let displayed = AutoSessionDisplay()
        let session = NemotronAutoSession(
            primary: primary,
            loadCandidate: { _ in await gate.load() },
            detect: { _ in .init(languageCode: "en", confidence: 1) }
        )
        try await session.begin()
        await session.setPartialCallback { displayed.receive($0) }
        let append = Task { try await session.appendSamples([1, 2, 3]) }
        await gate.waitUntilRequested()
        await session.cancel()
        await gate.release(candidate)
        await #expect(throws: CancellationError.self) { try await append.value }
        await #expect(throws: CancellationError.self) { try await session.finish() }
        #expect(await candidate.audio.isEmpty)
        #expect(await candidate.cleanups == 1)
        await primary.emit("late old callback")
        #expect(displayed.values == ["one two three four five"])
    }
}

private actor AutoSessionBackend: NemotronAutoBackend {
    var partial: String
    let final: String
    private var retryResult: (String, TokenTiming)?
    private(set) var finishCount = 0
    private(set) var audio: [Float] = []
    private(set) var cleanups = 0
    let failAppendAt: Int?
    let failFinish: Bool
    private var appends = 0
    private var timings: [TokenTiming] = []
    private var callback: (@Sendable (String) -> Void)?

    init(partial: String, final: String, failAppendAt: Int? = nil, failFinish: Bool = false) {
        self.failAppendAt = failAppendAt
        self.failFinish = failFinish
        self.partial = partial
        self.final = final
    }

    func reset(language: NemotronUnifiedLanguage) async throws {
        audio = []
    }

    func appendSamples(_ samples: [Float]) async throws {
        appends += 1
        if appends == failAppendAt {
            throw AutoSessionFailure.injected
        }
        audio += samples
        callback?(partial)
    }

    func setPartialTranscriptCallback(_ callback: @escaping @Sendable (String) -> Void) {
        self.callback = callback
    }

    func setRetryResult(_ text: String, timing: TokenTiming) {
        retryResult = (text, timing)
    }

    func finish() async throws -> String {
        finishCount += 1
        if finishCount == 2, let retryResult {
            timings = [retryResult.1]
            return retryResult.0
        }
        if failFinish {
            throw AutoSessionFailure.injected
        }
        return final
    }

    func consumeTokenTimings() -> [TokenTiming] {
        defer { timings = [] }
        return timings
    }

    func setTimings(_ timings: [TokenTiming]) {
        self.timings = timings
    }

    func setPartial(_ text: String) {
        partial = text
    }

    func emit(_ text: String) {
        callback?(text)
    }

    func cleanup() {
        cleanups += 1
    }
}

private final nonisolated class AutoSessionDisplay: Sendable {
    private let texts = Mutex<[String]>([])
    var values: [String] {
        texts.withLock { $0 }
    }

    func receive(_ text: String) {
        texts.withLock { $0.append(text) }
    }
}

private enum AutoSessionFailure: Error { case injected }

private actor AutoSessionLoadGate {
    private var requested = false
    private var ready: CheckedContinuation<Void, Never>?
    private var result: CheckedContinuation<any NemotronAutoBackend, Never>?

    func load() async -> any NemotronAutoBackend {
        requested = true
        ready?.resume()
        ready = nil
        return await withCheckedContinuation { result = $0 }
    }

    func waitUntilRequested() async {
        if !requested {
            await withCheckedContinuation { ready = $0 }
        }
    }

    func release(_ backend: any NemotronAutoBackend) {
        result?.resume(returning: backend)
        result = nil
    }
}
