# M44 — Comprehensive synthetic-sample validation gate

**Run:** 2026-07-21. **Corpus:** 59 unique `say`-generated utterances (English 20, Dutch 15, German 8, French 8, Spanish 8) across 6 content categories (clean, disfluent/filler-laden, jargon/proper-nouns, numbers & dates, multi-sentence, very-short/single-word), run through all 5 real transcription engines (Parakeet, Whisper, Nemotron, Apple Speech, Apple Speech (Streaming)) plus targeted probes for vocabulary boosting, per-word confidence, streaming chunked-delivery consistency, the Whisper hallucination guard (M31), and the Nemotron artifact filter (M37) — **327 individual engine transcriptions** in total (59 × 5, plus 33 vocabulary-boosted re-runs and 6 chunked-streaming re-runs on top of the base corpus). Every finding below is from real audio through the real, currently-shipped engine code — no mocked models, no synthetic confidence numbers.

**Tooling:** [`Tools/ValidationHarness/`](../Tools/ValidationHarness/) — a real, checked-in Swift Package (per the roadmap's own ask, unlike every prior milestone's throwaway spike), linking the exact pinned FluidAudio (`0.15.5`) and WhisperKit (ArgmaxOSS `1.0.0`) revisions the app itself ships. Reuses this machine's already-downloaded models (same directories `ModelStorage`/each engine's own code computes) — no new downloads, the real app's models were only ever read, never modified. Regenerate a fresh run with `cd Tools/ValidationHarness && swift run` (writes `m44-report.json`, gitignored, not committed — regenerate rather than trust a stale copy). The corpus itself (`Sources/ValidationHarness/Corpus.swift`) is checked in and editable for a future, larger pass.

**Known limitation of this whole gauntlet, carried forward honestly (the roadmap's own item said this up front):** `say`-generated audio cannot produce real background noise, real speaker variation, real microphone/room acoustics, or genuine whisper acoustics (M20's own finding). This gate proves out logic/text-handling bugs and cross-engine behavior thoroughly — it does **not** replace the owner's own real-microphone beta-testing pass, and nothing here should be read as "verified against real speech."

---

## Headline findings

### 1. Two real, confirmed bugs fully explain why Parakeet/Nemotron vocabulary boosting has never been verified working (easy fix, high confidence)

M22 (Parakeet/Nemotron CTC-based vocabulary boosting) and every session that touched it since (M38.1, M42) recorded some version of "reached but not confirmed to correct, the CTC model download seems to have an issue this session." **That diagnosis was wrong, and this gauntlet found the real cause: two independent, always-reproducible directory-mismatch bugs**, not a network/download problem at all.

- **Bug A** — [`VocabularyBoostingModel.swift:64`](../EchoNode/Core/Transcription/VocabularyBoosting/VocabularyBoostingModel.swift): `runPrepare()` downloads the CTC model to `Self.modelDirectory` (`~/Library/Application Support/EchoNode/Models/parakeet-ctc-110m-coreml/`, correct — the same one-folder convention every other model uses) but then loads the tokenizer via `CtcTokenizer.load(from: CtcModels.defaultCacheDirectory(for: models.variant))` — a **completely different, FluidAudio-owned hardcoded default** (`~/Library/Application Support/FluidAudio/Models/parakeet-ctc-110m-coreml/`). Confirmed by reading FluidAudio's own vendored source (`CtcModels.swift`'s `defaultCacheDirectory(for:)`, `CtcTokenizer.swift`'s `load(from:)`): the two paths are unconditionally different — `defaultCacheDirectory` never reads FluidAudio's own `to:` download argument at all. Reproduced live: `tokenizerNotFound(file:///…/FluidAudio/Models/parakeet-ctc-110m-coreml/)`, on a machine where the real tokenizer.json genuinely exists, just at the *other* (correct) path.
- **Bug B** — [`VocabularyBooster.swift:66`](../EchoNode/Core/Transcription/VocabularyBoosting/VocabularyBooster.swift): the actual per-dictation rescore call has the **identical bug independently**: `VocabularyRescorer.create(…, ctcModelDirectory: CtcModels.defaultCacheDirectory(for: ctcModels.variant))` — same wrong directory, same internal `CtcTokenizer.load(from:)` failure. **Fixing Bug A alone would not have fixed vocabulary boosting** — this second, separate call site would still silently no-op.
- **Confirmed fixed, not just diagnosed**: the harness patches both call sites to load from the correct, already-known-good directory (`ctc.directory`, computed once at model-load time) and **real corrections started flowing immediately** — "fluid audio engine van Echo nodig" → "FluidAudio engine van EchoNode", "cord ML" → "CoreML", "Cuban" nearby text corrected, etc., across English/Dutch/German/French/Spanish jargon items. See finding 2 below for what that fix then revealed.

**Fix**: change both lines from `CtcModels.defaultCacheDirectory(for: …)` to the model's actual own directory (`Self.modelDirectory` in `VocabularyBoostingModel`; thread the same value into `VocabularyBooster.rescore`'s call, e.g. as a new parameter alongside `model`). Two one-line changes, both already verified to work via this exact harness. Real-world impact: **Parakeet and Nemotron vocabulary boosting (M22) has almost certainly never worked for any user, on any machine, unless they separately ran raw FluidAudio tooling that happened to populate its own default cache** — a severe, silent, since-launch gap in a real advertised feature.

### 2. Fixing bugs A/B surfaces a real, separate over-correction problem (needs a design decision, not a quick fix)

Once the CTC rescorer can actually run, it recovers real terms — but it also **replaces correct, unrelated words with a vocabulary term that doesn't belong there**, more often than it should for a 7-term vocabulary list:

- `"...using CoreML for inference."` → `"...using CoreML **Parakeet**"` (Parakeet engine) — "for inference" replaced by a spurious "Parakeet".
- `"The NVIDIA Nematron **model** uses..."` → `"...Nematron **CoreML** uses..."` (Parakeet) — "model" wrongly replaced.
- `"Ich teste, ob..."` → `"**Parakeet** ob..."` (Parakeet, German) — the sentence's own opening words replaced outright.
- Nemotron on `en-jargon-2` was hit worst: `"CoreML CoreML uses a Kubernetes Kubernetes CoreML Parakeet"` — almost the entire sentence overwritten with vocabulary terms.

This is a real precision/recall tension in FluidAudio's own `ContextBiasingConstants.rescorerConfig(forVocabSize:)` similarity/`cbw` thresholds when the vocabulary has several terms (7, in this test) rather than one or two — notably the **same class of over-aggressive matching M42's own (deferred) phonetic-matcher prototype found independently**, via a completely different algorithm. That convergence is itself worth noting: this isn't one prototype's flaw, it's a general risk of vocabulary-term correction at this vocabulary size. **Not something to fix unilaterally** — the real options (tighten `minSimilarity`/`cbw` for larger vocabularies, cap effective vocabulary size, add the same kind of confidence-gating M42 explored) are a product/tuning decision, not a bug fix.

### 3. Severe, reproducible: explicit Spanish + Nemotron produces empty transcripts (needs investigation, likely upstream)

`es-clean-1`, `es-clean-2`, and `es-disfluent-1` — three distinct, real Spanish sentences, clearly transcribed by every other engine — **all produced a completely empty transcript from Nemotron**. Isolated further: explicitly setting the language to `"es"`, `"es-ES"`, or `"es-US"` all produced empty output for the same audio; only `"auto"` (no explicit language) produced any text at all (still inaccurate, but non-empty). Spanish (`Language.spanish = "es"`, from FluidAudio's own `Language` enum) **is a real, user-selectable option** in EchoNode's Dictation language picker (`DictationLanguage.selectable`) — so any real user who explicitly picks Spanish and uses the Live (Beta)/Nemotron engine (the app's own expected future default) would hit this, silently, every time. The model's own `prompt_dictionary` (read from the real downloaded `metadata.json`) does list `es`/`es-ES`/`es-US` as valid prompts, so this isn't a missing-language-code issue — root cause is still open (a genuine defect in this specific model ship's Spanish prompt embeddings vs. something recoverable in how `beginSession`/`setLanguage` is called). **Flagging as a real, severe finding needing its own investigation before a fix path is clear** — comparable in shape and severity to the M38.1 "explicit language breaks Instant" bug.

### 4. Confirmed, upstream, not fixable by EchoNode: Nemotron's per-word confidence is a hardcoded constant

Across the **entire corpus — 1,780 tokens** — Nemotron's `TokenTiming.confidence` was **exactly `1.000`, every single time, zero variance**. Traced to FluidAudio's own vendored source: `StreamingNemotronMultilingualAsrManager+Decode.swift:513` and `StreamingNemotronAsrManager+Pipeline.swift:162` both literally write `confidence: 1.0` — it is not a computed value at all for the streaming Nemotron path. Real consequences: **M34's "highlight uncertain words in History" feature is silently inert for Nemotron** (the app's own current default/most-used engine), and any future confidence-gated mechanism (like the deferred M42) would never fire for it either. This corrects a real, standing assumption in this project's own history ("Parakeet/Nemotron already always compute [confidence]," M34) — true for Parakeet, false for Nemotron. Not an EchoNode bug — an upstream FluidAudio limitation. Real options: document the limitation honestly (the History confidence highlight simply won't do anything useful on Live (Beta) transcripts), file an upstream FluidAudio issue, or build a coarser whole-utterance quality heuristic specific to Nemotron.

### 5. Parakeet crashes below ~300ms — already mitigated for live dictation, real (minor) gap in file transcription

Parakeet threw `invalidAudioData` on exactly the utterances shorter than ~0.30s (`nl-short-3`/`de-short-1`/`fr-short-1`/`fr-short-2`/`es-short-2`, all 0.28–0.30s; every utterance ≥0.315s succeeded) — an exact match for a threshold this codebase **already knows about and already documents**: `SpeechTrimming.minimumTranscribableSamples`'s own comment says "Parakeet requires 300ms." That guard is real and already wired into the live-dictation path (`DictationOutcomeBuilder`, `CommandModeCoordinator`, `RecordingRecovery`). **The one real gap**: `FileTranscriptionCoordinator` ("Transcribe Audio File…") never applies this floor — it calls `modelManager.transcribe(decoded.samples, …)` directly on the full file. The crash is still caught by that method's own `do/catch` and surfaces as `.failed("invalidAudioData")` (not an app crash), but that's a raw system error string rather than the friendlier "No words were recognized in that file" message the empty-transcript case already has. **Easy fix**: apply the same `SpeechTrimming` floor (or catch this specific error) in `FileTranscriptionCoordinator` before/around the Parakeet call.

### 6. Real, harder-to-fix: every engine's accuracy degrades sharply on genuinely short utterances, even above the 300ms floor

`"Sí."` (0.35–0.4s, above the crash floor) came back as `"S-I-A-X-A-K-R."` (Parakeet), `"SI-X-TQ"` (Whisper), `"The Girl"` (both Apple Speech variants), and empty (Nemotron) — every engine, wrong, none crashing. This is a fundamental ASR limitation for very brief utterances, not a bug with a code fix — worth knowing (e.g. for a future "recording was very short" UX hint) but in the "accept and design around, don't chase" category, same as M20's whisper-acoustics finding.

---

## Positive validations (confirmed working, no action needed)

- **Streaming chunked-delivery consistency**: Nemotron and Apple Speech (Streaming) were fed all 3 multi-sentence test items two ways — one call with the whole buffer, one fed in ~85ms chunks matching real capture cadence (M41's own method). **Every pair produced byte-identical final transcripts** — no duplication, no dropped words, no hangs. Real, if still synthetic-audio-only, confirmation that the M25 review's streaming begin/end race fix and M26's silence-priming mitigation hold up under simulated real-time delivery.
- **Whisper hallucination guard (M31)**: a short real sentence followed by 30 seconds of trailing silence produced a clean transcript with zero repetition — the guard's precondition wasn't even needed this time (WhisperKit's own decode-time safety nets held on their own for this input), and the filter remains in place as a backstop.
- **Nemotron artifact filter (M37)**: the deliberate pause-at-sentence-boundary probe (matching M37's own repro shape) did not reproduce a leaked `<unk>` token this run — no regression, simply didn't hit the specific condition this time; the filter is still active as a real safety net.
- **Apple Speech's confidence signal remains the strongest of the five**, now confirmed across the full corpus, not just the earlier hand-picked example: 23–25% of tokens flagged below the 0.7 threshold, and spot-checking `en-jargon-1` shows the flagged tokens are exactly the words that are actually wrong ("echo," "nodes," "Cuban," "cord," "ML," "inference" all correctly low-confidence; correct words like "engine," "cluster," "using" all high). Parakeet (7.5% flagged) and Whisper (6.6% flagged) show a real but sparser signal, still correlated with genuine errors. Full corpus confidence stats: Parakeet 117/1558 below 0.7 (range 0.000–1.000), Whisper 47/717 (range 0.240–1.000), Apple Speech 181/767 (range 0.003–0.999), Apple Speech (Streaming) 188/760 (range 0.006–0.999), Nemotron 0/1780 (always 1.000 — see finding 4).
- **Clean English/Dutch speech**: all 5 engines transcribe near-perfectly (only cosmetic differences — punctuation, casing).

## Cross-cutting, informational patterns (not bugs — real characteristics worth knowing)

- **Numbers/dates**: Parakeet and Whisper consistently render numerals ("412 units," "23%," "2:30"); Nemotron consistently spells numbers out as words ("four hundred twelve," "twenty three percent"); Apple Speech is inconsistent between the two. A real, stable behavioral difference a number-heavy dictation user might care about when picking an engine.
- **Disfluent/filler handling**: Parakeet and Whisper keep filler words ("um," "uh," "eh") verbatim in the raw transcript; Apple Speech and Nemotron tend to drop them before the raw text is even returned. Downstream cleanup already exists for this (M12); this is about what the *pre-cleanup* raw transcript looks like, relevant to anyone reading raw History entries.
- **German/French/Spanish accuracy** (the M21-flagged "not yet native-speaker-verified" languages) is visibly rougher across every engine than English/Dutch on jargon and numbers content — expected given no native-speaker cue-word verification has happened yet, but Spanish in particular stands out as the weakest overall (compounded by finding 3's Nemotron-specific empty-output bug) — worth prioritizing if the owner wants to invest in Spanish quality specifically.
- **Apple Speech's out-of-vocabulary fallback is the weakest of the five on unfamiliar jargon** — e.g. "Kubernetes" → "Cuban needs" (both variants, consistently), "Nemotron" → "Imogen" — a real, already-known-and-documented ceiling (M23/M38), reconfirmed at scale here.

---

## Triage summary

| # | Finding | Class |
|---|---|---|
| 1 | Vocabulary boosting (Parakeet/Nemotron) broken via two directory-mismatch bugs | **Easy fix** — two one-line changes, already verified |
| 5 | Parakeet crashes on <300ms audio in file transcription (already guarded in live dictation) | **Easy fix** — apply existing `SpeechTrimming` floor, or catch the error |
| 2 | CTC vocabulary rescoring over-corrects with a larger vocabulary once bugs are fixed | **Needs a decision** — tuning/threshold tradeoff, not a bug |
| 3 | Explicit Spanish + Nemotron → empty transcripts | **Needs investigation** — real, severe, root cause not fully isolated |
| 4 | Nemotron confidence always exactly 1.0 (upstream FluidAudio limitation) | **Not fixable by EchoNode** — document honestly, or pursue upstream |
| 6 | Every engine's accuracy collapses on genuinely short utterances (>300ms) | **Accept and design around** — not a code bug |
| — | Streaming chunked-delivery consistency, hallucination guard, artifact filter | **Confirmed working** — no action |

## What this changes in the existing docs

- `docs/ROADMAP.md`'s M22 entry and every "reached but not confirmed to correct" note in `docs/HANDOFF.md` (M22, M38.1) attributed the CTC rescoring gap to a network/download limitation — that attribution was wrong; the real cause is findings 1–2 above. Worth a correction pass once a fix is decided.
- The "all four/five engines can now report a real quality signal" conclusion from the M33 research arc needs a caveat: true for Parakeet, Whisper, and both Apple Speech engines; **not true for Nemotron**, whose signal is a hardcoded constant (finding 4).
- `docs/BETA-TESTING.md`'s Spanish-related guidance (if any) should flag finding 3 explicitly once a decision is made on how to handle it.

## Not yet done, worth naming honestly

This pass used **one voice per language** and largely one take per sentence — it did not test voice variation, or the full cross product of every feature toggle (whisper mode specifically wasn't exercised, since `say` cannot produce genuine whisper acoustics, matching M20's own established limitation) against every language. A future, larger pass could widen the corpus using the same checked-in harness rather than starting over.
