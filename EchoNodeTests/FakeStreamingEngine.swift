@testable import EchoNode
import Foundation

/// A chunk that the fake engine refuses, standing in for an SDK that stopped
/// accepting audio mid-session.
struct FakeChunkError: Error {}

/// A streaming engine that, like Nemotron after a relaunch, cannot begin a
/// session until `prepare` has loaded it, and records every call.
actor FakeStreamingEngine: TranscriptionEngine, StreamingTranscriptionEngine {
    private(set) var events: [String] = []
    private(set) var capturedSamples: [[Float]] = []
    private var loaded = false
    private let failPrepare: Bool
    private let failBegin: Bool
    private let appendGate: AttemptGate?
    private let finishGate: AttemptGate?
    private let failingAppendCall: Int?
    private let failAppendWithCancellation: Bool
    private var appendCalls = 0

    init(
        failPrepare: Bool = false, failBegin: Bool = false, appendGate: AttemptGate? = nil,
        finishGate: AttemptGate? = nil, failingAppendCall: Int? = nil,
        failAppendWithCancellation: Bool = false
    ) {
        self.failPrepare = failPrepare
        self.failBegin = failBegin
        self.appendGate = appendGate
        self.finishGate = finishGate
        self.failingAppendCall = failingAppendCall
        self.failAppendWithCancellation = failAppendWithCancellation
    }

    var isReady: Bool {
        loaded
    }

    func prepare(progress: @escaping @Sendable (Double) -> Void) async throws {
        events.append("prepare")
        try await Task.sleep(for: .milliseconds(30))
        if failPrepare {
            throw TranscriptionError.notReady
        }
        loaded = true
        progress(1)
    }

    func beginSession(language: DictationLanguage, terms: [VocabularyBoostTerm], includeWordConfidence: Bool) async throws {
        events.append("begin")
        guard loaded, !failBegin else { throw TranscriptionError.notReady }
    }

    func appendSamples(_ samples: [Float]) async throws {
        events.append("append")
        appendCalls += 1
        capturedSamples.append(samples)
        if appendCalls == failingAppendCall {
            throw failAppendWithCancellation ? CancellationError() : FakeChunkError()
        }
        await appendGate?.wait()
    }

    func finishSession() async throws -> Transcript {
        events.append("finish")
        await finishGate?.wait()
        return Transcript(text: "done")
    }

    func setPartialCallback(_ callback: @escaping @Sendable (String) -> Void) async {}

    func transcribe(
        _ samples: [Float], language: DictationLanguage, terms: [VocabularyBoostTerm], includeWordConfidence: Bool
    ) async throws -> Transcript {
        Transcript(text: "")
    }

    var modelDirectory: URL? {
        nil
    }

    func removeDownload(knownDirectory _: URL?) async throws {}
}

/// An engine that reports itself ready without doing anything, for the other
/// slots in `ModelManager`.
actor StubEngine: TranscriptionEngine {
    var isReady: Bool {
        true
    }

    func prepare(progress: @escaping @Sendable (Double) -> Void) async throws {}

    func transcribe(
        _ samples: [Float], language: DictationLanguage, terms: [VocabularyBoostTerm], includeWordConfidence: Bool
    ) async throws -> Transcript {
        Transcript(text: "")
    }

    var modelDirectory: URL? {
        nil
    }

    func removeDownload(knownDirectory _: URL?) async throws {}
}
