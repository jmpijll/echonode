import Foundation

/// Recording-scoped work, never inserted until the final ASR agrees exactly.
/// Independent guarded groups keep the coverage fallback local: a rejected
/// result cannot trigger a second generation of the entire dictation.
@MainActor final class RecordingPolish {
    private nonisolated struct Key: Hashable {
        let text: String
        let instructions: String
        let first: Bool
    }

    private nonisolated struct Prepared: Sendable {
        let text: String
        let context: String?
    }

    private let polisher: any DictationPolishing
    private var entries: [Key: Task<Prepared, Never>] = [:]
    private var pending: Task<Prepared, Never>?
    private var acceptsOffers = true
    private var previousText: String?
    private static let targetWords = 24

    init(polisher: any DictationPolishing) {
        self.polisher = polisher
    }

    isolated deinit {
        for task in entries.values {
            task.cancel()
        }
    }

    func offer(
        _ text: String, configuration: PolishPromptBuilder.Configuration,
        fieldContext: (@MainActor () -> String?)?
    ) {
        guard acceptsOffers, !Task.isCancelled,
              PolishPromptBuilder.shouldAttempt(isAvailable: polisher.isAvailable, intensity: configuration.intensity, text: text)
        else { return }
        let instructions = PolishPromptBuilder.instructions(configuration: configuration)
        // ASR may punctuate an unfinished tail. Prepare it only after another
        // three-second preview agrees; exact final matching still decides reuse.
        let chunks = PolishChunks.split(text, targetWords: Self.targetWords)
        let candidates = previousText == text ? chunks : Array(chunks.dropLast())
        previousText = text
        for (index, chunk) in candidates.enumerated() {
            let key = Key(text: chunk.text, instructions: instructions, first: index == 0)
            guard entries[key] == nil else { continue }
            let previous = pending
            let polisher = polisher
            let task = Task {
                _ = await previous?.value
                guard !Task.isCancelled,
                      PolishPromptBuilder.shouldAttempt(
                          isAvailable: polisher.isAvailable, intensity: configuration.intensity, text: chunk.text
                      ) else { return Prepared(text: chunk.text, context: nil) }
                // Revalidate focus/security immediately before generation,
                // after any earlier group has finished, never while queued.
                let context = index == 0 ? fieldContext?() : nil
                let output = await PolishChunks.polish(chunk.text, tone: configuration.tone) { input, _ in
                    await polisher.polish(input, context: context, configuration: configuration)
                }
                return Prepared(text: output, context: context)
            }
            entries[key] = task
            pending = task
        }
    }

    func finish(_ text: String, context: String?, configuration: PolishPromptBuilder.Configuration) async -> String {
        guard acceptsOffers, !Task.isCancelled else { return text }
        acceptsOffers = false
        defer { cancel() }
        let chunks = PolishChunks.split(text, targetWords: Self.targetWords)
        let instructions = PolishPromptBuilder.instructions(configuration: configuration)
        let keys = chunks.enumerated().map { index, chunk in
            Key(text: chunk.text, instructions: instructions, first: index == 0)
        }
        // Short dictations and changed configurations retain the shipping
        // whole-block path instead of paying for unnecessary eager grouping.
        guard keys.contains(where: { entries[$0] != nil }) else {
            cancel()
            return await generate(text, context: context, configuration: configuration)
        }
        let required = Set(keys)
        for (key, task) in entries where !required.contains(key) {
            task.cancel()
        }
        var result = ""
        for (index, chunk) in chunks.enumerated() {
            let output: String
            if Task.isCancelled {
                output = chunk.text
            } else if let prepared = entries[keys[index]] {
                let value = await prepared.value
                let expectedContext = index == 0 ? context : nil
                output = value.context == expectedContext ? value.text
                    : await generate(chunk.text, context: expectedContext, configuration: configuration)
            } else {
                output = await generate(chunk.text, context: index == 0 ? context : nil, configuration: configuration)
            }
            result += chunk.replacing(with: output)
        }
        // Retain #96's whole-document coverage check as well as each group's
        // check. This final fallback never re-polishes successful groups.
        return PolishSafetyCheck.check(input: text, output: result, tone: configuration.tone).text
    }

    private func generate(_ text: String, context: String?, configuration: PolishPromptBuilder.Configuration) async -> String {
        await PolishChunks.polish(text, tone: configuration.tone) { input, first in
            await self.polisher.polish(input, context: first ? context : nil, configuration: configuration)
        }
    }

    func cancel() {
        acceptsOffers = false
        for task in entries.values {
            task.cancel()
        }
    }

    func waitForPendingWork() async {
        _ = await pending?.value
    }
}
