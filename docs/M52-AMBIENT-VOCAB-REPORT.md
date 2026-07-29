# M52 — Ambient vocabulary: research + prototype

**Date:** 2026-07-29 · **Corpus:** 6 hand-built document/dictation pairs across business, real-estate/legal, medical, tech, finance, and academic domains, `say`-synthesized · **Method:** extract candidate terms from surrounding document text via `NaturalLanguage`, feed them into the existing M22/M38 vocabulary-biasing layer, measure real per-term recovery against a baseline.

The idea, per `ROADMAP.md`'s M52 entry: Wispr Flow's IDE "Variable Recognition," generalized — harvest proper nouns/rare words from the focused field's surrounding text (the same AX read M6's context-aware polish already does, `FocusedAXElement.currentFieldText`) and feed them into the vocabulary-biasing layer M22/M38 already built, so a user dictating *about* a document on screen gets its jargon recognized without manually adding it to Settings → Vocabulary.

**Verdict: real, positive signal on the extraction and the Parakeet boosting path — doubled target-term recovery with zero observed regressions — but this round is thin (6 cases, English-only, synthetic `say` speech) next to M51's 424/626-trial real-speech validation, and it surfaced a severe, unrelated bug (now fixed, see below) that removes Whisper from the picture entirely. Not yet enough to call Experimental/production/deferred; see Recommendation.**

## Part 1 — candidate extraction

Compared three strategies for pulling "interesting" words out of plain document text, using the real on-device `NLTagger`/`NSSpellChecker` APIs (macOS 26.5 SDK) — no reimplementation, no mocked NLP:

- **A. capitalized-or-named AND not-in-system-dictionary.** High precision, poor recall: Apple's own spell-check dictionary already ships a large proper-noun list (common surnames, place names), so it silently filtered out exactly the real names ASR still garbles — "Vandermolen," "Groenveld," "Ashfield," "Meridian" all came back "known" and got dropped.
- **B. capitalized (non-sentence-initial) OR NLTagger-named (person/place/organization), no dictionary filter.** Much better recall — 13/14 real jargon terms recovered from a representative paragraph, vs. A's 5/14. One cheap, real noise source: always-capitalized common words (weekday/month names) pass the capitalization test with nothing to say about them; a small stoplist removes it.
- **C. NLTagger's "unrecognized token" (`.otherWord`) tag alone.** Dead end — only fired on hyphen-tokenization artifacts in one earlier test, produced nothing on cleaner text. Not a general signal.

**Strategy B, with the stoplist, is what got implemented** (`AmbientVocabExtractor` in `Tools/ValidationHarness/Sources/ValidationHarness/AmbientVocabSpike.swift`) and carried into the gauntlet below.

**A structural ceiling, not a bug:** none of the three strategies catch lowercase coined jargon ("echofalcon," "hypertriglyceridemia," "icosapent") — a pure capitalization heuristic is blind to that whole class by construction. Any future refinement of this feature inherits that ceiling unless a different signal (e.g. a real language-model surprisal score) replaces it.

## Part 2 — gauntlet: does extraction → boosting actually recover target words?

Text-only extraction quality doesn't answer the real question — M44's own standing lesson is that a loose vocabulary list can *mangle* correct words, not just fix wrong ones — so a new `ambient-vocab` harness mode (`swift run -c release ValidationHarness ambient-vocab`) closes the loop on real synthesized audio: 6 document/dictation pairs, each pairing a paragraph of "surrounding text" containing invented proper nouns with a spoken sentence that actually says some of them. For each case: extract candidates from the document text (Strategy B), then compare baseline vs. ambient-boosted transcription — Parakeet via the real `VocabularyBooster.rescore`/CTC path (mirrored from `VocabularyBooster.swift` exactly, same `minSimilarity`/`spotterRescueEnabled` tuning M44 already validated), Whisper via the real prompt-token hint path.

### Results (n=18 target terms across 6 cases)

| Case | Targets | Parakeet baseline→boosted | Whisper baseline→boosted |
| --- | --- | --- | --- |
| business-infra | Zylotech, Wrenfield, Okonkwo | 0→1/3 | 0→0/3 |
| real-estate-legal | Jasminder, Cascadia, Groenveld | 2→2/3 | 1→0/3 |
| medical | Chukwuemeka, Meridian, Ashfield | 2→3/3 | 2→0/3 |
| tech-product | Halcyon, Oyelaran, Vortexa | 1→2/3 | 2→0/3 |
| finance | Achterberg, Anemoi, Kestrelvane | 0→2/3 | 0→0/3 |
| academic | Nassiri, Glimmerset, Wyckhoff | 1→2/3 | 1→0/3 |
| **Total** | | **6/18 → 12/18** | **6/18 → 0/18** |

**Parakeet: real, clean improvement — doubled recovery (33%→67%), zero regressions.** Manually diffed every baseline/boosted transcript pair: every word that was already correct in the baseline stayed correct after boosting (e.g. real-estate-legal's transcript is byte-identical baseline vs. boosted where nothing needed fixing). Genuine fixes recovered: "Renfield"→"Wrenfield," "Chukwamika"→"Chukwuemeka," "Vortex A"→"Vortexa," "Actorberg"→"Achterberg," "kestrel vein"→"Kestrelvane," "Glimerset"→"Glimmerset." Real misses remain (split-word errors like "Circle Weave" for "CircleWeave" can't be fixed by token-level CTC rescoring; "Wyckhoff"/"Twikov" and "Anemoi"/"Animoibiotech" stayed wrong in both conditions) — boosting recovers real acoustic near-misses, not arbitrary garbling.

**Whisper: 0/18 boosted, not because ambient vocabulary doesn't work for Whisper — because it's completely broken independent of this feature.** See the standing flag below.

## Standing flag: Whisper vocabulary boosting (M22) silently emptied the transcript — found here, fixed same day

While building the gauntlet, `options.promptTokens` (`WhisperKitTranscriptionEngine.swift`, M22's Whisper vocabulary-boosting mechanism) reproducibly made `pipe.transcribe` return an **empty transcript** — no thrown error, `noSpeechProb` still 0.0 — for every non-empty term list tried, including a single term. Confirmed against `sharedVocabularyTerms` (the existing M44 corpus's own term list) on the existing `en-jargon-1`-style sentence, byte-for-byte the same code path the shipped app already ships — this was **not new to M52's corpus**, it was a standing bug. `wordTimestamps` on/off made no difference. A standalone repro (`swift run -c release ValidationHarness whisper-prompt-debug`) is checked in.

**Real, severe, silent-failure impact traced downstream:** `DictationCoordinator.swift`'s insertion gate skips entirely when the transcript is empty — a user with the Whisper engine selected and any saved vocabulary term (M22, Settings → Vocabulary) got **silent data loss on every dictation**: they'd speak, nothing would insert, no error shown. File transcription (`FileTranscriptionCoordinator.swift`) surfaced the misleading "No words were recognized in that file." instead. This had likely been true in production since M22 shipped.

**Root cause found, upstream:** [`argmaxinc/argmax-oss-swift#372`](https://github.com/argmaxinc/argmax-oss-swift/issues/372) — an open, unresolved WhisperKit issue matching this exact symptom on this exact model variant. Community root-cause (comment from `yangzichao`, with an open, unmerged fix in [PR #497](https://github.com/argmaxinc/argmax-oss-swift/pull/497)): `TextDecoder.decodeText`'s early-exit checks (EOT-completion, `firstTokenLogProbThreshold`) don't distinguish the forced-fed `<|startofprev|>`-prefixed prompt tokens from real sampled output — a model that predicts `<|endoftext|>` at any mid-prompt position ends the segment before a single audio token decodes, and `isFirstToken` pointing at the prompt-prefix step makes `firstTokenLogProbThreshold` fire on a placeholder prediction. The reference Python implementation only starts these checks at `sample_begin`, after the forced prefill; WhisperKit's Swift port doesn't gate them the same way. Whether a model predicts EOT at those positions is model-dependent — matches this app's own finding that `large-v3-v20240930_turbo` reproduces the bug 100% of the time.

**Fixed in this app (2026-07-29):** `WhisperKitTranscriptionEngine.transcribe()` no longer sets `options.promptTokens` at all — trading "Whisper ignores vocabulary hints" for "Whisper never silently eats a dictation." `TranscriptionEngineKind.supports(.vocabulary)` now reports `false` for `.whisper` so the Settings/onboarding badge is honest about the current gap instead of promising a hint that no longer fires. Parakeet/Nemotron's CTC rescoring and Apple Speech's `contextualStrings` were never affected — this bug was specific to WhisperKit's own prompt-conditioning mechanism. Re-enable once the upstream fix ships in a released `argmax-oss-swift` version (PR #497 is currently open, unmerged).

## What this does and doesn't prove

**Proves:** the extraction heuristic (Strategy B) finds real jargon with usable precision; feeding its output into Parakeet's existing CTC-rescoring path recovers real target words at a real rate (33%→67%) with no observed cost to words that were already correct.

**Doesn't prove, and should be tracked as real limitations before any build decision:**

1. **Synthetic `say` audio only** — same standing caveat as every gauntlet in this arc until a real-speech pass happens; `say`'s voices don't reproduce real mic/room acoustics or real speaker variation.
2. **Small and hand-built** — 6 cases, 18 target terms, English only, one voice. M51's own real-speech round was 424/626 trials across 5 languages before a build decision was made; this round is far thinner.
3. **The corpus was authored knowing what Strategy B extracts** — the target terms were chosen to be words a person would plausibly say about a document containing them, but the corpus wasn't built blind to the extractor's own behavior. A more adversarial or independently-sourced corpus (real document snippets, not invented ones) would be a stronger test.
4. **The real AX read itself (`FocusedAXElement.currentFieldText`) was never exercised** — this spike starts one step downstream, with plain strings standing in for what that read would actually return (which can include partial/truncated text, markup-stripped content, or nothing at all if the focused element exposes no `kAXValueAttribute`). End-to-end integration (extract → boost → real focused document) is unverified.
5. **Whisper's half of the ambient-vocabulary story is currently inapplicable, not just unmeasured** — the standing flag above is now fixed by disabling Whisper's vocabulary hint entirely (pending the upstream fix), so any future ambient-vocabulary build only has three real engines (Parakeet, Nemotron, Apple Speech) to feed, not four.
6. **No multilingual signal at all** — `NLTagger`'s `.nameType`/`.lexicalClass` schemes are English-tuned; Dutch/German/French/Spanish extraction quality is completely unknown.

## Recommendation

**Not ready to call Experimental / production / deferred yet — the signal is real but the evidence is round-1-thin.**

- The Whisper `promptTokens` bug is fixed (same day, separate from this milestone's own build decision) — see the standing-flag section above.
- **If continuing M52:** a round 2 in M51's own shape — larger corpus (real document snippets rather than invented ones), multilingual coverage check, and the real `FocusedAXElement` read wired in end-to-end — before an Experimental-gate build decision. Whisper is out of scope for that round 2 (and any resulting build) until the upstream fix ships.
