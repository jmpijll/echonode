import FluidAudio
import Foundation

/// Real cached CTC check for #83. No downloads when the isolated cache is complete.
func runUnifiedVocabularyCheck() async throws {
    let ctc = try await loadCTCVocabModel().model
    let directory = whisperModelsRoot.appendingPathComponent(Repo.nemotronUnified.folderName)
    var previous: StreamingUnifiedAsrManager?
    for item in corpus where item.vocabularyTerms != nil {
        let language = NemotronUnified.language(item.language)
        let manager = try await NemotronUnified.load(language: language, directory: directory, localOnly: true, progress: { _ in })
        await previous?.cleanup()
        previous = manager
        let terms = item.vocabularyTerms ?? []
        let encoded = terms.map {
            CustomVocabularyTerm(text: $0, ctcTokenIds: ctc.tokenizer.encode($0))
        }
        var streamingConfigured = false
        do {
            try await manager.configureVocabularyBoosting(
                vocabulary: CustomVocabularyContext(terms: encoded, minSimilarity: 0.70), ctcModels: ctc.models,
                config: VocabularyRescorer.Config(spotterRescueEnabled: false)
            )
            streamingConfigured = true
        } catch {
            print("\(item.id): streaming configuration failed, testing explicit-path fallback: \(error)")
        }
        try await NemotronUnified.reset(manager, language: language)
        let audio = try AudioLab.synthesizedWAV(id: item.id, text: item.text, voice: item.voice)
        let samples = try loadSamples(from: audio)
        let spot = try await ctc.spotter.spotKeywordsWithLogProbs(
            audioSamples: samples, customVocabulary: CustomVocabularyContext(terms: encoded, minSimilarity: 0.70)
        )
        let nonBlankFrames = spot.logProbs.filter { row in
            row.indices.max(by: { row[$0] < row[$1] }) != ctc.models.vocabulary.count
        }.count
        print("\(item.id): CTC nonblank=\(nonBlankFrames)/\(spot.logProbs.count)")
        try await NemotronUnified.append(samples, to: manager)
        let text = try await manager.finish()
        let timings = await NemotronUnified.audioTimings(manager.consumeTokenTimings(), language: language)
        let boosted: String
        if streamingConfigured {
            boosted = text
        } else {
            guard let rescored = await rescoreWithVocabulary(
                transcript: text, tokenTimings: timings, audioSamples: samples, terms: terms,
                ctc: ctc, ctcModelDirectory: ctc.directory
            ) else { throw ASRError.processingFailed("CTC fallback produced no result for " + item.id) }
            boosted = rescored
        }
        print("\(item.id): streaming=\(streamingConfigured) timings=\(timings.count) changed=\(text != boosted)")
        print("  raw: \(text)\n  boosted: \(boosted)")
    }
    await previous?.cleanup()
}
