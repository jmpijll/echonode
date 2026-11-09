# November SDK and model audit

Checked 2026-11-09 against GitHub releases and Hugging Face model APIs. No model weights downloaded. Measurements use APFS clones of cached models, network denied and real app-directory writes denied.

## Model repositories

Download URLs use `main` except FluidAudio's deliberately pinned diarizer. Existing complete caches are reused; this audit does not claim unrecorded local FluidAudio cache revisions match upstream. Whisper cache metadata matches both repository heads below. Repo byte counts include all variants, not individual downloads.

| Repository | Latest revision | Modified | Repository bytes |
| --- | --- | --- | ---: |
| [FluidInference/parakeet-tdt-0.6b-v3-coreml](https://huggingface.co/FluidInference/parakeet-tdt-0.6b-v3-coreml/commits/main) | `7dd20fe6b1797d35f5e3307e8b1732d9a178edfe` | 2026-08-19 | 3586142321 |
| [FluidInference/parakeet-ultra-coreml](https://huggingface.co/FluidInference/parakeet-ultra-coreml/commits/main) | `95eaa59a39d4394f047a4dc5cce480388a60d1b6` | 2026-09-24 | 632318254 |
| [FluidInference/Nemotron-3.5-ASR-Streaming-Multilingual-0.6b-CoreML](https://huggingface.co/FluidInference/Nemotron-3.5-ASR-Streaming-Multilingual-0.6b-CoreML/commits/main) | `d681781d5defa8eb8ba090194d9bb8189bd4c001` | 2026-11-09 | 5673302088 |
| [FluidInference/nemotron-labs-unified-asr-0.6b-coreml](https://huggingface.co/FluidInference/nemotron-labs-unified-asr-0.6b-coreml/commits/main) | `bd13ddde81d3134719c520845346b3252daf3175` | 2026-10-28 | 16834748204 |
| [FluidInference/parakeet-ctc-110m-coreml](https://huggingface.co/FluidInference/parakeet-ctc-110m-coreml/commits/main) | `accdafd8cf8a2ff1cabe3c11e54416b405d409aa` | 2026-03-28 | 105987616 |
| [FluidInference/silero-vad-coreml](https://huggingface.co/FluidInference/silero-vad-coreml/commits/main) | `b419383c55c110e2c9271fa6ee0ea83d03c70d96` | 2026-06-23 | 8370975 |
| [FluidInference/speaker-diarization-coreml](https://huggingface.co/FluidInference/speaker-diarization-coreml/commits/main) | `7eab74f3463c736418d0eb10296261ae581146c9` | 2026-10-12 | 129282772 |
| [FluidInference/campplus-coreml](https://huggingface.co/FluidInference/campplus-coreml/commits/main) | `f316edbc70d9023a94aaf8965538aba4330dc28e` | 2026-11-01 | 46039421 |
| [argmaxinc/whisperkit-coreml](https://huggingface.co/argmaxinc/whisperkit-coreml/commits/main) | `0f63a7800b00dd0226abd051b906c246e1907482` | 2026-08-19 | 30792023556 |
| [openai/whisper-large-v3](https://huggingface.co/openai/whisper-large-v3/commits/main) | `06f233fe06e710322aca913c1bc4249a0d71fce1` | 2024-08-12 | 24701695487 |

- Parakeet v3, Ultra, Unified, CTC and VAD download from current `main`; Whisper variants share `argmaxinc/whisperkit-coreml`. No newer named SDK release is available for WhisperKit (1.1.1) or KeyboardShortcuts (3.1.0).
- Legacy multilingual Nemotron has two November 9 commits adding/moving an opt-in split 2240ms encoder (#1116); the ordinary multilingual bundles are unchanged. EchoNode ships Unified instead. Do not fetch this multi-GB repository for the release.
- Diarizer latest `7eab74f3463c736418d0eb10296261ae581146c9` adds provenance/license documentation only. SDK intentionally retains reviewed `df2625ac79a7ac6b65ad868fee6d80f320da4232`. Do not override that supply-chain pin for a documentation update.
- CAM++ v2 was added November 1; SDK 0.18.2+ selects v2 and host normalization. EchoNode voice lock/Meeting Notes use DiarizerModels/OfflineDiarizerModels, not CampPlusModels. No voice enrollment or model caches were changed.

## SDK scope

Reviewed [0.18.1](https://github.com/FluidInference/FluidAudio/releases/tag/v0.18.1), [0.18.2](https://github.com/FluidInference/FluidAudio/releases/tag/v0.18.2) and [0.18.3](https://github.com/FluidInference/FluidAudio/releases/tag/v0.18.3).
CTC CPU mel (#1079), resumable downloads (#1090), custom CTC tokenizer directory (#1126), seam replacement (#1128), progress (#1124), encoder callbacks (#1109), and conservative confident-word vocabulary bias (#1100) ship in this bump. The callback is opt-in and unused. Upstream offline diarization now preserves overlap by default. EchoNode explicitly retains exclusive segments, its previous speaker assignment policy; no new DER or real meeting quality claim is made here.

[#1134](https://github.com/FluidInference/FluidAudio/pull/1134) merged November 8, after 0.18.3 was tagged November 7; URL/samples parity is not in this release. No unreleased commit is pinned.

## Local validation and baseline review

`make generate`, `make build`, `make test` (1,362 tests / 150 suites) and `make lint` passed. Direct Xcode builds used worktree-local DerivedData. `make validate VALIDATION_SWIFT_FLAGS=--disable-sandbox` passed inside the outer network-denied / real-app-write-denied sandbox: 35/35 cells, 58/58 items, 406 results, no errors. The SwiftPM inner sandbox had to be disabled because nested sandbox application was denied; the outer restrictions remained enabled.

The baseline is byte-for-byte unchanged. 24 clean cells are identical; the 11 changed cells below include unchanged Whisper and Apple engines. Values are mean per-item WER percentages. These are comparisons against the historical baseline, not a successful paired SDK experiment. Modest Dutch Parakeet/Nemotron increases are within the standing gate tolerance, but cannot be attributed or dismissed without the paired control.

| Cell | Baseline WER | 0.18.3 WER | Change (points) |
| --- | ---: | ---: | ---: |
| Apple Speech (Streaming) / en / clean | 17.3397% | 15.0353% | -2.3044 |
| Apple Speech (Streaming) / nl / clean | 21.8268% | 18.3486% | -3.4782 |
| Apple Speech / en / clean | 17.3397% | 15.0353% | -2.3044 |
| Apple Speech / nl / clean | 22.0913% | 18.3486% | -3.7428 |
| Nemotron / en / clean | 13.9478% | 11.1407% | -2.8071 |
| Nemotron / nl / clean | 23.4671% | 25.3353% | +1.8682 |
| Parakeet / en / clean | 8.9429% | 6.8571% | -2.0858 |
| Parakeet / nl / clean | 23.4889% | 24.7370% | +1.2481 |
| Whisper / en / clean | 26.7548% | 26.4523% | -0.3025 |
| Whisper / es / clean | 66.5541% | 64.6310% | -1.9231 |
| Whisper / nl / clean | 22.5846% | 26.3243% | +3.7397 |

No cells were re-recorded: doing so would hide unresolved changes, including changes in engines whose SDK did not change. A retained 0.18.0 executable was run against the same isolated inputs as a control, but terminated with exit 137 before producing scores; free disk had fallen to approximately 100 MB. Its cause is not established. No paired no-regression claim is made. Disposable worktree build outputs and cloned models were cleaned afterward.

## Required follow-up before marking ready

- The existing CTC cache is incomplete: its mel model has no `coremldata.bin` (and the cache lacks the tokenizer). The 0.18.0 vocabulary check failed before inference; denied networking prevented automatic repair. This does **not** establish that 0.18.0 currently produces all blanks here, nor that 0.18.3 fixes measured output on this machine. Replacing the CTC repository is about 106 MB, above the owner's limit; approval was requested and no weights were downloaded.
- `nemotron-vocabulary` now prints CTC nonblank/total frame counts for a reproducible before/after check. Verify all eight jargon cases with complete isolated models and inspect streaming configuration, false replacements and fallback output. The tokenizer-path defect is fixed in upstream source, but the app's post-hoc fallback is intentionally retained pending that check.
- Repeat the paired 0.18.0/0.18.3 control when disk and the shared lock permit, especially the changed Dutch cells. The passing tolerance gate alone is not evidence of strictly unchanged accuracy.
- Physical microphone and real Meeting Notes checks remain owner-run. No installed/running app was launched, TCC changed, or enrollment/defaults/store/spool touched.
