# Tools

Standalone verification and research tools. Nothing here is part of the app
target or of `make build`/`make test`; each package is built and run on its
own. Generated audio, logs and reports under these directories are gitignored
(only `baseline.json` and the source are checked in).

## ValidationHarness/ — the standing gauntlet and release gate

`Swift package` linking the exact FluidAudio/WhisperKit revisions the app
ships. It reuses this machine's already-downloaded models (never downloads
models for CI, never modifies them) and needs real audio synthesis via `say`.

From the repository root, the release gate is:

```bash
make validate   # cd Tools/ValidationHarness && swift run -c release ValidationHarness regression
```

`regression` runs the synthetic clean subset through every engine and diffs
mean WER per engine × language against `baseline.json`. It **fails closed**
(exit 2): a missing/unreadable baseline, a baseline cell absent from the run,
a skipped item, an engine load or recognition error, a non-finite/negative
WER, or a WER regression past `max(+3 points, 1.5× baseline)` all fail the
gate. The required coverage is fixed in `Bench` before any task is built —
the six standing engines × the five standing languages × profile, never read
from the baseline and never derived from the tasks that were constructed — and
the constructed task list must match the canonical corpus manifest, so a
truncated baseline, task list or result set all fail instead of shrinking the
check. Results are matched to the manifest on the whole item identity (id,
language, profile), so a relabelled result cannot cover a different item, and
one outside the canonical set is reported as an unexpected identity. The pass
line reports the cells actually compared (30 clean cells) and the items
actually measured — never the baseline's total cell count. Re-record
the baseline only deliberately, with `bench --write-baseline`; the gate never
writes it.

Other modes: `m44`, `apple-phrases` (what the Apple Speech result stream
actually delivers), `bench` (full benchmark; `--smoke`, `--no-fleurs`,
`--no-sensevoice`, `--write-baseline`), `fetch-fleurs` (one-time ~1.2 GB
FLEURS corpus), `export-manifest` (the task list the external candidate tools
consume), `parakeet-audition <v3|ultra>` with `parakeet-audition-report` (one
Parakeet version per process over synthetic plus every FLEURS clip, then a paired
comparison with bootstrap intervals; not part of `bench` or the gate; the Ultra
result is in `docs/archive/reports/PARAKEET-ULTRA-AUDITION.md`), `longform <v3|ultra>` with
`longform-report` (the long-dictation check: 1–3 minute recordings joined from FLEURS
clips through the app's long-form path, with the single-clip control, window damage,
`<unk>` rate, latency and memory; the same report has the results),
`whisper-variant <variant>` and `sensevoice` (single-column
follow-ups), `voicelock`, `voicelock-fleurs`, `voicelock-silence`,
`whisper-prompt-debug`, `whisper-prompt-matrix` (Whisper vocabulary-prompt shapes ×
audio; add `--word-timestamps` for the confidence-highlighting decode path),
`whisper-tokenizer` (fetches only the tokenizer, never model weights),
`whisper-offline` (loads the downloaded Whisper model from disk and transcribes without
`WhisperKit.download`; run it under
`sandbox-exec -p '(version 1)(allow default)(deny network*)'` to prove it offline). Run `swift run -c release ValidationHarness` with no
arguments for the full list. Report files land in this directory
(`bench-report.json`, `regression-report.json`, etc.).

Whisper tokenizers use `<Models>/whisper-tokenizer`, with the same path helper as the app.
Harness modes never inspect or migrate the old Documents cache. For an isolated check,
set `ECHONODE_VALIDATION_MODELS_DIRECTORY` to a temporary Models directory containing
a copy of the Whisper weights in their existing Hub layout. Run `whisper-tokenizer`
first, then `whisper-offline` with networking and Documents access denied. The offline
mode never fetches weights or tokenizers. Add `--cpu-only` to `whisper-offline`
to avoid ANE compilation when checking tokenizer storage.

Parked M50/M52 experiments live in a separate executable so the standing
validation binary stays focused:

```bash
swift run -c release ValidationHarnessResearch ensemble --sample 30
swift run -c release ValidationHarnessResearch ambient-vocab
```

Offline gate tests (no models, no network, no permissions):

```bash
swift test
```

Regression mode now requires seven paths, including separate `Nemotron` explicit
and `Nemotron (Auto)` columns, across five languages: 35 clean cells and 58 canonical
items. The Auto column compiles the same session helper as the app. Its five clean
baseline cells were added selectively; the previous 180 aggregates are unchanged.
`export-manifest --regression` exports exactly those 58 items for isolated checks.

For an offline run inside an outer `sandbox-exec` network-denial profile, pass
`make validate VALIDATION_SWIFT_FLAGS=--disable-sandbox` to avoid nesting SwiftPM's
build sandbox. The outer runtime sandbox still denies network access; ordinary
`make validate` keeps SwiftPM's default behavior.

Target layout: `HarnessGate` (pure regression-gate decision + its offline
tests), `HarnessCore` (engine loading, corpus, bench; its tests pin the
canonical regression manifest to the checked-in corpus and baseline),
`ValidationHarness` (standing modes), `ValidationHarnessResearch` (M50/M52
spikes).

Reports in `docs/archive/reports/` are frozen history and still name the
pre-split paths and invocations — `Sources/ValidationHarness/Corpus.swift` is
now `Sources/HarnessCore/Corpus.swift`, the M52 spike is now
`Sources/ValidationHarnessResearch/AmbientVocabSpike.swift`, and its mode runs
as `swift run -c release ValidationHarnessResearch ambient-vocab`. This file is
the current inventory; the archive is not rewritten to match moves.

The `scripts/*.py` candidate drivers (ARK, Cohere official weights, MLX
runtime columns) are archived M47 re-sweep tooling, not part of the standard
runs. They need Python with `torch`, `transformers`, `librosa` (and an MLX
runtime for `py_bench.py`), plus `bench-manifest.json` from the harness's
`export-manifest` mode.

## Qwen3Bench/ — candidate-model sandbox

Separate package and dependency graph on purpose: `speech-swift` depends on
the standalone `argmaxinc/WhisperKit` repo, which SPM refuses to coexist with
the `argmax-oss-swift` monorepo the main harness pins. Candidates audition
here and never enter the main graph. Targets: `Qwen3Bench`, `OmniBench`
(Meta Omnilingual ASR) and `Qwen3StreamSpike`; all read a manifest exported
by the main harness and write their own gitignored report.

`ValidationHarness nemotron-vocabulary` checks Unified's streaming configuration and the
explicit-path CTC fallback on the standing multilingual jargon cases. Use the isolated
`ECHONODE_VALIDATION_MODELS_DIRECTORY` override and deny network access.

## ModelWatch/ — FluidAudio candidate sandbox

The standing place to audition new speech models that FluidAudio supports before the app or the
main harness bumps. It pins its own FluidAudio version (0.18.0), reads the harness's
`export-manifest` output and writes a gitignored `modelwatch-<mode>-report.json` in the bench
record shape. Modes: `lite` (Nemotron 3.5 Transcribe Lite), `unified` (Nemotron Unified 0.6B
offline), `legacy` (cached Nemotron 3.5 reference) and `stream-<left>_<chunk>_<right>` (its streaming encoder, fed 160 ms buffers). Pass a
scratch models directory, never the app's model cache. Streaming mode loads cached files locally.
Use `--auto` to compare the Auto prompt against explicit languages, and `--primer` to test
350 ms of leading silence. Reports have separate `-auto` / `-primer` suffixes. The probe logs
partial count and prefix rewrites, confidence range, detected language, and manager-switch time.
`--switch-test` repeats one clip per language three times with the app's candidate-before-cleanup order.
For Auto-policy experiments, `--trace` retains audio-clock partials and language confidence
in each record, including the final update. `--lock` detects a prompt from partial text,
loads a candidate before releasing any previous manager, and replays the retained audio.
Tune `--lock-words 5`, `--lock-confidence 0.9`, `--lock-languages en,nl,de,fr,es` and
`--lock-primer`. `--prefix-handoff` keeps Auto until the replay preserves the displayed
prefix; otherwise it finishes with Auto. `--prior-language fr --prior-after 3` tests a
synthetic prior only when Auto has emitted no text. It does not read real user history.
`--keep-auto-partials` keeps Auto's live text for the whole recording and uses the
candidate only for the final result, after the app hides live text. Candidate managers
are released after each session unless `--reuse-candidate` is supplied.
`--lock-deadline 6` bounds when detection may lock. `--realtime` paces buffer arrivals
and records wall-clock release latency and partial-update gaps.
`--final-replay` measures the app's shared Auto session helper directly, including
its fixed language, confidence and opening-window policy. Auto-policy modes require
`stream-70_7_7`, so another streaming context cannot be mislabeled as the app path.
`--prompt-language` supplies a fixed prompt for negative controls. `--label NAME` keeps
candidate reports separate. These are research paths, not app behavior.

Use `ModelWatch/run-locked.sh COMMAND ...` for every benchmark on the shared Mac. It
acquires `/tmp/echonode-heavy-bench.lock`, waits for 1-minute load below 3.0, logs load,
and releases the lock on exit. Build first, outside the lock. Deny network access during
measurements. `--download-only` fetches only the required streaming files into the supplied
scratch directory if missing, without loading models or benchmarking.
`python3 ModelWatch/analyze-auto.py REPORT ...` summarizes WER, rewritten clips, removed
characters, finish latency, replay time and wrong-language locks. The serial-feeder
release estimate includes pending append/replay work; it is not a microphone measurement.
Live rewrites and final replacements are reported separately, because the app hides the
HUD's live transcript at release. `analyze-auto.py --screen AUTO EXPLICIT` screens
confidence/length/deadline settings from paired traces; wrong prompts invalidate a row,
and selected settings still need a causal replay run.
The app loader, language detector and harness WER normalizer are symlinked into this package.
The Auto session helper is shared with the app and harness too. Run its trace tests
with `swift test -c release --package-path Tools/ModelWatch`, and its report-analysis
tests with `python3 Tools/ModelWatch/test_analysis.py` from the repository root.
Findings:
[`docs/research/2026-10-nemotron-models.md`](../docs/research/2026-10-nemotron-models.md).

## CohereCoreMLSpike/ — archived reference driver

Not a build target. `transcribe.swift` is a from-scratch CoreML driver kept
because the tensor shapes, prompt template and KV-cache loop were reverse
engineered and are not documented upstream. It needs the Apache-2.0 4-bit
conversion, compiled alongside the script; see `CohereCoreMLSpike/README.md`.
The `fleurs` mode takes the harness's `bench-manifest.json` as a required
argument.

## MeetingSpike/ — local meeting-notes research spike

Throwaway package for `docs/research/2026-10-local-meeting-notes.md` (#48): FluidAudio
0.17.7 only, not in the main harness's graph. Modes: `fm-info` (Foundation Models context
window), `selftest` (DER scoring-order check on synthetic cases), `asr` (Parakeet Ultra over a whole file), `diarize` (offline VBx, scored against an
RTTM), `merge` (words + speaker turns), `summarize` (chunked Foundation Models notes).
Takes its audio from paths you pass; the report says which AMI files it used. Run
`swift package clean` in the directory afterwards.

## PolishBench/ — paired polish latency and quality experiments

Compiles the app's real rule pipeline, Foundation Models polisher and prompt builder,
and the harness WER normalizer with `swiftc`. It reads existing Parakeet Ultra FLEURS
transcripts/references and includes 90 checked-in English/Dutch/German/French/Spanish
dictation fixtures with hand-written expected outputs, plus a separate 15-case grammar
audit. The load-gated driver pairs
fresh baseline and candidate calls, saves per-call JSON/JSONL under ignored
`results/`, and reports latency distributions, WER and cleanup/meaning alarms.
It never launches the app or loads speech models. Build/run, offline scoring checks,
quality limitations and variant definitions are in [PolishBench/README.md](PolishBench/README.md).

## PolishLatency/ — Foundation Models timing probe

This standalone probe compiles the app's `FoundationModelsPolisher` and prompt
builder directly, with minimal stand-ins for their logging and language types.
It does not start the app or access a microphone. Run from the repository root:

```bash
swiftc -O -parse-as-library -o /tmp/echonode-polish-latency \
  Tools/PolishLatency/main.swift EchoNode/Core/Enhancement/PolishPromptBuilder.swift \
  EchoNode/Core/Enhancement/FoundationModelsPolisher.swift \
  EchoNode/Core/Enhancement/ToneStyle.swift EchoNode/Core/Enhancement/CleanupIntensity.swift
uptime
for n in 1 2 3 4 5; do /tmp/echonode-polish-latency; done
uptime
```

Start only when the 1-minute load is below 3.0. Each process makes six calls:
the first after launch and five following calls, each with a new session. The
operating system may keep its model warm across processes, so a first call is
not necessarily a system-cold model load. Report the median, minimum, maximum
and range, along with the loads and input length. Pass `prewarm` to compare a
fresh session prewarmed three seconds before each response. That comparison
calls the framework directly with the app's instructions and prompt; it does
not measure the app's scheduling or field context. This probe uses a short
English question, standard cleanup, casual tone, and no field context or
standing instruction; model output and latency can vary.

For isolated engine timings, build the release harness and run one engine in
each process. Use a local, already-fetched 16 kHz FLEURS clip; the timing mode
never fetches the corpus. Run five fresh processes for first-load and
first-inference samples. Each process also reports five subsequent inferences:

```bash
cd Tools/ValidationHarness
swift build -c release --product ValidationHarness
# Clone cached assets first. Timing refuses a missing copy, missing assets,
# symlinks, or the real app Models path, and never downloads or repairs files.
TIMING_COPY="$(mktemp -d /tmp/echonode-engine-timing.XXXXXX)"
cp -cR "$HOME/Library/Application Support/EchoNode/Models" "$TIMING_COPY/Models"
export ECHONODE_VALIDATION_MODELS_DIRECTORY="$TIMING_COPY/Models"
uptime
for n in 1 2 3 4 5; do .build/release/ValidationHarness latency ultra /path/to/clip.wav; done
uptime
```

Other engine arguments are `parakeet`, `whisper`, `nemotron`, `apple`, and
`apple-streaming`. For Apple Speech, `total_*` includes session setup while
`inference_*` is the feed/finalization portion. To time streaming session setup
without a microphone or an audio file, use `streaming-startup-latency apple` or
`streaming-startup-latency nemotron` in the same five-process loop. Check the
1-minute load is under 3.0 before each series; if it is not, wait two minutes
and check again. Report both load readings and the median, minimum, maximum and
range for each cell. Model caches and the OS may remain warm across process
launches: a first load after launch is not necessarily the first system load.

To compare WhisperKit’s load/unload/load specialization pass, add `--prewarm`
to `latency whisper /path/to/clip.wav`. The default leaves `prewarm` unset,
matching the app. Timing uses cached weights and the shared tokenizer layout;
the opt-in experiment does not change the regression gate. `--gpu` uses CPU/GPU
for all Whisper components; `--ane` restores the pinned SDK’s CPU/ANE
defaults for an explicit comparison. Combine either with `--prewarm`. These
flags affect only the selected timing process. `--gpu-cpu` pairs a GPU encoder
with a CPU decoder. `--cpu-decoder` keeps the SDK’s ANE encoder and
uses a CPU decoder.

To repeat the Apple preparation experiment, add `--prepare` to
`latency apple-streaming /path/to/clip.wav` or
`streaming-startup-latency apple`. This calls the installed SDK
`SpeechAnalyzer.prepareToAnalyze(in:)`; the startup probe also reports
`bestAvailableAudioFormat` negotiation. The default regression gate does not
use this experiment. The measured totals did not justify adding it to the app.

From the repository root, use the file-fed, isolated DEBUG app entry point:

```bash
scripts/measure-pipeline.sh parakeetUltra /path/to/fleurs.wav --polish > pipeline.log
python3 Tools/LatencyAnalysis/summarize.py pipeline.log
```

The script APFS-clones the cached Models tree into its disposable temporary
folder before any engine is constructed. An optional
`ECHONODE_VALIDATION_MODELS_DIRECTORY` selects the cached **source** to clone;
the probe receives only the resulting copy. All engines, including VAD, use
local-only loaders with no SDK download/recovery. Whisper also requires a
complete tokenizer in the Models-relative layout above. Direct DEBUG probe
invocations must supply an existing temporary copy explicitly; no real-cache
fallback is allowed. Symlinks in the copy are refused.
`probe_start_to_ready_seconds` includes isolated graph setup and file
decoding; `prepare_seconds` isolates selected-engine preparation. This is a
diagnostic startup, not the live app composition root or its keyboard hooks.

The script builds a DEBUG copy, assigns a throwaway bundle ID and signs it
ad hoc. The entry point runs before the app composition root: no capture,
permission service, real defaults, history, recovery spool or voice enrollment
is constructed. It uses a unique defaults suite and an in-memory SwiftData
store. Network access is denied; cached models must be present. It runs five
fresh processes, each with one first and five subsequent pipelines, and waits
in 30-second steps whenever the 1-minute load is at least 3.0. Raw engine
values are `parakeetUltra`, `parakeet`, `whisper`, `nemotronStreaming`, and
`appleSpeech`. Omit `--polish` to measure rules without Foundation Models.
`SKIP_BUILD=1` reuses the current DEBUG build. The DEBUG signpost test hook
records the same stage boundaries with a monotonic clock, without depending
on log-store flush timing.

The replay uses Standard cleanup and Keep my words for unassigned apps. It
acquires `/tmp/echonode-heavy-bench.lock` for each series and refuses an
existing `/tmp/echonode-heavy-bench.next` reservation. `IDLE_SECONDS=300`
adds a five-minute gap in the first process after its initial warm calls,
then records an `idle` pipeline and five subsequent warm calls. The same
model graph stays alive during that gap. Other fresh processes have no gap.
`footprint_phase=... bytes=...` records the app process's physical footprint
through `task_info`, including before and after idle. System-model service
memory is outside that process figure.

The DEBUG flag `--prewarm-model` calls the shipping recording prewarmer
before each measured release. It holds an empty session while
speaking and creates the real instructions only when polish runs, matching
Auto's unknown-at-start language constraint. `--preload-vad` loads the
normal-sensitivity Silero manager after the engine is ready. Both use the
shipping preparation methods. `--recording-seconds=3` adds the same speaking
lead to controls without prewarm, so inter-call cadence is matched. Prewarm
runs default to three seconds; controls default to zero for compatibility.
Both idle and speaking sleeps request zero tolerance and log actual elapsed
time, including any scheduling delay. These flags do not change saved settings.

These are file-replay measurements, not physical hotkey-to-insertion latency.
Streaming audio is queued as fast as it can be read; its engine interval
includes draining that queue. The insertion platform is in-memory, so its
numbers measure service plumbing and do not measure AX round trips, a paste,
or another application's response. Run the owner check in
`docs/DEVELOPMENT.md` for physical input and real delivery.

The polish probe also accepts `fresh` (direct framework control), `prefix`
(prewarm instructions plus the fixed prompt prefix), and `reuse` (reset to
an instruction-only transcript before each independent request). `reuse`
requires macOS 27's mutable transcript API; it is an experiment, not the
app's session policy. `--context` supplies about 1,000 characters of fixed
field context. Token counts and cached-token counts are printed on macOS 27.
Compare each mode in five fresh processes; the three-second prewarm lead is
outside the reported response time. The summary tool preserves every raw
sample and reports n, median, minimum, maximum and max-minus-min spread; it
rejects logs without measurements, negative values and non-finite values. Its offline checks run
with `python3 Tools/LatencyAnalysis/summarize.py --self-test`.

`--reload` adds one selected-engine unload/reload sample per process after the
warm pipelines. The probe switches its isolated setting to Apple Speech,
requests the same inactive-engine sweep used for engine switches and memory
pressure, then switches back and times `prepare`. No second engine is loaded.
Apple Speech has no engine-wide resident model, so this step is not applicable
to it. `LATENCY_APP=/path/to/Debug.app SKIP_BUILD=1` permits a previously built
DEBUG copy to be used for controlled version-update comparisons; Release apps
without the latency entry point are refused before launch.

### Reproduce the 180-second latency replay

This repeats the same five cached English clips, in numeric order, without
gaps, then truncates to exactly 180 seconds. It is a throughput workload,
not an additional WER corpus. From the repository root:

```bash
python3 - <<'PYTHON'
from pathlib import Path
import wave
base = Path("Tools/ValidationHarness/.corpus/fleurs/en_us")
chunks = []
for number in range(5):
    with wave.open(str(base / f"en_us_{number:04d}.wav"), "rb") as audio:
        assert (audio.getnchannels(), audio.getsampwidth(), audio.getframerate()) == (1, 2, 16000)
        chunks.append(audio.readframes(audio.getnframes()))
block = b"".join(chunks)
size = 180 * 16000 * 2
pcm = (block * ((size + len(block) - 1) // len(block)))[:size]
output = base.parent.parent / "latency-fleurs-180s.wav"
with wave.open(str(output), "wb") as audio:
    audio.setparams((1, 2, 16000, 0, "NONE", "not compressed"))
    audio.writeframes(pcm)
print(output)
PYTHON
```

Build the harness as above, check `uptime`, then run five fresh processes of
`latency ultra .corpus/latency-fleurs-180s.wav` from its directory. Each
process reports first inference and five warm calls. Preserve all samples
and both load readings; do not compare it directly with a different meeting
recording. Remove the generated replay file when finished to save space.

### Foundation Models idle and memory study

`ModelWarmthRun` is a DEBUG-only entry with a strict
`com.jmpijll.EchoNode.model-warmth` bundle check. The wrapper copies/ad-hoc signs
that isolated bundle, denies network, takes the shared heavy-bench lock and
checks load and normal memory pressure before launch. It constructs the real
polish/command actors and an isolated recording phase/prewarmer: no live graph,
ASR, microphone, real app settings, history or permissions.

```bash
make generate build
SKIP_BUILD=1 scripts/measure-model-warmth.sh /tmp/polish-off --gaps=120,300,600 --prewarm-recording --speaking-lead=3
SKIP_BUILD=1 scripts/measure-model-warmth.sh /tmp/polish-on --gaps=120,300,600 --prewarm-recording --speaking-lead=3 --keep-polish-ready
SKIP_BUILD=1 scripts/measure-model-warmth.sh /tmp/model-curve --gaps=30,60,120,300,600
SKIP_BUILD=1 scripts/measure-model-warmth.sh /tmp/model-active --gaps=120,300 --cadence=45 --active-seconds=180
SKIP_BUILD=1 scripts/measure-model-warmth.sh /tmp/model-trigger --gaps=120 --trigger-lead=10
SKIP_BUILD=1 COLD_SETTLE_SECONDS=120 scripts/measure-model-warmth.sh /tmp/model-launch --gaps=0 --launch-lead=10
SKIP_BUILD=1 scripts/measure-model-warmth.sh /tmp/command-trigger --command --gaps=120 --trigger-lead=3
SKIP_BUILD=1 scripts/measure-model-warmth.sh /tmp/command-recordings --command --gaps=0,0 --speaking-lead=3 --prewarm-recording
MEMORY_INTERVAL=1 FOOTPRINT_INTERVAL=2 SKIP_BUILD=1 scripts/measure-model-warmth.sh /tmp/model-phases --phase-sweep --phase-refreshes=3
python3 Tools/LatencyAnalysis/analyze_phase_sweep.py /tmp/model-phases --output /tmp/model-phases.json
python3 Tools/LatencyAnalysis/analyze_model_warmth.py /tmp/model-curve /tmp/model-active --output /tmp/model-study.json
python3 -m unittest discover -s Tools/LatencyAnalysis -p 'test_*.py'
```

For three matched repetitions during opportunistic quiet windows, compile the
read-only resource helper once, outside a timed run, then use the supervisor:

```bash
swiftc Tools/LatencyAnalysis/resource_status.swift -o /tmp/echonode-resource-status
python3 Tools/LatencyAnalysis/run_matched_warmth.py /tmp/echonode-matched-quiet --status-helper /tmp/echonode-resource-status --stop-at=2026-10-31T08:00:00+01:00 --max-additional-aborts=12
```

The supervisor observes normal pressure and load below 3 for at least five
minutes, checking every two minutes without holding the bench lock. It starts
only on AC with the screen unlocked and at least ten minutes of HID idle time,
read from `ioreg -r -c IOHIDSystem -d 1`. Missing idle data refuses a start.
During timing, an idle-counter reset aborts and requeues the series because the
owner returned. After any pressure abort, the supervisor waits at least thirty
minutes before another attempt. The zoned `--stop-at` deadline and additional
abort budget persist in the state file, so a restart cannot reset them. It stops
at the deadline even during a series, or after twelve additional aborted
attempts. A terminal `outcome` asks the follow-up to publish all completed work
and attempt reasons, even without three complete pairs.
During timing, the existing memory sampler
checks pressure/load at one-second target intervals and footprints every two
seconds; a separate five-second check catches battery, lock and sleep. Any bad
sample aborts and requeues the whole series, retaining its logs. These rejected
attempts remain resource-cost evidence, rather than disappearing from the report.
Both AC Low Power Mode states are eligible. The supervisor records changes and
pairs identical Low Power Mode histories and primary-cell states. A mixed-state
AC run stays saved and valid even if it has no matching counterpart yet. Orders
rotate between 2/5/10 minutes across three pairs, with the second pair starting
with the setting on. Only disposable child process groups are terminated.
The output's state and event log support wrapper-only restarts after checking
that app source, project configuration, shell probe and memory sampling protocol
are unchanged. Both wrapper and app identities are recorded; the model build
must already exist. No power settings or owner processes change.

The wrapper also takes the lock for its optional build. Run a separate build
while no other worker holds the lock. `--speaking-lead` adds the same lead before
every response; `--prewarm-recording` uses the production `DictationPrewarmer`
through recording, transcribing and idle phases. `--alternate-prewarm` alternates
that request on successive responses for an interleaved warm control.
Run both variants on AC power with the same Low Power Mode setting. The enabled
probe honors the shipping battery-only Low Power Mode guard: Low Power Mode on
AC is allowed; Low Power Mode on battery refuses before model work. Power source
and mode are recorded before responses and refreshes. Do not change a system
power setting for the probe.
`--keep-polish-ready` exercises the shipping opt-in lifecycle with its 45-second
cadence, five-second timer tolerance and 15-minute activity window, using a unique
disposable preferences suite. It cannot be combined with the older command/idle/trigger experiments.
Every successful response completes an isolated dictation activity; a proxy
records refresh timing while calling the real retained-session API. Each refresh
logs load without adding a CPU stop condition to the shipping policy. The timed foreground responses wait for load below 3.0 and normal memory pressure. Every
measured idle window must have complete refresh coverage, and missing or
ineligible refreshes invalidate that window. The controller keeps its production
pressure checks between refreshes; inference's own transient load cannot end the
activity window. `--long` selects a longer
public synthetic fixture for deadline analysis. `--cadence` retains a model-only
session and issues hints only before `--active-seconds` expires; zero disables it.
`--reuse-hint` refreshes the same empty session instead of constructing one on each
cadence tick (polish study only). `--launch-lead` represents an earlier trigger,
not real startup concurrency.
Likewise `--trigger-lead` simulates a wake/unlock lead without sleeping or locking
the owner's machine. All durations are bounded to 30 minutes; actual idle ages,
load checks and successful model responses are logged. A failed generation exits
nonzero instead of reporting the rule fallback as a fast model response.

`--phase-sweep` isolates refresh timing without a recording-start hint. Three
interleaved blocks issue fresh-session polish at 2, 5, 10, 20, 30 and 40 seconds
after an actual shipping-controller refresh. The stopwatch begins when the
retained session receives its hint, verified by a DEBUG counter, rather than
when the timer was expected to fire. Each block also observes one refresh for
60 seconds with the app busy, preventing a second hint before foreground demand.
These windows reveal memory fall times without foreground inference overlapping.
`--phase-refreshes=3` waits for three successive controller hints before each
timed phase, with no foreground inference between hints. The default is one hint,
a short-gap control. Use several hints for retention questions: a foreground
response before every single hint can keep the cache younger than the idle state
being investigated. The analyzer verifies the conditioning count and cadence.
Every trial then waits for normal pressure and load below 3, makes an untimed
reset response, and opens the next activity window. Demand itself stays at its
fixed offset and records load and pressure; waiting there would alter the phase.
A missed offset or non-normal pressure fails the run. `--phase-start=INDEX`
resumes from one of the 21 planned trials in a new isolated process; retain
the interrupted run and supply both directories to the analyzer. Completed
labels must be unique and every offset needs at least three samples. `--partial`
permits inspecting a running experiment without treating it as complete.
`--phase-retry=2,20` collects extra samples only for the listed offsets with unique
labels, preserving earlier high-load observations. It cannot be combined with
`--phase-start`. The analyzer reports all samples and the subset whose refresh
and foreground one-minute load were both below 3.
`--phase-recording --phase-retry=5,5,5` adds a real recording-start prewarm with
three seconds of lead before each timed five-second demand. Offsets must be at
least five and below 45 seconds. This isolates a duplicate hint from the raw
phase experiment; analyze its directory separately with `--partial` for selected
cells, and never pool the two modes. Refresh memory windows then end at the
recording hint rather than foreground demand.
The analyzer's sustained wired-memory return is a proxy, not an SDK work
completion signal or proof that model weights were evicted.

`sample_model_memory.py` discovers the separate model account, samples RSS and
global VM state every five seconds, and uses the platform `top` command every
15 seconds for charged footprint and compressed memory. No task-port grants or
privilege changes are made. Only fresh `top` observations enter footprint
statistics; cached values remain in raw JSONL for alignment. These are system
services shared with other apps, not memory uniquely attributable to EchoNode.
For short refresh windows, `MEMORY_INTERVAL` accepts 0.5–60 seconds and
`FOOTPRINT_INTERVAL` accepts 1–60 seconds. Sampling work adds to those intervals;
use recorded timestamps for timing and keep both settings identical in controls.
Do not add RSS, compressed memory, footprint and global wired memory together.
Results and the limits of the comparison are in
[`2026-10-polish-keep-warm.md`](../docs/research/2026-10-polish-keep-warm.md).
