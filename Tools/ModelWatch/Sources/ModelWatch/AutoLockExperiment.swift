import FluidAudio
import Foundation

/// Research only. Never uses the manifest language to choose a prompt. The
/// baseline and explicit reference runs are separate from this causal replay.
struct AutoLockConfiguration {
    let minimumWords: Int
    let minimumConfidence: Double
    let languages: Set<String>
    let requirePrefix: Bool
    let primer: Bool
    let realTime: Bool
    let keepAutoPartials: Bool
    let reuseCandidate: Bool
    let prior: String?
    let priorAfterSeconds: Double
    let deadlineSeconds: Double

    init(arguments: [String]) {
        func value(_ flag: String) -> String? {
            guard let index = arguments.firstIndex(of: flag), index + 1 < arguments.count else { return nil }
            return arguments[index + 1]
        }
        minimumWords = value("--lock-words").flatMap(Int.init) ?? 5
        minimumConfidence = value("--lock-confidence").flatMap(Double.init) ?? 0.9
        languages = Set((value("--lock-languages") ?? "en,nl,de,fr,es").split(separator: ",").map(String.init))
        requirePrefix = arguments.contains("--prefix-handoff")
        primer = arguments.contains("--lock-primer")
        realTime = arguments.contains("--realtime")
        keepAutoPartials = arguments.contains("--keep-auto-partials")
        reuseCandidate = arguments.contains("--reuse-candidate")
        prior = value("--prior-language")
        priorAfterSeconds = value("--prior-after").flatMap(Double.init) ?? 3.0
        deadlineSeconds = value("--lock-deadline").flatMap(Double.init) ?? .infinity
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

        let captureStart = Date()
        displayed.startCaptureClock(captureStart)
        for start in stride(from: 0, to: samples.count, by: 2560) {
            let end = min(start + 2560, samples.count)
            if configuration.realTime {
                let remaining = Double(end) / 16000 - Date().timeIntervalSince(captureStart)
                if remaining > 0 {
                    try await Task.sleep(for: .seconds(remaining))
                }
            }
            let workStart = Date()
            let chunk = Array(samples[start ..< end])
            displayed.setAudioSeconds(Double(end) / 16000)
            if !handedOff {
                try await NemotronUnified.append(chunk, to: auto)
                if autoProbe.text != displayed.text {
                    displayed.receive(autoProbe.text)
                }
            }
            let detected = configuration.language(for: autoProbe.text)
            let prior = autoProbe.text.isEmpty && Double(end) / 16000 >= configuration.priorAfterSeconds
                ? configuration.prior : nil
            if prompt == nil, Double(end) / 16000 <= configuration.deadlineSeconds, let language = detected ?? prior {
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
                if configuration.primer {
                    try await NemotronUnified.append([Float](repeating: 0, count: 5600), to: manager)
                }
                try await NemotronUnified.append(Array(samples[..<end]), to: manager)
                replaySeconds = Date().timeIntervalSince(replayStart)
            } else if prompt != nil {
                try await NemotronUnified.append(chunk, to: explicit!)
            }
            if prompt != nil, !handedOff, !configuration.keepAutoPartials,
               !configuration.requirePrefix || explicitProbe.text.hasPrefix(displayed.text) {
                handedOff = true
            }
            if handedOff, explicitProbe.text != displayed.text {
                displayed.receive(explicitProbe.text)
            }
            displayed.recordWork(seconds: Date().timeIntervalSince(workStart), audioSeconds: Double(end) / 16000)
        }

        let finishStart = Date()
        let text: String
        if configuration.keepAutoPartials, prompt != nil {
            text = try await explicit!.finish()
            handedOff = true
        } else if handedOff {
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
        if !configuration.reuseCandidate {
            await explicit?.cleanup()
            explicit = nil
            explicitLanguage = nil
        }
        let finishSeconds = Date().timeIntervalSince(finishStart)
        displayed.receive(text, final: true)
        await auto.setPartialTranscriptCallback { _ in }
        await explicit?.setPartialTranscriptCallback { _ in }
        return (
            text, displayed.trace(
                finishSeconds: finishSeconds,
                realTimeReleaseSeconds: configuration.realTime ? max(
                    0,
                    Date().timeIntervalSince(captureStart) - Double(samples.count) / 16000
                ) : nil
            ),
            AutoLockMetrics(
                detectedPrompt: prompt, lockAudioSeconds: lockSeconds, loadSeconds: loadSeconds,
                replaySeconds: replaySeconds, handedOff: handedOff
            )
        )
    }
}
