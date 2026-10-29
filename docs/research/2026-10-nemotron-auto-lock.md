# Nemotron Auto language-lock experiments

2026-10-29. Issue #87. Apple M4, 16 GB, macOS 27.0.1, FluidAudio 0.18.0.
Decision: use Auto live text with an explicit final replay. It passes the measured
accuracy, stability and warm-stream release-latency bar. Local app verification
and the expanded regression gate are recorded at the end of this report.

## Reference runs

The same standing 300 FLEURS clips, 60 each in English, Dutch, German, French and
Spanish, were exported with `ValidationHarness export-manifest`. The worktree
symlinks the main checkout's `.corpus`. No audio was refetched. Both reference runs
reproduce the earlier integration results exactly, with zero recognition errors.
Empty transcripts remain in WER. ModelWatch now compiles the harness's WER source
directly rather than keeping a copy of its normalizer.

Percent mean per-clip WER:

| Policy | en | nl | de | fr | es | mean |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Auto, 350 ms primer | 6.56 | 7.94 | 5.60 | 12.54 | 7.39 | 8.00 |
| Explicit, no primer | 5.25 | 8.73 | 5.75 | 9.29 | 5.30 | 6.86 |
| Selective lock, immediate handoff | 6.06 | 7.94 | 5.60 | 10.45 | 5.52 | 7.11 |
| Selective lock, prefix-preserving handoff | 6.40 | 7.94 | 5.60 | 11.34 | 6.22 | 7.50 |
| Auto live text, explicit final replay | 6.06 | 7.94 | 5.60 | 10.45 | 5.52 | 7.11 |

The Auto reference emitted 4,491 partial callbacks with zero prefix rewrites,
including its final update. Its median first partial arrived at 2.53 seconds of
audio. ModelWatch feeds 160 ms buffers without sleeps for accuracy runs. These
audio-clock observations do not measure physical microphone latency.

## Early detection and immediate handoff

At five words and confidence at least 0.9, the app's unmodified
`TranscriptLanguageDetector` correctly identified all 299 non-empty Auto clips.
The median first qualifying partial arrived at 3.65 seconds of audio. The empty
French clip supplied no language evidence. Three words at 0.9 included a Catalan
hypothesis for one Spanish clip; five words avoids that ambiguous opening in this
sample. These are exploratory observations on the same evaluation corpus, not
an independent language-identification validation set.

The first causal policy locks only English, French and Spanish. The earlier
reference measurements already show that unprimed explicit decoding helps those
languages but worsens Dutch and German. Detection must qualify within six seconds,
which bounds replay storage to 96,000 floats, about 384 KB. Short, late or uncertain
evidence keeps Auto. A paired-output screen predicted 7.1120% mean WER; actual
load-and-replay produced exactly that value. It locked 177 clips, with no wrong
prompt choices. The median lock was at 3.68 seconds with the app's primer feeder.

Immediate handoff fails the live-text bar. It rewrote 160/300 clips, removing
1,249 displayed characters in total, 7.81 per rewrite on average and up to 50 in
one update. Replay starts with a different prompt and audio clock, so replacing
Auto's current text can retract words even when the final transcript improves.
This policy is rejected.

All runs hold `/tmp/echonode-heavy-bench.lock` and start only below 3.0 one-minute
load. Network access is denied. The previous disposable Unified cache could not
be located, so only the required 70_7_7 files were fetched into this worktree's
scratch directory. Existing app caches were not changed. The immediate-handoff
run started at load 2.69 but overlapped the tail of a test build and a large system
load spike. Its timings are excluded from the latency decision. Accuracy and
rewrite counts match the paired traces; clean paced playback is still required.

## Empty French clip and history prior

`fr_fr_0213` supplies 4.92 seconds of audio. Auto emits zero partial callbacks and
an empty final transcript, WER 100%. Explicit French returns a non-empty transcript
at WER 30%. A text detector cannot lock from evidence that was never emitted.
The SDK feeds Auto prompt ID 127 and French prompt ID 8 to the same encoder; this
is prompt-dependent decoding behavior rather than missing queued audio.

The existing language-suggestion history is not a recent-language history. It
records timestamps when an offer was shown, for cooldown, and Auto dictations
are excluded from offers. It cannot provide a trustworthy last-spoken-language
prior without a new signal and policy. Synthetic fixed-prior controls are part
of the experiment; they must not be described as real user-history results.

## Stable alternatives

Prefix-preserving handoff keeps Auto until the candidate extends the text already
displayed. It selected the same 177 prompts and handed off 147 clips, with zero
rewrites, but mean WER was 7.5000%. Keeping Auto wherever an early prefix disagrees
also keeps some of the errors the explicit prompt would repair. This policy fails
the accuracy bar.

The other candidate leaves Auto as the sole live-text source throughout recording
and uses explicit decoding only for the final result. The existing controller
hides live text at release, before waiting for finalization. This candidate compiles
the same session helper as the proposed app and harness paths. It reproduces the
immediate-handoff quality exactly, 7.1120%, with no language worse than Auto and
zero live prefix rewrites across all 300 clips.

| Policy | Clips with live rewrites | Rewrite updates | Retracted characters | Largest retraction |
| --- | ---: | ---: | ---: | ---: |
| Auto reference | 0 | 0 | 0 | 0 |
| Immediate handoff | 160 | 160 | 1,249 | 50 |
| Prefix-preserving handoff | 0 | 0 | 0 | 0 |
| Auto live text, explicit final replay | 0 | 0 | 0 | 0 |

The final-replay candidate changes a prefix of the final result in 105/300 clips,
after live text has been hidden. Those final replacements are reported separately
from in-recording changes, rather than being counted as stable live handoffs.

There is a throughput cost. Feeding the corpus as fast as possible took 329.8 s
with the shared final-replay helper versus 226.6 s for Auto, including loading,
about 46% more total decode time. Median per-clip time was 0.998 s versus 0.622 s.
The additional decoder runs only for qualifying English, French or Spanish
sessions, but it continues for the rest of those sessions. Queued or file-based
Auto decoding therefore does more work too. This is an accuracy improvement,
not a throughput speedup.

## Paced release latency

Thirty paired clips, six per language and 349 seconds of speech, were fed at their
real 160 ms arrival cadence. Both runs began below 3.0 load with no build overlap.
The models were loaded before the capture clock began. Release delay includes any
append/replay work still queued at the audio end, finalization and candidate cleanup.
This is warm file playback, not physical microphone or AX delivery timing.

| Metric | Auto before | Final replay after |
| --- | ---: | ---: |
| Median final text after release | 58.7 ms | 57.3 ms |
| Median first visible partial | 2.589 s | 2.612 s |
| p90 gap between visible partial updates | 651.8 ms | 652.5 ms |
| Live prefix rewrites | 0 | 0 |

The 1.4 ms difference in release medians is noise, not a speedup claim. It is well
inside the allowed 0.1-second increase. The 23 ms first-partial difference includes
the probes' 30 ms buffer-grid phase difference when supplying the primer. Callback
observations after the recording ends are excluded from visible-update timing,
because the controller has already hidden the live transcript. The subset's WER
is not substituted for the full 300-clip accuracy result.

## Memory review

The #90 review requested a memory check before merge, particularly because polish
runs after release on this 16 GB Mac. The same 30 paired clips (349 seconds) were
run at real arrival cadence, in one fresh process per policy. Each process loaded
one Auto manager before its capture clock; the after process used the unchanged
shared helper and loaded candidates at the normal language lock. No other ASR or
Foundation Models manager was loaded into either process. The runs held the shared
lock separately and began at one-minute loads 2.77 and 2.30, with network denied.
Both completed with zero errors, and their transcripts and WER values exactly
match the previous paced reports for all 30 IDs.

Memory is in MiB (1,048,576 bytes):

| Process metric | Auto before | Final replay after | Difference |
| --- | ---: | ---: | ---: |
| Maximum resident set size | 633.8 | 617.0 | −16.8 |
| Peak physical footprint | 55.3 | 69.6 | +14.3 |
| Physical footprint just after initial Auto load | 33.44 | 33.39 | −0.05 |
| Median current footprint at final delivery | 31.3 | 43.9 | +12.6 |
| Maximum current footprint at final delivery | 51.2 | 68.6 | +17.3 |

`/usr/bin/time -l` and FluidAudio 0.18.0's `SystemInfo` helpers agree exactly on
both process peaks: RSS 664,567,808 / 646,938,624 bytes, physical footprint
57,935,048 / 72,975,176 bytes. Both RSS peaks occurred during initial Auto loading,
so the lower after RSS is not evidence of a memory saving. The physical-footprint
increase is 15,040,128 bytes (15.04 MB), comfortably below the review's roughly
700 MB additional-memory threshold. RSS includes resident file mappings and is
not interchangeable with physical footprint.

There were 17 candidate loads. Warm local loading at lock took median **114.5 ms**,
range **109.3–121.4 ms**. At loader return, the current-footprint increment was
median **0 MiB**, maximum **1.17 MiB**; the RSS increment was median **0 MiB**,
maximum **1.25 MiB**. These point-in-time increments describe loading, not the
whole decoding session: subsequent state allocations are included in the process
peaks above. Comparing matching clips at final delivery, the largest current
footprint increase was **17.3 MiB**.

The existing helper already calls candidate `cleanup()` before returning the final
result, leaving one retained Auto manager. The final-delivery figures include any
remaining Auto buffers and allocator/cache residency; cleanup does not imply every
page immediately returns to the OS. No memory fix or extra resident manager cache
is needed for this measured threshold. This measures ASR process cost, not a
combined Foundation Models/ASR stress test; separate Core ML/ANE/compiler and
Foundation Models service memory is outside these process counters.

The observer was confined to a scratch ModelWatch binary. It called
`SystemInfo.currentResidentMemoryBytes()`, `peakResidentMemoryBytes()`,
`currentPhysicalFootprintBytes()` and `peakPhysicalFootprintBytes()` around initial
load, each candidate factory call, final delivery and process exit. Candidate load
time brackets only `NemotronUnified.load`. The two temporarily instrumented tool
sources were restored before either run; app and shared-session sources were
unchanged. The commands, each inside `run-locked.sh`, were:

```sh
/usr/bin/time -l -o memory-before-time.txt sandbox-exec -p '(version 1)(allow default)(deny network*)' ModelWatch-memory pilot.json stream-70_7_7 Models --auto --primer --trace --realtime --label memory-before
/usr/bin/time -l -o memory-after-time.txt sandbox-exec -p '(version 1)(allow default)(deny network*)' ModelWatch-memory pilot.json stream-70_7_7 Models --final-replay --realtime --label memory-after
```

The kernel peaks capture transient spikes without relying on polling intervals.
Raw logs, time output, observation sources and the paired summary are retained in
the worktree's ignored `.measurements/memory-*` files. The approved scratch model
cache is removed again after the PR update. This follow-up changes documentation
only, so the already-passing app and regression gates were not rerun, as requested.

## Empty-clip controls

The same 4.92-second French file was run in fresh processes with network denied.
No reference language was used to choose a production prompt.

| Prompt | WER | Partial callbacks |
| --- | ---: | ---: |
| Auto with 350 ms primer | 100% | 0 |
| Auto without primer | 100% | 0 |
| English | 100% | 0 |
| French | 30% | 7 |
| Dutch | 30% | 7 |
| German | 30% | 7 |
| Spanish | 30% | 7 |
| Synthetic French prior after 3 seconds of empty Auto | 30% | 0 from Auto |

The explicit prompts are conditioning, not a restriction on output language:
Dutch, German and Spanish prompts return the same French sentence here. Auto and
English fail even though all managers receive the complete file. The synthetic
French prior proves another signal can rescue the recording; it does not establish
how to choose that prior. No prior or system-locale override ships. The empty case
remains explained rather than silently guessed, and explicit selection remains
recommended for it.

## Implementation and regression coverage

`NemotronAutoSession` is shared by the app, ValidationHarness and ModelWatch's
`--final-replay` mode. It retains up to six seconds of real audio, detects only
from five-word-plus partial text at confidence 0.9, and considers English, French
and Spanish. Auto remains the only live callback source. A candidate is loaded
locally through the existing generation fence, replays the retained prefix once,
and receives subsequent audio. Its token timings use the unprimed recording clock.
It is cleaned up before returning the final result, leaving one idle manager.
A failed load, append, empty final or failed final keeps the complete Auto result.
Cancellation closes publication and disposes late candidates; the controller's
shared engine-session lease is unchanged.

Only a real Auto selection with no vocabulary terms uses this policy. Explicit
selections, unsupported explicit fallbacks and sessions with vocabulary terms
retain their previous path. No Settings control or UI string changes. The current
en/nl explicit-language advice remains applicable to short, late and empty cases.

The harness adds a required `Nemotron (Auto)` column alongside the explicit column.
Five clean aggregates are added from the canonical 58-item manifest, using the same
helper and WER normalizer. All 180 existing baseline aggregates remain unchanged.
The expanded gate requires 35 cells and 406 results across 58 items; an absent Auto
column cannot silently shrink coverage.

The additional synthetic audit is mixed: English rises from 5.47% to 5.88%, due to
one possessive jargon word in `en-jargon-2`; Spanish falls from 85.18% to 84.41% and
the other languages are unchanged. These short synthetic cases remain difficult
for Auto and are not the 300-clip FLEURS ship-bar population. The new baseline cells
record that behavior openly rather than replacing explicit reference scores.

## Reproduce

Build first, then use `Tools/ModelWatch/run-locked.sh` for each timed series and deny
network access to ModelWatch. Supply a scratch Models directory containing only
cached files. `--download-only` fetches the four required streaming assets if absent.

```sh
ModelWatch fleurs-manifest.json stream-70_7_7 Models --auto --primer --trace
ModelWatch fleurs-manifest.json stream-70_7_7 Models --trace --label explicit
ModelWatch fleurs-manifest.json stream-70_7_7 Models --auto --primer --lock --lock-languages en,fr,es --lock-deadline 6 --label immediate
ModelWatch fleurs-manifest.json stream-70_7_7 Models --auto --primer --lock --lock-languages en,fr,es --lock-deadline 6 --prefix-handoff --label guarded
ModelWatch fleurs-manifest.json stream-70_7_7 Models --final-replay --label shared
ModelWatch pilot.json stream-70_7_7 Models --auto --primer --trace --realtime --label paced-before
ModelWatch pilot.json stream-70_7_7 Models --final-replay --realtime --label paced-after
```

`ValidationHarness export-manifest --regression` exports the canonical 58 items for
the selective Auto baseline addition. `python3 Tools/ModelWatch/analyze-auto.py REPORT`
reports accuracy, live rewrites, final replacements and paced timing separately.
Its four offline tests cover empty/error scoring and the visibility cutoff. The
four Swift trace tests cover character retractions and queued replay accounting.

The threshold observations and accuracy evaluation use the same standing corpus,
not a separate holdout. Mixed-language sessions and physical microphone behavior
are unverified. Auto live text keeps its existing errors until release; the final
transcript may differ, as quantified above. Extra decode work also slows batch or
queued audio. Vocabulary sessions deliberately do not gain this optimization.

## Local verification

Rebased onto `origin/main` after #89's polish defaults and prompt changes.
`make generate`, `make build`, `make test` and `make lint` pass in order: 1,326
tests in 145 suites. The 38 offline harness tests, four Swift trace tests and four
Python analyzer tests also pass. Final-text detection still supplies polish's
language hint; selecting Auto keeps that hint uncertain even when an explicit
final decoder is used. The updated polish tests pass in the full app suite.

The expanded `make validate` model regression passes all 35/35 cells and 58/58
items, covering 406 results with zero errors. It started at one-minute load 2.31
under the shared lock and released the lock on completion. An outer
`sandbox-exec` network-denial profile requires
`make validate VALIDATION_SWIFT_FLAGS=--disable-sandbox` to avoid nesting SwiftPM's
build sandbox; the outer runtime still denies network access. No installed app,
real defaults, history, recovery spool, voice enrollment or real model cache is
changed. Scratch model files are removed after the PR opens.
