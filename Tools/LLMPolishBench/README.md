# LLMPolishBench

Research only. A separately pinned Swift 6 package for comparing small local
MLX models with Apple Foundation Models. It never imports the app target,
launches EchoNode, reads preferences/history/recordings, or requests TCC access.
Model files live under `/tmp/echonode-llm-polish-models`, outside the repository.

## Build and offline checks

Requires Apple Silicon, macOS 26+, a Swift 6.3+ toolchain and Xcode's Metal
Toolchain component. The measured machine uses Xcode 27.2 / macOS 27.0.1.

```bash
swift build --package-path Tools/LLMPolishBench -c release -j 2
swift test --package-path Tools/LLMPolishBench -c release -j 2
python3 -m unittest discover -s Tools/LLMPolishBench -p 'test_*.py'
python3 Tools/LLMPolishBench/bench.py --describe
```

`AppSnapshot` contains byte-identical copies of the app's prompt builder,
response cleanup, safety check, language detector, rule pipeline and the
ValidationHarness WER implementation. `app-snapshot.json` records their SHA-256
hashes. Every run checks both the originals and the copies before taking the
lock. Drift fails closed. Refresh copies and hashes deliberately when comparing
a different app revision. The only substitute is PolishBench's tiny language
name wrapper, which uses a fixed English locale for prompt language names.
The package uses the exact Keep my words and Casual instructions and per-call
prompt at Standard intensity, Auto detection, no field context or standing
instruction. It applies the actual safety check to every delivered output.

The SDK pins are local to this package. `Package.resolved` also pins all
transitive dependencies. They never enter `project.yml` or ValidationHarness.

## Download and measure

Run one candidate at a time. `download.py` uses revision-specific URLs, checks
all file lengths and LFS SHA-256 values, avoids the global Hub cache, and
requires 1 GB of free disk beyond the complete selected download. It refuses a
second candidate while the previous one remains. No remote code executes.

```bash
python3 Tools/LLMPolishBench/download.py qwen3
python3 Tools/LLMPolishBench/bench.py \
  --model /tmp/echonode-llm-polish-models/qwen3 --candidate qwen3 \
  --tone keepMyWords --require-idle --allow-idle-warning \
  --output Tools/LLMPolishBench/results/qwen3-keep.json
# Release the lock between invocations; honor the other worker's next turn.
python3 Tools/LLMPolishBench/bench.py \
  --model /tmp/echonode-llm-polish-models/qwen3 --candidate qwen3 \
  --tone casual --require-idle --allow-idle-warning \
  --output Tools/LLMPolishBench/results/qwen3-casual.json
python3 Tools/LLMPolishBench/download.py qwen3 --delete
```

Other candidate keys are `qwen35`, `qwen3508`, `qwen354` and `phi4`. `--candidate-only`
provides an isolated model/resource preflight without keeping an Apple control
in that process; final paired model comparisons omit that flag. For an Apple-only
process omit `--model` and `--candidate`. `--limit 1` provides a fresh-process
load probe with a discarded first call and one measured warm call per backend.
It is a process-cold local-file load, not a storage-cold load. Do not purge the
owner's filesystem cache or attempt to evict Apple's system-managed model.

Each invocation is one series and acquires
`/tmp/echonode-heavy-bench.lock` with atomic `mkdir`. It writes owner
`llm-polish`, honors `/tmp/echonode-heavy-bench.next`, reserves its next turn
only while another worker holds the lock, and releases with `rmdir` in a
`finally` block. It never deletes another worker's reservation or lock.
Normal memory pressure and one-minute load below 3 are required immediately
before loading. One-minute load must also be below 3 after warm-ups. After
five minutes waiting, or with
`--require-idle`, HID idle must also be at least ten minutes. After any pressure
abort, use `--require-idle --backoff-seconds 300` for the retry. The monitor samples child RSS and physical footprint every 100 ms with
public Darwin process accounting, and pressure/load/HID idle every two seconds.
It allows a bounded warm-up transient of warning pressure for less than
30 seconds, then requires pressure 1 and load below 3 again before timed
calls. Warning pressure during timed calls, sustained warning during loading/
warm-up, critical pressure, RSS or physical footprint above 2.5 GiB or a 180-second request
timeout terminates the series. Partial reports remain marked
`complete: false`; never pool their timings into completed-series summaries.
With `--allow-idle-warning`, a series still starts at pressure 1, but subsequent
warning pressure can continue only while HID idle remains at least ten minutes.
Critical/unknown pressure and RSS, physical footprint or MLX allocator peak above 2.5 GiB
always abort. The November comparison uses this normal-start, owner-away mode
and reports warning samples explicitly. It does not claim quiet-machine times.
The stricter default policy above remains available for quiet-machine checks.
Builds and tests run outside timed/model-loading series.

Each model series remeasures Apple FM in the same process and alternates call
order by item. Both backends get one discarded warm-up and a fresh session per
input. Weights stay loaded, and conversation/KV state never carries between
inputs. Apple's system cache remains under macOS control.

## Data and interpretation

The fixed corpus is PolishBench's 90 original + 15 grammar fixtures, with
English/Dutch/German/French/Spanish coverage. The long cohort concatenates
complete single-sentence fixtures into 5/10/20-sentence blocks, three offsets
per language/size for English and Dutch, 18 blocks total. No sentence repeats
within a block. `--describe` exports their exact text and source IDs.
`--cohort short|long` selects a fixed subset; default `all` runs all 123 inputs.

Apple uses `streamResponse` so first visible text can be measured. It uses
the app's greedy/capped Keep my words options and framework defaults for
Casual. MLX uses the same prompts, greedy/capped Keep my words, thinking
disabled through the tokenizer template, and temperature 0.6 / top-p 0.9 for
Casual. Casual has a research-only finite cap of max(512, input UTF-8 bytes).
That is a different sampler from Apple's opaque defaults. Inspect MLX stop
reasons for cap hits. Postprocessing, empty-response fallback and safety
fallback match the app. Errors retain partial raw output but deliver rules.

`firstTextSeconds` is time to first nonempty text chunk, including session,
chat template/tokenization and prefill. Neither streaming API promises a
one-token chunk; it is an observable first-token proxy, not access to Apple's
internal first-token timestamp. Total seconds includes postprocessing and the
safety check. Process-cold load excludes downloading and does not include
first inference/Metal compilation; the discarded warm-up is retained separately.

WER is measured against the actual rules output, so lower means fewer changed
words. A needed grammar correction increases this WER; it is never a cleanup
quality score by itself. The original PolishBench scorer supplies correction,
filler, grammar and meaning-proxy scores, using Swift WER-normalized tokens.
Both unchecked and delivered outputs are retained so safety fallbacks cannot
hide poor model behavior. Literal questions/commands and changed grammar
outputs require manual review; automatic alarms do not establish zero answers,
obedience or translations.

For long blocks an ordered word alignment flags source sentences with less
than 50% of expected words retained. This is a review aid, since legitimate
paraphrases can trigger it. Inspect flagged outputs and sentence roles before
claiming dropped sentences. Count raw and delivered flags separately.

Memory fields are Darwin `getrusage` peak RSS, 100 ms RSS/physical-footprint
samples from `proc_pid_rusage` and MLX active/peak allocator bytes. RAM uses
GiB, with a 2.5 GiB ceiling, 2,684,354,560 bytes. Downloads use decimal GB.
The initial 2.5 decimal GB Phi screen is retained as an aborted preflight.
A 500 MB free-disk emergency reserve also aborts a series. Report RSS,
physical footprint and allocator bytes separately; never add them or label
RSS as physical footprint. In paired processes, RSS includes the
loaded candidate even while Apple answers. Use an Apple-only run for the probe's
own resident cost. Apple's external inference service memory is system-managed
and is not included in the probe RSS. These numbers do not imply free system RAM.

`results/` and Python caches are ignored. Reports contain synthetic fixture
text, per-call timing, errors, raw/delivered outputs, safety reasons, input and
executable hashes, download manifests and environment traces. Never put real
owner dictations or model files into a committed artifact. The research report
links the aggregate evidence and manually reviewed failures.

## Analyze and regenerate the figure

```bash
python3 Tools/LLMPolishBench/analyze.py Tools/LLMPolishBench/results/qwen3-keep.json --review literal
python3 Tools/LLMPolishBench/analyze.py Tools/LLMPolishBench/results/qwen3-keep.json --output /tmp/summary.json
# Optional plotting dependency; not needed to build, test or run inference.
uv run --with matplotlib==3.11.2 python Tools/LLMPolishBench/plot.py
```

The plot reads the curated synthetic evidence committed beside the November
report. Raw per-call reports remain ignored.
