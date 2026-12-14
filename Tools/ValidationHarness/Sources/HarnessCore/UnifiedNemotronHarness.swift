import FluidAudio
import Foundation

/// One manager, rebuilt for a changed prompt exactly as in the app.
public actor UnifiedNemotronHarness {
    private var manager: StreamingUnifiedAsrManager?
    private var language: NemotronUnifiedLanguage = .auto
    public let directory: URL

    public init(directory: URL) {
        self.directory = directory
    }

    public func prepare(_ code: String? = nil) async throws {
        let prompt = NemotronUnified.language(code)
        if manager != nil, prompt == language {
            return
        }
        let candidate = try await NemotronUnified.load(language: prompt, directory: directory, localOnly: false, progress: { _ in })
        await manager?.cleanup()
        manager = candidate
        language = prompt
    }

    public func transcribe(_ samples: [Float], language: String?) async throws -> (String, [TokenTiming]) {
        try await prepare(language)
        guard let manager else { throw ASRError.notInitialized }
        if language == nil {
            let directory = directory
            let session = NemotronAutoSession(primary: manager, loadCandidate: { prompt in
                try await NemotronUnified.load(language: prompt, directory: directory, localOnly: true, progress: { _ in })
            })
            try await session.begin()
            try await session.appendSamples(samples)
            let result = try await session.finish()
            return (result.text, result.timings)
        }
        try await NemotronUnified.reset(manager, language: self.language)
        try await NemotronUnified.append(samples, to: manager)
        let result = try await NemotronUnified.finish(manager, language: self.language, shortAudio: samples)
        return (result.text, result.timings)
    }

    public func reset() async throws {
        try await manager?.reset()
    }
}
