@testable import EchoNode
import FluidAudio
import Foundation
import Testing
import WhisperKit

private actor HeldBackend<Backend: Sendable> {
    let gate: AttemptGate
    let first: Backend
    let retry: Backend
    private var calls = 0

    init(gate: AttemptGate, first: Backend, retry: Backend) {
        self.gate = gate
        self.first = first
        self.retry = retry
    }

    func load() async -> Backend {
        calls += 1
        if calls == 1 {
            await gate.wait() // Intentionally ignores task cancellation.
            return first
        }
        return retry
    }
}

private actor FakeAppleSession: AppleSpeechStreamingSession {
    private(set) var cancellations = 0
    private let finishGate: AttemptGate?
    init(finishGate: AttemptGate? = nil) {
        self.finishGate = finishGate
    }

    func appendSamples(_ samples: [Float]) async throws {}
    func finishSession() async throws -> Transcript {
        await finishGate?.wait()
        return Transcript(text: "new dictation")
    }

    func setPartialCallback(_ callback: @escaping @Sendable (String) -> Void) async {}
    func cancel() async {
        cancellations += 1
    }
}

@MainActor struct BackendPublicationTests {
    enum Withdrawal: CaseIterable { case cancel, retry, unload }

    @Test(arguments: [false, true], Withdrawal.allCases)
    func parakeetPublicationIsFencedInsideTheRealEngine(ultra: Bool, withdrawal: Withdrawal) async throws {
        // Empty SDK holders stand in for loaded backends; no models are loaded.
        let first = AsrManager(), retry = AsrManager(), gate = AttemptGate()
        let source = HeldBackend(gate: gate, first: first, retry: retry)
        let engine = ParakeetTranscriptionEngine(model: ultra ? .ultra : .v3, loadBackend: { _ in await source.load() })
        let pending = Task { try await engine.prepare { _ in } }
        while !gate.isWaiting {
            await Task.yield()
        }
        switch withdrawal {
        case .cancel: pending.cancel()
        case .retry: try await engine.prepare { _ in }
        case .unload: await engine.unload()
        }
        gate.release()
        await #expect(throws: CancellationError.self) { try await pending.value }
        #expect(await engine.backendIdentity == (withdrawal == .retry ? ObjectIdentifier(retry) : nil))
        await engine.unload()
    }

    @Test(arguments: Withdrawal.allCases)
    func nemotronPublicationIsFencedInsideTheRealEngine(withdrawal: Withdrawal) async throws {
        let first = StreamingNemotronMultilingualAsrManager(), retry = StreamingNemotronMultilingualAsrManager(), gate = AttemptGate()
        let source = HeldBackend(gate: gate, first: first, retry: retry)
        let engine = NemotronStreamingEngine(loadBackend: { _ in await source.load() })
        let pending = Task { try await engine.prepare { _ in } }
        while !gate.isWaiting {
            await Task.yield()
        }
        switch withdrawal {
        case .cancel: pending.cancel()
        case .retry: try await engine.prepare { _ in }
        case .unload: await engine.unload()
        }
        gate.release()
        await #expect(throws: CancellationError.self) { try await pending.value }
        #expect(await engine.backendIdentity == (withdrawal == .retry ? ObjectIdentifier(retry) : nil))
        await engine.unload()
    }

    @Test(arguments: [false, true], Withdrawal.allCases)
    func whisperPublicationIsFencedInsideTheRealEngine(cached: Bool, withdrawal: Withdrawal) async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        if cached {
            let folder = root
                .appending(path: "models/argmaxinc/whisperkit-coreml/openai_whisper-" + WhisperKitTranscriptionEngine.modelVariant)
            for model in ["MelSpectrogram", "AudioEncoder", "TextDecoder"] {
                for name in ["coremldata.bin", "model.mil", "weights/weight.bin"] {
                    let file = folder.appending(path: model + ".mlmodelc/" + name)
                    try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
                    try Data("x".utf8).write(to: file)
                }
            }
        }
        let gate = AttemptGate()
        let source = HeldBackend(gate: gate, first: 1, retry: 2)
        let engine = WhisperKitTranscriptionEngine(
            modelsDirectory: root, download: { _ in
                #expect(!cached)
                return root
            },
            load: { _ in
                _ = await source.load()
                return try await WhisperKit(WhisperKitConfig(
                    modelFolder: root.path, verbose: false, logLevel: .none, load: false, download: false
                ))
            }, prepareTokenizer: { _ in }
        )
        let pending = Task { try await engine.prepare { _ in } }
        while !gate.isWaiting {
            await Task.yield()
        }
        switch withdrawal {
        case .cancel: pending.cancel()
        case .retry: try await engine.prepare { _ in }
        case .unload: await engine.unload()
        }
        let accepted = await engine.backendIdentity
        #expect((accepted != nil) == (withdrawal == .retry))
        gate.release()
        await #expect(throws: CancellationError.self) { try await pending.value }
        #expect(await engine.backendIdentity == accepted)
        await engine.unload()
    }

    @Test(arguments: [false, true])
    func appleSessionPublicationDisposesOnlyTheAbandonedCandidate(retry: Bool) async throws {
        let first = FakeAppleSession(), next = FakeAppleSession(), gate = AttemptGate()
        let source = HeldBackend(gate: gate, first: first, retry: next)
        let engine = AppleSpeechStreamingTranscriptionEngine(loadSession: { _, _, _ in await source.load() })
        let pending = Task { try await engine.beginSession(language: .auto, terms: [], includeWordConfidence: false) }
        while !gate.isWaiting {
            await Task.yield()
        }
        if retry {
            try await engine.beginSession(language: .auto, terms: [], includeWordConfidence: false)
        } else {
            pending.cancel()
        }
        gate.release()
        await #expect(throws: CancellationError.self) { try await pending.value }
        #expect(await first.cancellations == 1)
        #expect(await next.cancellations == 0)
        #expect(await engine.backendIdentity == (retry ? ObjectIdentifier(next) : nil))
        if retry {
            #expect(try await engine.finishSession().text == "new dictation")
        }
    }

    @Test func aLateAppleFinishCannotClearTheNewSession() async throws {
        let gate = AttemptGate()
        let first = FakeAppleSession(finishGate: gate), next = FakeAppleSession()
        let engine = AppleSpeechStreamingTranscriptionEngine(loadSession: { language, _, _ in
            language.isoCode == "en" ? first : next
        })
        try await engine.beginSession(language: .init(isoCode: "en"), terms: [], includeWordConfidence: false)
        let finish = Task { try await engine.finishSession() }
        while !gate.isWaiting {
            await Task.yield()
        }
        try await engine.beginSession(language: .init(isoCode: "nl"), terms: [], includeWordConfidence: false)
        gate.release()
        await #expect(throws: CancellationError.self) { try await finish.value }
        #expect(await engine.backendIdentity == ObjectIdentifier(next))
        #expect(await next.cancellations == 0)
        #expect(try await engine.finishSession().text == "new dictation")
    }
}
