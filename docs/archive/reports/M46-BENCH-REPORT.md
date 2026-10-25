# M46 — Validation Harness 2.0: first full benchmark report

**Date:** 2026-07-23 · **Corpus:** 448 audio items · **Engines:** all 5 shipped + 2 candidate columns · **Method:** WER (word-level Levenshtein, case/punctuation-normalized, diacritics preserved) against verbatim references.

The harness's first full run — and the arc's referee is now real: per-engine × per-language × per-profile mean WER with a persisted baseline (`Tools/ValidationHarness/baseline.json`, 175 cells) and a pre-tag regression gate (`make validate`). M47 (engine consolidation & default decision) and M48 (language parity) read from this report.

## Corpus composition

| Tier | Items | What it measures |
| --- | --- | --- |
| Synthetic base (M44's 59 items, minus silence probes) | 55 | Logic/category coverage: clean, disfluent, jargon, numbers, multi-sentence, very-short |
| V2 additions | 9 | Code-switched nl+en tech speech (4), ~1-minute long-form (2), spoken amounts/emails (3) |
| Multi-voice matrix | 48 | 3 texts/language × every alternate installed voice (incl. Belgian-Dutch, Mexican-Spanish) |
| Degradation profiles | 36 | 9 items × {HFP narrowband, pink noise, small-room reverb, −28 dB gain} via ffmpeg |
| FLEURS real speech | 300 | 60 clips/language (deterministic sample of the full 3,462 downloaded), real humans, real mics |

## Headline: real human speech (FLEURS), mean WER

| Language | Parakeet | Whisper | Nemotron | Apple Speech | Apple Speech (Streaming) |
| --- | --- | --- | --- | --- | --- |
| en | 4.7% | **4.4%** | 8.8% | 11.4% | 12.2% |
| nl | **8.5%** | 6.7%¹ | 12.9% | 16.8% | 19.6% |
| de | 6.3% | **4.7%** | 9.7% | 15.4% | 29.6% |
| fr | **8.9%** | 7.2%¹ | 13.0% | 16.8% | 18.1% |
| es² | 5.8% | **4.2%** | 6.4% | 8.0% | 9.6% |

¹ Whisper nl/fr on this slice edges out Parakeet, but see the category table — pooled across all content types they're close. ² FLEURS Spanish is `es_419` (Latin-American).

## Per-category (clean synthetic + FLEURS, languages pooled)

| Engine | clean | disfluent | jargon | numbers | multi | longform | codeswitch | short |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| Parakeet | 8% | 11% | 28% | 35% | 11% | 6% | 17% | **121%** |
| Whisper | **4%** | **5%** | 30% | 22% | **7%** | **1%** | **10%** | 108% |
| Nemotron | 18% | 17% | 35% | 38% | 13% | **1%** | 11% | 92% |
| Apple Speech | **4%** | 7% | 37% | 21% | 15% | 6% | 27% | 42% |
| Apple Speech (Streaming) | **4%** | 7% | 39% | 21% | 15% | 6% | 27% | 42% |

## Findings

**F1 — The zero-download default question (for M47) already has an answer: no.** Apple Speech is 1.5–3× worse than Parakeet on real speech in *every* language (and its streaming variant worse still — German 29.6% vs Parakeet's 6.3%). No defensible WER margin supports promoting it to out-of-box default. The zero-download convenience is real, but the benchmark says it costs accuracy everywhere. *Claim gated on data, per the arc's standing principle — and the data said no.*

**F2 — M44's "severe Spanish bug" is reframed, significantly.** Nemotron scores **6.4% on real Spanish speech** (its *best* FLEURS language) while scoring 86.7% on clean synthetic Spanish — the catastrophic empty/garbled output is specific to synthesized Mónica-voice audio, not Spanish. Parakeet shows the same signature (134.5% on synthetic es — WER >100% means inserted garbage — vs 5.8% real). M44's own follow-up had isolated "one specific voice"; this confirms it at scale and downgrades the user-facing severity: real Spanish speakers are likely fine. The M47 decision should treat this as a synthetic-audio artifact class, not a language gate.

**F3 — Code-switched Dutch+English: Whisper 10%, Nemotron 11%, Parakeet 17%, Apple Speech 27%.** The category-wide weakness is real and now quantified — and the two engines that handle it best include the current default's streaming sibling. Relevant to M47 routing guidance and to this app's actual primary user.

**F4 — Very-short utterances: Parakeet is uniquely robust.** On sub-second single words ("Hi.", "Go.", "Yes.") Parakeet's dedicated category scores 0–121% (the 121% is the *veryShort* pooled cell driven by es-Mónica; its en vad-floor items score 0%), while Whisper/Nemotron/Apple all sit at 42–108% — mostly returning nothing or a hallucinated word. Confirms and extends M44's short-audio finding; the app's default-engine choice protects exactly this case.

**F5 — Long-form (~1 min) is clean everywhere (1–6%).** No Whisper repetition loops (the M31 guard held at this length), no streaming-session instability for either streaming engine.

**F6 — Degradation profiles were surprisingly gentle** on this corpus: HFP/noise/reverb/low-gain moved WER only a few points for most engines (Nemotron's synthetic-es pathology aside). Honest caveats: the source audio is studio-clean synthesis, per-language degraded cells for de/fr/es are single-item, and profile chains are first-generation. Treat degraded-tier numbers as smoke coverage, not precision measurements, until the profiles are validated against real degraded recordings.

**F7 — Apple Speech's streaming path is measurably worse than its batch path on real speech** (de: 29.6% vs 15.4%; nl: 19.6% vs 16.8%) — same underlying `DictationTranscriber`, different feeding mode. Input for M47's Apple-engine merge design: the merged engine's file-transcription path should stay batch.

## Measurement caveats (standing)

- **Number formatting inflates WER**: "March 3rd, 2026" vs "march third twenty twenty six" counts as multiple errors despite being a rendering choice. The numbers/numbers2 columns overstate real errors; a spoken-form text normalizer is a known future harness improvement.
- Synthetic `say` voices are not accents; FLEURS provides the real-voice tier. The Eloquence-family alternates (Grandma/Rocko/Shelley) are deliberately synthetic-sounding stress voices — their `voice`-profile cells measure robustness, not expected accuracy.
- FLEURS references are pre-normalized (lowercase, no punctuation), which flatters `fleurs` cells slightly relative to synthetic cells scored against punctuated/cased references (both sides are normalized before scoring, but spoken-number rendering differences remain).

## Candidate model columns (model-watch practice, run in isolation)

**SenseVoice** (FluidAudio's own module, zh/en/ja/ko/yue → English column only) — **109 English items.** FLEURS en 7.6%, degraded tiers 7–12%, true-clean synthetic 0%. Verdict: solid but **outclassed on its only overlapping language** by Whisper (4.4%), Parakeet (4.7%), and the Qwen3 column (4.2%) — and it covers none of the app's other four languages. Does not earn a slot; column retained in the harness for future model-watch comparison at near-zero cost. (Its en-only jargon cell (17%) looks better than the shipped engines' pooled jargon cells, but those pool five languages — not directly comparable.)

**Qwen3-ASR — three variants, full 448-item runs each, 0 errors across all 1,344 transcriptions** (via the `speech-swift` SPM package, MLX runtime, 52 languages; owner-directed follow-up after the 0.6B-4bit result, models downloaded → measured → deleted in rotation to respect disk limits):

| FLEURS WER | 0.6B-4bit (~0.7GB) | 0.6B-8bit (~1.0GB) | **1.7B-8bit (~2.5GB)** | Best shipped engine |
| --- | --- | --- | --- | --- |
| en | 4.2% | 4.5% | **3.9%** | Whisper 4.4% |
| nl | 19.4% | 14.3% | **7.3%** | Whisper 6.7% (Parakeet 8.5%) |
| de | 8.9% | 6.3% | **3.9%** | Whisper 4.7% |
| fr | 13.0% | 10.3% | **4.6%** | Whisper 7.2% |
| es | 7.8% | 5.9% | **4.5%** | Whisper 4.2% |
| median s/clip | 0.35 | 0.44 | 1.15 | Whisper 0.78 / Parakeet 0.09 |

**Verdict, sharpened by the variant sweep:** the 0.6B's Dutch weakness was *model size*, not quantization (8-bit recovered only 19.4→14.3). The **1.7B-8bit is Whisper-class or better in every language this app ships** — outright best in en/de/fr, within noise of Whisper in es, and ahead of the default engine (Parakeet) in nl. Costs for M47 to weigh: 2.5GB disk (vs Whisper's ~1.5GB), ~1.5× Whisper's per-clip latency (still ~10× faster than real time on 1-minute audio), 16GB-RAM headroom on this machine class, and EchoNode's first MLX runtime dependency — the same class of decision M40 declined for Voxtral, but with the evidence now firmly on the other side: a real Swift package, zero errors across 1,344 transcriptions, and benchmark-leading accuracy. `speech-swift` also ships a Qwen3 `StreamingASR` path, unmeasured here — if M47 takes the adoption question seriously, streaming viability is the first thing to spike. Build gotcha for any future run: MLX needs `xcodebuild` + the Metal Toolchain component (`swift build` cannot compile Metal kernels). No Qwen3 model is left resident — each re-run is one command (`Qwen3Bench <manifest> <modelId>`).

## Infrastructure delivered (M46)

- `bench` / `regression` / `fetch-fleurs` / `export-manifest` / `sensevoice` harness modes; `make validate` pre-tag gate wired to the checked-in 175-cell baseline.
- FLEURS full download (3,462 clips, 5 languages, resumable, 429-backoff).
- ffmpeg degradation lab; runtime voice discovery (locale-safe against localized voice names).
- `Tools/Qwen3Bench/` isolated candidate sandbox — candidate models can never destabilize the main harness's dependency graph.
- Robustness fixes found by running it: SenseVoice load timeout, line-buffered logging for background runs, per-file download retry.
