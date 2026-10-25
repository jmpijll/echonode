import FluidAudio
import Foundation
import WhisperKit

/// `whisper-prompt-matrix`: decodes synthetic speech with Whisper under
/// several vocabulary-prompt shapes (`DecodingOptions.promptTokens`, built the
/// way a production hint would be) and flags every empty transcript. Silent
/// emptiness is the failure that mattered: the app skips insertion on an empty
/// transcript, so a prompt that empties speech loses the dictation.
///
/// Run it with and without `--word-timestamps` (the app turns word timestamps
/// on for confidence highlighting). Output is one line per audio × term set ×
/// language case; read the transcripts, not just the EMPTY flags, since a
/// prompt can also leave text non-empty but corrupted.
func runWhisperPromptMatrix(wordTimestamps: Bool) async throws {
    let pipe = try await loadWhisper()
    let longList = (1 ... 40).map { "Term\($0)Foo" } + sharedVocabularyTerms
    let termSets: [(name: String, terms: [String])] = [
        ("none", []), ("m44", sharedVocabularyTerms), ("single", ["Kubernetes"]), ("long40+", longList),
        ("accents", ["Häagen-Dazs", "Zoë", "Müller", "Łódź"]), ("nl-terms", ["Hoogvliet", "Tilburg", "Rijksmuseum", "Tikkie"]),
        ("unrelated", ["Zebra", "Quantum", "Banana"])
    ]
    let audios: [(name: String, language: String, samples: [Float])] = try [
        ("en-jargon", "en", synthesize(
            text: "I'm testing whether EchoNode's FluidAudio engine can run inside a Kubernetes cluster using CoreML for inference.",
            voice: "Samantha", trailingSilenceSeconds: 0.3
        )),
        ("en-short", "en", synthesize(text: "Okay, stop.", voice: "Samantha", trailingSilenceSeconds: 0.3)),
        ("nl-sentence", "nl", synthesize(
            text: "Kun je de vergadering verzetten naar volgende week dinsdagmiddag in Tilburg?",
            voice: "Xander", trailingSilenceSeconds: 0.3
        )),
        ("de-sentence", "de", synthesize(
            text: "Können wir das Meeting bitte auf nächsten Dienstagnachmittag verschieben?",
            voice: "Anna", trailingSilenceSeconds: 0.3
        )),
        ("silence", "en", [Float](repeating: 0, count: 16000 * 3))
    ]
    var empties = 0
    for audio in audios {
        for set in termSets {
            for language in [audio.language, nil] {
                var options = DecodingOptions(language: language, detectLanguage: language == nil)
                options.wordTimestamps = wordTimestamps
                if !set.terms.isEmpty, let tokenizer = pipe.tokenizer {
                    options.promptTokens = tokenizer.encode(text: " " + set.terms.joined(separator: ", "))
                        .filter { $0 < tokenizer.specialTokens.specialTokenBegin }
                }
                let results = try await pipe.transcribe(audioArray: audio.samples, decodeOptions: options)
                let text = results.map(\.text).joined(separator: " ")
                if text.isEmpty {
                    empties += 1
                }
                print("\(audio.name) lang=\(language ?? "auto") terms=\(set.name) -> [\(text.isEmpty ? "EMPTY" : "ok")] '\(text)'")
            }
        }
    }
    print("wordTimestamps=\(wordTimestamps): \(empties) empty transcripts out of \(audios.count * termSets.count * 2) decodes")
}
