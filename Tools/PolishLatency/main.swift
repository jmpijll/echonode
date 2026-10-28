import Foundation
import FoundationModels
import os

nonisolated enum Log { static let ai = Logger(subsystem: "EchoNodeLatency", category: "ai") }
nonisolated struct DictationLanguage {
    let isoCode: String?
    var englishName: String {
        isoCode ?? "unknown"
    }
}

@main struct PolishLatency {
    enum Mode: String { case baseline, fresh, prewarm, prefix, reuse }

    static func main() async throws {
        guard let mode = Mode(rawValue: CommandLine.arguments.dropFirst().first ?? "baseline") else {
            throw ProbeError.arguments
        }
        let polisher = FoundationModelsPolisher()
        guard polisher.isAvailable else { throw ProbeError.unavailable }
        let config = PolishPromptBuilder.Configuration(intensity: .standard, tone: .casual, languageHint: nil, standingInstruction: "")
        let text = "Could you please send the updated schedule to the team tomorrow morning?"
        let context = CommandLine.arguments
            .contains("--context") ? String(repeating: "The team is preparing the workshop. ", count: 30) : nil
        let instructions = PolishPromptBuilder.instructions(configuration: config)
        let prompt = PolishPromptBuilder.prompt(text: text, context: context)
        let alternate = CommandLine.arguments.contains("--alternate")
        let reusable = mode == .reuse ? LanguageModelSession(instructions: instructions) : nil
        let initialTranscript = reusable?.transcript
        print(
            "mode=\(mode.rawValue) instructions_chars=\(instructions.count) prompt_chars=\(prompt.count) variant=\(alternate ? "alternating" : "identical")"
        )
        for index in 0 ..< 6 {
            let currentText = alternate && !index.isMultiple(of: 2)
                ? "Please remind everyone that the budget review is scheduled for Friday." : text
            let currentPrompt = PolishPromptBuilder.prompt(text: currentText, context: context)
            guard let prefixEnd = currentPrompt.range(of: currentText, options: .backwards)?.lowerBound else { throw ProbeError.arguments }
            let prefix = String(currentPrompt[..<prefixEnd])
            if mode == .baseline {
                let start = ContinuousClock.now
                let result = await polisher.polish(currentText, context: context, configuration: config)
                report(mode: mode, index: index, start: start, characters: result.count)
                continue
            }
            let session = reusable ?? LanguageModelSession(instructions: instructions)
            if let initialTranscript {
                guard #available(macOS 27, *) else { throw ProbeError.reuseRequiresMacOS27 }
                session.transcript = initialTranscript
                print("history_entries_before=\(session.transcript.count)")
            }
            if mode == .prewarm || mode == .prefix {
                session.prewarm(promptPrefix: mode == .prefix ? Prompt(prefix) : nil)
                try await Task.sleep(for: .seconds(3))
            }
            let start = ContinuousClock.now
            let response = try await session.respond(to: currentPrompt)
            report(mode: mode, index: index, start: start, characters: response.content.count)
            if #available(macOS 27, *) {
                print("input_tokens=\(response.usage.input.totalTokenCount) cached_tokens=\(response.usage.input.cachedTokenCount)")
            }
        }
    }

    private static func report(mode: Mode, index: Int, start: ContinuousClock.Instant, characters: Int) {
        let duration = start.duration(to: .now).components
        let seconds = Double(duration.seconds) + Double(duration.attoseconds) / 1e18
        print("\(mode.rawValue)_\(index == 0 ? "first" : "warm")_seconds=\(seconds) chars=\(characters)")
        fflush(stdout)
    }

    enum ProbeError: Error { case arguments, unavailable, reuseRequiresMacOS27 }
}
