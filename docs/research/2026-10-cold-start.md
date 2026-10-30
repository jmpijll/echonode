# Cold and idle dictation latency

Polish, rather than a missing ASR launch load, caused the long after-idle delay in
this replay. Starting model-only polish prewarm while speaking reduced the observed
five-minute-idle release from **8.10 to 4.63 seconds**. Warm medians were **1.2785
and 1.2817 seconds**, a 3.2 ms difference within the measured variation. Silero
preload removed its first-load work from release with a small app-footprint cost.

## Method

Apple M4, 16 GB RAM, macOS 27.0.1 build 26A434, Xcode 27.2 build 27B5038j.
FluidAudio 0.18.0 and argmax-oss-swift 1.1.1 remain pinned. The real DEBUG app-path
replay from the [speed pass](2026-10-speed-pass.md) uses Parakeet Ultra, explicit
English, Standard cleanup and Keep my words, with no field context, standing
instruction, vocabulary boosting, translation or word-confidence tracking.

The input is the same cached FLEURS `en_us_0000.wav`, 10.56 seconds at 16 kHz mono,
SHA-256 `7835bd6ffb54ce38a2a9bcde3905ba424faed94d50a474f21a9cbe9209b869df`.
No audio corpus or speech weights were fetched. Original model files were left
unchanged. Each series uses disposable APFS model clones and an ad-hoc DEBUG copy
with bundle ID `com.jmpijll.EchoNode.latency`, network denied, unique defaults and
an in-memory SwiftData container. No live composition root, microphone, permission
service, recovery spool or voice enrollment is constructed. The owner's running
app is left alone.

Each final variant ran five fresh processes. Each process measured its first
release and five warm releases. The first process also kept its graph alive,
slept for five minutes without keep-warm work, measured one after-idle release and
five more warm releases. That gives n=5 first, n=1 idle and n=30 warm per variant.
Before and after both simulate a three-second speaking lead before every release,
so the warm comparison has the same inter-call cadence. This lead and initial
model preparation are outside the release timer. The after variant calls the
shipping `DictationPrewarmer`, not a replacement polisher.

Actual idle gaps were 300.0052 seconds before and 300.0103 after. Actual speaking
leads were 3.0052 [3.0003, 3.0102] seconds before and 3.0057 [3.0011, 3.0109] after,
n=36 each. Sleeps request zero tolerance and record actual elapsed time.

The driver holds `/tmp/echonode-heavy-bench.lock` throughout each series, including
the idle gap, honors the `.next` reservation, and starts each process only below
one-minute load 3.0. Raw load traces and samples are in
[the data file](2026-10-cold-start-data.json). An early run overlapping the
orchestrator's 00:40–00:44 CET build and owner-app relaunch on October 30 was
cancelled and excluded in full. Exploratory runs were superseded by these final
matched series. One exploratory driver stopped after a complete idle episode
because Bash rejected an empty array; the fixed driver completed both final
five-process series with exit 0.

The release timer covers the real VAD, ASR, cleanup, polish and in-memory insertion
path. Stage intervals use the monotonic DEBUG recorder at the signpost boundaries.
Insertion is service plumbing, not physical AX/paste delivery. The file is already
decoded at release, and no physical microphone timing is claimed. Unified-log
queries found zero `Foundation Models polish failed` warnings for the isolated
probe executables during the final timed windows.

## Release to text

All timing cells are seconds, median [minimum, maximum]. A single idle observation
has an identical median, minimum and maximum; it is not a distribution estimate.

| Call | n per variant | Before | After |
|---|---:|---|---|
| Fresh process | 5 | 1.3623 [1.3466, 9.5362] | 1.3318 [1.2915, 4.0328] |
| After idle | 1 | 8.1047 [8.1047, 8.1047] | 4.6261 [4.6261, 4.6261] |
| Warm | 30 | 1.2785 [1.2569, 1.3303] | 1.2817 [1.2649, 1.3679] |

The observed after-idle reduction is 3.48 seconds. Warm median difference is
+3.2 ms. Independently resampling the five process clusters per variant 10,000
times gives a 95% bootstrap interval of -2.7 to +29.6 ms for that warm difference,
with seed 20261030 and nearest-rank endpoints. This run detects no warm slowdown;
it does not establish a universal per-call bound. The fresh-process tail also
fell, but fresh processes can share a warm system-model cache, so the small sample
must not be read as a cold-load percentile guarantee.

## Per-stage breakdown

| Variant / call | n | VAD | Engine | Cleanup | Polish |
|---|---:|---|---|---|---|
| Before / first | 5 | 0.0553 [0.0524, 0.4202] | 0.1375 [0.1344, 0.1415] | 0.0009 [0.0009, 0.0011] | 1.1669 [1.1540, 8.9724] |
| Before / idle | 1 | 0.0127 [0.0127, 0.0127] | 0.1518 [0.1518, 0.1518] | 0.0003 [0.0003, 0.0003] | 7.9366 [7.9366, 7.9366] |
| Before / warm | 30 | 0.0214 [0.0166, 0.0234] | 0.1169 [0.1056, 0.1428] | 0.0003 [0.0003, 0.0005] | 1.1374 [1.1231, 1.1614] |
| After / first | 5 | 0.0228 [0.0157, 0.0267] | 0.1346 [0.1308, 0.1374] | 0.0009 [0.0008, 0.0013] | 1.1664 [1.1284, 3.8786] |
| After / idle | 1 | 0.0137 [0.0137, 0.0137] | 0.6805 [0.6805, 0.6805] | 0.0007 [0.0007, 0.0007] | 3.9257 [3.9257, 3.9257] |
| After / warm | 30 | 0.0215 [0.0124, 0.0231] | 0.1145 [0.1020, 0.1233] | 0.0003 [0.0003, 0.0004] | 1.1458 [1.1287, 1.2360] |

Polish accounts for 7.94 of the baseline's 8.10 seconds after idle. The candidate's
ASR stage was actually slower in that pair, 0.681 versus 0.152 seconds, while polish
fell to 3.93 seconds. An earlier exploratory pair also showed a multi-second polish
tail and a release reduction from 7.15 to 4.65 seconds with the same requested
speaking lead, but it is not pooled into the final comparison.

Engine preparation before the pipeline was 0.2038 [0.1881, 22.2736] seconds before
and 0.1948 [0.1918, 21.9032] after, n=5. This is the known cached-load/specialization
variance, not a new ASR speedup. VAD preload took 0.0324 [0.0305, 0.3985] seconds,
n=5, outside release. Its first release interval fell from a 55.3 ms median to
22.8 ms, while warm VAD medians stayed near 21 ms.

## Memory and lifecycle

Footprints are app-process `task_info(TASK_VM_INFO).phys_footprint`, in MiB,
median [minimum, maximum]. They are not total system RAM or a measurement of the
separate Foundation Models service's memory.

| App process footprint, MiB | Before | After |
|---|---|---|
| Engine ready, n=5 | 32.89 [32.86, 40.33] | 33.03 [32.80, 40.42] |
| After warm calls, n=30 | 45.59 [36.56, 55.36] | 45.63 [37.52, 55.74] |
| After idle, n=1 | 33.72 [33.72, 33.72] | 34.05 [34.05, 34.05] |

Within-process engine-ready to VAD-preloaded footprint increments were **+0.20
[+0.20, +1.61] MiB**, n=5. The difference between warm app-footprint medians was
**+0.05 MiB**. The first-use VAD model is the existing approximately 2 MB checkpoint;
only the configured normal or whisper sensitivity is preloaded, not both. No
additional ASR model is made resident.

The microphone starts before the asynchronous polish warm-up is scheduled. The
start-time app/site override must allow cleanup, and the model must be available.
The warm-up is an empty session because Auto's detected language is unknown while
speaking. Actual polish still creates a fresh session with the real instructions,
context and unchanged generation options. It consumes no speculative transcript.
The speculative session is released on polish entry, return to idle, cancellation,
memory pressure or teardown. Recording identities prevent late cleanup from
clearing a newer warm-up.

Both speculative loads query live kernel pressure before starting; elevated or
unknown pressure skips them. Warning/critical notifications cancel the app's tasks
and release its warm-up session. VAD checks cancellation before starting and before
publishing a loaded manager; demand and preload share their in-flight load. An
already-issued Foundation Models prewarm has no cancellation API, so the framework
owns any in-flight service work after the app drops its reference. Demand inference
and fallback remain available under pressure. Pressure handling is tested with
fakes; no real memory-pressure event was forced on this shared machine.

## Choices kept out

- **ASR keep-warm or silent inference:** the ASR idle penalty was inconsistent.
  The final baseline needed 0.152 seconds; the candidate needed 0.681. That does
  not prove weight paging. It would add compute and resident-memory risk to address
  much less delay than the measured polish load, so no ASR timer or priming was added.
- **Persistent instruction-bearing polish sessions:** Auto's language hint is
  resolved after transcription, and a fresh inference session avoids conversation
  carry-over. Model-only prewarm helped without this extra state. The old speed
  pass's warm-only instruction/prefix and macOS 27 reset experiments remain
  unselected; their cold behavior is not claimed here.
- **Launch/wake polish prewarm:** not shown necessary by these measurements and
  would load the system model when dictation may never happen. Warming starts only
  while recording, with memory gating.
- **ASR loading UX changes:** source inspection confirms `beginDictation` returns
  `modelPreparing(progress:)` for an active prepare before entering recording.
  Launch already prepares the selected engine. That behavior was retained.

The installed SDK marks `LanguageModelSession.prewarm(promptPrefix:)` available
from macOS 26.0. No macOS 27 mutable-transcript API or deployment-target bump is used.

## Verification and limits

`make generate`, `make build`, `make test` and `make lint` pass. There are **1,334
tests in 146 suites**, including fake-based checks for disabled/unavailable polish,
already-elevated pressure, cancellation before queued work starts, warm-up retention
through release, idle cleanup and late cancellation versus a newer recording.
The latency summarizer's offline checks and shell syntax checks pass. ASR engine
implementations, decoding settings, SDK pins and prompts are unchanged, so the
conditional `make validate` engine-change gate was not required.

A final review tightened VAD load-task cleanup to clear only its own task after a
retry. The final local gate includes that fix; it does not change the successful
cached paths measured above. The storage factory moved unchanged into
`AppDependencies+Storage.swift` to keep composition-root size within repo lint limits.

These are matched five-minute-idle episodes on one shared Mac, not a 31-hour soak,
reboot, OS-update eviction test or forced-swap experiment. System caches were never
purged. The three-second speaking window hides only part of a cold model load;
short recordings can still have a residual tail. Longer real speech may hide more,
but no longer-lead speed claim is made. Physical capture and external-app insertion
still need the owner's normal smoke test. No new user-facing strings or Settings
controls were introduced.

## Reproduce

Build once, then run from this worktree using an already-cached 16 kHz clip:

```sh
make generate
make build
SKIP_BUILD=1 IDLE_SECONDS=300 scripts/measure-pipeline.sh parakeetUltra \
  /path/to/cached/en_us_0000.wav --polish --recording-seconds=3 > /tmp/before.log 2>&1
SKIP_BUILD=1 IDLE_SECONDS=300 scripts/measure-pipeline.sh parakeetUltra \
  /path/to/cached/en_us_0000.wav --polish --recording-seconds=3 \
  --preload-vad --prewarm-model > /tmp/after.log 2>&1
python3 Tools/LatencyAnalysis/summarize.py /tmp/before.log /tmp/after.log
python3 Tools/LatencyAnalysis/summarize.py --self-test
```

The driver handles the lock and removes only its disposable app/model copies.
Keep other builds and model runs outside its lock window. On a busy machine it
waits in 30-second steps for eligibility. A DEBUG app without the requested timing
controls is rejected before execution.
