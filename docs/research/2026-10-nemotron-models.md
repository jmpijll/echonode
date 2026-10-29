# Research: Nemotron 3.5 Transcribe, and Nemotron Unified 0.6B

**Date:** 2026-10-29 · **Issue:** #83 (follow-up) · **Status:** research only. No app code changed.
**Machine:** Apple M4, 16 GB, macOS 27 (the owner's machine).
**Spike code:** `Tools/ModelWatch/` (isolated package, FluidAudio 0.18.0, not in ValidationHarness's graph).

## Short answer

- **Do not integrate Nemotron 3.5 Transcribe.** NVIDIA released it on 2026-10-28. It is a 34B mixture-of-experts speech LLM (4.3B active) built for data-centre GPUs. The smallest Mac build is 19.3 GB (MLX 4-bit), more than this Mac's RAM. It only transcribes finished recordings, with no live text. On our clips it was no more accurate than Whisper or Parakeet Ultra.
- **Do not integrate "Transcribe Lite"** (FluidAudio's port of the model's audio encoder and CTC timestamp head, without the LLM). It was the least accurate engine measured: 18.7% word error, 25% on Dutch.
- **Replace the experimental Nemotron engine with Nemotron Unified 0.6B (streaming, 1.12 s), tracked in #83.** It came out in FluidAudio 0.18.0 the same day. It cuts the live engine's mean FLEURS error from 10.2% to 6.8% at the same delay. That is close to Parakeet's offline 6.6%, but with live text.

## What was measured, and how

**Data.** The harness's FLEURS sample: 60 real-speech clips per language in en, nl, de, fr, es (300 clips, about 11 s each), from `ValidationHarness export-manifest`. Every engine was scored with the harness's WER, which lowercases and strips punctuation but does not normalize numbers ("1940" and "nineteen forty" differ). The engines EchoNode ships were run in the same session with `ValidationHarness bench`.

**The full model** cannot run on this Mac, so it was measured through NVIDIA's public demo (`nvidia-nemotron-transcribe.hf.space`), backed by a GPU server. It got one recording per language, made from the first 20 of the 60 clips with 2 s of silence between them, so 5 requests per prompt. The demo serves a NIM, probably quantized. Two prompts from the model card were used: "verbatim" and "readable text, numbers in standard written form". The second scored better and is reported. Its output is scored as corpus WER against the joined references. The other engines' per-clip transcripts were joined over the same 20 clips for that table.

### 1. Same 100 clips (20 per language), corpus WER

| Engine | en | nl | de | fr | es | mean |
|---|---:|---:|---:|---:|---:|---:|
| Whisper (in app) | 5.9 | 6.2 | 1.4 | 9.6 | 2.4 | 5.1 |
| Parakeet Ultra (in app) | 5.1 | 7.5 | 1.6 | 7.9 | 3.5 | 5.1 |
| **Nemotron 3.5 Transcribe, full (hosted)** | 5.9 | 6.0 | 1.8 | 10.0 | 3.7 | 5.5 |
| Nemotron Unified 0.6B, offline | 5.6 | 8.6 | 1.8 | 8.7 | 2.9 | 5.5 |
| Parakeet (in app) | 5.9 | 8.4 | 2.1 | 8.9 | 8.8 | 6.8 |
| Nemotron 3.5 ASR streaming (in app, experimental) | 11.0 | 13.9 | 5.1 | 13.8 | 5.9 | 9.9 |
| Apple Speech (in app) | 13.6 | 19.7 | 9.4 | 19.1 | 5.9 | 13.6 |
| **Nemotron 3.5 Transcribe Lite** | 13.8 | 25.1 | 17.1 | 25.0 | 12.3 | 18.7 |

At 400–600 reference words per language, differences under about 1 point are noise. With the verbatim prompt the full model wrote numbers as words and scored 6.5% (Spanish 7.4%). It also dropped one whole Spanish sentence. NVIDIA's published FLEURS figures (nl 3.75, en 3.35) use their own normalizer, so they are not comparable to these.

### 2. All 300 clips, mean per-clip WER, and speed

| Engine | en | nl | de | fr | es | mean | Time per clip (median) |
|---|---:|---:|---:|---:|---:|---:|---:|
| Whisper | 4.2 | 6.6 | 5.1 | 7.6 | 4.0 | 5.5 | 1.42 s |
| Parakeet Ultra | 4.8 | 6.8 | 4.7 | 7.5 | 4.2 | 5.6 | 0.13 s |
| Nemotron Unified 0.6B, offline | 4.6 | 8.0 | 5.0 | 8.7 | 4.2 | 6.1 | 0.26 s |
| Parakeet | 4.7 | 7.7 | 5.0 | 9.0 | 6.6 | 6.6 | 0.13 s |
| **Nemotron Unified 0.6B, streaming 70_7_7 (1.12 s)** | 5.2 | 8.7 | 5.7 | 9.3 | 5.3 | **6.8** | live |
| Nemotron Unified 0.6B, streaming 70_13_13 (2.08 s) | 5.4 | 8.5 | 5.3 | 10.1 | 5.1 | 6.9 | live |
| Nemotron 3.5 ASR streaming, 1120 ms (in app) | 8.9 | 12.8 | 9.7 | 13.0 | 6.4 | **10.2** | live |
| Apple Speech (Streaming) | 11.3 | 17.0 | 15.4 | 16.7 | 8.0 | 13.7 | live |
| Nemotron 3.5 Transcribe Lite | 12.4 | 25.6 | 22.2 | 22.8 | 13.0 | 19.2 | 1.41 s |

The streaming runs fed 160 ms buffers as fast as the engine took them. The final text arrived a median of 0.03 s after the last buffer (p90 0.04 s). The slowest single buffer took 0.40 s at 70_7_7, still shorter than the 0.56 s chunk it completes, so the engine keeps up with live audio. The 2.08 s mode is no more accurate than the 1.12 s mode.

## Nemotron 3.5 Transcribe in detail

- **Model:** a Mamba-2–Transformer hybrid MoE, 34B total, 4.3B active, with a 65,536-token context and recordings up to one hour. It covers 40 languages, translation for 31, speaker labels in 13, and audio question answering. Prompts control wording, numbers, context terms and speaker tags. Licence: OpenMDW-1.1.
- **Hardware:** NVIDIA lists only NVIDIA GPUs (reference: one 80 GB H100) running vLLM, Transformers, SGLang-Omni or GGML.
- **Community Mac builds** appeared the same day:
  - MLX ports (`nativ-community/...-EA-*`), 4-bit 19.3 GB and mxfp4 18.3 GB, validated on an M3 Ultra;
  - GGUF builds, from 13.6 GB at 2-bit up to 35 GB at 8-bit.

  None leaves room for macOS, the app and Foundation Models on a 16 GB Mac.
- **Lite:** `FluidInference/nemotron-3.5-transcribe-lite-coreml`, the ~600M audio encoder plus the CTC head NVIDIA trained as a timestamp aligner, used as a greedy recognizer. FluidAudio supports it from 0.18.0 (`NemotronTranscribeLiteManager`). It is built for fast meeting transcripts with timestamps, and its card says it is "much rougher" than the full model. It always fills a 48 s window, so a short dictation still costs about 1.4 s.

## Nemotron Unified 0.6B in detail

- **Model:** NVIDIA `nemotron-labs-unified-asr-0.6b`, a FastConformer-RNNT with punctuation that runs offline or streaming. Core ML port: `FluidInference/nemotron-labs-unified-asr-0.6b-coreml`, used through FluidAudio's `UnifiedAsrManager` and `StreamingUnifiedAsrManager` with `UnifiedConfig(family: .nemotronMultilingual(language))`.
- **Size:** about 0.6 GB downloaded (int8 streaming encoder, decoder, joint).
- **Languages:** 25 European languages plus `auto` (a language prompt id baked into the encoder). It covers every language in EchoNode's picker except Belarusian, Bosnian and Serbian, which would have to use `auto` or another engine. The current Nemotron 3.5 ASR covers 40 language-locales, including Asian ones the picker does not offer.
- **Features the app already uses on Nemotron:** vocabulary boosting (`configureVocabularyBoosting`) and word timings are both on the streaming manager.
- **Not yet checked:**
  - whether its word confidences are real (the current engine's are hardcoded to 1.0);
  - whether the current engine's 350 ms leading-silence workaround is needed;
  - the `auto` language mode;
  - partial-text stability while speaking;
  - memory use next to the other engines.

## What would reopen Nemotron 3.5 Transcribe

A Mac build under about 6 GB that beats Whisper on Dutch FLEURS with the harness's scoring, or EchoNode raising its minimum RAM well above 16 GB. Its prompting and speaker labels would suit meeting notes (#68) if that happens.

## Integration follow-up

The app replacement and its additional Auto, primer, confidence, vocabulary and DEBUG
pipeline checks are recorded in [the integration report](2026-10-nemotron-unified-integration.md).
The tables above describe the original audition, not the later app-path measurements.
