@testable import EchoNode
import FluidAudio
import Foundation
import Testing

private struct LoadFailure: Error {}

/// A `TranscriptionEngine` whose `prepare` fails on demand and that reports
/// whether it has files on disk.
private actor FailingEngine: TranscriptionEngine {
    private let prepareError: (any Error)?
    private var filesOnDisk: Bool
    private(set) var removeCallCount = 0
    private var ready = false

    init(prepareError: (any Error)? = nil, filesOnDisk: Bool = false) {
        self.prepareError = prepareError
        self.filesOnDisk = filesOnDisk
    }

    var isReady: Bool {
        ready
    }

    var hasModelFilesOnDisk: Bool {
        filesOnDisk
    }

    var modelDirectory: URL? {
        nil
    }

    func prepare(progress _: @escaping @Sendable (Double) -> Void) async throws {
        if let prepareError {
            throw prepareError
        }
        ready = true
    }

    func transcribe(
        _: [Float], language _: DictationLanguage, terms _: [VocabularyBoostTerm], includeWordConfidence _: Bool
    ) async throws -> Transcript {
        Transcript(text: "")
    }

    func removeDownload(knownDirectory _: URL?) async throws {
        removeCallCount += 1
        ready = false
        filesOnDisk = false
    }
}

/// What Settings offers for an engine whose model won't load, and what the
/// failure says.
@MainActor
struct ModelManagerRecoveryTests {
    private func makeManager(whisper: FailingEngine, parakeet: FailingEngine = FailingEngine()) -> ModelManager {
        let defaults = UserDefaults(suiteName: "test.\(UUID().uuidString)")!
        return ModelManager(
            settings: SettingsStore(defaults: defaults),
            parakeet: parakeet,
            parakeetUltra: FailingEngine(),
            whisper: whisper,
            nemotronStreaming: FailingEngine(),
            appleSpeech: FailingEngine()
        )
    }

    @Test func aFailedPrepareWithFilesOnDiskOffersRemoveDownload() async {
        let manager = makeManager(whisper: FailingEngine(prepareError: LoadFailure(), filesOnDisk: true))

        let prepared = await manager.prepare(.whisper)

        #expect(!prepared)
        guard case .failed = manager.status[.whisper] else {
            Issue.record("expected a failed status")
            return
        }
        #expect(manager.offersRemoveDownload(.whisper))
    }

    @Test func aFailedPrepareWithNothingOnDiskDoesNotOfferRemoveDownload() async {
        let manager = makeManager(whisper: FailingEngine(prepareError: URLError(.notConnectedToInternet)))

        await manager.prepare(.whisper)

        #expect(!manager.offersRemoveDownload(.whisper))
    }

    @Test func aLoadFailureAndADownloadFailureReadDifferently() async {
        let loadFailed = makeManager(whisper: FailingEngine(prepareError: LoadFailure(), filesOnDisk: true))
        let offline = makeManager(whisper: FailingEngine(prepareError: URLError(.notConnectedToInternet), filesOnDisk: true))

        await loadFailed.prepare(.whisper)
        await offline.prepare(.whisper)

        #expect(loadFailed.status[.whisper] != offline.status[.whisper])
        // The partial files an interrupted download left are still removable.
        #expect(offline.offersRemoveDownload(.whisper))
    }

    @Test func removingAFailedDownloadClearsItSoItCanBeDownloadedFresh() async {
        let whisper = FailingEngine(prepareError: LoadFailure(), filesOnDisk: true)
        let manager = makeManager(whisper: whisper)
        await manager.prepare(.whisper)

        let removed = await manager.removeDownload(.whisper)

        #expect(removed)
        #expect(manager.status[.whisper] == .notDownloaded)
        #expect(!manager.offersRemoveDownload(.whisper))
        #expect(await whisper.removeCallCount == 1)
    }

    @Test func aReadyModelStillOffersRemoveDownload() async {
        let manager = makeManager(whisper: FailingEngine())

        await manager.prepare(.whisper)

        #expect(manager.offersRemoveDownload(.whisper))
        #expect(!manager.offersRemoveDownload(.parakeet))
    }

    @Test(arguments: [
        (true, true, PrepareFailure.download),
        (false, false, PrepareFailure.download),
        (false, true, PrepareFailure.load)
    ])
    func classifiesAFailure(isNetworkError: Bool, hadModelOnDisk: Bool, expected: PrepareFailure) {
        let error: any Error = isNetworkError ? URLError(.timedOut) : LoadFailure()

        #expect(PrepareFailure(error: error, hadModelOnDisk: hadModelOnDisk) == expected)
        #expect(PrepareFailure.load.message != PrepareFailure.download.message)
    }

    @Test func resumableFluidAudioDownloadErrorsReadAsDownloadFailures() {
        let errors: [any Error] = [
            DownloadError.stalled(path: "Encoder.mlmodelc", window: 30),
            DownloadError.rateLimited(statusCode: 429, message: "slow down"),
            DownloadError.downloadFailed(path: "x", underlying: LoadFailure()),
            ModelDownloadFailed(underlying: LoadFailure())
        ]
        for error in errors {
            #expect(PrepareFailure(error: error, hadModelOnDisk: true) == .download)
        }
    }

    @Test func aWrappedURLErrorReadsAsADownloadFailure() {
        let wrapped = NSError(
            domain: "Hub", code: 1,
            userInfo: [NSUnderlyingErrorKey: URLError(.networkConnectionLost)]
        )

        #expect(PrepareFailure(error: wrapped, hadModelOnDisk: true) == .download)
    }
}
