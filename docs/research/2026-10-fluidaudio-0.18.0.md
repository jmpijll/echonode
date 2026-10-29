# FluidAudio 0.18.0 integration verification

2026-10-29. Apple M4, 16 GB RAM, macOS 27.0.1, Xcode 27.2. EchoNode and the validation harness move from exact FluidAudio 0.17.7 to 0.18.0. argmax-oss-swift stays at 1.1.1 and KeyboardShortcuts at 3.1.0. The experimental Nemotron model stays unchanged; its replacement is issue #83.

Both manifests explicitly enable only the `Diarizer` trait, preserving voice lock and Meeting Notes after upstream made the subsystem optional. Pin-checker self-test fixtures follow the new version and trait. No engine adapter edits or new model files were needed. `Tools/ModelWatch` and `Tools/MeetingSpike` are untouched.

## Local gates

- `make generate`, `make build`, `make test`, `make lint` passed in that order. Tests: 1,296 in 141 suites. Strict lint: zero violations; SwiftFormat: 0/427 files require formatting. Pin checker: 13 rejected mutations, a clean copy and four generated-project cases passed.
- `make validate` passed against the original checked-in baseline: 30/30 cells compared, 58/58 canonical items succeeded, 348 recognitions, zero errors.
- On the identical 58-item subset of today's 0.17.7 full report, all 348 per-item WER values and all 30 aggregate means are unchanged. All three FluidAudio engines have byte-identical transcript text. Apple Speech changed one French jargon transcript's wording without changing its WER.

Four gate means exceed the checked-in baseline, within the existing tolerance. The cause is corpus composition: the baseline holds full-bench clean means, including `corpusV2Extra`, while regression uses only the canonical corpus. English has 19 gate items versus 22 full-bench clean items; Dutch has 15 versus 21. For all four cells below, today's 0.17.7 full-bench mean equals the baseline exactly, and its same-item gate subset equals 0.18.0 exactly. These are not SDK regressions:

| Gate cell | Checked-in baseline | 0.17.7 same items | 0.18.0 |
| --- | ---: | ---: | ---: |
| Nemotron en clean | 25.70% | 29.02% | 29.02% |
| Nemotron nl clean | 26.86% | 30.99% | 30.99% |
| Parakeet nl clean | 23.49% | 24.74% | 24.74% |
| Whisper nl clean | 22.58% | 26.32% | 26.32% |

No gate tolerance or manifest changed. The before report already contains the same-item transcripts, so an extra scratch checkout was unnecessary for this comparison.

## Full benchmark

`swift run -c release ValidationHarness bench --no-sensevoice` completed after `make validate`, with 448 audio items, all 2,688 expected engine/item identities, 210 aggregate cells and zero errors. The FLEURS corpus was linked from the main checkout rather than copied or downloaded again. Before report: `2026-10-29T00:20:20Z`, FluidAudio 0.17.7. After report: `2026-10-29T13:04:42Z`, FluidAudio 0.18.0.

FLEURS uses the same 60 clips per language. Clean means use the full synthetic clean profile, including difficult short, jargon, number and long-form cases: 22 English, 21 Dutch and eight each for German, French and Spanish. Values below are unweighted per-item mean WER, not pooled word counts.

| Engine | Language | FLEURS 0.17.7 | FLEURS 0.18.0 | Clean 0.17.7 | Clean 0.18.0 |
| --- | --- | ---: | ---: | ---: | ---: |
| Parakeet | en | 4.67% | 4.67% | 8.94% | 8.94% |
| Parakeet | nl | 7.70% | 7.70% | 23.49% | 23.49% |
| Parakeet | de | 4.99% | 4.99% | 21.88% | 21.88% |
| Parakeet | fr | 8.97% | 8.97% | 8.47% | 8.47% |
| Parakeet | es | 6.59% | 6.59% | 45.94% | 45.94% |
| Parakeet Ultra | en | 4.76% | 4.76% | 8.50% | 8.50% |
| Parakeet Ultra | nl | 6.77% | 6.77% | 20.23% | 20.23% |
| Parakeet Ultra | de | 4.73% | 4.73% | 21.88% | 21.88% |
| Parakeet Ultra | fr | 7.55% | 7.55% | 7.64% | 7.64% |
| Parakeet Ultra | es | 4.17% | 4.17% | 55.48% | 55.48% |
| Nemotron | en | 8.88% | 8.88% | 25.70% | 25.70% |
| Nemotron | nl | 12.77% | 12.77% | 26.86% | 26.86% |
| Nemotron | de | 9.71% | 9.71% | 31.87% | 31.87% |
| Nemotron | fr | 13.02% | 13.02% | 38.07% | 38.07% |
| Nemotron | es | 6.38% | 6.38% | 78.98% | 78.98% |
| Whisper | en | 4.20% | 4.20% | 26.75% | 26.75% |
| Whisper | nl | 6.64% | 6.64% | 22.58% | 22.58% |
| Whisper | de | 5.12% | 5.12% | 36.25% | 36.25% |
| Whisper | fr | 7.63% | 7.63% | 35.82% | 35.82% |
| Whisper | es | 4.01% | 4.01% | 66.55% | 66.55% |
| Apple Speech | en | 11.56% | 11.48% | 17.34% | 17.34% |
| Apple Speech | nl | 16.78% | 16.88% | 21.83% | 22.43% |
| Apple Speech | de | 15.38% | 15.18% | 22.43% | 22.43% |
| Apple Speech | fr | 16.58% | 16.75% | 11.60% | 11.60% |
| Apple Speech | es | 8.01% | 8.01% | 46.46% | 46.46% |
| Apple Speech (Streaming) | en | 11.30% | 11.30% | 17.34% | 17.34% |
| Apple Speech (Streaming) | nl | 17.05% | 17.05% | 21.83% | 21.83% |
| Apple Speech (Streaming) | de | 15.39% | 15.39% | 23.21% | 23.21% |
| Apple Speech (Streaming) | fr | 16.71% | 16.71% | 11.60% | 11.60% |
| Apple Speech (Streaming) | es | 8.01% | 8.01% | 45.89% | 45.89% |

Every per-item WER value and all 105 aggregate cells for the three FluidAudio engine paths are unchanged. Parakeet and Nemotron transcripts are identical. Ultra has five whitespace-only changes: upstream #1054 removes `<unk>` before text construction, so the marker-free text bypasses EchoNode's marker filter and retains a doubled space. All five have identical word sequences. The existing `TextNormalizer` collapses this for dictation and file transcription; Meeting Notes splits on whitespace. No adapter edit was needed.

Whisper and Apple Speech Streaming also have unchanged per-item WER and means. Apple's batch path changed 24 transcripts, with 17 WER changes: 11 worse and six better, moving nine aggregate cells. Its unchanged `runAppleSpeech` wrapper calls Apple's `DictationTranscriber` / `SpeechAnalyzer`, not FluidAudio recognition. These changes are attributed to run-to-run variability in the unchanged Apple path, not to FluidAudio. The largest cell increase is Dutch HFP, 14.81% to 18.52%, from one jargon clip losing words; Dutch clean moves 21.83% to 22.43% from a numbers clip and a code-switch clip. FLEURS changes range from -0.20 to +0.17 percentage points. The table includes both improvements and regressions.

## Baseline and vocabulary timing

`baseline.json` was **not re-recorded** and remains byte-for-byte unchanged. No FluidAudio WER cell changed, so replacing it would record unrelated Apple batch variability. Gate coverage and tolerances are unchanged. A second `bench --write-baseline` run was not warranted.

The existing `m44` mode and parked `ambient-vocab` research mode exercise boosting, but neither records time for `rescoreWithVocabulary`. `EngineRun.elapsedSeconds` times the original recognizer call, not the post-hoc boost. The latency modes have no vocabulary timing option. No new timing tool was built, and no measured whole-dictation or boosting speedup is claimed. #1034's memory/CPU improvement is an upstream algorithm change, not a local end-to-end latency measurement.

## Limits and follow-up

- Nemotron's settled partial callbacks can defer live text while a blank span is unresolved, up to the 15-second span cap plus the current chunk and processing time. Final transcript quality is unchanged on this corpus.
- WER does not verify word-timing ground truth or diarization quality. Voice-lock extraction and offline diarizer defaults were not changed; real microphone and meeting smoke tests remain owner-run checks.
- Another agent was running Foundation Models latency benchmarks on this Mac. These runs compare accuracy, not wall-clock performance. Regression and full bench ran sequentially.
- Both GitHub workflows remain paused. Local gates are the verification for this PR; no tag, release or merge was performed.

## Upstream audit

Reviewed all 47 commits from `git log v0.17.7..v0.18.0` in a filtered clone, the [release notes](https://github.com/FluidInference/FluidAudio/releases/tag/v0.18.0), and the diffs against EchoNode's `import FluidAudio` call sites. Resolved revision: `e15287985625dbf544a343df679436789ffb03fb`.

| Area | Relevant upstream changes | EchoNode impact |
| --- | --- | --- |
| Parakeet / Ultra | [#975](https://github.com/FluidInference/FluidAudio/pull/975) realigns matched seam-token timestamps and durations to the window with better context, enabled by default. Config adaptation preserves seam flags. [#1019](https://github.com/FluidInference/FluidAudio/pull/1019) discovers multifunction encoder ladders, adds pause-cut windows when a ladder exists, parallelizes gap-repair probes, maps supported WAVs in place, and adds optional window progress. [#1020](https://github.com/FluidInference/FluidAudio/pull/1020) plans decoded windows and progress counts together. [#1032](https://github.com/FluidInference/FluidAudio/pull/1032) disables the word-boundary splice guard for Japanese TDT only. [#1054](https://github.com/FluidInference/FluidAudio/pull/1054) adds Bark variants and strips `<unk>` from TDT text and aligned timing arrays. | Existing `AsrManager` / `AsrModels` calls remain source-compatible. Seam changes can affect long-file text, vocabulary timing windows and meeting speaker assignment. Existing Parakeet/Ultra files need no replacement; the ladder primarily targets Phonon-2, which EchoNode does not ship. WAV mapping and window callbacks are not consumed by the app's sample-array path. Keep EchoNode's defensive Ultra unknown-token filter. Japanese TDT and new Bark variants remain unused. |
| Nemotron multilingual | [#994](https://github.com/FluidInference/FluidAudio/pull/994) publishes only rescue-settled cumulative text, suppresses callbacks during trial decodes, and flushes at finish. [#1005](https://github.com/FluidInference/FluidAudio/pull/1005) suppresses unchanged callbacks and resets the delivered-text state between sessions. | The existing partial callback benefits directly. An unresolved blank span can delay later text up to the 15-second span cap plus the current chunk and processing time. Polling/final accumulation remains separate. No API, 1120 ms tier, model-path or 350 ms primer change. |
| Vocabulary | [#1003](https://github.com/FluidInference/FluidAudio/pull/1003) explicitly zeroes the CTC input padding. [#993](https://github.com/FluidInference/FluidAudio/pull/993) caches normalized term/alias forms and request word normalization, and exposes `hasCTCRescoringCandidates`. [#1034](https://github.com/FluidInference/FluidAudio/pull/1034) replaces full keyword DP history tables with rolling rows and terminal states, reducing retained scoring storage from O(T×N) to O(T+N) while preserving scores and tie-breaking. [#929](https://github.com/FluidInference/FluidAudio/pull/929) makes replacement decisions Codable and adds optional replacement metadata to public ASR results. | Existing `CtcKeywordSpotter`, `VocabularyRescorer` and `CustomVocabularyContext` calls compile unchanged. The app automatically gets padding, DP and normalization changes. The new candidate preflight is not adopted in this pin-only integration. Keep the 0.70 similarity floor, disabled spotter rescue and post-hoc flow. Replacement metadata is unused because EchoNode owns its post-hoc pass. |
| Diarizer / voice lock | [#992](https://github.com/FluidInference/FluidAudio/pull/992) adds opt-in per-chunk embeddings to `DiarizerManager`, default off. [#1014](https://github.com/FluidInference/FluidAudio/pull/1014) makes offline segmentation batch size configurable, retaining 32 by default. [#1018](https://github.com/FluidInference/FluidAudio/pull/1018) adds clean per-speaker enrollment aggregation. [#1015](https://github.com/FluidInference/FluidAudio/pull/1015) adds `OfflineDiarizerManager.embedSpans` and an isolated embedder. | Voice lock still uses `extractSpeakerEmbedding`; Meeting Notes still uses `process` with `.default`. These additions are not adopted and existing settings remain unchanged. Both managers now require the `Diarizer` trait. |
| Models / downloads | [#1047](https://github.com/FluidInference/FluidAudio/pull/1047) restricts Kokoro's root metadata sweep. [#1025](https://github.com/FluidInference/FluidAudio/pull/1025) honors custom G2P/lexicon directories for TTS. [#1071](https://github.com/FluidInference/FluidAudio/pull/1071), [#1069](https://github.com/FluidInference/FluidAudio/pull/1069), [#1070](https://github.com/FluidInference/FluidAudio/pull/1070), and #1054 add model repositories and required-file sets. | Existing ASR, CTC, VAD and diarizer repository names and download paths are unchanged. No new model files are required for this bump. Nemotron Unified remains issue #83, a separate PR. Cohere/Canary/TTS model and download changes do not affect shipped engines. |
| Package traits | [#1001](https://github.com/FluidInference/FluidAudio/pull/1001) makes TTS and diarization opt-out traits in the Swift 6.2 manifest. [#1026](https://github.com/FluidInference/FluidAudio/pull/1026) adds tvOS support and availability guards. | Replace `traits: []` with explicit `Diarizer` in both manifests. TTS and NemoTextProcessing remain disabled. Update pin-checker mutation fixtures and generated-project expectations accordingly. tvOS changes have no macOS effect. |

Shared helpers also changed with these features: #1001 makes ANE allocation/bounds failures throw `ANEMemoryUtils.ANEMemoryError` instead of `DiarizerError`. EchoNode catches these generically, so no error matching needs updating. #1069 adds optional mel window/filterbank overrides, retaining existing defaults, and physical-footprint reporting helpers, which EchoNode does not consume.
