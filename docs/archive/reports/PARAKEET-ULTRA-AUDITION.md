# Parakeet Ultra audition vs Parakeet v3 (2026-10-26)

Question (issue #8): is `AsrModelVersion.ultra` — Parakeet Ultra, a moondream post-training of Parakeet TDT 0.6B v3 — better than the shipped v3 for the app's five languages? The vendor publishes a 24-language FLEURS mean (11.67% vs 14.81%) but no per-language Dutch figure, so this measures it.

**Result: Ultra wins on word error rate in every language on real speech, including Dutch and English, at similar speed and about 150 MB more memory and disk. It ships as an experimental engine; v3 stays the default (an owner decision).**

> **Update (2026-10-26, issue #35):** the long-dictation check at the end of this report passed. Ultra is now a regular Speech Engine and the default for new installs; existing installs keep v3.

## Method

- Harness: `Tools/ValidationHarness`, mode `parakeet-audition <v3|ultra>` then `parakeet-audition-report <v3.json> <ultra.json> [--strip-unk]`. FluidAudio is pinned at 0.17.7 for both, default compute units (ANE), same decode path, `language:` hint passed as the app does. Each version runs in its own process so peak memory is not shared.
- Corpus, identical items for both models (3,605 paired items, zero errors):
  - **FLEURS real speech, every downloaded clip**: en 647, nl 364, de 862, fr 676, es 908 (es is the Latin-American `es_419` set) — 3,457 clips.
  - **Synthetic** (macOS `say`): 67 clean items, 45 other-voice items, 36 degraded items (hfp, noise, reverb, low gain) across the five languages.
- WER is the harness's per-item word error rate (lower-cased, punctuation removed), averaged over items — the same scorer as `bench`.
- Noise: each cell shows the paired per-item difference (Ultra − v3) with a seeded 4,000-resample bootstrap 95% interval over items. **A difference whose interval contains zero is flagged "within noise".** Both models are deterministic here: a second full run reproduced every transcript byte for byte (0 differing transcripts for either model), so the noise is the item sample, not run-to-run variation. Wall-clock speed does vary run to run (below).

## Headline

| Real speech (FLEURS) | n | v3 | Ultra, as emitted | Ultra, `<unk>` stripped | Δ stripped (95% CI) |
| --- | ---: | ---: | ---: | ---: | --- |
| en | 647 | 5.84% | 5.43% | 5.32% | −0.52 pts [−0.82, −0.23] |
| nl | 364 | 7.85% | 7.10% | 6.85% | −1.00 pts [−1.43, −0.58] |
| de | 862 | 5.64% | 4.75% | 4.64% | −1.00 pts [−1.29, −0.72] |
| fr | 676 | 6.14% | 5.55% | 5.26% | −0.88 pts [−1.23, −0.55] |
| es | 908 | 4.43% | 3.32% | 3.15% | −1.29 pts [−1.74, −0.91] |
| **mean of languages** | 3,457 | **5.98%** | **5.23%** | **5.04%** | **−0.94 pts** |

All ten FLEURS comparisons (five languages × as-emitted / stripped) exclude zero: none is within noise. Dutch improves by 0.75 points as emitted and 1.00 point with `<unk>` removed (about 13% relative).

Synthetic speech is far smaller (8–22 items per language per profile) and mostly **within noise** — see the tables below. The only synthetic cell that clears noise in Ultra's favour is Dutch (clean: 23.5% → 20.2%, n=21; degraded: 11.1% → 7.4%, n=12). No synthetic cell is significantly worse. The largest synthetic gap against Ultra, Spanish clean (+9.5 pts), has n=8 and an interval of [−7, +37]; it comes from one 2-letter item (`es-short-1`, "Sí.") that both models get wrong.

| | v3 | Ultra |
| --- | ---: | ---: |
| Model on disk | 483 MB | 632 MB (+149 MB) |
| Warm speed, audio ÷ processing (this run) | 97× | 86× |
| Warm speed, first full run | 79× | 80× |
| Median latency per clip | 99 ms | 106 ms |
| First transcription after load | 0.17 s | 0.10 s |
| Model load call | 30.0 s | 22.8 s (0.15 s in the first run) |
| Peak footprint, whole run | 104 MB | 96 MB |
| Peak resident size, whole run | 530 MB | 678 MB (+148 MB) |

Reading the latency rows: the two full runs of the same model differ by up to 22% in speed (v3 79× vs 97×) for reasons this audition did not isolate, so the v3-versus-Ultra speed gap is **within noise**; the vendor's own numbers (126.7× vs 128.6× on test-clean) say the same. Core ML loads lazily and the Neural Engine caches compiled models, so the "load" time is dominated by whether that cache was warm and says nothing about the model; the first full Ultra run (0.15 s load) most likely paid the one-time Neural Engine compile in its untimed warm-up instead. Peak footprint is the process's own footprint — Neural Engine memory lives outside it — so peak resident size is the more honest memory number: Ultra is about 150 MB heavier, in line with its larger encoder (595 MB vs 445 MB).

Where the files live (delete these if Ultra loses):

- Audition download (FluidAudio's default cache): `~/Library/Application Support/FluidAudio/Models/parakeet-ultra` — 602 MB on disk by `du` (632 MB counting allocated blocks).
- When used through the app, Ultra downloads next to the other models, to `~/Library/Application Support/EchoNode/Models/parakeet-ultra` (Settings → Models, or `removeDownload`).

## The `<unk>` leak (a real finding)

Ultra emits the vocabulary's literal `<unk>` marker in **72 of 3,605 transcripts (2.0%)**: en 18, nl 10, de 8, fr 20, es 16, all on FLEURS. v3 does it once in 3,605. Across the 72 transcripts it appears 146 times (some runs are several markers in a row). Two things stand behind it:

- **A character the vocabulary lacks**, in most cases: a dash between words (`goodbye <unk> this is`, 66 times with a space on both sides), an opening or closing quote or bracket against a word (`Key <unk>Wells<unk> basically lied`, `GPP<unk>.`), or a dash between numbers (`1000<unk>1300`, twice).
- **Occasionally a whole misheard word.** French `fr_fr_0377` and `fr_fr_0058` render "Sie" as `<unk>`. Here stripping does not recover a missing character: it hides a missing word, so the cleaned text is one word short, and removing the marker's token timing also removes that word's confidence signal (the History view's uncertain-word highlighting has nothing to flag). That is the price of not showing `<unk>` to the user.

Left in, the marker is also counted as an inserted word by the scorer, so the "as emitted" column above is what a user would see *without* a filter, and the "stripped" column is what the app delivers. The app removes only the literal `<unk>` (other angle-bracket text such as a dictated `<div>` is untouched). A marker with a letter or digit on both sides becomes a space (it would otherwise fuse `1000<unk>1300` into one number); every other marker becomes nothing, so a quote or bracket stays attached to its word and no stray space lands before punctuation (`GPP<unk>.` → `GPP.`). Doubled spaces are collapsed and the text trimmed, and the matching token timings are dropped so vocabulary rescoring still lines up with the remaining words. The harness calls the very same function (one source file, symlinked into `HarnessCore`), and the "stripped" column was re-scored with it; WER ignores punctuation and spacing, so the figures are unchanged to two decimals.

Largest regressions against Ultra (as emitted) are mostly this plus a few real mishearings: French `fr_fr_0377` and `fr_fr_0058` ("Sie" written as `<unk>`), Spanish "Aerosmith" → "Iron Smith" (`es_419_0584`), and `num2-en-2` where Ultra writes "1,247.50" instead of "1,247 euros and 50 cents". 9 items are worse by 20+ points, 28 better by 20+.

## Caveats

- **int8 token flips (FluidAudio #760).** Ultra's encoder is int8 per-channel rather than v3's 6-bit LUT; FluidAudio notes it flips tokens on some windows. This run is deterministic across two full passes and finds no systematic damage (it is measurably more accurate), but a flip would look like a one-word substitution on a long dictation. The 15 s window means long dictations are many windows, and this corpus is almost all single-window clips, so **long-form behaviour was only lightly tested** (2 long-form synthetic items); the long-dictation section at the end closes that gap.
- **Licence: CC-BY-4.0** (moondream/parakeet-ultra, hosted as `FluidInference/parakeet-ultra-coreml`). Parakeet TDT v3 (NVIDIA) is also CC-BY-4.0. CC-BY asks for credit when you *share* the material; EchoNode never redistributes the weights — the app downloads them at runtime from Hugging Face — so attribution is not strictly required, but the owner decided to credit the models anyway: one line in Settings → General → About and in the README. The licences were read from the model cards on 2026-10-26: Parakeet v3 (NVIDIA, CC-BY-4.0; Core ML conversion by FluidInference), Parakeet Ultra (moondream, CC-BY-4.0), Whisper large-v3-turbo (OpenAI, MIT; Core ML conversion `argmaxinc/whisperkit-coreml`, MIT), Nemotron 3.5 streaming (NVIDIA, OpenMDW-1.1; the Core ML repo asks to retain the NVIDIA attribution and OpenMDW notice), Silero VAD (MIT), the vocabulary-boosting CTC model (NVIDIA parakeet-tdt_ctc-110m, CC-BY-4.0) and the voice-lock diarizer (pyannote Community-1, WeSpeaker and BUT Speech@FIT under CC-BY-4.0, with an MIT segmentation notice for legacy artifacts).
- **Download size**: 632 MB on disk for Ultra versus 483 MB for v3 (+149 MB), and a user who tries Ultra keeps both unless they remove one.
- Synthetic items are the harness's small M44/M46 corpus; for Dutch there are 21 clean, 3 other-voice and 12 degraded items, which is why only FLEURS carries the verdict.
- The Spanish FLEURS set is Latin-American Spanish; Castilian is not covered.
- Memory figures come from one machine (macOS 27.0.1) and are single-process; the Neural Engine's own memory is not in them.

## Decision

The decision rule — better or equal in nl and en, not meaningfully worse elsewhere, acceptable latency and memory — is met: better in all five languages on 3,457 real-speech clips (intervals exclude zero), no significant regression anywhere, speed within noise, +150 MB memory and disk. So Ultra ships as a selectable Speech Engine ("Parakeet Ultra"), listed under *experimental* engines (Settings → General → Advanced → Show experimental Speech Engines) because it is new, int8, and leaks `<unk>`. **The default stays Parakeet v3**; promoting Ultra, or moving it out of the experimental tier, was the owner's call (made after the long-dictation check below). It was deliberately not in `baseline.json` or the `regression` gate at first; it is now that it is the default.

## Full tables

Ultra's column is **as emitted** in the next three tables unless stated; synthetic cells are identical whether or not `<unk>` is stripped (no synthetic transcript contains it).

### FLEURS (real speech)

| Slice | n | v3 | ultra | Δ (cand − base) | 95% CI | Verdict |
| --- | ---: | ---: | ---: | ---: | --- | --- |
| en | 647 | 5.84% | 5.43% | -0.40 pts | [-0.71, -0.10] | better |
| nl | 364 | 7.85% | 7.10% | -0.75 pts | [-1.22, -0.29] | better |
| de | 862 | 5.64% | 4.75% | -0.89 pts | [-1.19, -0.60] | better |
| fr | 676 | 6.14% | 5.55% | -0.59 pts | [-0.97, -0.21] | better |
| es | 908 | 4.43% | 3.32% | -1.12 pts | [-1.58, -0.72] | better |
| **mean of languages** | | 5.98% | 5.23% | -0.75 pts | | |
| all items pooled | 3457 | 5.69% | 4.91% | -0.78 pts | [-0.96, -0.61] | better |

Same, with `<unk>` removed from Ultra's transcripts:

### FLEURS (real speech)

| Slice | n | v3 | ultra, unk stripped | Δ (cand − base) | 95% CI | Verdict |
| --- | ---: | ---: | ---: | ---: | --- | --- |
| en | 647 | 5.84% | 5.32% | -0.52 pts | [-0.82, -0.23] | better |
| nl | 364 | 7.85% | 6.85% | -1.00 pts | [-1.43, -0.58] | better |
| de | 862 | 5.64% | 4.64% | -1.00 pts | [-1.29, -0.72] | better |
| fr | 676 | 6.14% | 5.26% | -0.88 pts | [-1.23, -0.55] | better |
| es | 908 | 4.43% | 3.15% | -1.29 pts | [-1.74, -0.91] | better |
| **mean of languages** | | 5.98% | 5.04% | -0.94 pts | | |
| all items pooled | 3457 | 5.69% | 4.73% | -0.96 pts | [-1.13, -0.80] | better |

### Synthetic, clean profile

| Slice | n | v3 | ultra | Δ (cand − base) | 95% CI | Verdict |
| --- | ---: | ---: | ---: | ---: | --- | --- |
| en | 22 | 8.94% | 8.50% | -0.44 pts | [-3.23, +2.42] | within noise |
| nl | 21 | 23.49% | 20.23% | -3.26 pts | [-6.63, -0.73] | better |
| de | 8 | 21.88% | 21.88% | +0.00 pts | [+0.00, +0.00] | within noise |
| fr | 8 | 8.47% | 7.64% | -0.83 pts | [-2.50, +0.00] | within noise |
| es | 8 | 45.94% | 55.48% | +9.54 pts | [-7.37, +37.38] | within noise |
| **mean of languages** | | 21.74% | 22.75% | +1.00 pts | | |
| all items pooled | 67 | 19.41% | 19.28% | -0.13 pts | [-2.80, +3.91] | within noise |

### Synthetic, other voices

| Slice | n | v3 | ultra | Δ (cand − base) | 95% CI | Verdict |
| --- | ---: | ---: | ---: | ---: | --- | --- |
| en | 15 | 5.93% | 8.15% | +2.22 pts | [+0.00, +4.81] | within noise |
| nl | 3 | 13.68% | 9.97% | -3.70 pts | [-11.11, +0.00] | within noise |
| de | 9 | 10.42% | 8.10% | -2.31 pts | [-10.42, +3.70] | within noise |
| fr | 9 | 14.03% | 14.77% | +0.74 pts | [-1.39, +2.92] | within noise |
| es | 9 | 11.76% | 9.15% | -2.61 pts | [-7.84, +0.00] | within noise |
| **mean of languages** | | 11.16% | 10.03% | -1.13 pts | | |
| all items pooled | 45 | 10.13% | 9.78% | -0.34 pts | [-2.63, +1.63] | within noise |

### Synthetic, degraded audio

| Slice | n | v3 | ultra | Δ (cand − base) | 95% CI | Verdict |
| --- | ---: | ---: | ---: | ---: | --- | --- |
| en | 12 | 10.19% | 7.41% | -2.78 pts | [-5.56, +0.00] | within noise |
| nl | 12 | 11.11% | 7.41% | -3.70 pts | [-6.48, -0.93] | better |
| de | 4 | 0.00% | 3.33% | +3.33 pts | [+0.00, +10.00] | within noise |
| fr | 4 | 0.00% | 0.00% | +0.00 pts | [+0.00, +0.00] | within noise |
| es | 4 | 23.44% | 26.56% | +3.12 pts | [+0.00, +6.25] | within noise |
| **mean of languages** | | 8.95% | 8.94% | -0.00 pts | | |
| all items pooled | 36 | 9.70% | 8.26% | -1.44 pts | [-3.22, +0.26] | within noise |

### Per category (clean synthetic, all languages)

| Slice | n | v3 | ultra | Δ (cand − base) | 95% CI | Verdict |
| --- | ---: | ---: | ---: | ---: | --- | --- |
| clean | 12 | 5.87% | 5.17% | -0.69 pts | [-2.08, +0.00] | within noise |
| codeswitch | 4 | 21.00% | 10.49% | -10.51 pts | [-21.03, +0.00] | within noise |
| disfluent | 9 | 8.66% | 8.85% | +0.19 pts | [-2.22, +2.78] | within noise |
| edgeCase | 1 | 0.00% | 0.00% | +0.00 pts | [+0.00, +0.00] | within noise |
| jargon | 8 | 30.13% | 25.14% | -4.98 pts | [-9.97, +0.00] | within noise |
| longform | 2 | 1.91% | 2.26% | +0.35 pts | [+0.00, +0.69] | within noise |
| multiSentence | 6 | 11.55% | 10.03% | -1.52 pts | [-4.55, +0.00] | within noise |
| numbers2 | 3 | 33.61% | 40.75% | +7.14 pts | [+0.00, +21.43] | within noise |
| numbersAndDates | 8 | 25.38% | 21.26% | -4.12 pts | [-9.12, -0.66] | better |
| veryShort | 14 | 32.14% | 39.29% | +7.14 pts | [+0.00, +21.43] | within noise |

### Reproducing

```bash
cd Tools/ValidationHarness
swift run -c release ValidationHarness fetch-fleurs            # once, ~1.2 GB
swift run -c release ValidationHarness parakeet-audition v3
swift run -c release ValidationHarness parakeet-audition ultra # downloads ~600 MB on first use
swift run -c release ValidationHarness parakeet-audition-report parakeet-audition-v3.json parakeet-audition-ultra.json --strip-unk
```


## Long-dictation check (2026-10-26, issue #35)

The audition above is almost all single-window clips (FLEURS clips run 5–20 s), so it says little about a 1–3 minute dictation, where FluidAudio decodes many overlapping ~15 s windows and merges them. The owner's rule (2026-10-26): Ultra becomes the default for new installs if a dedicated long-dictation check holds up.

**Verdict: it holds up. Ultra's long-form WER is lower than v3's in en, nl, fr and es (every 95% interval excludes zero), equal in de (within noise), in both conditions. Window crossings cost Ultra fewer errors than v3, not more, and no sign of int8 token flips was found. Ultra becomes the default for new installs; existing installs keep v3.** One real cost: Ultra repeats a word or short phrase at a window seam about twice as often as v3 (below).

### Method

- **The path under test is the app's.** A dictation reaches `ParakeetTranscriptionEngine.transcribe` (`EchoNode/Core/Transcription/ParakeetTranscriptionEngine.swift:78-80`) after `SpeechTrimming.trimmedSpeech` has removed only leading and trailing silence (`DictationOutcomeBuilder.swift:67-73`; file transcription passes the whole decoded file, `FileTranscriptionCoordinator.swift:179-181`). The engine hands the whole sample array to `AsrManager.transcribe(_:decoderState:language:)` with a fresh `TdtDecoderState` and the language hint. Past 15 s (`ASRConstants.maxModelSamples` = 240,000, `Shared/ASRConstants.swift:12`) FluidAudio 0.17.7 routes it to `ChunkProcessor` (`ASR/Parakeet/SlidingWindow/TDT/AsrManager+Transcription.swift:41`): windows of about 14.96 s with a 2.0 s overlap (`ChunkProcessor.swift:28`, `:59`), window starts moved up to 4 s to the quietest nearby spot (`silenceAlignedChunkStarts`, `:189-195`; this is the default for v3-family models, `AsrTypes.swift` `melChunkContextOverride`), up to four windows decoded in parallel, overlapping tokens merged (`mergeChunks`, `:952`) and a post-merge repair of dropped seam content (`seamGapRepair`, on by default, `:695`). The streaming engines (Apple Speech, Nemotron) never take this path. The harness calls the same `AsrManager.transcribe` through `runParakeet`, which mirrors the engine call, with `AsrManager(config: .default)`; for Ultra the report strips the `<unk>` marker the way the engine does.
- **Corpus.** Every downloaded FLEURS clip (3,457) is shuffled with a fixed seed per language and packed into recordings of 60–180 s, joined in order; no clip is used twice. **30 recordings per language, 150 in total, 1,490 clips, 35,887 reference words, 4.8 hours of audio**; each is built twice from the same clips (below), so 300 recordings per model. The downloaded corpus would allow roughly 60 in en, 32 in nl, 100 in de, 65 in fr and 100 in es; 30 per language keeps the languages balanced (`--per-language` sets the cap).
  - `gap`: 0.5–1.0 s of near-silence (uniform noise at about −66 dBFS, seeded) between clips, like a dictation with pauses. FluidAudio's window placement can snap to such pauses.
  - `tight`: clips butted together, the stress case with no pause to place an edge in.
  - Audio is rebuilt deterministically from the seed (nothing is written to disk). Each clip is also transcribed alone, as a control with no windows to cross.
- **Statistics** as above: per-recording WER, paired difference (Ultra − v3), seeded 4,000-resample bootstrap 95% interval over recordings. FLEURS clips come from many speakers, so a joined recording changes speaker at every clip: a harder case than one person talking, applied identically to both models.
- **Window damage** cannot be read off seam positions: the windows are internal to FluidAudio and their starts depend on the audio. Instead it is measured against the control: *excess* errors (long-form errors minus the errors of the same clips transcribed alone), *new* errors (a reference word right alone and wrong in the long recording), and word-level alignment events: a *duplicate* is an inserted run that repeats the words next to it, a *drop* is three or more consecutive reference words missing. Events are placed in time through the clip they fall in, so times are only good to a second or two. The first 8.96 s of a recording (nominal first window start of 12.96 s minus the 4 s search radius) cannot have crossed a seam, which gives a seam-free reference rate.
- A clip whose single-clip control fails (a recognition error or unreadable audio) is kept as an error in the saved results and left out of every long-versus-alone figure, with the count printed in the report. In these runs none failed: 0 of 2,980 clip occurrences per model (the saved results predate the error field, so this was checked by counting empty control transcripts, of which there are none).
- One process per model, so peak memory is not shared; one untimed warm-up recording; Apple M4, 16 GB, macOS 27.0.1. Nothing else of this task ran during the timed passes, but another worker shared the machine, so read the speed figures as indicative.

### Results

### Corpus

| Language | Recordings | Clips | Reference words | Audio (min) | Mean length (s) |
| --- | ---: | ---: | ---: | ---: | ---: |
| en | 30 | 319 | 7356 | 57 | 114 |
| nl | 30 | 335 | 7745 | 57 | 114 |
| de | 30 | 254 | 5501 | 59 | 118 |
| fr | 30 | 313 | 8422 | 57 | 115 |
| es | 30 | 269 | 6863 | 58 | 116 |

Each recording exists in two conditions built from the same clips (`gap`: 0.5–1 s of near-silence between clips; `tight`: clips butted together), so the counts above are per condition.

**Word error rate** (Ultra's `<unk>` marker stripped, as the app delivers; the as-emitted pooled figures are 5.41% `gap` and 5.38% `tight`):

#### Long-form WER, `gap` condition

| Slice | n | v3 | ultra (unk stripped) | Δ (cand − base) | 95% CI | Verdict |
| --- | ---: | ---: | ---: | ---: | --- | --- |
| en | 30 | 9.01% | 6.09% | -2.92 pts | [-3.93, -1.99] | better |
| nl | 30 | 8.61% | 7.10% | -1.51 pts | [-1.92, -1.11] | better |
| de | 30 | 5.00% | 4.84% | -0.17 pts | [-0.63, +0.30] | within noise |
| fr | 30 | 7.51% | 5.31% | -2.20 pts | [-3.39, -1.24] | better |
| es | 30 | 6.09% | 3.33% | -2.75 pts | [-4.09, -1.54] | better |
| **mean of languages** | | 7.24% | 5.33% | -1.91 pts | | |
| all recordings pooled | 150 | 7.24% | 5.33% | -1.91 pts | [-2.37, -1.49] | better |

#### Long-form WER, `tight` condition

| Slice | n | v3 | ultra (unk stripped) | Δ (cand − base) | 95% CI | Verdict |
| --- | ---: | ---: | ---: | ---: | --- | --- |
| en | 30 | 8.10% | 5.54% | -2.56 pts | [-3.41, -1.76] | better |
| nl | 30 | 8.27% | 7.36% | -0.91 pts | [-1.38, -0.44] | better |
| de | 30 | 5.18% | 4.71% | -0.47 pts | [-0.89, -0.07] | better |
| fr | 30 | 9.55% | 5.58% | -3.96 pts | [-5.38, -2.60] | better |
| es | 30 | 7.07% | 3.47% | -3.60 pts | [-5.90, -1.67] | better |
| **mean of languages** | | 7.63% | 5.33% | -2.30 pts | | |
| all recordings pooled | 150 | 7.63% | 5.33% | -2.30 pts | [-2.92, -1.75] | better |

**Window damage.** Rates are per 1,000 reference words; duplicate and drop cells are event counts, long recording / the same clips alone.

#### Window damage

Errors are counted against the joined reference. *Alone* is the same clips transcribed one by one (no windows to cross); *excess* is long-form errors minus alone errors, so it is what the long recording adds. *New* counts reference words right alone and wrong in the long recording, *fixed* the reverse. *Duplicates* are inserted word runs that repeat the words beside them; *drops* are runs of three or more reference words missing from the text. Rates are per 1,000 reference words.

| Condition | Language | Model | Words | Long errors | Alone errors | Excess | New | Fixed | Duplicates (long / alone) | Drops (long / alone) |
| --- | --- | --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| gap | en | v3 | 7356 | 90.8 | 57.4 | +33.4 | 31.3 | 9.7 | 6 / 0 | 9 / 1 |
| gap | en | ultra (unk stripped) | 7356 | 62.9 | 51.8 | +11.1 | 16.4 | 8.0 | 10 / 1 | 6 / 1 |
| gap | nl | v3 | 7745 | 86.8 | 77.2 | +9.6 | 20.9 | 12.1 | 1 / 0 | 0 / 0 |
| gap | nl | ultra (unk stripped) | 7745 | 72.2 | 67.4 | +4.8 | 13.0 | 8.8 | 1 / 1 | 0 / 0 |
| gap | de | v3 | 5501 | 50.4 | 54.7 | -4.4 | 9.3 | 12.9 | 1 / 0 | 1 / 0 |
| gap | de | ultra (unk stripped) | 5501 | 47.8 | 44.9 | +2.9 | 9.1 | 6.9 | 4 / 0 | 0 / 0 |
| gap | fr | v3 | 8422 | 74.9 | 57.7 | +17.2 | 30.4 | 13.8 | 3 / 0 | 10 / 0 |
| gap | fr | ultra (unk stripped) | 8422 | 53.1 | 49.4 | +3.7 | 9.5 | 7.0 | 4 / 0 | 1 / 1 |
| gap | es | v3 | 6863 | 66.2 | 44.9 | +21.3 | 32.5 | 11.5 | 0 / 0 | 6 / 2 |
| gap | es | ultra (unk stripped) | 6863 | 34.1 | 31.5 | +2.6 | 5.1 | 2.8 | 6 / 0 | 1 / 0 |
| gap | all | v3 | 35887 | 75.3 | 58.9 | +16.4 | 25.7 | 12.0 | 11 / 0 | 26 / 3 |
| gap | all | ultra (unk stripped) | 35887 | 54.8 | 49.7 | +5.1 | 10.8 | 6.8 | 25 / 2 | 8 / 2 |
| tight | en | v3 | 7356 | 82.7 | 57.4 | +25.3 | 24.6 | 9.9 | 3 / 0 | 3 / 1 |
| tight | en | ultra (unk stripped) | 7356 | 57.6 | 51.8 | +5.8 | 12.8 | 8.3 | 7 / 1 | 2 / 1 |
| tight | nl | v3 | 7745 | 84.7 | 77.2 | +7.5 | 20.5 | 14.1 | 1 / 0 | 0 / 0 |
| tight | nl | ultra (unk stripped) | 7745 | 75.7 | 67.4 | +8.3 | 16.1 | 9.3 | 2 / 1 | 0 / 0 |
| tight | de | v3 | 5501 | 51.8 | 54.7 | -2.9 | 9.8 | 13.1 | 1 / 0 | 0 / 0 |
| tight | de | ultra (unk stripped) | 5501 | 46.7 | 44.9 | +1.8 | 8.4 | 6.7 | 5 / 0 | 0 / 0 |
| tight | fr | v3 | 8422 | 97.0 | 57.7 | +39.3 | 49.8 | 12.6 | 4 / 0 | 21 / 0 |
| tight | fr | ultra (unk stripped) | 8422 | 56.2 | 49.4 | +6.8 | 12.7 | 7.7 | 5 / 0 | 3 / 1 |
| tight | es | v3 | 6863 | 72.3 | 44.9 | +27.4 | 35.8 | 10.1 | 2 / 0 | 5 / 2 |
| tight | es | ultra (unk stripped) | 6863 | 36.0 | 31.5 | +4.5 | 6.1 | 2.6 | 6 / 0 | 1 / 0 |
| tight | all | v3 | 35887 | 79.8 | 58.9 | +20.8 | 29.5 | 12.0 | 11 / 0 | 29 / 3 |
| tight | all | ultra (unk stripped) | 35887 | 55.4 | 49.7 | +5.7 | 11.5 | 7.0 | 25 / 2 | 6 / 2 |

Duplicate and drop columns are event counts across all recordings in the row, not rates.

#### Where the new errors fall

New errors per 1,000 reference words in the first 8.96 s of a recording (before any window seam can matter) against the rest. Damage from crossing windows would show as a higher rate after.

| Condition | Model | Words before | New / 1,000 before | Words after | New / 1,000 after |
| --- | --- | ---: | ---: | ---: | ---: |
| gap | v3 | 3058 | 10.5 | 32829 | 27.1 |
| gap | ultra (unk stripped) | 3058 | 6.2 | 32829 | 11.2 |
| tight | v3 | 3145 | 10.5 | 32742 | 31.3 |
| tight | ultra (unk stripped) | 3145 | 7.0 | 32742 | 12.0 |

#### Excess errors, paired (candidate − base, per reference word)

| Slice | n | v3 | ultra (unk stripped) | Δ | 95% CI | Verdict |
| --- | ---: | ---: | ---: | ---: | --- | --- |
| gap / en | 30 | 3.32% | 1.07% | -2.25 pts | [-3.13, -1.43] | better |
| gap / nl | 30 | 1.03% | 0.56% | -0.47 pts | [-0.92, -0.00] | better |
| gap / de | 30 | -0.42% | 0.30% | +0.71 pts | [+0.24, +1.22] | worse |
| gap / fr | 30 | 1.66% | 0.33% | -1.33 pts | [-2.76, -0.11] | better |
| gap / es | 30 | 1.56% | 0.22% | -1.34 pts | [-2.85, +0.20] | within noise |
| tight / en | 30 | 2.41% | 0.52% | -1.89 pts | [-2.72, -1.14] | better |
| tight / nl | 30 | 0.69% | 0.82% | +0.12 pts | [-0.36, +0.64] | within noise |
| tight / de | 30 | -0.24% | 0.17% | +0.41 pts | [-0.07, +0.88] | within noise |
| tight / fr | 30 | 3.70% | 0.60% | -3.10 pts | [-4.48, -1.81] | better |
| tight / es | 30 | 2.54% | 0.36% | -2.18 pts | [-4.05, -0.58] | better |

A note on `de`: the paired excess row is the one cell where Ultra's window cost is above v3's (`gap`: +0.71 points, interval excludes zero; `tight`: within noise). It is not a worse transcript. v3's German clips score *worse* alone than in the long recording (54.7 errors per 1,000 words alone against 50.4 long), so its excess is negative; Ultra's alone baseline is already low (44.9) and the long recording adds 2.9. In absolute terms Ultra's long-form German WER is 4.84% against v3's 5.00% (within noise).

#### `<unk>` in the raw transcripts

| Model | Recordings with a marker | Markers | Per 1,000 words |
| --- | ---: | ---: | ---: |
| v3 | 0 of 300 | 0 | 0.00 |
| ultra (unk stripped) | 20 of 300 | 46 | 0.64 |

#### Latency and memory

| | v3 | ultra (unk stripped) |
| --- | ---: | ---: |
| Audio ÷ processing (RTFx) | 136× | 140× |
| Processing per minute of audio (s) | 0.44 | 0.43 |
| Median time per recording (s) | 0.77 | 0.74 |
| 95th-percentile time per recording (s) | 1.50 | 1.51 |
| Peak footprint after load (MB) | 71 | 71 |
| Peak footprint after all long recordings (MB) | 134 | 115 |
| Peak resident after all long recordings (MB) | 532 | 681 |

#### Duplicate and drop events (gap condition)

**v3**

- en-long-06-gap at about 76 s: duplicate “during your”
- en-long-06-gap at about 121 s: dropped 3 words
- en-long-07-gap at about 27 s: duplicate “period of”
- en-long-09-gap at about 28 s: duplicate “yard”
- en-long-10-gap at about 64 s: duplicate “formal”
- en-long-14-gap at about 25 s: dropped 3 words
- en-long-17-gap at about 53 s: dropped 6 words
- en-long-21-gap at about 40 s: duplicate “okay”
- en-long-21-gap at about 21 s: dropped 13 words
- en-long-22-gap at about 90 s: dropped 3 words
- en-long-25-gap at about 25 s: duplicate “twenty”
- en-long-27-gap at about 52 s: dropped 4 words
- … and 25 more

**ultra (unk stripped)**

- en-long-04-gap at about 44 s: duplicate “rather”
- en-long-06-gap at about 76 s: duplicate “during your”
- en-long-06-gap at about 102 s: duplicate “to the city”
- en-long-06-gap at about 128 s: duplicate “should be”
- en-long-06-gap at about 121 s: dropped 3 words
- en-long-07-gap at about 27 s: duplicate “period of”
- en-long-08-gap at about 26 s: duplicate “singapore”
- en-long-10-gap at about 64 s: duplicate “formal”
- en-long-17-gap at about 53 s: dropped 7 words
- en-long-19-gap at about 25 s: duplicate “ashore”
- en-long-21-gap at about 40 s: duplicate “okay”
- en-long-21-gap at about 21 s: dropped 13 words
- … and 21 more

Most duplicate events are shared by the two models (the same word at the same place: for example `en-long-06` "during your", `en-long-21` "okay", `de-long-25` "sechs", `fr-long-24` "qui") and look like reference-text quirks or speaker repetitions rather than seam damage; many of the events only Ultra produces are a short common word ("und", "zu", "y", "en", "oder"), the signature of the overlap emitting a word twice. The dropped-13-words event in `en-long-21` is the same for both models.

### Reading it

- **Accuracy.** Ultra wins long-form WER by 1.5 to 2.9 points in en, nl, fr and es, and ties in de, which matches the single-clip audition's direction. Dutch: 8.61% → 7.10% (`gap`), 8.27% → 7.36% (`tight`); English: 9.01% → 6.09% and 8.10% → 5.54%. The pass rule (not worse in nl and en) is met with room.
- **Window crossings.** v3 loses more to them than Ultra does: 16.4 extra errors per 1,000 words (`gap`) against 5.1, 26 dropped runs against 8, and 25.7 new errors against 10.8. Both models are worse after the first window than before it (10.5 → 27.1 for v3, 6.2 → 11.2 for Ultra), so a seam costs something for each; Ultra's cost is smaller. The int8 token-flip risk (FluidAudio #760) would show as new substitutions on long recordings: Ultra has fewer of them than v3, and its alone-versus-long difference is not larger.
- **Seam duplicates.** Ultra emits 25 duplicate events over 35,887 words (0.7 per 1,000) against 11 for v3, in both conditions, and the single-clip control has only 2 such events for Ultra. Each costs one to three words, about 0.1 WER points; they are already inside Ultra's lower WER. This is the thing to watch if a user reports a repeated word in a long dictation.
- **`<unk>`.** 20 of 300 long recordings (6.7%) carry at least one marker, 0.64 per 1,000 words, against 0 for v3; the app strips them (see above).
- **Speed and memory.** About 0.43 s of processing per minute of audio for both (136× v3, 140× Ultra); peak resident size 532 MB v3, 681 MB Ultra (+149 MB, the same as the audition); peak footprint 134 MB v3, 115 MB Ultra.
- **Limits.** FLEURS is read speech, not spontaneous dictation, and the joined clips change speaker at each junction. Window positions are inferred, not observed. Spanish is Latin-American. The `<unk>` figure counts markers in raw transcripts, not words lost.

### Reproducing

```bash
cd Tools/ValidationHarness
swift run -c release ValidationHarness fetch-fleurs                 # once, ~1.2 GB
swift run -c release ValidationHarness longform v3
swift run -c release ValidationHarness longform ultra
swift run -c release ValidationHarness longform-report longform-v3.json longform-ultra.json --strip-unk
```
