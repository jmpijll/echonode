import AVFoundation
import FluidAudio
import Foundation

/// The shared path also builds without the app's other error types (the file
/// is symlinked into the validation tools), so a failed PCM allocation has its
/// own clean error here instead of a force unwrap that traps.
nonisolated enum NemotronUnifiedError: Error, LocalizedError {
    case audioBufferUnavailable

    var errorDescription: String? {
        String(localized: "The speech engine could not reserve memory for audio. Try again, or restart EchoNode.")
    }
}

/// Shared with ValidationHarness so the regression column scores the shipped path.
nonisolated enum NemotronUnified {
    static func language(_ code: String?) -> NemotronUnifiedLanguage {
        code.flatMap(NemotronUnifiedLanguage.init(rawValue:)) ?? .auto
    }

    static func config(_ language: NemotronUnifiedLanguage) -> UnifiedConfig {
        UnifiedConfig(leftFrames: 70, chunkFrames: 7, rightFrames: 7, family: .nemotronMultilingual(language))
    }

    static var requiredFiles: Set<String> {
        let family = config(.auto).family
        return [
            family.streamingEncoderFile(precision: .int8, contextSuffix: "70_7_7"),
            family.decoderFile,
            family.jointDecisionFile,
            family.vocab
        ]
    }

    static func isComplete(_ directory: URL) -> Bool {
        requiredFiles.allSatisfy { name in
            let file = directory.appendingPathComponent(name)
            if name.hasSuffix(".mlmodelc") {
                return ["coremldata.bin", "model.mil", "weights/weight.bin"].allSatisfy {
                    FileManager.default.fileExists(atPath: file.appendingPathComponent($0).path)
                }
            }
            return FileManager.default.fileExists(atPath: file.path)
        }
    }

    static func load(
        language: NemotronUnifiedLanguage, directory: URL, localOnly: Bool,
        progress: @escaping @Sendable (Double) -> Void
    ) async throws -> StreamingUnifiedAsrManager {
        let manager = StreamingUnifiedAsrManager(config: config(language))
        do {
            // Never ask the Hub to list or repair an already complete cache.
            if !localOnly, !isComplete(directory) {
                try await ModelHub.download(
                    .nemotronUnified, subdirectory: "coreml", to: directory.deletingLastPathComponent(),
                    progressHandler: { progress($0.fractionCompleted) },
                    shouldSkip: { path in
                        let parts = path.split(separator: "/").map(String.init)
                        return !parts.contains(where: requiredFiles.contains)
                    }
                )
            }
            try Task.checkCancellation()
            try await manager.loadModels(from: directory)
            try Task.checkCancellation()
            progress(1)
            return manager
        } catch {
            await manager.cleanup()
            throw error
        }
    }

    /// The primer helps Auto on the measured five-language set, but explicit
    /// prompts have no opening-word benefit and keep the unpadded audio.
    static func primerSampleCount(for language: NemotronUnifiedLanguage) -> Int {
        language == .auto ? 5600 : 0
    }

    /// A guarded 16 kHz mono buffer. `AVAudioPCMBuffer` allocation can fail
    /// under memory pressure; returning a clean error keeps the app alive
    /// instead of trapping on a force unwrap.
    private static func buffer(frames: Int) throws -> AVAudioPCMBuffer {
        guard let format = AVAudioFormat(
            commonFormat: .pcmFormatFloat32, sampleRate: 16000, channels: 1, interleaved: false
        ), let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frames)) else {
            throw NemotronUnifiedError.audioBufferUnavailable
        }
        buffer.frameLength = AVAudioFrameCount(frames)
        guard buffer.floatChannelData != nil else { throw NemotronUnifiedError.audioBufferUnavailable }
        return buffer
    }

    static func reset(_ manager: StreamingUnifiedAsrManager, language: NemotronUnifiedLanguage) async throws {
        try await manager.reset()
        let count = primerSampleCount(for: language)
        guard count > 0 else { return }
        let buffer = try buffer(frames: count)
        guard let channel = buffer.floatChannelData?[0] else { throw NemotronUnifiedError.audioBufferUnavailable }
        channel.initialize(repeating: 0, count: count)
        // Less than one window: buffer the primer without running an encoder.
        try await manager.appendAudio(buffer)
    }

    static func audioTimings(_ timings: [TokenTiming], language: NemotronUnifiedLanguage) -> [TokenTiming] {
        let offset = Double(primerSampleCount(for: language)) / 16000
        guard offset > 0 else { return timings }
        return timings.map {
            TokenTiming(
                token: $0.token, tokenId: $0.tokenId,
                startTime: max(0, $0.startTime - offset), endTime: max(0, $0.endTime - offset),
                confidence: $0.confidence
            )
        }
    }

    static func append(_ samples: [Float], to manager: StreamingUnifiedAsrManager) async throws {
        guard !samples.isEmpty else { return }
        // Bound temporary PCM storage and check cancellation while draining queued capture.
        for start in stride(from: 0, to: samples.count, by: 2560) {
            try Task.checkCancellation()
            let count = min(2560, samples.count - start)
            guard let format = AVAudioFormat(
                commonFormat: .pcmFormatFloat32, sampleRate: 16000, channels: 1, interleaved: false
            ), let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(count)) else {
                throw NemotronUnifiedError.audioBufferUnavailable
            }
            buffer.frameLength = AVAudioFrameCount(count)
            try samples.withUnsafeBufferPointer { source in
                guard let base = source.baseAddress, let destination = buffer.floatChannelData?[0] else {
                    throw NemotronUnifiedError.audioBufferUnavailable
                }
                destination.update(from: base + start, count: count)
            }
            try await manager.appendAudio(buffer)
            try await manager.processBufferedAudio()
        }
    }

    static let shortClipLimit = 16000
    /// Below −60 dBFS peak, replay can turn the noise floor into a word.
    private static let minimumReplayPeak: Float = 0.001

    /// A short final window can decode to nothing on FluidAudio 0.18.7.
    /// Retry an otherwise empty utterance with one extra 160 ms audio packet.
    static func finish(
        _ backend: any NemotronAutoBackend, language: NemotronUnifiedLanguage, shortAudio: [Float]
    ) async throws -> NemotronAutoSession.Result {
        let first = try await backend.finish()
        let timings = await audioTimings(backend.consumeTokenTimings(), language: language)
        let original = NemotronAutoSession.Result(text: first, timings: timings)
        guard first.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !shortAudio.isEmpty, shortAudio.count <= shortClipLimit,
              shortAudio.contains(where: { abs($0) > minimumReplayPeak }) else { return original }

        let text: String
        let replay: [TokenTiming]
        do {
            try Task.checkCancellation()
            try await backend.reset(language: language)
            try await backend.appendSamples(shortAudio)
            try await backend.appendSamples(Array(repeating: 0, count: 2560))
            text = try await backend.finish()
            replay = await audioTimings(backend.consumeTokenTimings(), language: language)
            try Task.checkCancellation()
        } catch {
            try Task.checkCancellation()
            if error is CancellationError {
                throw error
            }
            return original
        }
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return original }
        let duration = Double(shortAudio.count) / 16000
        return .init(text: text, timings: replay.map {
            TokenTiming(
                token: $0.token, tokenId: $0.tokenId, startTime: min(duration, $0.startTime),
                endTime: min(duration, $0.endTime), confidence: $0.confidence
            )
        })
    }

    /// Unified does not emit a language ID. Use the app's text-language detector
    /// for polish, never report the requested prompt as a detected language.
    static func detectedLanguage(_ text: String) -> String? {
        TranscriptLanguageDetector.detect(text)
    }
}
