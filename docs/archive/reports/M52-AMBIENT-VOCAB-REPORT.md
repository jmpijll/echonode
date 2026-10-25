# M52 — Ambient vocabulary: research + prototype

**Date:** 2026-07-29 (round 1) + 2026-07-29 (round 2, same day) · **Corpus:** round 1 — 6 hand-built document/dictation pairs across business, real-estate/legal, medical, tech, finance, and academic domains, `say`-synthesized; round 2 — 2 real-world-sourced English cases + 1 real-world-sourced Dutch case, plus a real-API multilingual extraction probe (nl/de/fr/es) · **Method:** extract candidate terms from surrounding document text via `NaturalLanguage`, feed them into the existing M22/M38 vocabulary-biasing layer, measure real per-term recovery against a baseline.

The idea, per `ROADMAP.md`'s M52 entry: Wispr Flow's IDE "Variable Recognition," generalized — harvest proper nouns/rare words from the focused field's surrounding text (the same AX read M6's context-aware polish already does, `FocusedAXElement.currentFieldText`) and feed them into the vocabulary-biasing layer M22/M38 already built, so a user dictating *about* a document on screen gets its jargon recognized without manually adding it to Settings → Vocabulary.

**Verdict: real, positive signal on extraction and Parakeet boosting, but round 2 found a genuinely new regression risk (automatically-derived multi-word vocabulary terms can corrupt unrelated words, not just miss the target) alongside a structurally broken German path and unresolved multilingual/AX-read gaps. Deferred — not ready for Experimental. See Recommendation at the bottom.**

## Part 1 — candidate extraction

Compared three strategies for pulling "interesting" words out of plain document text, using the real on-device `NLTagger`/`NSSpellChecker` APIs (macOS 26.5 SDK) — no reimplementation, no mocked NLP:

- **A. capitalized-or-named AND not-in-system-dictionary.** High precision, poor recall: Apple's own spell-check dictionary already ships a large proper-noun list (common surnames, place names), so it silently filtered out exactly the real names ASR still garbles — "Vandermolen," "Groenveld," "Ashfield," "Meridian" all came back "known" and got dropped.
- **B. capitalized (non-sentence-initial) OR NLTagger-named (person/place/organization), no dictionary filter.** Much better recall — 13/14 real jargon terms recovered from a representative paragraph, vs. A's 5/14. One cheap, real noise source: always-capitalized common words (weekday/month names) pass the capitalization test with nothing to say about them; a small stoplist removes it.
- **C. NLTagger's "unrecognized token" (`.otherWord`) tag alone.** Dead end — only fired on hyphen-tokenization artifacts in one earlier test, produced nothing on cleaner text. Not a general signal.

**Strategy B, with the stoplist, is what got implemented** (`AmbientVocabExtractor` in `Tools/ValidationHarness/Sources/ValidationHarnessResearch/AmbientVocabSpike.swift`) and carried into the gauntlet below.

**A structural ceiling, not a bug:** none of the three strategies catch lowercase coined jargon ("echofalcon," "hypertriglyceridemia," "icosapent") — a pure capitalization heuristic is blind to that whole class by construction. Any future refinement of this feature inherits that ceiling unless a different signal (e.g. a real language-model surprisal score) replaces it.

## Part 2 — gauntlet: does extraction → boosting actually recover target words?

Text-only extraction quality doesn't answer the real question — M44's own standing lesson is that a loose vocabulary list can *mangle* correct words, not just fix wrong ones — so a new `ambient-vocab` harness mode (`swift run -c release ValidationHarnessResearch ambient-vocab`) closes the loop on real synthesized audio: 6 document/dictation pairs, each pairing a paragraph of "surrounding text" containing invented proper nouns with a spoken sentence that actually says some of them. For each case: extract candidates from the document text (Strategy B), then compare baseline vs. ambient-boosted transcription — Parakeet via the real `VocabularyBooster.rescore`/CTC path (mirrored from `VocabularyBooster.swift` exactly, same `minSimilarity`/`spotterRescueEnabled` tuning M44 already validated), Whisper via the real prompt-token hint path.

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

**Doesn't prove, and tracked as real limitations — status after round 2 noted where it changed:**

1. **Synthetic `say` audio only** — still true; same standing caveat as every gauntlet in this arc until a real-speech pass happens.
2. **Small** — round 1 alone was 6 cases/18 targets; round 2 added 3 more cases/9 targets. Still far thinner than M51's 424/626-trial real-speech validation.
3. **~~The corpus was authored knowing what Strategy B extracts~~ — addressed in round 2**: 2 English + 1 Dutch case built from real, independently-sourced company facts (not invented), and round 2's own extraction bug (see below) was found *because* the real-world corpus was denser and less extractor-friendly than round 1's.
4. **The real AX read itself was attempted in round 2, partially blocked by this environment** — see round 2's own section below. Still not proven end-to-end.
5. **Whisper's half of the ambient-vocabulary story is inapplicable, not just unmeasured** — fixed by disabling Whisper's vocabulary hint entirely (pending the upstream fix), so any future build only has three real engines (Parakeet, Nemotron, Apple Speech) to feed, not four.
6. **~~No multilingual signal at all~~ — addressed in round 2**: nl/fr/es extract about as cleanly as English; German is structurally broken by this strategy (see below). Acoustic boosting itself remains essentially unverified multilingually (one real Dutch audio trial, no recovery).

## Round 2 (2026-07-29) — real-world corpus, multilingual check, AX-read verification attempt

Round 1 flagged three open questions before any build decision: the corpus was self-authored (risk of unconsciously favoring the extractor), multilingual quality was completely untested, and the real AX read was never exercised. Round 2 addresses all three directly.

### Multilingual extraction — real, and language-specific

Ran the same Strategy B extractor (real `NLTagger`/`NSSpellChecker`, this time with `nl_NL`/`de_DE`/`fr_FR`/`es_ES` dictionaries and `NLLanguageRecognizer` confirming correct language detection in every case) against one realistic document-style paragraph per language:

- **Dutch, French, Spanish extract about as cleanly as English** — low noise, real proper nouns and jargon recovered (e.g. Dutch: `Sietske, Baltus, Vermolen, Rijkswaterstaat, Zuidasdok, Havenbedrijf, Maasvlakte, Wrenfield`; French: `Anwuli, Chukwuemeka, Clinique, Ashfield, Meridian, Ngassa, Lefèvre`).
- **German does not work with this strategy.** German capitalizes every common noun, not just proper ones — the capitalization signal Strategy B leans on carries no information there. A realistic German paragraph pulled in `Frau, Dank, Ihre, Grundstück, Auszahlung, Sie, Kontonummer` — ordinary words, not jargon — alongside the real targets. Tried both alternatives directly: a dictionary filter (Strategy A logic) over-corrects the other way, collapsing 17 candidates down to 1 surviving word (German's spell-check dictionary knows almost every real surname/place tested, same problem as English's version of this but worse); dropping the capitalization signal entirely and relying only on NLTagger's named-entity tagging returned **zero** hits — the German name-type model didn't tag a single one of five real names/places in the sample. **German is out of scope for this extraction strategy** — not a quick fix, a different approach entirely (or exclusion) would be needed.

### Real-world corpus — extraction and recovery both got harder

Added three cases built from real company facts (ASML: Christophe Fouquet, Nils Andersen, Martin van den Brink, TWINSCAN, Veldhoven, Eindhoven, TSMC; Randstad NV: Sander van 't Noordende, Frits Goldschmeding, Vedior, Monster.com, Diemen — pulled from each company's own public profile, not invented) plus one Dutch case using the same real ASML facts in original Dutch prose — testing whether round 1's numbers held on a corpus not shaped around what the extractor happens to catch.

**A real extraction bug, found immediately:** the ASML case's document text has `Eindhoven` as a genuine target — and the extractor missed it. Not because the word failed any of Strategy B's checks, but because `candidates()` hard-caps output at `maxCount: 12` and round 1's word-by-word scan had already spent 12 slots on a denser real document, fragmenting multi-word names like "Martin van den Brink" into four separate single-word candidates ("Martin", "van", "den", "Brink") along the way — burning slots on low-value connector words before ever reaching "Eindhoven," later in the same document. **Fixed**: `candidates()` now emits each NLTagger-joined named-entity span as one multi-word candidate instead of fragmenting it, prioritized ahead of plain capitalized nouns when the cap forces a choice. Confirmed fixed — "Eindhoven" is caught on the next run.

**A new, more serious risk, found by the same fix:** joining multi-word spans is not free. NLTagger's own named-entity joiner isn't perfect — on the tech-product case (round 1's corpus, re-run under the fix) it merged the imperative "Ping" into "Ping Marguerite Oyelaran" as if it were part of the person's name. That bad candidate term then caused the CTC rescorer to **insert the word "Ping" into the transcript where it was never spoken** (baseline: "...just replaced Circle Weave, and Marguerite Voyolarin said..."; boosted: "...replaced CircleWeave Ping Marguerite Oyelaran said...", also dropping "just" and "and"). Two other cases lost smaller words the same way ("says" dropped in the finance case; "T." dropped in the Randstad case). **This is real content corruption, not just a missed opportunity** — a materially worse failure mode than round 1's "zero regressions" finding, and specific to *automatically derived* multi-word vocabulary terms: M44's own false-positive tuning (`minSimilarity` floor, `spotterRescueEnabled: false`) was validated against short, user-curated single terms, never stress-tested against a phrase an NLP tagger assembled from adjacent words that don't actually belong together.

Recovery, with the fix applied:

| Source | Baseline | Boosted |
| --- | --- | --- |
| Round 1 (invented, 6 cases) | 6/18 | 13/18 |
| Round 2 (real-world English, 2 cases) | 3/6 | 5/6 |
| Round 2 (real-world Dutch, 1 case) | 2/3 | 2/3 |
| **Total (9 cases, n=27)** | **9/27** | **18/27** |

The real-world cases recover at a lower rate than round 1's invented ones even after the fix (Randstad: 0/3 recovered either way — "Nordent"/"demon"/"VDR" never converged toward "Noordende"/"Diemen"/"Vedior" despite all three being correctly extracted) — real, denser documents are a harder test than a paragraph written to contain exactly the jargon a person is about to say. The single Dutch audio trial recovered nothing new from boosting (both targets that were ever correct were already correct in the baseline) — not enough data to conclude Dutch acoustic boosting doesn't work (n=1), but a real negative data point, not a positive one, on top of round 1's "completely unknown" multilingual flag.

### Real AX-read verification — partially blocked by this environment, not by the app

Attempted to validate `FocusedAXElement`'s exact mechanism (`AXUIElementCopyAttributeValue` on `kAXFocusedUIElementAttribute` → `kAXValueAttribute`) end-to-end against a real GUI text field, matching M49/M51's own precedent of real AppleScript-driven UI verification in this environment. Opened a real TextEdit document (scratch content, no owner data touched) and confirmed via `System Events` that it held real keyboard focus. A standalone Swift reproduction of `FocusedAXElement`'s exact code — both interpreted and compiled — consistently failed with `kAXErrorCannotComplete` (-25204) querying the system-wide focused element, even though `AXIsProcessTrusted()` reported `true` and `System Events`' own (differently-sandboxed) AX bridge could read the same field's value correctly. This reads as the same class of environment gap M44 already documented for a different API ("a bare command-line executable... doesn't reliably get served the same way a signed app bundle does") — not evidence the real, signed `EchoNode.app` has this problem, since `FocusedAXElement` is the same mechanism M6's context-aware AI polish already runs in production. **What this did confirm**, via the working `System Events` path: a realistic-length focused-field value (the full test paragraph) round-trips through the accessibility tree byte-for-byte, no truncation or mangling — so *if* the app successfully gets a reference to the focused element, the text it reads back is trustworthy. The specific "does `FocusedAXElement.currentFieldText()` itself succeed against a real third-party app" question remains open, same standing class of gap as every mic-dependent verification in this project.

## Recommendation

**Defer — not ready for Experimental.** The core mechanism has real, positive signal (extraction is usable in 4 of 5 supported languages; CTC boosting recovers real target words at a meaningful rate), but round 2 found something round 1 couldn't have: automatically-derived multi-word vocabulary terms are a genuinely different risk class from the user-curated ones M44 tuned against, and this round demonstrated real content corruption (a spoken word deleted, an unspoken word inserted) from exactly that mechanism, not a contrived edge case. Shipping this, even Experimental-gated, means shipping that risk to real dictations. Concrete next steps before reconsidering:

1. **A safety check on multi-word candidates before they reach boosting** — e.g. reject a joined name span if NLTagger's own confidence is low, or cap joined-phrase length, or require every word in a joined span to individually look name-like rather than trusting the joiner's output wholesale.
2. **German excluded by design** (or a fundamentally different extraction approach for it) — not a fixable heuristic tweak.
3. **A larger real-speech (not `say`) and larger multilingual sample**, especially Dutch, before trusting the acoustic-boosting numbers the way M51's 424/626-trial validation earned that trust.
4. **The real AX-read integration**, tested from inside a signed app rather than this harness environment, before assuming `FocusedAXElement.currentFieldText()` behaves in production the way this report's `System Events` proxy suggests it should.

None of this rules the feature out — the underlying signal is real — but round 2's own honest finding is that it surfaced a new problem at least as significant as the progress it made. Revisit as its own future round once 1–3 above have concrete answers, not as a quick Experimental toggle.
