# Nemotron Auto language-lock experiments

2026-10-29. Issue #87. Apple M4, 16 GB, macOS 27.0.1, FluidAudio 0.18.0.
Measurements in progress. No app change is accepted by this report yet.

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

## Remaining measurements

- Prefix-preserving handoff with Auto fallback when replay disagrees.
- Auto live partials throughout recording, with explicit decoding used only for
  the final transcript after the app hides live text at release.
- Paced playback for release latency and wall-clock partial-update gaps.
- Fixed-prompt and synthetic-prior controls for the empty French recording.

The final decision must satisfy mean WER at most 7.2%, no language worse than
Auto, stable live text, and no more than 0.1 second added median release latency.
