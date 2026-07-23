# M47 — ASR model landscape sweep

**Date:** 2026-07-23 · **Method:** every candidate run against the same 448-item Harness 2.0 manifest (M46) — synthetic + multi-voice + degraded + 300 FLEURS real-speech clips — WER against verbatim references. Owner-directed ("evaluate more models so we don't have to check this in the foreseeable future"), seeded from HF's trending ASR page plus download-ranked classics.

## Selection criteria (owner-set)

1. **Must support Dutch** as a locale.
2. Recent or newer than the shipped engines, or heavily downloaded/used.
3. **Locally runnable on Apple Silicon** (CoreML / MLX / WhisperKit) — cloud-only is disqualified by the product's core promise.
4. **Adoptable license** — a model EchoNode could never ship isn't worth benchmarking.

## The full candidate field and what happened to each

| Model | Downloads | Verdict |
| --- | --- | --- |
| nvidia/nemotron-3.5-asr-streaming | 750k | **Shipped** (our Nemotron) — baseline in M46 |
| openai/whisper-large-v3-turbo | 8.4M | **Shipped** (our Whisper) — baseline in M46 |
| nvidia/parakeet-tdt-0.6b-v3 | 93k | **Shipped** (our default) — baseline in M46 |
| Qwen/Qwen3-ASR (0.6B/1.7B) | 1.6M+1.3M | **Measured, M46 sweep** — 1.7B-8bit is Whisper-class+ everywhere; standing M47 adoption question |
| openai/whisper-large-v3 (full) | 6.1M | **Measured** (as same-gen 626MB quant — full fp16 is ~4GB, over disk budget): en 4.2 / nl 6.7 / de 5.1 / fr 7.7 / es 3.9 — **turbo costs us nothing** (matches shipped turbo within noise), *and* the 626MB quant matches our 1.5GB turbo → a ~60% Whisper disk cut is on the table |
| facebook/omnilingual-asr CTC-300M | — | **Measured**: fleurs en 17.7 / nl 26.0 / de 21.3 / fr 25.6 / es 14.3 — 2–4× behind shipped engines; breadth (1,600+ langs) not depth. No slot. *The* candidate if long-tail language support is ever requested |
| CohereLabs/cohere-transcribe-03-2026 | 1.2M | **Unmeasurable locally (for now)**: official repo is gated (needs an HF account); both community MLX conversions (8-bit, 4-bit) produce degenerate multilingual token salad (500–800% WER — conversion/runner defect, NOT a model verdict). Re-audition trigger: a working local path (the 11.8k-download community CoreML conversions suggest one may exist or emerge) |
| nvidia/canary-1b-v2 | 82k | **Measured** (bf16 via the `canary-mlx` pip runner; the Mediform q8 conversion is incompatible with that runner): Whisper-turbo-class overall — en 4.6 / nl 7.7 / de 5.6 / fr 7.4 / es 4.8, 448/448 clean. Genuinely good, but it beats the shipped Whisper nowhere and trails Qwen3-1.7B in 4/5 languages — no slot on quality; would also be a new runtime (MLX python or a from-scratch Swift port). CC-BY-4.0, 25 langs — the strongest "bench again if circumstances change" candidate after Qwen3 |
| SenseVoice (FluidAudio) | — | **Measured, M46**: en-only overlap, outclassed. No slot |
| mistralai/Voxtral-Mini-Realtime | 2.0M | **Previously measured (M40)**: 22.8s to first partial, mid-utterance hangs, ~5GB RAM — verdict stands, no re-test |
| microsoft/VibeVoice-ASR | 691k | Excluded: 9B params — no 16GB-Mac path (MIT, nl ✓ otherwise; revisit only if small variants appear) |
| facebook/seamless-m4t-v2-large | 195k | Excluded: **CC-BY-NC** — unadoptable |
| facebook/mms-1b-all | 286k | Excluded: **CC-BY-NC** — unadoptable |
| ai-sage/GigaAM-Multilingual, UsefulSensors/moonshine-streaming, bosonai/higgs-audio-v3-stt, ibm-granite/granite-speech-3.3, google/medasr | — | Excluded: no Dutch |
| gpt-4o-transcribe, ElevenLabs Scribe, Cohere API | — | Excluded: cloud-only — violates "nothing ever leaves your Mac" |

## Measured columns — FLEURS real speech, mean WER

| Model | en | nl | de | fr | es | Note |
| --- | --- | --- | --- | --- | --- | --- |
| **Parakeet (default)** | 4.7% | 8.5% | 6.3% | 8.9% | 5.8% | 0.09s/clip |
| **Whisper turbo (shipped)** | 4.4% | 6.7% | 4.7% | 7.2% | 4.2% | 0.78s/clip |
| Whisper v3-full 626MB quant | 4.2% | 6.7% | 5.1% | 7.7% | 3.9% | turbo-equivalent at 40% of the disk |
| **Qwen3-ASR 1.7B-8bit** | **3.9%** | 7.3% | **3.9%** | **4.6%** | 4.5% | best-or-tied 3/5 langs; MLX |
| Canary-1b-v2 (bf16, canary-mlx) | 4.6% | 7.7% | 5.6% | 7.4% | 4.8% | 2.35s/clip (unquantized python — a q8 native port would be faster) |
| Nemotron (shipped) | 8.8% | 12.9% | 9.7% | 13.0% | 6.4% | streaming |
| Apple Speech (shipped) | 11.4% | 16.8% | 15.4% | 16.8% | 8.0% | zero download |
| Omnilingual CTC-300M | 17.7% | 26.0% | 21.3% | 25.6% | 14.3% | 1,600+ langs |
| SenseVoice | 7.6% | — | — | — | — | en-only overlap |
| Cohere Transcribe 2B | ✗ | ✗ | ✗ | ✗ | ✗ | broken conversions, see above |

## What this closes

1. **The Whisper-turbo question is closed**: full v3 architecture buys nothing over the shipped turbo on this corpus. Bonus finding: the 626MB quantized variant matches the 1.5GB turbo — an M47 implementation candidate (verify confidence-signal + prompt-token behavior on the quant before switching).
2. **The current engine selection contains no obviously-bad picks** at their roles: Parakeet (speed+robustness), Whisper (accuracy ceiling among shipped), Nemotron (multilingual streaming), Apple Speech (zero-download tier). The one genuine outside challenger is **Qwen3-ASR 1.7B-8bit** (M46 finding, confirmed in context here).
3. **Nothing obviously good was missed** among Dutch-capable, locally-runnable, adoptable-license models — the sweep covered every trending/high-download candidate meeting the criteria; the rest fail on hard grounds (language, license, size, cloud, runtime).
4. **Standing re-audition triggers** (not scheduled work): a working local Cohere Transcribe path; a small VibeVoice-ASR variant; any future model via the model-watch practice (one afternoon, one column).

## Ops learnings (for the next sweep)

- Full Whisper large-v3 is a ~4GB download — over this machine's working budget; quantized same-gen variants are the honest proxy.
- Parallel model downloads on a <6GB-free machine will hit ENOSPC — the download→measure→delete rotation is now the standing pattern (two disk-full incidents this sweep, both recovered, no app data touched).
- Community MLX conversions can be silently broken (Cohere: coherent-looking load, garbage decode) — always eyeball a real transcript before trusting a WER row.
- Long python/MLX sweeps OOM on 16GB without per-item `mx.clear_cache()` (Canary died silently at item ~76 until patched) — the fix is in `Tools/ValidationHarness/scripts/py_bench.py`, which is checked in as the standing driver for python-runtime candidate columns.
- Weight repos can be 2–4× their "billed" size (canary-mlx: 3.9GB for a "1B" model; full Whisper large-v3: ~4GB) — check `?blobs=true` totals before downloading, not the param count.
