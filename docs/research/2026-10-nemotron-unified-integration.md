# Nemotron Unified integration checks

2026-10-29. Issue #83. Apple M4, 16 GB, macOS 27.0.1, Xcode 27.2, FluidAudio 0.18.0.
The experimental engine keeps the name Nemotron and uses int8 Unified 0.6B at 70_7_7, a
1.12-second streaming context. No installed app, real defaults, history, recovery spool,
voice enrollment or real model cache was changed by these checks.

## Method

The FLEURS manifest contains the standing 60 clips each in en, nl, de, fr and es, 300 clips
and 3,323 seconds total. The worktree symlinks the main checkout's `.corpus`; nothing was
refetched. ModelWatch feeds 160 ms buffers without real-time sleeps and uses the harness's
punctuation-insensitive, case-insensitive WER, with no number normalization. Scores below
are mean per-clip WER, not corpus WER. The old full report's 300 item identities match this
manifest. Its FluidAudio scores were verified unchanged at 0.18.0 in
[the SDK audit](2026-10-fluidaudio-0.18.0.md). New app/harness runs use shared loader,
configuration and feeding code, rather than a separate offline Unified recognizer.

Only the int8 70_7_7 streaming encoder, decoder, joint and vocabulary were downloaded,
621,227,189 bytes. Models live in the worktree's disposable `.measurements/Models`.
All streaming probes and DEBUG app replays deny network access. Heavy jobs run serially;
every timing process starts only after a 1-minute load below 3.0. This is a shared machine,
so startup eligibility does not establish an uncontended run. Raw load readings are retained.
The manifest JSON's SHA-256 is `492f270cf6425e06242d60a13839d83dd1a2153c3946f434eedf5cd22928a1c4`.

The before DEBUG app was built at `263e66609595196a8db7b454192a934fea3f2437` with FluidAudio
0.18.0, before changing the engine. `scripts/measure-pipeline.sh` clones cached Models,
uses a throwaway bundle ID, isolated defaults and an in-memory insertion platform, and
runs five fresh processes, each with one first pipeline and five warm pipelines. Both
versions replay `en_us_0000.wav`, 10.56 seconds, with polish off and on. Engine-stage times
include draining queued audio. They do not measure a physical microphone or AX delivery.

## Backend behavior

- Language prompts are immutable in the SDK. The app retains one manager and loads a
  candidate for a changed prompt before cleaning up the previous manager. Both use the
  same downloaded files. Auto, Belarusian, Bosnian and Serbian select `.auto`.
- Publication is generation-fenced. A cancelled, failed or superseded load never migrates
  the old folder. A complete cache goes directly to `loadModels(from:)` before any network
  call, without SDK purge-and-retry. Preparation can be retried after cancellation.
- Only after accepted publication does automatic migration unlink the exact
  `Nemotron-3.5-ASR-Streaming-Multilingual-0.6b-CoreML` sibling. The SDK's differently named
  `nemotron-multilingual` folder is preserved, as required by the exact-folder rule.
  Remove Download deletes the new `nemotron-labs-unified-asr/coreml` directory, including
  an interrupted download, and ignores stale persisted paths. It does not delete a legacy
  fallback before the replacement has loaded. Unload releases managers and keeps files.
- Unified exposes no detected-language ID. The existing confidence-gated text detector
  supplies polish's language signal; the requested prompt is never reported as detection.
- Joint `token_prob` supplies real token probabilities. `consumeTokenTimings` retains the
  audio clock, subtracting the Auto primer, for vocabulary fallback, confidence highlighting and Meeting Notes word
  alignment. History's explicit Nemotron exclusion is removed. The 0.7 uncertainty
  threshold is inherited, not calibrated anew for this model.
- `configureVocabularyBoosting` receives the app's existing CTC models and pre-tokenized
  terms with the existing similarity floor and disabled spotter rescue. FluidAudio's
  `VocabularyBoostingSession` still loads a tokenizer from its hardcoded default CTC
  cache, even for pre-tokenized terms. On an EchoNode-only cache that throws. The app
  retains its working explicit-path post-hoc rescorer for that case, without copying or
  downloading another cache. A successful streaming configuration marks the transcript
  to prevent double rescoring. A later session rebuilds the manager to clear sticky SDK
  boosting state. This SDK path limitation is still open.

## Accuracy and Auto policy

Percent mean per-clip WER, 60 real-speech clips per language. Every run completed with zero
recognition errors. An empty transcript still counts as WER, not as a skipped item.

| Backend and prompt | en | nl | de | fr | es | mean |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| 3.5, explicit | 8.88 | 12.77 | 9.71 | 13.02 | 6.38 | 10.15 |
| 3.5, Auto + 350 ms | 8.67 | 12.35 | 10.12 | 12.90 | 6.58 | 10.12 |
| Unified, explicit, no primer | 5.25 | 8.73 | 5.75 | 9.29 | 5.30 | 6.86 |
| Unified, Auto + 350 ms, before #87 | 6.56 | 7.94 | 5.60 | 12.54 | 7.39 | 8.00 |

All five explicit-language cells round to the original audition's published one-decimal
values. Averaging those rounded cells would give a 6.8% headline; the unrounded per-clip
mean here is 6.86%, which is what this report uses.

The explicit prompts reduce mean WER by 32.4% relative to the old explicit prompts. Auto
improves by 20.9% overall, but Spanish regresses from 6.58% to 7.39%; French barely improves.
One French clip, `fr_fr_0213`, is empty in Unified Auto, with or without the primer; the old
Auto and the new explicit French prompt transcribe it. All other Auto text was identified
as the reference language by the existing text detector. This is a real Auto limitation,
not a capture or queued-audio failure. Explicit prompting is better on average, with
exceptions such as Dutch Auto with the primer in this sample.

The engine description and Language picker recommend an explicit language. The three
unsupported explicit prompts get their own explanation instead of claiming the model was
language-locked. Auto still uses `.auto` for live text; there is no system-language override.

The subsequent [#87 Auto study](2026-10-nemotron-auto-lock.md) measured the proposed early
language lock. Immediate handoff reached 7.11% but rewrote 160 clips; a prefix-preserving
handoff stayed stable but scored 7.50%. The implemented policy keeps Auto live text and uses
an explicit English, French or Spanish final replay only after confident evidence within
six seconds. It scores 7.11%, with no language worse on the same 300 clips, zero live
rewrites and unchanged paired warm-stream release latency, at the cost of extra decoding.
The empty French clip still has no text signal to lock from. Fixed-prompt controls confirm
that failure, and no unreliable history prior is substituted. Vocabulary sessions and
explicit selections retain their previous path. See that report for the expanded Auto
regression column, latency boundaries and the short synthetic audit.

## Primer and output workarounds

| Unified probe | en | nl | de | fr | es | mean |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Explicit, no primer | 5.25 | 8.73 | 5.75 | 9.29 | 5.30 | 6.86 |
| Explicit, 350 ms | 5.59 | 7.81 | 5.16 | 10.41 | 4.94 | 6.78 |
| Auto, no primer | 5.28 | 9.50 | 6.32 | 12.81 | 8.07 | 8.40 |
| Auto, 350 ms | 6.56 | 7.94 | 5.60 | 12.54 | 7.39 | 8.00 |

Explicit prompts retain the reference's first word in 279/300 clips without the primer,
versus 277/300 with it. First-three-word retention is 246/300 either way; padding repairs
eight prefixes and breaks eight others. The small 0.08-point overall WER difference has
mixed language effects, so explicit prompts drop the old opening-word workaround.

Auto is different: the primer reduces mean WER from 8.40% to 8.00%, and first-three-word
retention rises from 239/300 to 246/300. It improves four language cells and worsens English.
The app therefore retains the 350 ms primer for Auto only. Returned timings subtract 0.35 s
and clamp padding-only times at zero, so CTC fallback and speaker attribution use the
recording's clock. Behavior tests cover that rebasing and preserve token confidence.

Across the four 300-clip Unified runs there are no prefix rewrites and no leaked angle-
bracket tokens. The vocabulary contains no language-tag tokens. The generic
`NemotronArtifactFilter` is deleted; ordinary dictated angle-bracket text is not blanket-
removed. All explicit clips produce live partials, 5–40 callbacks without the primer.
The empty French Auto clip produces none. The unprimed explicit run has 17,082 token timings,
1,144 below 0.7, with minimum probability 0.235. SDK source confirms these are joint softmax
probabilities, not a constant. History and insertion-time uncertainty use them.

Explicit finalization after the last buffer is 0.06 s median and 0.09 s p90 in this run;
shipped Auto with the primer is 0.06 s median and 0.10 s p90. The slowest buffer over the
four probes is 0.344 s, below the 0.56-second chunk cadence. These are current shared-machine
measurements, not the original audition's 0.03-second result. The engine keeps up with the
measured audio, but this does not establish physical microphone or insertion latency.

## Reproduce

From `Tools/ValidationHarness`, run `ValidationHarness export-manifest` and retain only
`source == "fleurs"`. From the repository root, build ModelWatch and run:

```sh
Tools/ModelWatch/.build/release/ModelWatch fleurs-manifest.json stream-70_7_7 /scratch/Models
Tools/ModelWatch/.build/release/ModelWatch fleurs-manifest.json stream-70_7_7 /scratch/Models --auto
Tools/ModelWatch/.build/release/ModelWatch fleurs-manifest.json stream-70_7_7 /scratch/Models --primer
Tools/ModelWatch/.build/release/ModelWatch fleurs-manifest.json stream-70_7_7 /scratch/Models --auto --primer
Tools/ModelWatch/.build/release/ModelWatch fleurs-manifest.json stream-70_7_7 /scratch/Models --switch-test
Tools/ModelWatch/.build/release/ModelWatch fleurs-manifest.json legacy /scratch/Models --auto
```

Use cached files and `sandbox-exec` with `(deny network*)` for the offline checks. The
`--switch-test` repeats one clip per language three times using the app's candidate-before-
cleanup order. `--primer` adds the old 350 ms silence; the app retains it for Auto only. Reports have
separate suffixes so the comparisons do not overwrite each other.

## Language-switch policy

The app rebuilds one manager for a changed prompt rather than retaining a manager for
every language. A 15-clip test repeated en → nl → de → fr → es three times. The initial
cold load took 21.078 s; the 14 subsequent prompt changes had a 0.114 s median, with
0.112–0.121 s range. The app loads the new candidate while the previous manager is still
resident, then cleans up the previous one. An earlier probe that released the previous
manager first observed a second 21-second compilation stall after four language changes.
The candidate-before-cleanup policy avoids that gap in this test and retains only one
manager between sessions. Cold Core ML compilation can still take about 21 seconds;
#78's queued capture and cancellation behavior is retained for that case.

## DEBUG app-path latency

Seconds, medians. Each cell has five fresh-process first calls or 25 warm calls, replaying
the same 10.56-second English clip. The engine interval starts at streaming finish and
includes draining audio queued as fast as possible; session/prompt setup happens before
that interval. Polish is a separate stage.

| Polish | old engine first, n=5 | Unified first, n=5 | old engine warm, n=25 | Unified warm, n=25 |
| --- | ---: | ---: | ---: | ---: |
| Off | 0.533 | 1.682 | 0.505 | 1.660 |
| On | 0.527 | 1.683 | 0.507 | 1.661 |

Unified is slower at draining an entire queued recording in this DEBUG build. This is
not a throughput speedup. Streaming buffers still complete faster than their chunk
cadence in ModelWatch, and finalization remains about 0.06 s after the last buffer. Real
speech normally feeds during recording instead of enqueueing the complete file at once.
The direct streaming and DEBUG replay numbers measure different boundaries and must not
be substituted for each other.

Selected-engine preparation medians are 0.237 → 0.162 s with polish off and 0.242 → 0.184 s
with polish on. These medians hide cold compilation: the old maxima are 23.996 and
22.907 s; the new maxima are 21.426 and 19.227 s. No model cache was purged to manufacture
a cold result. Every process began below 3.0 one-minute load; some end readings exceeded
3.0 on this shared machine. Five processes per phase do not characterize every cold start.

The after replay was launched with process-scoped `-AppleLanguages "(nl)"`. Its emitted
engine summary, explicit-language advice and unsupported-language advice resolve to the
new Dutch catalog values. This verifies runtime localization rather than inspecting the
catalog alone. No Settings control label was added or renamed, so the existing Language
search-index entry and anchor stay applicable.

## Vocabulary check

`ValidationHarness nemotron-vocabulary` exercised all eight standing multilingual jargon
cases with the cached CTC 110M model and current Unified token timings. Streaming
configuration failed in all eight at FluidAudio's unrelated default tokenizer lookup.
The explicit-path fallback completed all eight and corrected vocabulary in seven; the
remaining case stayed unchanged. A fresh-process repeat with networking denied produced
the same results. For example, German `Fluid Audio` and `EchoNote` became the saved terms
`FluidAudio` and `EchoNode`, without replacing unrelated words in that sentence.

The original CTC cache copy was incomplete, missing its MelSpectrogram and tokenizer
files. An initial denied-network check failed, and SDK recovery purged only that disposable
copy. The CTC package, about 100 MB, was then fetched into the worktree; the real app cache
was neither repaired nor removed. The successful offline repeat used that complete copy.
This is separate from Unified's four required downloads. No assertion is made that
`configureVocabularyBoosting` itself works with EchoNode's cache layout in FluidAudio
0.18.0; the tested fallback is what keeps vocabulary usable today.

## Full benchmark, baseline and gates

The full `bench --no-sensevoice` completed 448 items / 2,688 recognitions with zero errors,
using isolated cached models with network denied. Its Nemotron FLEURS scores exactly
match the standalone explicit-language probe. No angle-bracket tokens appear in any of
the 448 Nemotron transcripts. Pooled very-short-utterance WER improves from 89.29% to
53.57%; this remains a hard category even after the improvement.

Only the 35 `Nemotron|language|profile` aggregates were merged into `baseline.json` from
that full run. Eighteen values changed; the other 145 engine cells, their formatting and
the schema remain untouched. This follows the Parakeet Ultra selective-column precedent,
without running `--write-baseline` over unrelated engines. The regression gate then passes
30/30 cells, 58/58 canonical items and 348 results, with zero recognition errors. Its
Whisper load waited several minutes for an ANE compiler reply, confirmed by a read-only
process sample, and completed without a retry or cache reset.

App behavior tests cover all picker mappings, Auto timing rebasing, interrupted downloads,
exact legacy cleanup and symlink safety, retry after failure, language-manager reuse and
cancel/retry/unload publication fencing with held fake backends. The existing #78 queued-
audio and shared-session tests also pass. No tests load models, require TCC, or use app
startup. Harness offline tests pass, 22 gate tests plus 16 core tests. Physical microphone,
VoiceOver and actual AX/paste delivery remain the owner's checks.

Final pre-push `make generate`, `make build`, `make test`, `make lint` pass in that order:
1,298 tests in 141 suites, zero SwiftLint violations, 0/430 files requiring SwiftFormat.
GitHub Actions remain paused. The separate local regression gate above is the only
model-quality gate; no CI model downloads or permission grants are involved.
