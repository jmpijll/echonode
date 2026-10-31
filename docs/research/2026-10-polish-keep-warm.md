# Foundation Models idle curve, retention and Command Mode

This follows [the app-path cold-start measurements](2026-10-cold-start.md) and PR
#91. It separates the system model's response time from speech recognition and
insertion. The first curve shows a large penalty between 60 and 90 seconds, but
that is not a reliable system-wide expiry: a later unhinted 120-second call took
2.68 seconds instead of 7.89. A timer cannot assume a deterministic cold threshold.

Command Mode now uses the same recording-start preparation pattern as dictation.
Across two repetitions, the two-minute-idle model response fell from 2.386 to
1.399 seconds at the median with a three-second lead; immediate warm medians
were 1.164 and 1.172 seconds (n=12 each). These are
model-stage measurements, not physical microphone-to-insertion measurements.

## Method and isolation

Apple M4, 16 GB, macOS 27.0.1, Xcode 27.2; October 30, 2026. `ModelWarmthRun`
executes the real `FoundationModelsPolisher` or `CommandModelSession` from a DEBUG
bundle with the strict ID `com.jmpijll.EchoNode.model-warmth`. The wrapper copies
and ad-hoc signs the build and denies network. It never creates `AppDependencies`,
an audio engine, permission services, defaults, SwiftData, recovery storage or
voice enrollment. It never launches or terminates the owner's app. There are no
speech models in this probe, no cache purges, model deletes, system-service
restarts, artificial pressure, real sleep or unlock operations.

Each series owns `/tmp/echonode-heavy-bench.lock`, including idle and memory
sampling, and honors `.next`. The wrapper starts below one-minute load 3.0; every
actual model response (or its speaking lead) checks the same load ceiling and records actual elapsed
idle age. All pressure samples in those initial curve/trigger runs were normal (kernel value 1); later startup aborts below explicitly include warning pressure. Those runs
postdate the contaminated 00:40–00:44 CET period excluded from PR #91. The shared
system service and owner's running apps remain external sources of variation.

The standard fixture is 217 public synthetic English characters, Standard cleanup,
Keep my words, no context or standing instruction. Command Mode asks to make the
same text more concise and uses its existing fixed instructions. A separate
matched recording study adds a three-second speaking lead before every response
on both sides; the prepared variant calls the production `DictationPrewarmer`,
using an isolated `AppState` through recording, transcribing and idle phases. `--long` supplies
a longer public synthetic paragraph (1,040 output characters). Each process makes
an initial call, three immediate warm calls, then a seed, an actual idle gap, the
first response after idle and three more immediate warm calls. Successful model
response counters must advance; unavailability, generation failure or rule
fallback cannot masquerade as a fast response. Neither output quality nor language
parity is claimed from this timing fixture; prompts and generation remain unchanged.

Idle `--cadence=45 --active-seconds=180` issues model-only prewarm at the beginning
of the idle period and every 45 seconds while recent activity remains eligible.
It releases the held session at expiry and skips/discards on pressure or
unavailability. `--cadence=1800 --active-seconds=180` holds one hint/session without
refreshing it during the two-minute episode. Trigger leads occur outside the
response timer. These timer and launch/wake experiments are DEBUG-only.

Reproduce using the commands in [Tools/README](../../Tools/README.md#foundation-models-idle-and-memory-study).
[Structured results](2026-10-polish-keep-warm-data.json) preserve every response,
actual age, load reading, hint duration, memory window and deadline count. Times
below are seconds, median [minimum, maximum]. Each one-off idle condition has n=1;
its interval is not a confidence interval.

One early curve driver emitted an unbound-variable warning in its postamble after
its source file was edited during execution. All 29 successful responses and all
five complete idle episodes precede that warning, and the sampler covered them.
Those model measurements are retained; the driver's cleanup was verified. The
subsequent driver loads its entire function before execution and was left frozen
throughout each timed series. No overlapping build samples were included.

## Cold curve

| Actual idle age | Model response median [min, max] | n |
|---:|---:|---:|
| 30.006 | 2.571 [2.571, 2.571] | 1 |
| 60.004 | 2.580 [2.580, 2.580] | 1 |
| 120.010 | 7.893 [7.893, 7.893] | 1 |
| 300.004 | 8.621 [8.621, 8.621] | 1 |
| 600.005 | 8.169 [8.169, 8.169] | 1 |
| 10.006 | 2.528 [2.528, 2.528] | 1 |
| 20.008 | 2.421 [2.421, 2.421] | 1 |
| 90.009 | 8.075 [8.075, 8.075] | 1 |

The first curve's initial process response was 9.497 seconds; its 18 immediate
warm calls were 1.390 [1.374, 1.658]. The shorter-gap follow-up's 12 warm calls
were 1.395 [1.381, 1.766]. Ten to sixty seconds already had an approximately
one-second restart penalty; ninety seconds and longer had the larger penalty in
that pass. The later no-hint two-minute control was 2.679 seconds despite its
initial response being cold at 8.081 seconds. This variation prevents treating
60–90 seconds as a stable TTL across processes, cache histories or OS versions.

## Retention and earlier triggers

| Experiment | Idle/lead | Response median [min, max] | n |
|---|---:|---:|---:|
| No hint, first curve | 120 s idle | 7.893 [7.893, 7.893] | 1 |
| No hint, later control | 120 s idle | 2.679 [2.679, 2.679] | 1 |
| No hint after retained-session study | 300 s idle | 8.329 [8.329, 8.329] | 1 |
| One held empty session | 120 s idle | 2.805 [2.805, 2.805] | 1 |
| Hint every 45 s, activity window 180 s | 120 s idle | 2.406 [2.406, 2.406] | 1 |
| Same policy after activity expired | 300 s idle | 7.933 [7.933, 7.933] | 1 |
| Hint every 45 s, activity window 600 s | 300 s idle | 5.468 [5.468, 5.468] | 1 |
| Refresh the same retained session every 45 s | 300 s idle | 2.686 [2.686, 2.686] | 1 |
| Simulated wake/unlock hint | 120 s idle, 10 s lead | 2.552 [2.552, 2.552] | 1 |
| Isolated launch hint after 120 s settle | 10 s lead | 5.050 [5.050, 5.050] | 1 |

The activity-window expiry occurred at 180.497 seconds. Warm responses in the
cadence experiment were 1.383 [1.365, 1.441], n=9, versus 1.390 [1.374, 1.658],
n=18 in the curve. The retained-session variant reduced the five-minute model call further, but
still incurred periodic memory bursts (below). Hints returned in milliseconds; that is scheduling latency,
not evidence that the background load had finished. A launch hint with ten
seconds of lead still left five seconds of demand work. The simulated wake hint
helped one idle response but did not restore the 1.39-second immediate warm time.
There was no real wake/unlock or concurrent ASR launch in these tests.

## Service memory and the 16 GB budget

RSS alone is inadequate here. The platform `top` tool exposes `mem`, defined by
[Apple's manual](https://raw.githubusercontent.com/apple-oss-distributions/top/main/top.1)
as physical footprint, even though direct task-port/footprint probes of the
protected inference service are denied. The sampler uses this read-only platform
tool without privilege changes. It discovers the modelmanager account dynamically
and includes its inference and safety workers, excluding EchoNode from service
sums. Related root/current-user services are recorded separately, not counted as
the model account. The model service is shared with other apps.

RSS and global VM snapshots occur about every five seconds; `top` observations
occur every fifteen seconds. Only fresh observations enter footprint statistics.
Quiet windows start fifteen seconds after the seed response to avoid confusing
normal inference buffers with retained idle memory. Process footprints, RSS,
compressed memory and global wired memory overlap and must not be summed.

| Quiet-idle policy | Model account footprint (MiB) | Account RSS (MiB) | Account top CMPRS (MiB) | Global wired (MiB) | Fresh top / VM n |
|---|---:|---:|---:|---:|---:|
| No hints, 120 s | 465.1 [465.1, 493.1] | 240.8 [240.8, 260.9] | 428.7 [428.7, 431.7] | 2640.9 [2532.8, 3089.5] | 7 / 20 |
| New session every 45 s, 300 s | 489.1 [461.1, 629.1] | 350.3 [213.2, 896.1] | 435.7 [420.6, 435.7] | 2594.8 [2484.9, 4977.1] | 18 / 54 |
| Refresh retained session every 45 s, 300 s | 532.3 [515.1, 698.3] | 254.5 [134.8, 894.7] | 438.8 [416.7, 445.8] | 2581.1 [2459.1, 4125.7] | 18 / 54 |
| No hints afterward, 300 s | 488.2 [488.2, 505.1] | 496.5 [487.4, 522.4] | 415.7 [415.7, 415.7] | 2548.0 [2455.1, 2962.6] | 18 / 54 |

The retained-session policy's model-account footprint was 44.2 MiB above the
following no-hint control at the median (532.3 versus 488.2 MiB); its sampled peak
was 193.2 MiB higher. The earlier control was lower again, so these shared-service
differences are observations, not precise allocations uniquely charged to EchoNode.
RSS alone would have given the opposite ordering in the later control.

More consequentially, all six noninitial retained-session refreshes coincided with
a 1,512.1 [1,386.4, 1,551.3] MiB rise in global wired memory, measured as the peak
within fifteen seconds of the hint minus the median in the preceding twelve
seconds. Real response intervals are excluded. Fresh-session refreshes showed
1,684.3 [1,269.8, 2,397.7] MiB increases, also n=6. The subsequent no-hint
five-minute control had no matching repeated peaks and took 8.329 seconds to
respond, versus 2.686 with retained-session refreshes. That supports a latency
benefit and a transient memory cost; it does not establish a cheap policy.

On a 16 GB Mac, the roughly 1.5 GiB repeated increase is about nine percent of
unified RAM competing with other apps, despite the pressure flag staying normal.
Swap-space use stayed at 2,585.62 MiB in these dedicated series; that does not
measure swap I/O or prove other apps were unaffected. No per-app slowdown or
number of bytes evicted from another app was measured. The model-account footprint
itself is already shared and must not be described as entirely new RAM for EchoNode.


The early curve saw about a 2 GiB fall in global wired memory shortly after
inference; holding a session did not pin that entire transient buffer. Early
RSS-only controls also varied substantially with compression, so neither the
inference peak nor an absolute service RSS number is presented as the incremental
cost of a keep-warm policy. The dedicated footprint comparison above is the basis
for the recommendation. Normal pressure and unchanged swap usage during one
series do not prove zero displacement or zero impact on other apps on a 16 GB Mac.

## Command Mode change

`CommandModelSession` implements `DictationModelPrewarming`. Its own
`DictationPrewarmer` starts only after capture starts and does not depend on plain
dictation's cleanup setting. The fixed command instructions are already known, so
prewarm constructs the exact session the next command consumes. It never supplies
selected text or the spoken instruction early, and each session receives only
one response. Idle, cancellation and memory pressure release speculative sessions;
recording IDs protect newer work from stale disposal. A successful response suppresses another prewarm for ten seconds. This is a
conservative skip window for repeated warm recordings, not an assumed system
cache TTL. Hints never extend it. The [continuous clock](https://docs.swift.org/latest/documentation/swift/continuousclock/)
advances through sleep, so a wake after a long break remains eligible. No timer
or extra ASR model is introduced. Real command generation remains available when speculation is skipped.

| Two-minute-idle command model experiment | No hint | Recording-start hint, 3 s lead |
|---|---:|---:|
| First after idle, n=2 each | 2.386 [2.298, 2.474] | 1.399 [1.382, 1.415] |
| Immediate warm, n=12 each | 1.164 [1.154, 1.185] | 1.172 [1.155, 1.227] |

The 8 ms difference between warm medians is smaller than their overlapping
ranges. The before process's first response happened to be cached at 2.536 seconds;
the after process's first response, before any hint, was cold at 8.276 seconds.
Those two first-process samples are not an estimate of the patch's effect.

The footprint-instrumented repetition gave 2.298 → 1.382 seconds after idle.
Its live model-only probe footprint was 8.892 [8.892, 9.063] MiB without the hint
and 8.673 [7.688, 8.767] MiB with it (n=9 fresh observations each): a median delta
of −0.219 MiB, below measurement variation. This is not the full app's ASR footprint.
The three-second speculative service window is shorter than the fifteen-second
service sampler; the table does not claim an exact service allocation for that
window. Demand generation still loads the same system model, and no session is
kept after the command completes.

The first unconditional recording-start candidate helped cold startup but slowed
warm recordings by 106 ms versus the first control (1.246 versus 1.140 seconds).
The shipped recency guard was added in response to that result. The later
unhinted control also measured slower than the earlier one, illustrating why
separate process medians alone cannot resolve small warm differences.

| Matched 3 s recording lead | Control A | Always prepare (rejected) | Recency guard | Control B |
|---|---:|---:|---:|---:|
| First after 120 s quiet settle, n=1 each | 8.562 [8.562, 8.562] | 3.841 [3.841, 3.841] | 3.987 [3.987, 3.987] | 8.130 [8.130, 8.130] |
| Warm recordings, n=9 each | 1.140 [1.114, 1.216] | 1.246 [1.233, 1.339] | 1.197 [1.135, 1.269] | 1.184 [1.098, 1.200] |
| Model-only app footprint (MiB), n=4 each | 9.017 [8.642, 9.063] | 9.165 [9.032, 9.251] | 9.009 [8.892, 9.079] | 9.032 [8.563, 9.126] |

The guarded footprint delta versus the adjacent control B was −0.023 MiB at the
median, with no extra session held after completion. The recency guard uses a
fake-instant-tested ten-second window; this is independent of system locale.

To check the small remaining warm difference, a final interleaved process used
four startup responses followed by 30 adjacent enabled/control pairs. Every
response had the same three-second speaking lead, and every measured age was
below ten seconds. Thus enabled requests exercised the production prewarmer but
the command actor skipped SDK preparation because its previous response was recent.
Assignment and all timings are preserved per response in the data file.

| Interleaved warm recording path | Seconds median [min, max] | n |
|---|---:|---:|
| Preparation disabled | 1.1884 [1.1101, 1.2193] | 30 |
| Guarded preparation enabled | 1.1857 [1.1005, 1.2096] | 30 |

The median difference was -2.7 ms; a paired bootstrap 95% interval was
[-38.4, 32.6] ms (20,000 resamples, seed 20261030). Each resample keeps
the adjacent enabled/control observations together and subtracts their group
medians. This found no resolved warm regression after the guard; it does not
establish exactly zero overhead or exclude smaller differences within that
interval. Command Mode generation options remain unchanged, and responses can
vary; character counts are retained rather than silently filtering outputs.

## Deadline simulation only

No deadline or rules-only insertion change ships. For release-based counts,
replay PR #91's exact measured release-to-completed-pipeline durations rather than
subtracting an assumed ASR time from these model-only probes. Its insertion target
is in-memory, so this still does not include external-app AX/paste time.

| Hypothetical cutoff after release | Short warm, before/after (n=30 each) | First process, before/after (n=5 each) | 5 min idle, before/after (n=1 each) |
|---:|---:|---:|---:|
| 2 s | 0/30 / 0/30 | 2/5 / 1/5 | 1/1 / 1/1 |
| 3 s | 0/30 / 0/30 | 2/5 / 1/5 | 1/1 / 1/1 |
| 4 s | 0/30 / 0/30 | 1/5 / 1/5 | 1/1 / 1/1 |
| 5 s | 0/30 / 0/30 | 1/5 / 0/5 | 1/1 / 0/1 |

First-process calls can share a warm system cache; these are not five independent
cold-model loads. Completion exactly at the cutoff counts as on time. With the
longer fixture, all six immediate warm model calls took 5.683 [5.668, 5.777]
seconds. All six would already exceed every listed cutoff before adding ASR or
insertion. A deadline therefore changes long warm dictations too; it is a product
choice, not simply a cold-start safeguard. These fixtures do not estimate its
frequency across the owner's real dictations.

## Recommendation and gate

Ship Command Mode recording-start preparation only. Keep the #91 dictation/VAD
lifecycle. Reject an idle keep-warm timer: its benefit is variable, the cold
threshold is not stable, and even refreshing the same retained empty session
repeatedly coincides with substantial wired-memory bursts. A normal-pressure
flag alone does not make that periodic work cheap on this 16 GB machine. No
background cadence, extra resident ASR model, or memory-budget setting ships.

Do not add launch or wake/unlock polish hooks from these results. The isolated
launch trigger still left five seconds of demand work, and the simulated wake
case has neither a demonstrated endpoint gain over recording-start preparation
nor evidence of a small incremental cost during real startup/wake. Defer a
polish deadline to the owner; the table above shows why a short deadline also
changes long warm dictations.

Plain dictation's release path is unchanged from #91: five-minute idle 8.105 →
4.626 seconds in that matched replay, warm 1.2785 → 1.2817 seconds (n=30 each).
This follow-up's model-only timings are not represented as a further measured
release-to-text reduction. No ASR weight paging or engine lifecycle is changed,
and no additional resident speech model is added.

`make generate && make build && make test && make lint` pass: 1,341 tests in
148 suites. The fake-model lifecycle tests cover independent command preparation
while dictation cleanup is Off, along with the existing pressure, cancellation,
unavailability and stale-ID behavior. Probe configuration/isolation tests need
no models. Ten Python analysis/parser tests and `bash -n` pass. No test requires TCC,
real models or a particular locale. `make validate` was not rerun: no speech
engine, SDK, decoding, VAD or quality behavior changes in this follow-up.

## Owner-selected opt-in, October 30

The owner chose **Keep AI polish ready**, off by default, with no polish deadline.
The orchestrator's final power rule honors the opt-in on AC even with Low Power
Mode enabled; Low Power Mode stops warming only on battery. IOKit source events
and power-mode notifications both re-evaluate it. One retained empty session is
refreshed on a 45-second cadence, with five seconds of timer tolerance, for a
15-minute activity window after dictation. Observed intervals were 49–50 seconds.
The timer sleeps until the next refresh or expiry; busy retries also coalesce.
Pressure uses the prewarmer's existing immediate stop event; model availability
is observed. There is no one-second polling. Copy and Dutch remain unchanged.

Both final variants ran on AC with Low Power Mode on, using the same public
217-character fixture, real model responses and three-second recording-start
prewarm lead. Each series held the heavy-bench lock. Startup required normal
pressure and load below 3; every timed foreground response waited for load below
3. Background hints logged load and followed the shipping pressure/power guards.
All live response checks and VM samples were normal pressure, and every timed
idle window passed a complete-refresh-coverage check. The on windows recorded
2, 6 and 12 refreshes. [Structured observations](2026-10-polish-ready-on-off-data.json)
include actual ages, load/power traces, intervals, source hashes and memory.

| Model response, seconds | Off | On |
|---|---:|---:|
| After 2 min quiet idle, n=1 | 4.105 | 1.624 |
| After 5 min quiet idle, n=1 | 4.108 | 5.105 |
| After 10 min quiet idle, n=1 | 4.104 | 5.044 |
| Immediate warm median [min, max], n=12/12 | 1.418 [1.374, 2.211] | 1.424 [1.395, 1.451] |

The two-minute call improved, but five and ten minutes regressed by about one
second. Their latest refreshes preceded the simulated recording lead by roughly
1 and 4 seconds, respectively. Overlap between speculative loading and demand is a
possible explanation, not an established cause. These n=1 cells do not establish
percentiles or a uniform speedup. Warm median difference was
5.9 ms with overlapping ranges. Timings cover only the model stage;
ASR, physical microphone capture and insertion are excluded. Recording-start
prewarm and fresh instruction-bearing polish sessions remain unchanged.

| Memory during the 10 min quiet window, MiB | Off median [min, max] | On median [min, max] |
|---|---:|---:|
| Global wired | 2758.2 [2656.7, 2977.7] | 2913.1 [2628.6, 4710.8] |
| Global compressor occupancy | 3108.8 [2975.8, 3575.3] | 4211.7 [3778.2, 5116.8] |
| Model-account physical footprint | 453.2 [453.2, 477.2] | 515.1 [455.5, 707.1] |

Each quiet ten-minute window excludes its first 15 seconds and the recording
lead: 111 VM and 37 fresh footprint samples per variant. On's observed shared
model-account footprint median was 62.0 MiB higher. Periodic refreshes coincided
with 1486.7 [1386.3, 2037.2] MiB global wired increases, n=18, using a
15-second post-hint peak against the preceding 12-second median. These shared,
overlapping counters must not be added or treated as exact memory uniquely
allocated to EchoNode. The later global compression level also reflects the
shared machine; there is no isolated per-app compression attribution.

An initial enabled attempt under warning pressure and a later attempt with an
extra DEBUG CPU skip were excluded. The final adapter removes that extra skip
so background hints follow the actual policy; the control never called that
branch. Shipping lifecycle, power, pressure, prompts and generation source hashes
match across variants. The probe sleeps once per idle gap. Earlier off-only
observations remain under `superseded_record` in the data file. No system power
setting, installed app, real app state or system cache was changed.

Generate/build/test/lint pass with 1,360 tests in 149 suites; 14 analyzer checks
and shell syntax checks pass. Fakes cover both power inputs, event stops,
requested sleeps/tolerance, expiry, pressure release without advancing time and
stale cancellation. Dutch had already been verified in the isolated screenshot
run with process-scoped `-AppleLanguages "(nl)"`; its strings are unchanged.
The PR remains draft because the valid idle measurements include regressions.

## Phase sweep after orchestrator review

The review of `9489ba29` asked whether foreground demand sometimes lands during
a refresh reload. The DEBUG probe now follows verified retained-session refresh
calls and measures demand at 2, 5, 10, 20, 30 and 40 seconds afterward, three
interleaved blocks. It uses the same fixture, fresh generation sessions and AC
with Low Power Mode on. The wrapper retains the bench lock and launch load check.
Each trial checks load below 3 and normal pressure before its reset response.
Fixed-offset demand records load without waiting, since waiting would change the
phase. Samples above the load ceiling stay in the data and are flagged.

VM sampling requests one-second intervals and fresh service footprint two-second
intervals; sampling work makes the actual intervals longer. Refresh memory windows
end before foreground demand. Each block also has a 60-second observation with
the app busy to suppress a second hint. No foreground inference occurs inside
those observation windows.

### Short-gap control

This first sweep waits for one controller hint after each foreground response.
That mostly puts the hint about 50 seconds after actual inference, so it is a
short-gap control, not proof of behavior after minutes of background-only hints.
The first trial waited for host load after its seed and had an 82-second quiet
age before the hint; the later probe normalizes that first interval with a reset
response after eligibility returns.

| Seconds after refresh | Model response median [min, max], s | n | Below load limit, n |
|---:|---:|---:|---:|
| 2 | 2.879 [1.424, 3.958] | 3 | 2 |
| 5 | 1.487 [1.458, 1.503] | 3 | 3 |
| 10 | 2.183 [2.059, 2.227] | 3 | 3 |
| 20 | 2.062 [2.051, 2.271] | 3 | 3 |
| 30 | 2.149 [2.074, 2.193] | 3 | 3 |
| 40 | 2.254 [2.144, 2.259] | 3 | 3 |
| 60, observation endpoint | 2.285 [2.141, 2.716] | 3 | 2 |

The unhinted 45-second control was 2.816 [2.684, 7.737] seconds, n=3,
with immediate warm calls at 1.381 [1.369, 1.767], n=12. No recording-start
hint is present on either side. This control also demonstrates the cold curve's
variance; it is not a matched two-, five- or ten-minute control.

In the three refresh-only observations, global wired memory rose by
1528.5 [1525.3, 1616.3] MiB. It returned within 128 MiB of the preceding
baseline after 7.9 [6.9, 15.2] seconds, requiring three consecutive samples.
Model-account footprint returned within 32 MiB of its baseline after
8.9 [6.9, 9.5] seconds, requiring two fresh samples after an observed rise.
These conservative thresholds and shared counters describe a memory wave,
not the SDK's exact work completion or proof of full weight eviction.

[The phase data](2026-10-polish-phase-sweep-data.json) retains trial timings,
loads, conditioning, source hashes, memory timelines, the unhinted control and
high-load observations. PR #93 stays draft.

### Background-only conditioning

The second sweep waits for three controller hints before each timed demand,
with no foreground inference between them. Its last real response precedes the
reference hint by 148.9 [148.6, 149.3] seconds. This tests repeated background
preparation after a longer break rather than a hint shortly after inference.
All six requested offsets have n=3 with normal sampled pressure throughout each
trial and refresh/demand load below 3. A warning after the initial seed occurred
before the first window; the probe waited for normal pressure before its reset.

| Seconds after refresh | Model response median [min, max], s | n |
|---:|---:|---:|
| 2 | 1.849 [1.518, 4.019] | 3 |
| 5 | 1.651 [1.546, 1.662] | 3 |
| 10 | 2.303 [2.183, 2.394] | 3 |
| 20 | 2.429 [2.242, 2.596] | 3 |
| 30 | 2.284 [2.189, 2.793] | 3 |
| 40 | 2.468 [2.310, 2.505] | 3 |
| 60, observation endpoint | 2.494 [2.482, 2.722] | 3 |

The third observation endpoint's load was 3.034 and remains flagged; the six
requested phase cells all met the ceiling. Across 42 complete conditioning-hint
windows, wired rise was 1590.2 [1306.0, 2144.2] MiB. Sustained wired return was
8.3 [6.6, 21.0] seconds; footprint return was 8.7 [6.5, 35.8] seconds. None was
right censored. In the three separate 60-second observations, wired rise was
1630.5 [1382.8, 1687.4] MiB, wired return 9.5 [7.3, 12.5] seconds and footprint
return 9.5 [8.4, 19.2] seconds. The same thresholds and fresh-snapshot rules apply.

Five-second demand was consistently faster than ten- through forty-second
demand. Two-second demand had a slow tail, but its median was faster than the
later phases. This does not establish a deterministic early penalty window.
The repeated memory wave shows transient allocations; it cannot by itself prove
that each hint performs a complete weight reload or that the service remains
busy until footprint returns. The short fully warm response window is an
observation, not a cache-residency guarantee.

A focused comparison adds the actual recording-start preparation request at two
seconds and demands polish at five seconds, after the same three-hint
conditioning. Its result was 1.793 [1.513, 4.101] seconds, n=3, versus raw
five-second demand at 1.651 [1.546, 1.662]. All comparison refreshes and demands
met the load ceiling and pressure remained normal. The wide range does not prove
that duplicate hints alone explain the earlier five-/ten-minute regressions.

### Candidate collision guard

The candidate keeps the 45-second target cadence and five-second tolerance.
Recording start defers future idle hints by at least ten seconds, while the
existing busy-phase gate suppresses them during recording and transcription.
An idle hint issued in the previous ten seconds, or still crossing the actor,
replaces the normal recording-start hint. Ten seconds covers the five-second
fast phase and the roughly eight-/nine-second median memory wave without
suppressing recording preparation throughout the later twenty-/forty-second
intervals. Longer memory tails are why this is a duplicate-work guard rather
than an asserted service-completion signal.

The framework cannot recall an issued prewarm. The guard does not wait before
generation and adds no polish deadline or fallback. Generation still uses fresh
instruction-bearing sessions. Retention off preserves recording-start preparation.
DEBUG counters now distinguish requests from actual SDK prewarm calls. Fake
clocks cover recent/queued suppression, its ten-second boundary, recording
cancellation, no intervening timer wakes, unchanged expiry and the off behavior.

### Matched candidate results and current blocker

The matched protocol requests n=3 per condition at two, five and ten minutes,
with the same fixture and three-second recording lead. Gap order rotates and the
first condition alternates. That repetition set is **not complete**.
The completed observations below are individual model-stage responses, n=1 per
filled cell. They must not be presented as validated median gains.

| Idle gap | Off, s | Ten-second duplicate-hint guard, s | Guard plus demand-entry session release, s |
|---:|---:|---:|---:|
| 2 min | 3.985 | 1.659 | 4.060 |
| 5 min | 4.072 | 5.338 | 4.462 |
| 10 min | 4.146 | 5.338 | Incomplete: worker interrupted the interval |

The guard-only run had full actual refresh coverage. At five and ten minutes its
recording-start SDK hint count was zero: suppressing that extra hint did not
remove the regressions. All three idle ages were the requested gap plus about
3.015 seconds, and load/pressure checks before the recording lead passed. The
last refresh preceded five-minute recording start by about 7.9 seconds, with real
polish about 10.9 seconds after it. Thus the earlier slow result was not solely
a duplicate recording-start request.

The next candidate releases `activityWarmup` alongside `recordingWarmup` at
polish entry, before the fresh instruction-bearing session. This removes the
unused idle reference during generation; later idle hints again retain one
empty session across refreshes. It did not improve its first two-minute cell,
and the first five-minute cell remained slower than off. This is an experimental
handoff change, not a demonstrated performance fix.

Two earlier enabled starts were censored before any timed idle cell. Startup
warning pressure left no active window in the first, then host load rose above
8. The retry overlapped a separate Rust build, with load reaching 14.8 and warning
pressure during warmup. Both raw attempts are preserved. The DEBUG foreground
gate now waits for normal pressure as well as low load before each response;
shipping hint policy and stops did not change. The valid first control already
had normal pressure before every response, so this additional predicate would
not change its flow. Warm-labelled responses delayed by resource waits are not
counted as immediate warm measurements.

Global warning samples **between** enabled refreshes are retained as memory cost,
not used to censor slower responses. Work-start guards and actual refresh
coverage are recorded separately. A global sample is not a per-process dispatch
notification trace, and this study cannot infer when a particular process received
an event. The existing source handler and fake event tests still verify immediate
client-reference release on delivered warning/critical events; issued SDK work
cannot be recalled.

| Ten-minute quiet window, MiB, n=1 window per arm | Off median [min, max] | Guard-only on median [min, max] |
|---|---:|---:|
| Global wired | 2966.6 [2307.2, 3482.2] | 2735.8 [2431.8, 4335.9] |
| Global compressor occupancy | 4391.9 [4147.4, 4696.2] | 4897.5 [4392.6, 5780.3] |
| Model-account footprint | 454.3 [453.2, 498.2] | 516.2 [455.5, 722.2] |

VM/fresh-footprint sample counts were 422/211 off and 381/190 on. The observed
compressor difference is 505.5 MiB and account-footprint difference 61.9 MiB.
These are shared counters, with intervening external work; they are not isolated
allocations charged to EchoNode. Wired median was lower in this pair while the
on peak was higher. Do not add these overlapping counters together.

During the demand-entry release candidate's ten-minute interval, the probe began
reporting Low Power Mode off at **2026-10-30 14:26:02 UTC**. Read-only
`pmset -g custom` showed AC `lowpowermode 0`, battery `lowpowermode 1`, and
`pmset -g batt` showed AC power at 100%. The worker issued no power-setting writes.
The worker incorrectly treated this as invalidating the comparison and stopped
its isolated probe. The two completed cells remain recorded; the ten-minute
cell is incomplete because of that interruption, not because AC Low Power Mode
off is disallowed.

The orchestrator clarified that both Low Power Mode states exercise the same
shipping path on AC. Future series accept either state, record it, and match it
within each on/off pair. Only battery power invalidates a series for power-source
reasons. The owner's concurrent work has unknown duration and will not be paused
or controlled by the worker.

The initial matched repetitions awaited quiet windows. The offline-tested supervisor
in `Tools/LatencyAnalysis/run_matched_warmth.py` requires at least five minutes
of observed normal pressure and one-minute load below 3
before each roughly eighteen-minute series, holds the bench lock only while
measuring, and aborts/requeues if resource conditions deteriorate. Waiting uses
two-minute sleeps. It records Low Power Mode histories and primary-cell states,
and pairs matching histories without rejecting either AC state. Completed
exploratory data and all aborted attempts remain
separate from that repeated validation. The bounded away-only policy below
supersedes the initial unbounded retry policy.

[The guarded-repeat artifact](2026-10-polish-guarded-repeats-data.json) preserves
source manifests, the valid control, the guard-only failed candidate, the partial
release candidate, recorded power transition and both censored starts. The shorter cadence
experiment has not run; its benefit and energy/memory cost remain unresolved.
There is no reliable five-/ten-minute gain established here. **Keep PR #93 draft;
this evidence does not justify shipping the setting.** No deadline or fallback
was added, and no installed app, real app state or system cache was changed.


### Startup pressure under the owner’s normal workload

The first fourteen quiet-qualified starts all aborted before a timed idle
response completed. Thirteen stopped on kernel pressure level 2, and one on
one-minute load exceeding 3 while pressure remained normal. All were off-arm
starts on AC with Low Power Mode off, so none measured periodic keep-warm work.
The thirteen warning samples appeared during startup model work. Repeatedly
loading polish routinely tipped this 16 GB Mac under the owner’s normal workload
into warning pressure, where the shipping retention setting pauses by design.
This is a practical operating limit as well as a measurement limitation.

The last five starts each hit pressure level 2. Their abort snapshots recorded
roughly 4.7–4.8 GB of system swap in decimal units and about five thousand free
pages. These are global counters on the owner’s working machine, not isolated
allocations charged to EchoNode. Raw timestamps distinguish sampler startup,
probe startup and the later five-second supervisor detection; no partial start
is promoted to a successful latency cell. All fourteen attempts remain preserved.
The [attempt artifact](2026-10-polish-quiet-attempts-data.json) records the abort
reason/pressure, swap/free-page samples, source identity and per-start timelines.

The orchestrator replaced repeated foreground retries with a bounded away-only
supervisor. A start requires HID idle time of at least ten minutes from
`ioreg -r -c IOHIDSystem -d 1`, in addition to the existing normal-pressure,
low-load, AC and unlocked-screen gates. An idle-counter reset during timing
aborts and requeues the whole series. A pressure abort imposes at least thirty
minutes of backoff, persisted across restarts. Waiting still uses two-minute
sleeps outside the bench lock. The collection policy capped work at **08:00 CET on 2026-10-31**
(**07:00 UTC**) or after **twelve additional aborted attempts**, whichever comes
first, with publication of completed work and attempt outcomes even if three
matched pairs remained unavailable. The collection completed before either cap. The app source,
measurement protocol, power policy and shipping stop conditions are unchanged.


## Bounded overnight matched result, October 31

**The setting did not produce a reliable gain. Keep PR #93 draft; these results
do not justify shipping it.** Three full on/off pairs completed at 03:28 UTC,
before the 08:00 CET deadline and with eleven of twelve additional aborts used.
The supervisor exited and released the bench lock. Automatic retrying ended.
App source, shell probe and memory sampling protocol were unchanged throughout;
only supervision gained away, backoff and safety caps.

All six completed series ran on AC with **Low Power Mode off throughout**, matched
within every pair. The owner changed that setting; the worker never did. On AC,
either Low Power Mode state exercises the same shipping retention path. Normal
sampled pressure, one-minute load below 3, unlocked screen and at least ten
minutes of HID idle were verified throughout each retained series. Before each
start, the supervisor observed normal pressure/load for at least five minutes,
checking every two minutes. It held the bench lock only during timing and
aborted/requeued on resource deterioration or owner return.

Pairs ran off/on, on/off, off/on, rotating idle orders 2/5/10, 10/2/5 and 5/10/2
minutes. Every response used the same 217-character English fixture, actual
recording-start preparation and a three-second recording lead. Primary ages were
123.016–123.024, 303.011–303.024 and 603.014–603.024 seconds. Each of the three
on-series issued twenty verified retained-session hints, with full refresh
coverage; off issued none. Successful model-response counters validated 114
calls across the six full series. No unavailable-model or rules-only fallback
was counted as model work.

| Model response, s | Off median [min, max] | On median [min, max] | n per arm |
|---|---:|---:|---:|
| First after 2 min idle | 0.988 [0.911, 1.008] | 1.003 [0.990, 2.141] | 3 |
| First after 5 min idle | 2.123 [0.950, 2.139] | 2.410 [1.347, 2.790] | 3 |
| First after 10 min idle | 2.145 [1.001, 2.152] | 2.728 [0.991, 2.788] | 3 |
| Immediate warm | 0.888 [0.826, 0.947] | 0.882 [0.832, 0.961] | 36 |

The median within-pair on-minus-off differences were +0.079 [0.015, 1.133] seconds
at two minutes, +0.397 [0.287, 0.651] at five, and +0.583 [-0.010, 0.636] at ten,
n=3 differences each. This differs from subtracting the two arms’ medians.
Eight of nine paired idle cells were slower on; the remaining ten-minute cell
was only 10 ms faster. All three five-minute cells regressed. Immediate warm
series medians were 0.891 [0.869, 0.896] off and 0.883 [0.882, 0.887] on, n=3.
All 72 warm-labelled calls met the immediate-age limit of lead plus one second;
none was delayed by a resource wait. These ranges are observed extremes, not
confidence intervals. Overnight controls were faster than the earlier daytime
controls; the datasets are not pooled, and n=3 does not establish tail percentiles.

At five minutes, all on-series suppressed the recording-start SDK hint; demand
landed 6.12–9.54 seconds after the latest background hint. At ten minutes, two
on-series suppressed that hint and demand landed 8.88–9.29 seconds after refresh;
both were slower. The third issued a recording hint, with demand 14.07 seconds
after background refresh, and was essentially tied with off. Suppressing duplicate
hints and releasing preparation references at demand therefore did not establish
a fix. The phase sweep’s memory fall times remain proxies; these observations
do not prove an exact backend busy interval or eviction rule. The 45-second
cadence remains unchanged. A shorter cadence has not been validated and would
increase the frequency of the observed memory bursts; no further tuning or
polish deadline/fallback was added.

### Memory over the completed ten-minute episodes

Each quiet window excludes its first fifteen seconds and the recording lead.
The first table reports the median of three window medians, with the range of
those three medians. The second retains individual sample extremes across those
windows. VM/fresh-footprint sample counts were 1468/734 off and 1471/736 on.

| MiB, three windows per arm | Off window medians: median [min, max] | On window medians: median [min, max] |
|---|---:|---:|
| Global wired | 2735.0 [2703.6, 2829.5] | 2672.3 [2333.9, 2885.3] |
| Global compressor occupancy | 3009.5 [2910.1, 3023.5] | 2983.1 [2964.8, 3028.5] |
| Model-account physical footprint | 455.3 [453.1, 462.0] | 473.0 [471.2, 473.0] |

| MiB, individual sample [min, max] | Off | On |
|---|---:|---:|
| Global wired | [2647.4, 3018.1] | [2235.5, 4709.6] |
| Global compressor occupancy | [2769.4, 3496.0] | [2852.3, 3167.0] |
| Model-account physical footprint | [453.1, 495.1] | [453.2, 661.4] |

The footprint median was 17.7 MiB higher on, with a 661.4 MiB peak versus 495.1
MiB off. Global wired peaks were about 1.65 GiB higher on, despite a lower
across-window median. The median compressor occupancy was not higher in these
successful quiet runs; that does not erase the earlier daytime pressure aborts
or isolate any memory saving. The per-series median hint-correlated wired rises
were 1525.4, 1600.1 and 1554.9 MiB, using the existing twelve-second pre-hint
baseline/fifteen-second post-hint peak method. All counters are shared with other
system work. Account footprint, global wired and global compression overlap and
must not be summed or treated as exact incremental app allocations. Energy was
not measured directly.

### Complete attempt outcome log

| Collection phase | Starts | Full series | Pressure aborts | Load aborts | Owner-return aborts |
|---|---:|---:|---:|---:|---:|
| Initial daytime quiet-qualified starts | 14 | 0 | 13 | 1 | 0 |
| Bounded away-only collection | 17 | 6 | 3 | 3 | 5 |
| Total | 31 | 6 | 16 | 4 | 5 |

All sixteen pressure aborts recorded kernel level 2; the four load and five
owner-return aborts recorded level 1. The pressure aborts were off-arm startup
loads, not periodic on-refresh windows. The bounded pressure retries respected
the thirty-minute backoff, and owner-return aborts followed a reset HID counter.
Partial successful responses from abandoned series remain recorded separately;
they are not substituted into the three matched pairs. These counts describe
observed resource outcomes and cannot be hidden as latency successes.

Loading polish routinely tipped the 16 GB working Mac into warning pressure
under the owner’s normal workload, where retention pauses by design. Overnight
quiet runs eventually succeeded, but still did not establish a five-/ten-minute
latency benefit. The [full bounded artifact](2026-10-polish-bounded-matched-data.json)
preserves every attempt’s logs, successful partial responses, abort reasons and
pressure, compact VM/footprint timelines, qualification/backoff/HID events, source
hashes, all six independently rechecked summaries and all pair assignments.
The [initial-start artifact](2026-10-polish-quiet-attempts-data.json) preserves the
first fourteen raw starts and links the completed bounded result. Earlier phase
n=3 and exploratory n=1 evidence remain separate. No owner process, system power
setting, installed app, real app state or system cache was changed.

Publication verification passed `make generate && make build && make test &&
make lint`, 1,370 hosted tests in 150 suites and strict lint, plus 34 offline
analysis/supervision tests. The shipping strings were unchanged from the accepted
isolated Dutch look. PR #93 remains draft for the orchestrator/owner decision.
