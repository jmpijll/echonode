import FluidAudio
import Foundation

/// Research only. Never uses the manifest language to choose a prompt. The
/// baseline and explicit reference runs are separate from this causal replay.
struct AutoLockConfiguration {
    let minimumWords: Int
    let minimumConfidence: Double
    let languages: Set<String>
    let requirePrefix: Bool

    init(arguments: [String]) {
        func value(_ flag: String) -> String? {
            guard let index = arguments.firstIndex(of: flag), index + 1 < arguments.count else { return nil }
            return arguments[index + 1]
        }
        minimumWords = value("--lock-words").flatMap(Int.init) ?? 5
        minimumConfidence = value("--lock-confidence").flatMap(Double.init) ?? 0.9
        languages = Set((value("--lock-languages") ?? "en,nl,de,fr,es").split(separator: ",").map(String.init))
        requirePrefix = arguments.contains("--prefix-handoff")
    }

    func language(for text: String) -> String? {
        guard text.split(whereSeparator: \.isWhitespace).filter({ $0.contains(where: \.isLetter) }).count >= minimumWords,
              let hypothesis = TranscriptLanguageDetector.hypothesis(text),
              hypothesis.confidence >= minimumConfidence, languages.contains(hypothesis.languageCode)
        else { return nil }
        return hypothesis.languageCode
    }
}

struct AutoLockMetrics: Codable {
    let detectedPrompt: String?
    let lockAudioSeconds: Double?
    let loadSeconds: Double
    let replaySeconds: Double
    let handedOff: Bool
}

/// The old manager stays resident while loading its replacement, as in the
/// app. Prefix mode keeps Auto as a fallback when replay disagrees with text
/// already on screen. Immediate mode measures that disagreement explicitly.
final class AutoLockExperiment {
    private let directory: URL
    private let configuration: AutoLockConfiguration
    private var auto: StreamingUnifiedAsrManager?
    private var explicit: StreamingUnifiedAsrManager?
    private var explicitLanguage: String?

    init(directory: URL, configuration: AutoLockConfiguration) {
        self.directory = directory
        self.configuration = configuration
    }

    func run(_ samples: [Float]) async throws -> (String, StreamingTrace, AutoLockMetrics) {
        if auto == nil {
            auto = try await NemotronUnified.load(language: .auto, directory: directory, localOnly: true, progress: { _ in })
        }
        let auto = auto!
        try await NemotronUnified.reset(auto, language: .auto)
        let autoProbe = PartialProbe()
        let explicitProbe = PartialProbe()
        let displayed = PartialProbe(tracing: true)
        await auto.setPartialTranscriptCallback { autoProbe.receive($0) }
        var prompt: String?
        var lockSeconds: Double?
        var loadSeconds = 0.0
        var replaySeconds = 0.0
        var handedOff = false

        for start in stride(from: 0, to: samples.count, by: 2560) {
            let end = min(start + 2560, samples.count)
            let chunk = Array(samples[start ..< end])
            displayed.setAudioSeconds(Double(end) / 16000)
            if !handedOff {
                try await NemotronUnified.append(chunk, to: auto)
                if autoProbe.text != displayed.text {
                    displayed.receive(autoProbe.text)
                }
            }
            if prompt == nil, let language = configuration.language(for: autoProbe.text) {
                prompt = language
                lockSeconds = Double(end) / 16000
                let loadStart = Date()
                if explicitLanguage != language {
                    let previous = explicit
                    explicit = try await NemotronUnified.load(
                        language: NemotronUnified.language(language), directory: directory,
                        localOnly: true, progress: { _ in }
                    )
                    explicitLanguage = language
                    await previous?.cleanup()
                }
                loadSeconds = Date().timeIntervalSince(loadStart)
                let manager = explicit!
                try await NemotronUnified.reset(manager, language: NemotronUnified.language(language))
                await manager.setPartialTranscriptCallback { explicitProbe.receive($0) }
                let replayStart = Date()
                try await NemotronUnified.append(Array(samples[..<end]), to: manager)
                replaySeconds = Date().timeIntervalSince(replayStart)
            } else if prompt != nil {
                try await NemotronUnified.append(chunk, to: explicit!)
            }
            if prompt != nil, !handedOff,
               !configuration.requirePrefix || explicitProbe.text.hasPrefix(displayed.text) {
                handedOff = true
            }
            if handedOff, explicitProbe.text != displayed.text {
                displayed.receive(explicitProbe.text)
            }
        }

        let finishStart = Date()
        let text: String
        if handedOff {
            text = try await explicit!.finish()
        } else {
            let autoText = try await auto.finish()
            if prompt != nil {
                let explicitText = try await explicit!.finish()
                if explicitText.hasPrefix(displayed.text) {
                    handedOff = true
                    text = explicitText
                } else {
                    text = autoText
                }
            } else {
                text = autoText
            }
        }
        let finishSeconds = Date().timeIntervalSince(finishStart)
        displayed.receive(text, final: true)
        await auto.setPartialTranscriptCallback { _ in }
        await explicit?.setPartialTranscriptCallback { _ in }
        return (
            text, displayed.trace(finishSeconds: finishSeconds),
            AutoLockMetrics(
                detectedPrompt: prompt, lockAudioSeconds: lockSeconds, loadSeconds: loadSeconds,
                replaySeconds: replaySeconds, handedOff: handedOff
            )
        )
    }
}
