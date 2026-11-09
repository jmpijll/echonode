# Stop-to-text latency

Preparing guarded Ultra polish during recording reduced warm file-fed
45-second release latency from **2.851 → 0.365 s (en)** and
**4.080 → 1.030 s (nl)**. After five minutes idle it was
**0.415/1.044 s**. Raw ASR WER did not change; delivered WER was unchanged
in Dutch and improved by one English word. These measurements exclude physical
stop/unmute and remote insertion: the owner's exact 20-second delay remains
unreproduced.

Investigation started 2026-11-09 against 4.2.0 (`8e70b72`), on the owner's
M4 / 16 GB / macOS 27.0.1 machine. The reported approximately 20-second delay
is the release blocker. The exact reported audio and target application are
unavailable; these are isolated file-fed pipeline replays, not microphone or
external AX/paste measurements.

The control is 4.2.0 with FluidAudio **0.18.0**. The final candidate is rebased
onto main's **0.18.3** pin (#98/#99), passes the app gates on that pin, and
repeats all four packet-end replays. The [paired SDK study](2026-11-sdk-bump.md)
found identical ASR output; the timing comparison spans SDK versions and is not
an isolated estimate of SDK performance. Each binary's hash is in the evidence.
The early exploratory replay fed each 200 ms packet before sleeping; those
candidate figures are superseded by the absolute packet-end run here.

## Method

`Tools/StopLatency` builds complete cached FLEURS clips into English/Dutch
9.90/10.08-second and exactly 45-second recordings. Long clips have four
complete source clips, joined with 500 ms silence; no spoken word is cut.
The generated manifest records source IDs, references and offsets. Inputs:

- en-10: `en_us_0009`.
- en-45: `en_us_0000`, `en_us_0001`, `en_us_0029`, `en_us_0031`.
- nl-10: `nl_nl_0007`.
- nl-45: `nl_nl_0000`, `nl_nl_0008`, `nl_nl_0014`, `nl_nl_0028`.

Both binaries use DEBUG instrumentation. The entry point uses the real outcome builder, VAD, Ultra, rules,
Foundation Models, coverage guard and insertion service. It constructs no
capture service, permissions service, live composition root, disk SwiftData
store, recovery spool or voice enrollment. An independent defaults suite sets
Ultra, Auto language, Light, Keep my words, no vocabulary and no translation.
Read-only owner defaults confirmed these choices; no saved tone dictionary or
language key exists. The standing instruction is empty.
The replay uses the unassigned Other category and no per-app/site override;
the owner's private store and actual target application were not inspected.

The runner clones models and the DEBUG app into disposable APFS copies,
changes the bundle ID, signs the copy ad hoc and denies network access.
The same loaded graph survives the five-minute idle gap. Shipping recording
prewarm and VAD preload run; every recording gets its actual speaking duration
before simulated release. Candidate PCM arrives only after each 200 ms packet's
end, against an absolute clock, without cumulative sleep drift. Model loading before recording is excluded from
release latency, as the live app requires a ready engine before recording.
The first run, two warm runs (one each side of idle), and the first after idle
are reported separately. The in-memory insertion platform measures service
plumbing only. Optional target-field context is absent from these timings.

Each timed series holds `/tmp/echonode-heavy-bench.lock` using mkdir/rmdir,
honors peer reservations, and starts below one-minute load 3.0. Compilation
never overlaps a timing series. Kernel pressure and load are sampled every
second. Pressure value 1 is normal, 2 warning, 4 critical. Process footprint
excludes separate ASR/ANE and Foundation Models service memory.

## Control measurements

Seconds; warm is the median of two calls. Cleanup and simulated insertion
round below 0.001 s. All healthy control series sampled normal kernel pressure.

| Clip | Condition | VAD | Engine | Cleanup | Polish | Insertion | Total | Model requests |
|---|---|---:|---:|---:|---:|---:|---:|---:|
| en 10 s | warm | 0.015 | 0.107 | <0.001 | 1.292 | <0.001 | 1.417 | 1 |
| en 10 s | 5 min idle | 0.019 | 0.758 | <0.001 | 2.560 | <0.001 | 3.339 | 1 |
| en 45 s | warm | 0.048 | 0.275 | <0.001 | 2.526 | <0.001 | 2.851 | 1 |
| en 45 s | 5 min idle | 0.055 | 0.278 | <0.001 | 3.692 | <0.001 | 4.028 | 1 |
| nl 10 s | warm | 0.016 | 0.118 | <0.001 | 1.574 | <0.001 | 1.711 | 1 |
| nl 10 s | 5 min idle | 0.020 | 0.124 | <0.001 | 1.504 | <0.001 | 1.650 | 1 |
| nl 45 s | warm | 0.046 | 0.501 | <0.001 | 3.531 | <0.001 | 4.080 | 1 |
| nl 45 s | 5 min idle | 0.055 | 0.491 | <0.001 | 3.384 | <0.001 | 3.933 | 1 |

First calls were 2.650 s (10-second input) and 4.210 s (45-second input).
The reported 20 seconds has not reproduced on this clean read-speech sample.
Polish accounts for most of the measured wait and grows with output length.
These controls make one generation each: #96 recovery is not the cause of
these particular delays. Its independent recorded failure cases did expand
one call into three to five, including 9.637 s for a Dutch recovery in the
[coverage investigation](2026-11-long-dictation-polish.md). That cost remains
part of the safety mechanism and must not be removed by accepting omissions.

Code inspection found no unconditional second full-block generation outside
`PolishChunks` in 4.2.0. At ≤600 words it attempts the block once, then uses
independent recovery groups only after rejection; above that size it starts
with groups. Request counts include those retries. Background preparation is
allowed to spend more inference while speaking; the intended gain is less
work after release, not lower total compute. FM requests are serialized rather
than assuming concurrent access to the shared model service improves latency.

Whole-clip English raw and delivered WER are identical: 0% for the short clip
and 4.819% for the long clip on all four runs. WER strips case/punctuation,
retains letters/numbers/diacritics and uses the harness's word Levenshtein
normalization. These are small fixed samples, not a population accuracy claim.
Dutch raw and delivered WER are likewise identical across the four controls:
3.448% for 10 s and 9.091% for 45 s. Every long Dutch control uses Auto and
one attempted generation, including the first after five minutes idle; these
particular utterances do not trigger #96's recovery.

## Measured implementation

Ultra/Keep my words prepares guarded completed prose while recording. Every
second of captured PCM, a preview decodes the entire available prefix.
Final release still trims the complete recording. A completed preview is reused only for byte-identical trimmed PCM and the same engine/language; otherwise the unchanged engine decodes the entire clip. This retains word timings and avoids a new audio seam.
The healthy control whole-clip decode costs about 0.28 s (en) / 0.50 s (nl) at 45 s;
retaining it deliberately spends that cost to validate every preview word.
Release stops the input and queued snapshots but retains the active prediction;
its result can satisfy that same exact-audio check. Cancellation still discards
it, and an abandoned finish cannot clear a newer recording. There is no second
ASR model or persistent decoder state.

`RecordingPolish` groups at natural sentence boundaries with a 24-word target,
never cutting an indivisible sentence/run-on or detaching a corrective
continuation. It prepares groups followed by more prose, or a tail unchanged across two
one-second previews, because ASR can punctuate an unfinished tail. Foundation Models generations are serial; ASR
and polish can overlap recording. Each result passes the existing per-group
coverage check and falls back to its exact input on failure. Final reuse
requires exact cleaned text, instructions and first-group field context.
Changed words or settings regenerate only unmatched groups; a final document
coverage check falls back without re-polishing the whole block.

A preliminary candidate exposed an accuracy regression before the final
series: the Dutch Cuomo sentence needed three model edits, but its small
group allowed only two new words. The whole document's existing allowance
accepted those edits. Prepared raw proposals are now rechecked using that
document allowance, retaining every local coverage/order/language/ratio check
and the unchanged final document guard. This fixes the measured extra word
error without another generation or a broader document-level editing policy;
the recorded model output is a regression fixture.

A field is pinned after capture starts without reading its text. The existing
focus, app, PID and secure-field checks run immediately before an actual first
background generation, after earlier queued work. At release the destination
is pinned afresh and its context read again through the existing secure path.
A changed context cannot reuse the prepared first-group edit. No context is
read for an empty preview, unavailable model or skipped polish.

Capture's original accumulator and recovery spool remain independent. Cancel
stops the preview stream, drops queued work and cancels this recording's polish;
late callbacks cannot feed another recording. Voice lock and retained audio
receive the final whole-clip trimmed samples. Streaming engines, Whisper,
Command Mode, translation, vocabulary boosting, Code and explicit rewriting
tones retain their existing paths. There is no polish deadline, idle timer,
forced word boundary, mid-recording insertion or new Settings control.

Long indivisible run-ons and changed destinations can still need full demand
polish. Their content fallback remains preferable to an unsafe word cut.

### Candidate stages

Same units and warm sampling as the control table. Requests are attempts
started **after release / during recording**, including failures or recovery.
An already-running response can still finish after release: Dutch's remaining
polish interval includes that wait. Cleanup and simulated insertion are <1 ms.

| Clip | Condition | VAD | Engine | Cleanup | Polish | Insertion | Total | Requests release / recording |
|---|---|---:|---:|---:|---:|---:|---:|---:|
| en 10 s | warm | 0.008 | 0.085 | <0.001 | 1.282 | <0.001 | 1.378 | 1 / 0 |
| en 10 s | 5 min idle | 0.007 | 0.077 | <0.001 | 1.626 | <0.001 | 1.713 | 1 / 0 |
| en 45 s | warm | 0.030 | 0.318 | <0.001 | 0.014 | <0.001 | 0.365 | 0 / 6 |
| en 45 s | 5 min idle | 0.028 | 0.370 | <0.001 | 0.015 | <0.001 | 0.415 | 0 / 6 |
| nl 10 s | warm | 0.007 | 0.138 | <0.001 | 1.576 | <0.001 | 1.722 | 1 / 0 |
| nl 10 s | 5 min idle | 0.006 | 0.146 | <0.001 | 1.666 | <0.001 | 1.821 | 1 / 0 |
| nl 45 s | warm | 0.027 | 0.749 | <0.001 | 0.251 | <0.001 | 1.030 | 0 / 7 |
| nl 45 s | 5 min idle | 0.027 | 0.780 | <0.001 | 0.234 | <0.001 | 1.044 | 0 / 7 |

First candidate releases were 1.455/0.367 s for English 10/45 s and
1.666/1.102 s for Dutch. All sampled pressure levels were normal. Short
indivisible sentences retain the whole-block path; small short-clip differences
are not evidence of a structural speedup. Long recordings move work into their
speaking time, rather than accumulating a larger polish task at release.
The engine column sums active-preview settlement and the final authoritative
decode or exact-audio identity check; it is serial release work, not an isolated
measure of decoder throughput.

| Clip | Raw WER, both versions | Delivered control | Delivered candidate |
|---|---:|---:|---:|
| en 10 s | 0% | 0% | 0% |
| en 45 s | 4.819% | 4.819% | 3.614% |
| nl 10 s | 3.448% | 3.448% | 3.448% |
| nl 45 s | 9.091% | 9.091% | 9.091% |

Each value holds for all four runs per case. Full public-corpus references,
raw/delivered output, all timing samples, model-request counts, binary hashes
and pressure summaries are in the [evidence JSON](artifacts/2026-11-stop-to-text-latency.json).
The dylib hashes identify built products before the isolated copies are
re-signed ad hoc. Evidence checks require all cases and runs, identical raw
word tokens across versions, and no delivered WER regression.

### Why not deliver independent ASR segments?

`release-boundaries` compares whole joined PCM with its known original FLEURS
clip boundaries, using Ultra Auto and the same loaded manager. These are
untrimmed harness controls, so their WERs differ from the app's VAD-trimmed
results above. The 45 s cases add three artificial seams:

| Clip | Whole WER | At original clip boundaries |
|---|---:|---:|
| en 10 s | 0% | 0% |
| en 45 s | 2.410% | 6.024% |
| nl 10 s | 3.448% | 3.448% |
| nl 45 s | 10.000% | 8.182% |

Even this favorable known-boundary split regresses English. It does not justify
replacing authoritative ASR with newly segmented output. Whole-prefix previews
prepare polish while preserving the final whole-clip recognition path and
confidence/timing source. No application ASR seam was added.

### Degraded model regime and long idle

An earlier Dutch control process, during critically low free disk, took
**114.237 s** to prepare Ultra, with a 1.882 GB process footprint at ready
and approximately 2.12 GB after inference. Its release times were:

| Condition | Engine | Polish | Total |
|---|---:|---:|---:|
| First | 2.750 | 6.394 | 9.201 |
| Warm median, n=2 | 2.455 | 3.626 | 6.138 |
| 5 min idle | 2.527 | 4.582 | 7.155 |

These still use one generation and retain the same WER. CoreML logs for this
isolated process show repeated ANE driver selection delays and an ANECF error
before ready. That is evidence of a degraded regime, not proof of encoder CPU
placement or disk causality. All sampled pressure levels were normal. After
the orchestrator freed disk, fresh processes loaded in roughly 11–15 s with
about 40 MB charged at ready. This regime difference is kept separate from
the healthy before/after comparison; it is not attributed to the patch.

The selected Ultra engine is not unloaded by EchoNode's memory-pressure
sweep; only inactive engines are. CoreML/service residency can still change
underneath it. The same loaded Ultra manager decoded the untrimmed 45 s Dutch
clip in **0.398 s after 20 min idle**, with the same 10% WER as its pre-idle
whole-clip control. Initial load was 12.065 s. The requested idle was 1,200 s,
with recorded start/end timestamps; all pressure samples were normal. No
reload/compile stall was observed in that retained-graph run. This does not
certify a memory-warning cold path. No cache eviction, synthetic pressure,
owner-app access or new idle timer was involved.

## Verification

- Rebased onto main's public-launch docs and FluidAudio 0.18.3 update.
- `make generate`, `make build`, `make test`, `make lint`, in order: pass;
  **1,400 tests in 156 suites**. One worktree DerivedData/scratch root was used.
- The 0.18.3 standalone harness was rebuilt before running the final gate.
  After timing, a final command-only focus-pin
  timeout preservation was added and the ordered app gates repeated; plain
  recognition and the standalone engine gate are unchanged. The insertion-only
  review follow-up separates generous delivery budgets from context reads and
  verifies uncertain writes or copies them for manual paste. App gates were
  repeated; the unchanged recognition gate did not need another run.
- `make validate` against unchanged `baseline.json`: **PASS, 35/35 cells,
  58/58 items, 406 results, zero errors**.
- Three Python replay-analysis tests pass. The model-free app tests cover
  cancellation, coalescing, exact PCM reuse, active-prediction release, changed
  settings/context, translation, recorded coverage failures, Dutch edit budgets,
  AX budgets, ambiguous mutations and own-window routing.
- No installed app launch, microphone/AX grant, real defaults/store/spool or
  voice enrollment change. Model reads use disposable APFS copies; network is
  denied during model runs. Disk is checked before big builds/clip generation,
  and timing series hold the shared lock with a <3.0 one-minute-load start.

The first validation attempt failed before inference because SwiftPM nested a
sandbox inside the no-network wrapper. The retry disables SwiftPM's inner
sandbox while retaining the outer network denial and cloned model root.

## Full release-to-visible-text audit

This inventory follows the real coordinator, not just the file replay. A
message budget is a requested IPC timeout, **not a real-time deadline**:
main-actor scheduling, OS services and the destination's rendering can exceed
it. There is no finite worst-case bound for the complete physical path.

| Serial step | 4.2.0 wait or upper bound | Candidate behavior / evidence |
|---|---|---|
| Fn release → main-actor task | Scheduler dependent; no sleep | Unchanged. Release signpost begins on the hotkey edge, before task admission. |
| Cancel gate / auto-stop | No awaited confirmation | `end()` removes Esc monitoring and cancels the confirmation task. Its 3 s Esc confirmation timer is not on release. |
| Microphone stop | Synchronous `removeTap`, `AVAudioEngine.stop`, converter finish and sample drain; no driver timeout | Unchanged; new `captureStop` signpost. No physical capture/TCC test was attempted. 45 s at 16 kHz is 720,000 Float samples (2.88 MB); converter tail is at most 4,096 frames. |
| Recovery spool close/delete | Enqueued to the disk writer, not awaited | No release-time flush. The 1 s termination flush belongs to quitting, not dictation. Existing stalled-writer tests cover the nonblocking release. |
| Restore system output | Synchronous mute write, volume read/optional restore write, mute read; no driver timeout | Owner has muting enabled. No retry loop or sleep on release. Read-only probe: 100 mute reads median 0.023 ms/max 0.036 ms; volume median 0.024 ms/max 1.345 ms. Setters were not invoked. New `unmute` signpost isolates the unmeasured part. |
| Stop sound | Starts `NSSound.play`; no completion wait | Unchanged. |
| Browser URL / override resolution | Synchronous AppleScript if and only if a known browser has site rules; no explicit reply limit | Requests a 1 s Apple Event reply timeout, degrading to app rules. Script setup, permission UI and OS scheduling are not covered by that timeout. No browser automation/TCC was attempted. |
| Destination focused element | One AX query with platform default timeout | Dictation requests 100 ms; own non-scratchpad key windows skip AX. New `destination` signpost covers URL and focus resolution. |
| Override / category / dictionary / snippet reads | Synchronous SwiftData fetches on the main actor; no storage deadline | Same fetch APIs; previews also fetch rules/category while speaking. Replay uses an in-memory empty store; the real owner's store was not opened. These fetches can delay processing even though History saving itself is after insertion. |
| Preview / streaming preparation | Batch had none; streaming may await its begin task | Candidate waits only for the active preview to settle, cancels stale backlog. No hard CoreML cancellation bound. Streaming is unchanged. This wait is included in the replay's engine sum. |
| Engine readiness | `ModelManager.prepare` awaits an existing unload/preparation or prepares an unexpectedly unready engine | Selected Ultra is retained at idle; a release-time override to another engine can need preparation. The policy abandons after 600 s without progress, but that is not an inference deadline or a guarantee of text delivery. Initial model preparation is excluded from the replay's release timer and reported separately. |
| VAD / ASR / language detection / rules | Actual model time plus synchronous processing; no fixed bound | Measured in the tables. Same final whole-clip audio and token timings; exact completed audio may reuse recognition. Auto uses the transcript language detector for polish. |
| Vocabulary / translation | Optional extra model calls, no fixed bound | Both off for the owner; these paths retain whole-block processing. |
| Polish field context | Focus query, security classification, value query; no explicit timeouts | Up to three independent 100 ms request budgets (0.3 s requested IPC time), with the original focus/PID/security gates. Each multi-attribute security read shares one budget. No context read for skipped polish. |
| Foundation Models / #96 recovery | Serial budget/tokenization, generation and coverage checks; may multiply generations | Prepared exact groups move this work into recording. Local guards plus the final document guard remain; final document fallback does not re-polish successful groups. No hard polish deadline or assumed FM concurrency. See request counts and recovery discussion above. |
| Voice lock | Off for owner. When enabled, embedding inference plus mismatch review up to 20 s | Unchanged; timeout discards rather than inserts. No enrollment read or mutation. |
| Low-confidence review | Owner's Highlight in History does not pause. Review-before-insert may wait 20 s | Unchanged; timeout discards. New `review` signpost includes both pre-insertion gates. |
| Undo pre-insertion snapshot | If raw differs from delivered: security read, then security/value/range snapshot; no explicit timeout | Two shared 100 ms request budgets (0.2 s), no polling/retry. Word-learning is off for owner. New `readback` signpost. |
| AX insertion | Settable query then one selected-text mutation; no explicit timeouts | Independent 2 s capability and 2 s setter budgets. A fast `cannotComplete` (less than half the setter budget) remains eligible for paste fallback. A late uncertain reply gets one 100 ms readback against the original bounded snapshot. Exact field/caret confirmation reports AX success; otherwise copy the transcript and show the existing copied notice, without paste/Return. |
| Paste fallback | Clipboard save/write, one ⌘V down/up pair, 400 ms settle, conditional restore | Fixed 400 ms remains after posting the keys; text can be visible earlier. Clipboard service calls have no app deadline. Never restore over a newer user copy. |
| Optional Return | One down/up pair, only after delivery and current-focus check | No typing delay or per-character work. Return after paste waits for the existing settle delay. |
| Target application render | Application / OS dependent | No delivery API proves the frame became visible. Real remote AX/paste timing remains an owner check. |

For approximately 600 characters, a fully polished attempt can request 0.7 s
across independent pre-delivery read budgets: focus 0.1 + context 0.3 + undo
snapshot 0.2 + verification's before snapshot 0.1. Capability and setter then
each receive their own two seconds; the query cannot consume the setter's
budget. A late uncertain write adds only one 100 ms verification read, below
the 300 ms review limit. Confirmed delivery preserves the clipboard. Unverified
delivery leaves the transcript on it, without an automatic keypress, delay or
restore. Fast non-timeout failures keep the existing paste/400 ms conditional
restore path. Site rules retain a separate 1 s Apple Event reply budget.
These are requested IPC budgets, not observed real-time upper bounds. String
length does not multiply any of the timers. The generous delivery budgets
preserve slow-but-working apps; the tight budgets apply to optional reads.

The comparable 4.2.0 path can make up to 16 serial AX messages: destination
focus (1), context focus/security/value (5), undo security plus repeated
security/value/range (8), and insertion settable/write (2). If each successful
reply takes nearly the platform timeout T, these reads/writes can approach
16 × T, plus paste settlement. The SDK does not publish a numeric default T;
there is no measured remote-app T here. Assigning a guessed default or
claiming that all 16 timeout sequentially after a failure would be misleading.

`InsertionStrategySelector.pasteOnlyBundleIDs` is empty: Electron, Chromium,
web fields and native apps all try AX then paste. There is no per-character
CGEvent loop or special browser retry. `WindowActivation` is used for
EchoNode's Settings/About windows, not delivery. Its 20 × 50 ms polling is
scheduled UI work and is not awaited on this path. No app is reactivated
before insertion.

History persistence, retained-audio storage, post-insertion readback/word
learning, language suggestions, undo-offer timing and the optional 1.5 s
confidence marker all run **after service delivery**. They can prolong HUD
visibility and, for an in-process EchoNode field, delay the next main-actor
paint. They are not serial prerequisites to posting external text. Delivery
is not a frame acknowledgement. The new `postInsertion` signpost separates
that work. `modelResponse` marks every actual FM attempt in
DEBUG, so retries can be distinguished from model setup/guard overhead.

### Isolated insertion probe

`AXReplay.swift` uses only an offscreen window owned by its isolated process,
without activating it, sending keys, accessing the clipboard or requesting
TCC grants. One 600-character AX mutation completed in **0.004968 s** and
read back all 600 characters. A deliberately slow 8 s getter took **8.010 s**
with the framework default and **8.004 s** with a 100 ms message timeout:
same-process AX invokes the getter directly, so messaging timeouts cannot
interrupt that callback. This is not a measurement of a remote application's
default timeout. It supports avoiding own-window AX calls; fake-clock tests
verify shared remote budgets and ambiguous-write behavior without permissions.
Command/Transform/Casing selection and target-focus reads retain the platform
default, so a slow selected-text read cannot become an intentional no-selection
command or an unpinned rewrite.

### Accounting for the reported 20 seconds

The exact owner delay has not been reproduced. Healthy file-fed controls
exclude physical stop/unmute and external delivery. They also do not trigger
the known #96 multi-call coverage recovery. Those omitted or variable stages
must not be assigned zero cost. The code now bounds avoidable remote reply
waits and removes repeated demand polish for exact prepared groups. It also
adds signposts around the still-unmeasured hardware/OS stages. No claim that
the physical ≤1.5/3 s target is proven follows from the in-memory replay.
The Fn tap itself is on the main run loop: its DEBUG release interval cannot
include hardware-event queuing before the callback begins. That and the target
frame remain outside the file-fed measurement.
