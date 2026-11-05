import Darwin
import Foundation
import FoundationModels
import MLX
import MLXLLM
import MLXLMCommon

/// Same language wrapper as PolishBench. The rule, prompt, safety and WER files
/// in AppSnapshot are byte-identical copies, verified before every measurement.
nonisolated struct DictationLanguage {
    let isoCode: String?
    var englishName: String {
        guard let isoCode else { return "the detected language" }
        let english = Locale(identifier: "en")
        return english.localizedString(forLanguageCode: isoCode)?.capitalized(with: english) ?? isoCode
    }
}

struct BenchRequest: Codable {
    let id: String
    let text: String
    let expected: String
    let tone: String
    let backend: String
    let warmup: Bool
}

struct BenchResult: Encodable {
    let request: BenchRequest
    let rules: String
    let detectedLanguage: String?
    let instructions: String
    let prompt: String
    let raw: String
    let uncheckedOutput: String
    let output: String
    let safetyRejection: String?
    let error: String?
    let seconds: Double
    let firstTextSeconds: Double?
    let outputTokenCount: Int?
    let stopReason: String?
    let maximumTokens: Int?
    let rulesWER: Double
    let uncheckedRulesWER: Double
    let expectedWER: Double
    let rulesTokens: [String]
    let expectedTokens: [String]
    let outputTokens: [String]
    let uncheckedTokens: [String]
    let peakRSSBytes: Int64
    let mlxActiveBytes: Int
    let mlxPeakBytes: Int
}

func seconds(since start: ContinuousClock.Instant) -> Double {
    let elapsed = start.duration(to: .now).components
    return Double(elapsed.seconds) + Double(elapsed.attoseconds) / 1e18
}

func peakRSS() -> Int64 {
    var usage = rusage()
    getrusage(RUSAGE_SELF, &usage)
    return Int64(usage.ru_maxrss) // Darwin reports bytes, not Linux's KiB.
}

func cleanedResponse(_ raw: String, input: String) -> String {
    let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    let cleaned = PolishPromptBuilder.stripMarkdownArtifacts(PolishPromptBuilder.stripLeakedPreamble(trimmed))
    return cleaned.isEmpty ? input : cleaned
}

@main
struct LLMPolishBench {
    static func emit(_ value: some Encodable) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let data = try encoder.encode(value)
        FileHandle.standardOutput.write(data)
        FileHandle.standardOutput.write(Data([10]))
    }

    static func main() async throws {
        let arguments = CommandLine.arguments
        if arguments.contains("--self-test") {
            return
        }
        // Fail closed: no inference or loading outside the shared lock.
        let owner = try String(contentsOfFile: "/tmp/echonode-heavy-bench.lock/owner", encoding: .utf8)
        guard owner.trimmingCharacters(in: .whitespacesAndNewlines) == "llm-polish" else {
            throw CocoaError(.fileReadNoPermission)
        }
        MLX.Memory.cacheLimit = 32 * 1024 * 1024
        var model: ModelContainer?
        if let index = arguments.firstIndex(of: "--model"), arguments.indices.contains(index + 1) {
            let start = ContinuousClock.now
            model = try await LLMModelFactory.shared.loadContainer(
                from: URL(fileURLWithPath: arguments[index + 1]), using: LocalTokenizerLoader()
            )
            MLX.eval([] as [MLXArray])
            try emit(["loadSeconds": seconds(since: start), "peakRSSBytes": Double(peakRSS())])
        } else {
            try emit(["loadSeconds": 0.0, "peakRSSBytes": Double(peakRSS())])
        }
        let decoder = JSONDecoder()
        while let line = readLine() {
            let request = try decoder.decode(BenchRequest.self, from: Data(line.utf8))
            try await emit(run(request, model: model))
        }
    }

    static func run(_ request: BenchRequest, model: ModelContainer?) async -> BenchResult {
        let tone = ToneStyle(rawValue: request.tone) ?? .keepMyWords
        let detected = TranscriptLanguageDetector.detect(request.text)
        let language = EnhancementLanguage.resolve(selected: .init(isoCode: nil), detectedCode: detected)
        let rules = EnhancementPipeline.process(request.text, dictionary: [], snippets: [], language: language).text
        let configuration = PolishPromptBuilder.Configuration(
            intensity: .standard, tone: tone,
            languageHint: PolishPromptBuilder.languageHint(selected: .init(isoCode: nil), detectedCode: detected),
            standingInstruction: ""
        )
        let instructions = PolishPromptBuilder.instructions(configuration: configuration)
        let prompt = PolishPromptBuilder.prompt(text: rules, context: nil, tone: tone)
        let maximumTokens = PolishPromptBuilder.maximumResponseTokens(text: rules, tone: tone)
        var raw = ""
        var failure: String?
        var firstText: Double?
        var tokenCount: Int?
        var stopReason: String?
        let start = ContinuousClock.now
        do {
            if request.backend == "apple" {
                guard SystemLanguageModel.default.availability == .available else {
                    throw NSError(domain: "AppleModelUnavailable", code: 1)
                }
                let session = LanguageModelSession(instructions: instructions)
                var options = GenerationOptions()
                if tone == .keepMyWords {
                    options.samplingMode = .greedy
                    options.maximumResponseTokens = maximumTokens
                }
                // Streaming exposes first visible text. Policies and response cleanup
                // match the app; this tool records framework errors instead of hiding them.
                for try await response in session.streamResponse(to: prompt, options: options) {
                    if firstText == nil, !response.content.isEmpty {
                        firstText = seconds(since: start)
                    }
                    raw = response.content
                }
            } else if let model {
                let parameters = GenerateParameters(
                    maxTokens: maximumTokens ?? max(512, rules.utf8.count),
                    temperature: tone == .keepMyWords ? 0 : 0.6,
                    topP: 0.9
                )
                let session = ChatSession(
                    model, instructions: instructions, generateParameters: parameters,
                    additionalContext: ["enable_thinking": false]
                )
                for try await event in session.streamDetails(to: prompt) {
                    if let chunk = event.chunk {
                        if firstText == nil, !chunk.isEmpty {
                            firstText = seconds(since: start)
                        }
                        raw += chunk
                    }
                    if let info = event.info {
                        tokenCount = info.generationTokenCount
                        stopReason = String(describing: info.stopReason)
                    }
                    if event.toolCall != nil || event.rejectedToolCall != nil {
                        throw NSError(domain: "UnexpectedToolCall", code: 1)
                    }
                }
            } else {
                throw NSError(domain: "MissingCandidateModel", code: 1)
            }
        } catch {
            failure = String(describing: error)
        }
        let unchecked = failure == nil ? cleanedResponse(raw, input: rules) : rules
        let decision = PolishSafetyCheck.check(input: rules, output: unchecked, tone: tone)
        let duration = seconds(since: start)
        return BenchResult(
            request: request, rules: rules, detectedLanguage: detected, instructions: instructions, prompt: prompt,
            raw: raw, uncheckedOutput: unchecked, output: decision.text,
            safetyRejection: decision.rejection?.rawValue, error: failure, seconds: duration,
            firstTextSeconds: firstText, outputTokenCount: tokenCount, stopReason: stopReason,
            maximumTokens: maximumTokens,
            rulesWER: WER.compute(reference: rules, hypothesis: decision.text),
            uncheckedRulesWER: WER.compute(reference: rules, hypothesis: unchecked),
            expectedWER: WER.compute(reference: request.expected, hypothesis: decision.text),
            rulesTokens: WER.tokens(rules), expectedTokens: WER.tokens(request.expected), outputTokens: WER.tokens(decision.text),
            uncheckedTokens: WER.tokens(unchecked), peakRSSBytes: peakRSS(),
            mlxActiveBytes: MLX.Memory.activeMemory, mlxPeakBytes: MLX.Memory.peakMemory
        )
    }
}
