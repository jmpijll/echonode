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
line reports the cells actually compared (25 clean cells) and the items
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
