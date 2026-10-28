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
    static func main() async {
        let polisher = FoundationModelsPolisher()
        guard polisher.isAvailable else { print("Foundation Models unavailable")
            exit(1)
        }
        let config = PolishPromptBuilder.Configuration(intensity: .standard, tone: .casual, languageHint: nil, standingInstruction: "")
        let text = "Could you please send the updated schedule to the team tomorrow morning?"
        let mode = CommandLine.arguments.dropFirst().first ?? "baseline"
        let instructions = PolishPromptBuilder.instructions(configuration: config)
        let prompt = PolishPromptBuilder.prompt(text: text, context: nil)
        for index in 0 ..< 6 {
            if mode == "prewarm" {
                let session = LanguageModelSession(instructions: instructions)
                session.prewarm()
                try? await Task.sleep(for: .seconds(3))
                let start = Date()
                do {
                    let result = try await session.respond(to: prompt)
                    print(
                        "prewarm_\(index == 0 ? "first" : "warm")_seconds=\(Date().timeIntervalSince(start)) chars=\(result.content.count)"
                    )
                } catch { print("error=\(error)")
                    exit(2)
                }
            } else {
                let start = Date()
                let result = await polisher.polish(text, context: nil, configuration: config)
                print("polish_\(index == 0 ? "first" : "warm")_seconds=\(Date().timeIntervalSince(start)) chars=\(result.count)")
            }
            fflush(stdout)
        }
    }
}
