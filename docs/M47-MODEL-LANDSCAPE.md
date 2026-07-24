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
| CohereLabs/cohere-transcribe-03-2026 | 1.2M | **Measured at reference quality (2026-07-24, gate opened + HF token)** — and it's excellent: en 4.8 / **nl 7.1** / de **3.5** / fr **5.0** / es 4.5, clean verified transcripts. Beats our shipped Whisper on de/fr, competitive everywhere. The earlier "500–800% token salad" was entirely a broken *community MLX conversion*, not the model. **Update, same day: a working local CoreML runtime now exists** — see "2026-07-24, second round" below. A from-scratch Swift/CoreML adapter (Apache-2.0 4-bit conversion) built and validated at 75-clip FLEURS scale: en 4.8 / nl 7.6 / **de 2.9** / fr 7.2 / es 4.2 — the best German result in this whole arc. No longer blocked on a runtime; what remains is engine integration (chunking, streaming, `TranscriptionEngine` conformance). Apache-2.0 (4-bit conversion specifically), 14 langs |
| nvidia/canary-1b-v2 | 82k | **Measured** (bf16 via the `canary-mlx` pip runner; the Mediform q8 conversion is incompatible with that runner): Whisper-turbo-class overall — en 4.6 / nl 7.7 / de 5.6 / fr 7.4 / es 4.8, 448/448 clean. Genuinely good, but it beats the shipped Whisper nowhere and trails Qwen3-1.7B in 4/5 languages — no slot on quality; would also be a new runtime (MLX python or a from-scratch Swift port). CC-BY-4.0, 25 langs — the strongest "bench again if circumstances change" candidate after Qwen3 |
| SenseVoice (FluidAudio) | — | **Measured, M46**: en-only overlap, outclassed. No slot |
| mistralai/Voxtral-Mini-Realtime | 2.0M | **Previously measured (M40)**: 22.8s to first partial, mid-utterance hangs, ~5GB RAM — verdict stands, no re-test |
| microsoft/VibeVoice-ASR | 691k | Excluded: 9B params — no 16GB-Mac path (MIT, nl ✓ otherwise; revisit only if small variants appear) |
| facebook/seamless-m4t-v2-large | 195k | Excluded: **CC-BY-NC** — unadoptable |
| facebook/mms-1b-all | 286k | Excluded: **CC-BY-NC** — unadoptable |
| AutoArk-AI/ARK-ASR-3B & 0.6B | 7k+2k | **Measured (2026-07-24)** — see the ARK-family section below. Verdict: competitive raw WER on the languages it gets right, but **unreliable per-language output control** (Dutch→German, German→English translation depending on model size and prompt) disqualifies it for a language-selectable dictation app. No adoptable local path (3B OOMs at fp32; 0.6B has an official INT8 ONNX but doesn't beat the shipped stack). Apache-2.0, 19 langs incl. Dutch |
| ai-sage/GigaAM-Multilingual, UsefulSensors/moonshine-streaming, bosonai/higgs-audio-v3-stt, ibm-granite/granite-speech-3.3, google/medasr, parakeet-tdt/ctc-1.1b, canary-qwen-2.5b, kotoba-whisper, GigaAM-v3 | — | Excluded: no Dutch (the parakeet-1.1b/canary-qwen/kotoba/GigaAM lines are English- or single-language-only) |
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
| **Cohere Transcribe 2B (official weights)** | 4.8% | 7.1% | **3.5%** | 5.0% | 4.5% | reference (transformers/torch) |
| **Cohere Transcribe 2B (own CoreML adapter, 4-bit)** | 4.8% | 7.6% | **2.9%** | 7.2% | 4.2% | working local Swift path, `Tools/CohereCoreMLSpike/` |
| ARK-ASR-0.6B (best-lang) | 5.3% | ~ | 7.2% | 11.1% | ~ | `~` = unreliable output language, see below |
| ARK-ASR-3B fp16 (best-lang) | 4.5% | 7.6%† | ✗ | ✗ | 17.4% | †nl OK when conditioned; de/fr got *translated to English* |

## The ARK-ASR family (2026-07-24 deep-dive)

Prompted by the owner's note that the 3B might need a smaller/quantized sibling. Full family: **ARK-ASR-3B** (8GB safetensors), **ARK-ASR-0.6B** (2.6GB safetensors), **ark-asr-0.6b-int8-onnx** (1.8GB, the only official Apple-Silicon-runnable form), a community **ark-asr-3b-GGUF** (22GB, needs a multimodal llama.cpp runtime — not driven), and **Audio8-ASR-0.1B / iOS-ANE** (excluded: CC-BY-NC, no Dutch).

Benchmarked 0.6B and 3B via transformers (FLEURS, 40/lang). Findings:

- **Raw accuracy is competitive but not leading**: on languages it transcribes correctly, ARK-0.6B lands en 5.3 / de 7.2 / fr 11.1 and the 3B en 4.5 — respectable, but *below* the shipped Whisper turbo (en 4.4 / de 4.7 / fr 7.2) and Qwen3-1.7B everywhere.
- **The disqualifier is language control, not WER**: ARK is a Qwen-audio-style speech-LLM steered by a text prompt, and its per-language output is unreliable. With no language hint it renders Dutch audio as *German*; with an explicit "transcribe in Dutch" hint the 3B fixes Dutch but then *translates* German and French audio to English — and the 0.6B and 3B behave differently from each other on the same prompt. For a dictation app where the user selects their language and expects verbatim same-language output, unreliable language control is disqualifying independent of accuracy.
- **The 3B has no viable local path on 16GB**: OOMs in float32 (~12GB weights), and float16 both needs input-dtype hackery and appears to shift its translate/transcribe behavior. The 0.6B's INT8 ONNX is the only genuinely deployable ARK form — but the 0.6B model doesn't beat our stack, so the deployable form isn't worth deploying.

**Verdict: no slot.** Re-audition only if ARK ships a version with deterministic language locking (a real API flag, not prompt-steering) *and* a Dutch WER that beats the shipped stack.

## What this closes

1. **The Whisper-turbo question is closed**: full v3 architecture buys nothing over the shipped turbo on this corpus. Bonus finding: the 626MB quantized variant matches the 1.5GB turbo — an M47 implementation candidate (verify confidence-signal + prompt-token behavior on the quant before switching).
2. **The current engine selection contains no obviously-bad picks** at their roles: Parakeet (speed+robustness), Whisper (accuracy ceiling among shipped), Nemotron (multilingual streaming), Apple Speech (zero-download tier). The one genuine outside challenger is **Qwen3-ASR 1.7B-8bit** (M46 finding, confirmed in context here).
3. **Nothing obviously good was missed** among Dutch-capable, locally-runnable, adoptable-license models — the sweep covered every trending/high-download candidate meeting the criteria; the rest fail on hard grounds (language, license, size, cloud, runtime).
4. **Standing re-audition triggers** (not scheduled work): a small VibeVoice-ASR variant; a deterministic-language-locking ARK release; any future model via the model-watch practice (one afternoon, one column). Cohere's local-runtime trigger is resolved below — it now has one.

## 2026-07-24, second round — the two build-wave spikes

Following the M47 build wave (engine consolidation), two research-first spikes the owner asked for directly: does Qwen3-1.7B's streaming path justify adoption, and can Cohere Transcribe's "too good to let go" verdict get an actual local runtime.

### Qwen3-ASR 1.7B streaming — spiked, parked

Reading `speech-swift`'s `StreamingASR.swift` source directly found a real architecture mismatch before any live test was even needed: `transcribeStream(audio: [Float], sampleRate:, config:)` takes the **whole recording as a known array up front**. There is no incremental-append entry point matching EchoNode's own `StreamingTranscriptionEngine` protocol (`beginSession`/`appendSamples`/`finishSession`, fed live mic buffers as they arrive). Internally, `transcribeStream` VAD-segments the known buffer and periodically re-transcribes the growing in-progress segment (bounded by a 10s force-split, so re-transcription cost doesn't grow unbounded) — a shape suited to *progressive processing of an already-finished recording* (e.g. a fancier file-transcription UX), not true hold-to-talk live dictation where partial text must appear *during* active speech before the utterance is even complete.

**Live numbers were not obtained this session**: both the 1.7B-8bit model (the real adoption candidate) and, after switching down to reduce scope, the 0.6B-8bit model (same wrapper code — the streaming *architecture* question doesn't depend on model size) stalled indefinitely via `speech-swift`'s own `HuggingFaceDownloader` — flat at a few MB after 5+ minutes, on two separate attempts, while raw `curl` downloads of ~1GB elsewhere in this same session (the Cohere CoreML weights, below) worked without issue. This reads as an environment/network-specific stall in that one download code path, not a code defect discovered — but it means no time-to-first-partial or per-call latency curve was measured live.

**Verdict: park, don't adopt.** The architecture mismatch alone is disqualifying as shipped — building genuine live streaming around Qwen3 would mean writing an incremental VAD+buffer wrapper directly against `Qwen3ASRModel.transcribe()` (the batch call), essentially the same scale of from-scratch engineering as the Cohere adapter below, not a quick integration. Qwen3's excellent *batch* accuracy (M46/M47's earlier finding) stands unchanged; only the streaming-adoption path is closed for now.

### Cohere Transcribe — a working local CoreML adapter, built from scratch

The owner's directive ("too good to just let go") led to a real build, not just more research. Findings, in order:

- **License split discovered**: `BarathwajAnandan`'s CoreML conversions of Cohere Transcribe come in four precisions (6-bit, 8-bit, fp16, 4-bit). The 6-bit/8-bit/fp16 are **GPL-3.0** (the uploader's own added terms on top of the Apache-2.0 upstream model) — a real constraint for EchoNode's MIT license. The **4-bit conversion is Apache-2.0** — fully compatible, and the one this spike used throughout.
- **The conversion is faithful, not broken**: the 4-bit repo's own LibriSpeech benchmark (500 samples) reports 2.50% WER — proof this specific artifact isn't defective the way the earlier community *MLX* port was (that one silently dropped the `language=` conditioning the official HF processor requires, producing multilingual token salad).
- **No ready-made Swift driver exists**: the model card references a `pure_coreml_asr_cli` tool, but it isn't published in the repo, on HF, or findable on GitHub — the "Swift CLI" usage section is aspirational boilerplate, not shipped code.
- **Built one from scratch.** Exact tensor shapes for all 5 pipeline stages (frontend, encoder, cross-KV projector, two decoder variants) came from live `MLModel` introspection (`.cpuAndGPU` compute units — the uploader's own benchmark JSON documents ANE cold-compiling this model family's palettized weights taking 16–50 minutes, a real gotcha hit and fixed mid-spike). The prompt-token template was reverse-engineered from `coreml_manifest.json`: `▁ <startofcontext> <startoftranscript> <emo:undefined> [LANG] [LANG] <pnc> <noitn> <notimestamp> <nodiarize>` — the language token appears twice, at positions 4 and 5; substituting both is what conditions output language (verified correct for en/nl/de). The decode loop uses `cohere_decoder_cached`: a static `[8,8,108,128]` self-attention KV buffer plus an explicit `step` scalar, warmed with the prompt tokens, then greedy-decoded to EOS or a token budget.
- **It worked on the first real end-to-end run** — byte-perfect transcripts on synthesized en/nl/de test sentences, no debugging needed beyond two mechanical fixes (`NSNumber` has no `Float16` initializer; use `Float`/`Double` and let `MLMultiArray`'s `.float16` storage convert).
- **Validated at real scale**: 75 real FLEURS clips (15/language × 5 languages), **zero errors**: **en 4.8% / nl 7.6% / de 2.9% / fr 7.2% / es 4.2% WER** — closely matching the official reference-weights numbers measured earlier this same day (proof both the conversion and this driver are faithful, not a lucky handful of sentences), and **the best German result of any engine measured in this entire M46/M47 arc** (beating Qwen3-1.7B's 3.9% and every shipped engine).
- **Speed**: warm latency ~1.2–1.3s for a ~3.5–4.4s utterance (roughly 3x real-time) — with zero optimization (one CoreML `.prediction()` call per output token, no batching). The very first (cold) call took 6.6s; CoreML's own compiled-artifact caching brought every subsequent process's first call down substantially, a good sign for real-world repeat use.

**What's not done, before this could become a real EchoNode engine**: audio beyond 30s (the manifest specifies 30s chunks + 5s overlap for longer input, entirely untested here); a live-streaming variant (the `decoder_cached` design's static buffer + explicit step counter is arguably *better* suited to genuine incremental append than Qwen3's shipped wrapper, since it was built for exactly this kind of stateful stepping — but nothing built yet); wrapping it as an actual `TranscriptionEngine` conformance; and a decision on whether an encoder this large (934MB weights) fits EchoNode's model-download expectations alongside the other four/five engines.

**Driver preserved** at `Tools/CohereCoreMLSpike/` (source only, no model weights — Apache-2.0, ~1GB, re-downloadable via the README's instructions) so a future session building this for real doesn't need to re-derive the shapes or prompt template.

### Cohere Transcribe, round two — FluidAudio ships its own pipeline, and why it's still parked

Before wiring the from-scratch adapter above into a real `TranscriptionEngine`, worth checking whether FluidAudio (already EchoNode's pinned SDK, v0.15.5) had grown first-party Cohere support since it was last read. It had: `CoherePipeline`/`CohereAsrConfig` in `Sources/FluidAudio/ASR/Cohere/`, model hosted at `FluidInference/cohere-transcribe-03-2026-coreml/q8`, downloadable through the same generic `ModelHub`/`Repo` infra Parakeet already uses — no third-party GPL question, no runtime-compile-tool dependency. Objectively a better foundation than the from-scratch adapter above, so this is what got validated (via a throwaway `cohere-native` mode in `Tools/ValidationHarness`), not the third-party repo.

- **Accuracy, FLEURS (n=10/language, q8 variant)**: de 0.8%, en 5.8%, es 3.1%, fr 4.2%, nl 9.6%. Mixed against the from-scratch 4-bit adapter above (n=15/language): dramatically better on German (0.8% vs 2.9%) and French (4.2% vs 7.2%), roughly even on Spanish, worse on English (5.8% vs 4.8%) and **worse on Dutch (9.6% vs 7.6%)** — worse than Whisper's own 6.6–6.7% and roughly tied with Parakeet's 8.5%. Dutch is the one language this project tracks deliberately, so this isn't a clean win.
- **`transcribeLong` (the >35s chunking path) drops real content — root-caused, not just observed.** Reproduced on both English and Dutch ~50s clips: entire clauses vanish at the chunk seam (English lost "...or double down on the consumer product. My recommendation is to run a short discovery..."; Dutch lost a full sentence-and-a-half). Root cause: `CohereAsrConfig.maxSeqLen = 108` is a hard constant — the decoder's KV-cache is physically sized for at most 108 total tokens (prompt + generated) per 35s chunk, baked into the CoreML export's fixed sequence dimension, not a caller-adjustable default. Dense speech (~3+ tokens/sec) exceeds that budget before a chunk finishes its own sentence — the missing content was never generated, so no merge-logic fix can recover it. A real fix would require re-exporting the decoder with a larger sequence length, which is out of reach from EchoNode's side.
- **EchoNode's actual recording cap is 20 minutes** (`SpeechTrimming.maximumRecordingDuration`), vastly beyond Cohere's 35s single-chunk ceiling — so this isn't an edge case a real dictation session would rarely hit; normal use would hit the broken chunking path constantly.
- Also noted: ~100s cold-start on first call (needs warm-up framing, matching Whisper/Parakeet precedent); `.cpuAndNeuralEngine` compute units hit the same ANE scratch-disk-full crash class as the from-scratch adapter, worked around with `.cpuAndGPU`; FluidAudio's public `Language` enum has no auto-detect case (`transcribe(language:)` always requires one of 14 explicit languages, no `.auto`/`nil`) — would need a locale-fallback wrapper matching `AppleSpeechTranscriptionEngine`'s existing precedent.

**Decision (owner-directed)**: parked, not shipped. The chunking ceiling isn't a bug with a workaround — it's an architectural limit of the hosted model export — and Dutch shows no accuracy win over what's already shipped. Revisit only if FluidAudio re-hosts a larger-`maxSeqLen` export, or if German/French-specific accuracy becomes a priority worth a short-form-only (~30s cap) engine on its own.

## 2026-07-24, first round — token-enabled sweep, what it added

The owner supplied an HF token to unblock gated repos and asked to re-sweep for anything missed. Result: the earlier sweep was sound (no qualifying model was skipped), and two things sharpened:

- **Cohere Transcribe was wrongly written off.** The first sweep saw only broken community MLX conversions (token salad) and marked it unmeasurable. The official reference weights are excellent (above) — reclassified from "excluded/broken" to "strong contender blocked only on a local runtime." This is the round's real payoff.
- **The ARK family got a full, fair evaluation** (0.6B + 3B, language-conditioned) — and the "smaller/quantized sibling" hypothesis was tested directly: the 0.6B doesn't rescue ARK's case, and the disqualifier turned out to be language-control reliability, not size or quantization.
- **Sweep breadth re-confirmed**: trending, most-downloaded, recently-created, and Dutch-language-filtered API queries all checked; the only new Dutch-capable trending entrant was ARK, now evaluated. No hidden gem remains unexamined.

Three harness-driver bugs were found and fixed during this round (list-vs-string decode, fp16 input-cast, prompt language-conditioning) — real lessons, each now correct in the checked-in `Tools/ValidationHarness/scripts/`.

## Ops learnings (for the next sweep)

- Full Whisper large-v3 is a ~4GB download — over this machine's working budget; quantized same-gen variants are the honest proxy.
- Parallel model downloads on a <6GB-free machine will hit ENOSPC — the download→measure→delete rotation is now the standing pattern (two disk-full incidents this sweep, both recovered, no app data touched).
- Community MLX conversions can be silently broken (Cohere: coherent-looking load, garbage decode) — always eyeball a real transcript before trusting a WER row.
- Long python/MLX sweeps OOM on 16GB without per-item `mx.clear_cache()` (Canary died silently at item ~76 until patched) — the fix is in `Tools/ValidationHarness/scripts/py_bench.py`, which is checked in as the standing driver for python-runtime candidate columns.
- Weight repos can be 2–4× their "billed" size (canary-mlx: 3.9GB for a "1B" model; full Whisper large-v3: ~4GB) — check `?blobs=true` totals before downloading, not the param count.
