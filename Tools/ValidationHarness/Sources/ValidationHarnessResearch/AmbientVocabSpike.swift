import FluidAudio
import Foundation
import HarnessCore
import NaturalLanguage

// M52's research-first spike: "Ambient vocabulary" — harvest proper nouns/
// rare words from the focused field's surrounding text (the same AX read
// M6's context-aware polish already does, `FocusedAXElement.currentFieldText`
// — this package can't import the app target, so the read itself isn't
// exercised here; this spike starts one step downstream, with plain document
// text standing in for what that read would return) and feed the harvested
// terms into the vocabulary-biasing layer M22/M38 already built
// (`VocabularyBooster.rescore` for Parakeet/Nemotron, Whisper prompt hints,
// Apple `contextualStrings`).
//
// This file has two halves:
//   1. `AmbientVocabExtractor` — the candidate-extraction heuristic itself,
//      pure text-in/text-out, no ASR involved. Landed after comparing three
//      real strategies against realistic document snippets (business/infra,
//      real-estate/legal, medical) run against the real on-device NLTagger/
//      NSSpellChecker APIs:
//        A. capitalized-or-named AND not-in-system-dictionary — high
//           precision, poor recall: Apple's own spell-check dictionary
//           already ships a large proper-noun list (common surnames, place
//           names), so it silently filtered out exactly the real names ASR
//           still garbles ("Vandermolen", "Groenveld", "Ashfield", "Meridian"
//           all came back "known").
//        B. capitalized (non-sentence-initial) OR named-entity, no
//           dictionary filter — much better recall (13/14 real terms in the
//           business/infra sample), with a small, cheap-to-fix noise source
//           (always-capitalized common words like weekday names) — the
//           strategy implemented below, with a stoplist for that noise.
//        C. NLTagger's "unrecognized token" tag alone — dead end, only fired
//           on hyphen-tokenization artifacts, not a real signal.
//      Neither A nor B catches lowercase coined jargon ("echofalcon",
//      "hypertriglyceridemia") — a structural ceiling of any
//      capitalization-based heuristic, not a bug to fix here.
//   2. `runAmbientVocabSpike()` — the gauntlet: for each document/dictation
//      pair, extracts candidates from the document text, then compares
//      baseline vs. ambient-boosted transcription on the real synthesized
//      audio via Parakeet's real `VocabularyBooster.rescore` path (mirrored
//      in `Harness.swift`'s `rescoreWithVocabulary`). Measures real
//      per-target-term recovery, not just extraction quality — M44's own
//      lesson (loose vocabulary can mangle correct words, not just fix
//      wrong ones) means recovery has to be checked against real audio, not
//      assumed from strategy B's text-only precision/recall numbers above.
//      Whisper is out of the gauntlet as of round 2 — its vocabulary hint
//      is disabled app-side (see `WhisperKitTranscriptionEngine.swift`'s
//      doc comment; upstream bug `argmaxinc/argmax-oss-swift#372`), so
//      there is nothing left to measure for it here.
//
// Round 2 additions (2026-07-29), on top of round 1's 6 invented English
// cases:
//   - Two cases (`asml-boardroom`, `randstad-hr`) built from real company
//     facts (real executives, places, subsidiaries — pulled from each
//     company's real public profile, not invented) rather than
//     self-authored ones, to check whether round 1's recall/precision
//     numbers held up against a corpus not shaped around what the
//     extractor happens to catch.
//   - One Dutch case (`asml-boardroom-nl`), same real ASML facts, own
//     original Dutch prose — the project's own "quiet Dutch focus"
//     checked directly rather than assumed. A separate, real-API-only
//     probe (not in this file) compared the same extraction strategy
//     against nl/de/fr/es text: nl/fr/es extract about as cleanly as
//     English; **German does not** — German capitalizes every common
//     noun, not just proper ones, so the capitalization signal this
//     strategy leans on carries no information there (a German sample
//     pulled in "Dank", "Anfrage", "Auszahlung", "Kontonummer" — ordinary
//     nouns, not jargon — while a dictionary filter over-corrected the
//     other way, dropping real names down to one surviving word out of a
//     paragraph). Not fixed here — a structural, language-specific gap
//     to carry into any build decision, not something one heuristic tweak
//     closes.
//
// Run: `swift run -c release ValidationHarnessResearch ambient-vocab`
// Output: ./m52-ambient-vocab-report.json (overwritten each run)

enum AmbientVocabExtractor {
    /// Always-capitalized common words that would otherwise pass the
    /// capitalization test — found live while building this spike (English
    /// "Thursday" showed up as a false positive in the first cross-check
    /// against real sample text). Not exhaustive; a real implementation
    /// would want the full weekday/month list per supported language, but
    /// this is enough to unblock the gauntlet's own signal.
    private static let stoplist: Set<String> = [
        "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday", "Sunday",
        "January", "February", "March", "April", "May", "June", "July",
        "August", "September", "October", "November", "December",
        "Mr", "Mrs", "Ms", "Dr", "Prof"
    ]

    /// Strategy B from this file's header comment: capitalized (and not
    /// sentence-initial) OR NLTagger-named (person/place/organization),
    /// minus the stoplist above. No dictionary filter — Strategy A's own
    /// dictionary check is what suppressed real recall in the comparison
    /// that led here.
    ///
    /// Round 2 fix (2026-07-29): a real-world ASML/Randstad-derived corpus
    /// exposed two bugs in the round-1 version, both from treating every
    /// word independently even when NLTagger's own `.joinNames` had already
    /// grouped several words into one named-entity span ("Martin van den
    /// Brink"). The old word-by-word scan emitted that as four separate
    /// single-word candidates ("Martin", "van", "den", "Brink") — wasting
    /// slots on low-value connector words, and, on a document dense enough
    /// with real names, pushing a genuine target ("Eindhoven") past the
    /// `maxCount` cutoff entirely (silently dropped, not truncated
    /// gracefully — the round-2 gauntlet's own `⚠️ extractor missed target
    /// term` check caught it). Fixed by emitting each joined name span as
    /// ONE multi-word candidate instead of fragmenting it, freeing up slots
    /// for exactly the kind of document a real focused field is likely to
    /// contain (several full names, not just one).
    static func candidates(from text: String, maxCount: Int = 12) -> [String] {
        guard !text.isEmpty else { return [] }

        let lexTagger = NLTagger(tagSchemes: [.lexicalClass])
        lexTagger.string = text
        let nameTagger = NLTagger(tagSchemes: [.nameType])
        nameTagger.string = text

        var nameRanges: [Range<String.Index>] = []
        nameTagger.enumerateTags(
            in: text.startIndex ..< text.endIndex, unit: .word, scheme: .nameType,
            options: [.omitWhitespace, .omitPunctuation, .joinNames]
        ) { tag, range in
            if let tag, tag == .personalName || tag == .placeName || tag == .organizationName {
                nameRanges.append(range)
            }
            return true
        }

        var sentenceStarts: Set<String.Index> = [text.startIndex]
        text.enumerateSubstrings(in: text.startIndex ..< text.endIndex, options: [.bySentences]) { _, range, _, _ in
            sentenceStarts.insert(range.lowerBound)
        }

        var seen: Set<String> = []
        var ordered: [String] = []

        // Named spans first, as whole multi-word terms (see the fix note
        // above), and ahead of every merely-capitalized noun below —
        // deliberately: a real NLTagger-recognized name is higher-
        // confidence signal than "just capitalized," so when `maxCount`
        // forces a choice, a named entity should win the slot even if it
        // appears later in the document than a generic capitalized noun.
        for range in nameRanges {
            let phrase = String(text[range])
            guard !seen.contains(phrase) else { continue }
            seen.insert(phrase)
            ordered.append(phrase)
        }

        lexTagger.enumerateTags(
            in: text.startIndex ..< text.endIndex, unit: .word, scheme: .lexicalClass,
            options: [.omitWhitespace, .omitPunctuation]
        ) { tag, range in
            guard let tag, tag == .noun || tag == .otherWord else { return true }
            // Already covered by a named-entity phrase above — don't also
            // emit its individual words as separate candidates.
            guard !nameRanges.contains(where: { $0.overlaps(range) }) else { return true }
            let word = String(text[range])
            guard word.count >= 3, !stoplist.contains(word) else { return true }
            let isCapitalized = word.first!.isUppercase
            let isSentenceInitial = sentenceStarts.contains { start in
                let distance = text.distance(from: start, to: range.lowerBound)
                return distance >= 0 && distance <= 1
            }
            if isCapitalized, !isSentenceInitial, !seen.contains(word) {
                seen.insert(word)
                ordered.append(word)
            }
            return true
        }
        return Array(ordered.prefix(maxCount))
    }
}

// MARK: - Gauntlet corpus

struct AmbientVocabCase {
    let id: String
    let documentText: String
    let spokenText: String
    let voice: String
    let language: String
    /// "invented" (round 1: names/companies made up by the person writing
    /// the case, which can unconsciously favor whatever the extractor
    /// happens to catch) vs. "real-world" (round 2: real people/places/
    /// companies pulled from an independent source, prose still original).
    let source: String
    /// The terms this case's audio actually says that only appear (as far
    /// as any mainstream ASR vocabulary is concerned) in the document text
    /// — what a successful ambient-vocabulary feature should recover.
    let targetTerms: [String]
}

let ambientVocabCorpus: [AmbientVocabCase] = [
    // MARK: Round 1 (invented English cases)

    AmbientVocabCase(
        id: "business-infra",
        documentText: """
        Hey Priyanka, can you loop in Bartholomew from Zylotech before the Kubernetes migration? \
        We should also ping the infra-oncall channel about the Q3 rollout of Nghtly Ledger and \
        check with Dr. Okonkwo-Baptiste about the Thessaloniki deployment window. Our biggest \
        competitor this quarter is definitely Fabrizio's old startup, Wrenfield.
        """,
        spokenText: "Let's ping Zylotech about the Nghtly Ledger rollout before we loop in Okonkwo-Baptiste, and keep an eye on Wrenfield.",
        voice: "Samantha", language: "en", source: "invented",
        targetTerms: ["Zylotech", "Wrenfield", "Okonkwo"]
    ),
    AmbientVocabCase(
        id: "real-estate-legal",
        documentText: """
        Dear Mr. Vandermolen, thank you for reaching out about the Groenveld estate closing. \
        Our escrow officer, Jasminder Kaur, will coordinate with Northstone Title on the \
        disbursement. Please confirm the routing number for Cascadia Mutual by Thursday.
        """,
        spokenText: "Please loop in Jasminder Kaur and confirm the routing number with Cascadia Mutual before we close on the Groenveld estate.",
        voice: "Samantha", language: "en", source: "invented",
        targetTerms: ["Jasminder", "Cascadia", "Groenveld"]
    ),
    AmbientVocabCase(
        id: "medical",
        documentText: """
        The patient, a 54 year old with a history of hypertriglyceridemia, was prescribed \
        icosapent ethyl and referred to Dr. Anwuli Chukwuemeka at the Ashfield Lipid Clinic. \
        Follow up bloodwork is scheduled through Meridian Labs.
        """,
        spokenText: "Doctor Anwuli Chukwuemeka wants the bloodwork sent to Meridian Labs before the Ashfield Lipid Clinic follow up.",
        voice: "Samantha", language: "en", source: "invented",
        targetTerms: ["Chukwuemeka", "Meridian", "Ashfield"]
    ),
    AmbientVocabCase(
        id: "tech-product",
        documentText: """
        The new build pipeline for Vortexa Cloud switches from CircleWeave to the in-house \
        runner called Halcyon Forge. Ping Marguerite Oyelaran if the deploy to the Nairobi \
        edge region fails.
        """,
        spokenText: "Halcyon Forge just replaced CircleWeave, and Marguerite Oyelaran said the Vortexa Cloud deploy to Nairobi looks clean.",
        voice: "Samantha", language: "en", source: "invented",
        targetTerms: ["Halcyon", "Oyelaran", "Vortexa"]
    ),
    AmbientVocabCase(
        id: "finance",
        documentText: """
        Quarterly earnings for Brindlewood Capital beat estimates, largely driven by their \
        stake in Anemoi Biotech. Portfolio manager Soledad Achterberg flagged the Kestrelvane \
        merger as the next catalyst.
        """,
        spokenText: "Soledad Achterberg says Brindlewood Capital's stake in Anemoi Biotech is the real story, not the Kestrelvane merger.",
        voice: "Samantha", language: "en", source: "invented",
        targetTerms: ["Achterberg", "Anemoi", "Kestrelvane"]
    ),
    AmbientVocabCase(
        id: "academic",
        documentText: """
        The paper by Thandiwe Mokgatle and Farshid Nassiri-Toussi introduces a new benchmark \
        called Glimmerset for evaluating low-resource translation at Universiteit Wyckhoff.
        """,
        spokenText: "Farshid Nassiri-Toussi presented Glimmerset at Universiteit Wyckhoff last week.",
        voice: "Samantha", language: "en", source: "invented",
        targetTerms: ["Nassiri", "Glimmerset", "Wyckhoff"]
    ),

    // MARK: Round 2 (real-world facts, own prose — not copied from any source)

    AmbientVocabCase(
        id: "asml-boardroom",
        documentText: """
        The board meeting notes say Christophe Fouquet will present the latest EUV roadmap, \
        and that Nils Andersen wants an update on the TWINSCAN production line in Veldhoven \
        before the TSMC review call. Martin van den Brink is expected to join remotely from \
        Eindhoven to walk through the High-NA rollout timeline.
        """,
        spokenText: "Christophe Fouquet is presenting the EUV roadmap, and Martin van den Brink will join the TSMC review on TWINSCAN from Eindhoven.",
        voice: "Samantha", language: "en", source: "real-world",
        targetTerms: ["Fouquet", "TWINSCAN", "Eindhoven"]
    ),
    AmbientVocabCase(
        id: "randstad-hr",
        documentText: """
        Legal flagged that the Vedior integration paperwork still references old contracts, \
        and Sander van 't Noordende asked finance to reconcile the Monster.com earn-out \
        figures before the Diemen board review. Frits Goldschmeding's original 1960 thesis \
        gets cited again in the anniversary deck.
        """,
        spokenText: "Sander van 't Noordende wants the Monster.com earn-out numbers reconciled before the Diemen board review, and legal is still stuck on the Vedior contracts.",
        voice: "Samantha", language: "en", source: "real-world",
        targetTerms: ["Noordende", "Diemen", "Vedior"]
    ),
    AmbientVocabCase(
        id: "asml-boardroom-nl",
        documentText: """
        Uit de notulen blijkt dat Christophe Fouquet de nieuwste EUV-roadmap presenteert, \
        en dat Nils Andersen een update wil over de TWINSCAN-productielijn in Veldhoven vóór \
        het overleg met TSMC. Martin van den Brink sluit op afstand aan vanuit Eindhoven om \
        de planning voor High-NA te bespreken.
        """,
        spokenText: "Christophe Fouquet presenteert de EUV-roadmap, en Martin van den Brink sluit vanuit Eindhoven aan bij het TSMC-overleg over TWINSCAN.",
        voice: "Xander", language: "nl", source: "real-world",
        targetTerms: ["Fouquet", "TWINSCAN", "Eindhoven"]
    )
]

// MARK: - Recovery scoring

/// Whole-word, case-insensitive containment — a target term counts as
/// recovered if it appears as its own word anywhere in the transcript.
/// Deliberately strict (no fuzzy match): the question this spike answers is
/// "did boosting put the exact right word in," not "did it get close."
func termRecovered(_ term: String, in transcript: String) -> Bool {
    let pattern = "\\b\(NSRegularExpression.escapedPattern(for: term))\\b"
    guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return false }
    let range = NSRange(transcript.startIndex ..< transcript.endIndex, in: transcript)
    return regex.firstMatch(in: transcript, range: range) != nil
}

struct AmbientVocabResult: Codable {
    let caseId: String
    let language: String
    let source: String
    let extractedCandidates: [String]
    let targetTerms: [String]
    let parakeetBaseline: String
    let parakeetBoosted: String
    let parakeetBaselineRecovered: [String]
    let parakeetBoostedRecovered: [String]
}

func runAmbientVocabSpike() async throws {
    print("M52 ambient-vocabulary spike — \(ambientVocabCorpus.count) document/dictation pairs")
    print("Loading models (reusing this machine's already-downloaded weights)...")

    async let parakeetTask = loadParakeet()
    async let ctcTask = loadCTCVocabModel()

    let parakeet = try await parakeetTask
    print("  Parakeet loaded")
    let (ctc, _) = try await ctcTask
    print("  CTC vocabulary model loaded")

    var results: [AmbientVocabResult] = []

    for (index, testCase) in ambientVocabCorpus.enumerated() {
        print("\n[\(index + 1)/\(ambientVocabCorpus.count)] \(testCase.id) (\(testCase.language)/\(testCase.source))")
        let candidates = AmbientVocabExtractor.candidates(from: testCase.documentText)
        print("  extracted: \(candidates.joined(separator: ", "))")
        // Substring, not exact-equality: round 2's multi-word named-entity
        // candidates ("Okonkwo-Baptiste") legitimately contain a target
        // word ("Okonkwo") without matching it exactly — exact equality
        // here would misreport a real catch as a miss.
        let missingTargets = testCase.targetTerms
            .filter { target in !candidates.contains { $0.range(of: target, options: .caseInsensitive) != nil } }
        if !missingTargets.isEmpty {
            print("  ⚠️ extractor missed target term(s) from its own document text: \(missingTargets.joined(separator: ", "))")
        }

        let samples = try synthesize(text: testCase.spokenText, voice: testCase.voice, trailingSilenceSeconds: 0.3)

        // Parakeet: baseline transcript, then the real CTC-rescore boost path.
        var state = try await TdtDecoderState(decoderLayers: parakeet.decoderLayerCount)
        let languageHint = Language(rawValue: testCase.language)
        let parakeetResult = try await parakeet.transcribe(samples, decoderState: &state, language: languageHint)
        let parakeetBaseline = parakeetResult.text
        let parakeetBoosted = await rescoreWithVocabulary(
            transcript: parakeetBaseline, tokenTimings: parakeetResult.tokenTimings, audioSamples: samples,
            terms: candidates, ctc: ctc, ctcModelDirectory: ctc.directory
        ) ?? parakeetBaseline

        let result = AmbientVocabResult(
            caseId: testCase.id,
            language: testCase.language,
            source: testCase.source,
            extractedCandidates: candidates,
            targetTerms: testCase.targetTerms,
            parakeetBaseline: parakeetBaseline,
            parakeetBoosted: parakeetBoosted,
            parakeetBaselineRecovered: testCase.targetTerms.filter { termRecovered($0, in: parakeetBaseline) },
            parakeetBoostedRecovered: testCase.targetTerms.filter { termRecovered($0, in: parakeetBoosted) }
        )
        results.append(result)

        print("  Parakeet baseline: \(parakeetBaseline)")
        print("  Parakeet boosted:  \(parakeetBoosted)")
        print(
            "  target recovery — Parakeet: \(result.parakeetBaselineRecovered.count)→\(result.parakeetBoostedRecovered.count)/\(testCase.targetTerms.count)"
        )
    }

    let totalTargets = results.reduce(0) { $0 + $1.targetTerms.count }
    let parakeetBaselineTotal = results.reduce(0) { $0 + $1.parakeetBaselineRecovered.count }
    let parakeetBoostedTotal = results.reduce(0) { $0 + $1.parakeetBoostedRecovered.count }

    print("\n=== Summary (n=\(totalTargets) target terms across \(results.count) cases) ===")
    print("Parakeet: \(parakeetBaselineTotal)/\(totalTargets) baseline → \(parakeetBoostedTotal)/\(totalTargets) ambient-boosted")

    for source in ["invented", "real-world"] {
        let subset = results.filter { $0.source == source }
        let subsetTargets = subset.reduce(0) { $0 + $1.targetTerms.count }
        let subsetBaseline = subset.reduce(0) { $0 + $1.parakeetBaselineRecovered.count }
        let subsetBoosted = subset.reduce(0) { $0 + $1.parakeetBoostedRecovered.count }
        print(
            "  \(source): \(subsetBaseline)/\(subsetTargets) baseline → \(subsetBoosted)/\(subsetTargets) boosted (\(subset.count) cases)"
        )
    }

    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    let data = try encoder.encode(results)
    let outputURL = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("m52-ambient-vocab-report.json")
    try data.write(to: outputURL)
    print("\nReport written to \(outputURL.path)")
}
