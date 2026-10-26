# Parakeet Ultra audition vs Parakeet v3 (2026-10-26)

Question (issue #8): is `AsrModelVersion.ultra` — Parakeet Ultra, a moondream post-training of Parakeet TDT 0.6B v3 — better than the shipped v3 for the app's five languages? The vendor publishes a 24-language FLEURS mean (11.67% vs 14.81%) but no per-language Dutch figure, so this measures it.

**Result: Ultra wins on word error rate in every language on real speech, including Dutch and English, at similar speed and about 150 MB more memory and disk. It ships as an experimental engine; v3 stays the default (an owner decision).**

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

- **int8 token flips (FluidAudio #760).** Ultra's encoder is int8 per-channel rather than v3's 6-bit LUT; FluidAudio notes it flips tokens on some windows. This run is deterministic across two full passes and finds no systematic damage (it is measurably more accurate), but a flip would look like a one-word substitution on a long dictation. The 15 s window means long dictations are many windows, and this corpus is almost all single-window clips, so **long-form behaviour is only lightly tested** (2 long-form synthetic items).
- **Licence: CC-BY-4.0** (moondream/parakeet-ultra, hosted as `FluidInference/parakeet-ultra-coreml`). Parakeet TDT v3 (NVIDIA) is also CC-BY-4.0. CC-BY asks for credit when you *share* the material; EchoNode never redistributes the weights — the app downloads them at runtime from Hugging Face — so attribution is not strictly required, but the owner decided to credit the models anyway: one line in Settings → General → About and in the README. The licences were read from the model cards on 2026-10-26: Parakeet v3 (NVIDIA, CC-BY-4.0; Core ML conversion by FluidInference), Parakeet Ultra (moondream, CC-BY-4.0), Whisper large-v3-turbo (OpenAI, MIT; Core ML conversion `argmaxinc/whisperkit-coreml`, MIT), Nemotron 3.5 streaming (NVIDIA, OpenMDW-1.1; the Core ML repo asks to retain the NVIDIA attribution and OpenMDW notice), Silero VAD (MIT), the vocabulary-boosting CTC model (NVIDIA parakeet-tdt_ctc-110m, CC-BY-4.0) and the voice-lock diarizer (pyannote Community-1, WeSpeaker and BUT Speech@FIT under CC-BY-4.0, with an MIT segmentation notice for legacy artifacts).
- **Download size**: 632 MB on disk for Ultra versus 483 MB for v3 (+149 MB), and a user who tries Ultra keeps both unless they remove one.
- Synthetic items are the harness's small M44/M46 corpus; for Dutch there are 21 clean, 3 other-voice and 12 degraded items, which is why only FLEURS carries the verdict.
- The Spanish FLEURS set is Latin-American Spanish; Castilian is not covered.
- Memory figures come from one machine (macOS 27.0.1) and are single-process; the Neural Engine's own memory is not in them.

## Decision

The decision rule — better or equal in nl and en, not meaningfully worse elsewhere, acceptable latency and memory — is met: better in all five languages on 3,457 real-speech clips (intervals exclude zero), no significant regression anywhere, speed within noise, +150 MB memory and disk. So Ultra ships as a selectable Speech Engine ("Parakeet Ultra"), listed under *experimental* engines (Settings → General → Advanced → Show experimental Speech Engines) because it is new, int8, and leaks `<unk>`. **The default stays Parakeet v3**; promoting Ultra, or moving it out of the experimental tier, is the owner's call. It is deliberately not in `baseline.json` or the `regression` gate.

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
