# November SDK and model audit

Checked 2026-11-09 against GitHub releases and Hugging Face model APIs. Only the approved ~106 MB auxiliary CTC repository was downloaded, into temporary storage and deleted after verification; primary ASR weights were reused from cloned caches. Measurements use APFS clones of cached models, network denied and real app-directory writes denied.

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

## Validation and baseline review

`make generate`, `make build`, `make test` (1,362 tests / 150 suites), and strict `make lint` pass. The candidate also passes `make validate VALIDATION_SWIFT_FLAGS=--disable-sandbox` inside the outer network-denied / real-app-write-denied sandbox: 35/35 cells, 58/58 items, 406 results, zero errors. The SwiftPM inner sandbox was disabled because nested sandbox application was denied; outer restrictions remained enabled. Worktree-local DerivedData was used and deleted after verification. GitHub Actions remain paused.

The baseline is byte-for-byte unchanged. Twenty-four clean cells are identical; all 11 historical-baseline changes are shown below. These values alone are confounded by changes in unchanged engines; the completed paired control in the next section resolves the required English/Dutch Parakeet/Nemotron/Whisper cells. No cells were re-recorded and no gate tolerance/coverage changed.

| Historical baseline cell | Baseline WER | Candidate WER | Change (points) |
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

## Paired SDK verification (2026-11-09)

The required control is complete. Two fresh-process runs per SDK used identical cached synthetic inputs and cloned model files, with order **0.18.0 → 0.18.3 → 0.18.3 → 0.18.0** for each engine. The temporary harness entry point reused `buildBenchTasks(regressionOnly: true)`, the existing engine loaders, `runParakeet`, `runNemotron`, `runWhisper` and `WER.compute`; it selected the 19 English and 15 Dutch items and loaded only one engine at a time. No recognition wrapper or decoding setting changed between SDKs. WhisperKit stayed at 1.1.1. All six requested/adjacent cells, all 102 engine/item combinations and all 408 scored outputs had identical transcripts and WER across both SDKs and repeats. Observed repeat variation was zero. This verifies the minimum requested English/Dutch scope, not a new paired FLEURS or long-form study.

Mean per-item WER percentages (two identical repeats per SDK):

| Engine / language | Items per run | 0.18.0 | 0.18.3 | Paired change (points) |
| --- | ---: | ---: | ---: | ---: |
| Parakeet / en | 19 | 6.8571% | 6.8571% | +0.0000 |
| Parakeet / nl | 15 | 24.7370% | 24.7370% | +0.0000 |
| Nemotron / en | 19 | 11.1407% | 11.1407% | +0.0000 |
| Nemotron / nl | 15 | 25.3353% | 25.3353% | +0.0000 |
| Whisper / en | 19 | 26.4523% | 26.4523% | +0.0000 |
| Whisper / nl | 15 | 26.3243% | 26.3243% | +0.0000 |

The changed historical Parakeet/Nemotron/Whisper cells also occur on 0.18.0 today. They are not caused by the SDK bump on these fixed inputs. Their historical cause was not investigated. The unchanged Apple paths were not part of this focused control. The checked-in baseline stays byte-for-byte unchanged; no tolerance or coverage was relaxed.

## CTC and eight vocabulary cases

The approved CTC repository (~106 MB, revision `accdafd8cf8a2ff1cabe3c11e54416b405d409aa`) was downloaded into an isolated temporary directory. Both SDKs loaded exactly these files. Network access and writes to the real EchoNode/FluidAudio cache roots were denied during inference. SDK offline mode was also enabled. The real incomplete cache was never repaired or used for CTC inference.

0.18.0 returned **zero nonblank argmax frames in all eight cases** on this M4/macOS 27.0.1; 0.18.3 returned nonblank frames in every case, verifying #1079 with complete models. This establishes broken acoustic CTC output on 0.18.0, not that its entire rescoring pipeline does nothing: its bias/string-matching path still changed seven transcripts despite the all-blank evidence.

0.18.0 streaming vocabulary configuration failed for every case because it read the absent default-cache tokenizer. Its explicit-path post-hoc fallback ran. On 0.18.3 configuration succeeded for every case using the tokenizer next to the loaded CTC models, verifying #1126. The normal successful path no longer needs the post-hoc tokenizer workaround. **Keep the fallback in this PR** as error recovery; removal is a separate change.

| Case | 0.18.0 nonblank/total | 0.18.3 nonblank/total | Final WER 0.18.0 | Final WER 0.18.3 |
| --- | ---: | ---: | ---: | ---: |
| en-jargon-1 | 0/81 | 47/81 | 5.5556% | 0.0000% |
| en-jargon-2 | 0/68 | 40/68 | 15.3846% | 15.3846% |
| en-jargon-3 | 0/78 | 44/78 | 0.0000% | 0.0000% |
| nl-jargon-1 | 0/83 | 21/83 | 0.0000% | 0.0000% |
| nl-jargon-2 | 0/70 | 27/70 | 7.1429% | 7.1429% |
| de-jargon-1 | 0/82 | 32/82 | 0.0000% | 0.0000% |
| fr-jargon-1 | 0/75 | 13/75 | 18.7500% | 18.7500% |
| es-jargon-1 | 0/91 | 33/91 | 47.0588% | 47.0588% |

Final text is unchanged in six cases. `en-jargon-1` improves by preserving the possessive in "EchoNode's" (WER 5.5556% → 0%). `en-jargon-2` restores the final period (normalized WER unchanged). No case regresses. Nemotron/Nemetron and the French/Spanish errors remain; eight synthetic cases do not establish broad vocabulary accuracy. The app's 0.70 similarity floor and disabled spotter rescue were preserved. In the harness log, 0.18.3's `raw` field is already streaming-rescored; its `changed=false` only means no additional post-hoc pass, not that streaming boosting did nothing. Vocabulary WER above uses the canonical corpus references and the harness's punctuation/case-insensitive word edit-distance normalization.

<details><summary>Final vocabulary text (all eight cases)</summary>

- **en-jargon-1** — 0.18.0: I'm testing whether EchoNode FluidAudio engine can run inside a Kubernetes cluster using CoreML for inference.

  0.18.3: I'm testing whether EchoNode's FluidAudio engine can run inside a Kubernetes cluster using CoreML for inference.
- **en-jargon-2** — 0.18.0: The NVIDIA Nemetron model uses a TDT decoder architecture similar to Parakeet

  0.18.3: The NVIDIA Nemetron model uses a TDT decoder architecture similar to Parakeet.
- **en-jargon-3** — both: Can you check if the WhisperKit Large V3 turbo checkpoint supports metal acceleration on Apple Silicon?
- **nl-jargon-1** — both: Ik test of de FluidAudio engine van EchoNode kan draaien in een Kubernetes cluster met CoreML voor inferentie.
- **nl-jargon-2** — both: Het nemotro model van Nvidia gebruikt een TDT-decoder, vergelijkbaar met die van Parakeet.
- **de-jargon-1** — both: Ich teste, ob die FluidAudio Engine von EchoNode in einem Kubernetes Cluster mit CoreML laufen kann.
- **fr-jargon-1** — both: Je teste si le moteur FluidAudio des show notes peut fonctionner dans un cluster Kubernetes avec CoreML.
- **es-jargon-1** — both: Estoy probando CL motor FluidAudio de EchoNode pure de Ecutarse en un cluster de Kubernetes Concor ML.

</details>

## Real CTC cache: code-only finding

The real cache's missing `coremldata.bin` / tokenizer is a separate finding from the macOS CTC inference bug. No app was launched and that cache was not repaired or changed.

`VocabularyBoostingModel.downloadAndLoad()` calls `CtcModels.downloadAndLoad(to: modelDirectory)` and then `CtcTokenizer.load(from: modelDirectory)`. `runPrepare()` only sets `loaded` / `.ready` after the whole operation succeeds. Failure is logged and shown as `.failed` in the Vocabulary pane. Startup (when boosting is enabled), the enable toggle and pane `.task` call `prepare()`. Thus the observed incomplete cache does **not** silently become a ready model that boosts nothing. In 0.18.3, `ModelHub.loadModelsOnce` calls `ModelCache.incompleteFiles` and downloads missing/incomplete bundles; it also validates compiled layout before loading. The absent mel `coremldata.bin` triggers repair on a normal online prepare. If repair fails, dictation continues without boosting and the Vocabulary pane reports failure.

There is a narrower repair gap: FluidAudio's CTC `requiredModels` contains only the mel and encoder bundles, not `tokenizer.json` / `vocab.json`. If both bundles are complete but only a sidecar is missing, the SDK can skip downloading; the app detects the tokenizer load error and reports failure, but retry can repeat it. A separate fix should validate both sidecars before declaring the cache complete, fetch missing/invalid sidecars into staging from the model's intended revision, then atomically install and reload them. Keep the existing all-or-nothing `Loaded` publication, failure UI, cancellation and concurrent-prepare deduplication. Do not implement that repair in this SDK PR.

## Resource discipline and limits

The resource guard waited in five-minute background intervals until ≥3 GiB free and the shared lock were available, and rechecked before heavy phases. Builds/series held the shared lock and released it between phases. Each Swift package build output was deleted after its executable/resource bundle was retained; there was no parallel DerivedData. The isolated CTC download, cloned model files, temporary package, both executables and their resource bundles have all been deleted. No installed app launch, TCC change, real defaults/store/recovery/enrollment mutation, merge or tag. Physical microphone and real Meeting Notes checks remain owner-run.
