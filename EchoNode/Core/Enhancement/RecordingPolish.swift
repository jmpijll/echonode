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
        let proposal: String?
    }

    private let polisher: any DictationPolishing
    private var entries: [Key: Task<Prepared, Never>] = [:]
    private var pending: Task<Prepared, Never>?
    private var acceptsOffers = true
    private var previousText: String?
    private static let defaultTargetWords = 24
    /// Words per prepared group. Injectable so tests can hand `offer` one
    /// larger group and exercise `PolishChunks`' own recovery split.
    private let chunkTargetWords: Int

    init(polisher: any DictationPolishing, chunkTargetWords: Int = RecordingPolish.defaultTargetWords) {
        self.polisher = polisher
        self.chunkTargetWords = chunkTargetWords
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
        // one-second preview agrees; exact final matching still decides reuse.
        let chunks = PolishChunks.split(text, targetWords: chunkTargetWords)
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
                      ) else { return Prepared(text: chunk.text, context: nil, proposal: nil) }
                // Revalidate focus/security immediately before generation,
                // after any earlier group has finished, never while queued.
                let context = index == 0 ? fieldContext?() : nil
                var proposal: String?
                let output = await PolishChunks.polish(chunk.text, tone: configuration.tone) { input, first in
                    let candidate = await polisher.polish(
                        input, context: Self.groupContext(context, isFirst: first), configuration: configuration
                    )
                    if first, input == chunk.text {
                        proposal = candidate
                    }
                    return candidate
                }
                return Prepared(text: output, context: context, proposal: proposal)
            }
            entries[key] = task
            pending = task
        }
    }

    func finish(_ text: String, context: String?, configuration: PolishPromptBuilder.Configuration) async -> String {
        guard acceptsOffers, !Task.isCancelled else { return text }
        acceptsOffers = false
        defer { cancel() }
        let chunks = PolishChunks.split(text, targetWords: chunkTargetWords)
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
        let editBudget = text.split(whereSeparator: \.isWhitespace).count
        var result = ""
        for (index, chunk) in chunks.enumerated() {
            let output: String
            if Task.isCancelled {
                output = chunk.text
            } else if let prepared = entries[keys[index]] {
                let value = await prepared.value
                let expectedContext = index == 0 ? context : nil
                output = value.context == expectedContext
                    ? validatedProposal(value, input: chunk.text, tone: configuration.tone, editBudget: editBudget)
                    : await generate(chunk.text, context: expectedContext, configuration: configuration, editBudget: editBudget)
            } else {
                output = await generate(
                    chunk.text, context: index == 0 ? context : nil, configuration: configuration, editBudget: editBudget
                )
            }
            result += chunk.replacing(with: output)
        }
        // Retain #96's whole-document coverage check as well as each group's
        // check. This final fallback never re-polishes successful groups.
        return PolishSafetyCheck.check(input: text, output: result, tone: configuration.tone).text
    }

    /// Target-field context is only meaningful for the first group of a
    /// polish attempt. `PolishChunks` may retry a rejected group as several
    /// independent recovery sub-chunks and marks the first one `first == true`
    /// (it is not a separate whole-group call); only that sub-chunk may inherit
    /// the context, or the model would see field text that belongs to a
    /// different segment.
    nonisolated static func groupContext(_ context: String?, isFirst: Bool) -> String? {
        isFirst ? context : nil
    }

    private func validatedProposal(_ prepared: Prepared, input: String, tone: ToneStyle, editBudget: Int) -> String {
        guard let proposal = prepared.proposal else { return prepared.text }
        let decision = PolishSafetyCheck.check(input: input, output: proposal, tone: tone, editBudgetWordCount: editBudget)
        return decision.rejection == nil ? decision.text : prepared.text
    }

    private func generate(
        _ text: String, context: String?, configuration: PolishPromptBuilder.Configuration, editBudget: Int? = nil
    ) async -> String {
        var proposal: String?
        let output = await PolishChunks.polish(text, tone: configuration.tone) { input, first in
            let candidate = await self.polisher.polish(
                input, context: Self.groupContext(context, isFirst: first), configuration: configuration
            )
            if first, input == text {
                proposal = candidate
            }
            return candidate
        }
        guard let editBudget else { return output }
        return validatedProposal(
            Prepared(text: output, context: context, proposal: proposal),
            input: text,
            tone: configuration.tone,
            editBudget: editBudget
        )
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
