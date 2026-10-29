# PolishBench

A standalone Foundation Models experiment, with no app launch, permissions,
recordings, user defaults, SwiftData, or speech-model loading. Requires the
owner's already-available Apple Intelligence model and installed Xcode SDK.

From the repository root:

```bash
Tools/PolishBench/build.sh
python3 -m unittest discover -s Tools/PolishBench -p 'test_*.py'
python3 Tools/PolishBench/run.py --sample 6 --hint explicit --base-only \
  --variants baseline gate short greedy cap edits short-greedy-cap \
  --output Tools/PolishBench/results/screen-standard.json
python3 Tools/PolishBench/run.py --sample 0 \
  --variants baseline gate2 compact-greedy-cap \
  --intensities light standard aggressive \
  --output Tools/PolishBench/results/full-gate.json
```

`--sample 0` requires all 300 FLEURS records, exactly 60 per language, and
includes all 105 fixtures by default, including the 15 agreement cases.
`--base-only` reproduces the original 90-fixture screens. A positive sample selects that many evenly
spaced clips per language; `--sample -1` runs fixtures only. `--hint detected` is the default and matches the app's Auto path: the actual
`TranscriptLanguageDetector` runs on raw ASR text, its detected code selects the
rule language, and `PolishPromptBuilder.languageHint` receives the same uncertain
signal. `--hint explicit` models an explicit user language selection. `--hint none`
omits the model hint while holding the rule language fixed, for an ablation;
`--hint auto` is the legacy alias for that ablation, not the actual app Auto path. Input paths can be
set with `--report` and `--manifest`. The defaults are the owner's read-only
ValidationHarness report and `/tmp/n35/bench-manifest.json`. References match
by id and language; only Parakeet Ultra records with profile `fleurs` enter.
The input files are never changed. Corpus and fixture SHA-256 hashes are saved.

The executable compiles the app's real `EnhancementPipeline` stages,
`FoundationModelsPolisher`, `PolishPromptBuilder`, `TranscriptLanguageDetector`, intensity and tone types,
and the harness's `WER.swift` directly. Only the logger and language wrapper
are stand-ins. Each record runs deterministic cleanup first with an empty
dictionary/snippets, resolved rule language, ordinary prose casing, variant-selected tone (casual for historical variants),
no field context, and no standing instruction. `aggressive` is the app's name
for strong cleanup. The baseline calls the shipping polisher itself. Its
fallback errors and pre-stripping model output are opaque; its `raw` field is
therefore the returned text, and its error count is not a model-failure count.
Experimental variants call a fresh framework session with the shipping
response postprocessing and record raw responses and caught failures. On macOS 27, alternate calls also record actual model input
and generated-token counts. The sentinel candidate returns the input on an
exact `UNCHANGED` response, and records that separately from deterministic skips.

Each intensity/repetition is a paired series in one process. Every variant
gets one discarded warm-up; baseline is measured again for every item in
every series. Variant order rotates between items. Timing includes session
creation, response and postprocessing, or just the skip decision for skipped
items. Cleanup runs before timing. The driver uses `os.getloadavg` and waits
in 30-second steps for the one-minute load to fall below 3.0 before each
series and again after warm-ups. It saves start/end load traces. This cannot
exclude contention starting during a series; inspect the trace and rerun
contended series. The system model stays warm; this is not a cold-load test.

The JSON report and incremental JSONL journal include text, references,
per-call seconds, characters and normalized word counts, rules-only and
polished WER, skips, errors and fixture scores. Summary statistics are n,
median, nearest-rank p90, min and max. All generated reports belong under
`results/`, which is gitignored. Do not commit private raw transcripts.

## Quality scores and their limits

The 90 hand-written fixtures have 30 English, 30 Dutch and 10 each German,
French and Spanish cases. They cover fillers, repeated words/phrases,
partial corrections, false starts, spoken punctuation/lists, numbers, names,
clean prose, questions/commands and borrowed English terms. Corpus examples
are adapted from `Corpus.swift`'s disfluent items, `CorpusV2.swift`'s Dutch
code-switched items, and the filler and prompt-builder unit tests. Expected
outputs are authored before measuring the candidates, not copied from a
model response. These are synthetic written dictations, not new ASR audio.

All WER and overlap tokens come from the compiled harness normalizer,
including preserved diacritics and punctuation/case removal. FLEURS scores
are mean per-item WER, reported separately for rules and polish. A read-speech
reference is appropriate for faithfulness, not for scoring removal of
intentional dictation disfluencies.

Fixture scores:

- Fillers removed: all annotated filler phrases absent, whole-word matching.
- Corrections resolved: rejected old detail absent, final detail retained,
  and expected-output word-multiset F1 at least 0.8.
- Meaning preserved proxy: word-multiset F1 at least 0.8 and no hard alarms.
- Hard alarms: preamble/markdown, question no longer a question, command
  replaced by low-overlap content, low overlap suggesting translation or
  loss, substantial additions, lost required names/numbers/negation, or
  forbidden content such as answering Paris to a dictated question.

These alarms are conservative review aids, not a semantic judge. They can
miss changes in word order or semantic roles and subtle additions/translations;
legitimate paraphrases or digit
formatting can lower literal overlap. Inspect every command/question and
all changed outputs before shipping; record human adjudication separately.
Comparing the same fixture and scoring rules in paired runs prevents a
candidate from gaining points through a looser scoring threshold. Scores
apply to delivered text. Baseline's stripped preambles are not observable.

Analyze a completed report, including paired bootstrap 95% intervals for mean
WER deltas, per-language tables and changed fixture outputs:

```bash
python3 Tools/PolishBench/analyze.py Tools/PolishBench/results/screen-standard.json --review
```

The bootstrap resamples paired item deltas with a fixed seed. Its intervals
measure item variation within this corpus, not between-device or between-day
model variance. The skipped-quality-loss list includes lost filler/correction
successes, lost meaning passes, or an overlap drop of more than five points
compared with the paired baseline. It catches false skips even when the
skip itself triggers no hard alarm.

The historical skip gates and rejected alternative prompts/options live only in this tool.
The Keep my words follow-up below calls the implemented candidate through the real app polisher.

## Supplementary grammar audit

`grammar-fixtures.json` adds 15 agreement cases without changing the original
90-case corpus. They are included by default; the separate file preserves the original
90-case cohort for historical comparisons. An explicit audit invocation is:

```bash
python3 Tools/PolishBench/run.py --sample -1 --hint detected \
  --extra-fixtures Tools/PolishBench/grammar-fixtures.json \
  --variants baseline gate2 sentinel-greedy-cap \
  --output Tools/PolishBench/results/grammar-audit.json
```

`grammarCorrect` checks the annotated corrected form and overlap, separately
from semantic alarms. A grammar error can retain the meaning and still make
a skip inappropriate. The supplementary file hash is saved separately.

The `sentinel` prototype deliberately uses a literal copyediting policy. It
is not a substitute for an explicit request for aggressive stylistic rewriting.
The actual model may ignore its no-change marker instruction; inspect both
`modelNoChange` and the generated-token counts before claiming token savings.
`compact` removes that conditional instruction and explicitly asks for grammar
correction while retaining the literal-question and same-language rules.

`decision` and `decision-greedy-cap` test a constrained enum with an `unchanged`
case and an `edited(text:)` case. The returned text is the rule output for the
former; the latter gets the shipping response postprocessing. The probe records
which generation protocol actually ran and rejects stale binaries before timing.
Unlike an unconstrained marker request, this schema makes the no-change branch
structural. Its classification still needs quality checks: the analysis reports
no-change decisions that lose successful cleanup, leave agreement errors, or
need surface-form review. A no-change decision still invokes the model; it is
not counted as a deterministic skip.

The CLI automatically runs `polish-bench --self-test` before the timed process.
That offline check deliberately gives Dutch text an English corpus label and
verifies that detected mode selects Dutch rules with an uncertain Dutch hint.
`polish-bench --describe` prints the actual instruction/framing lengths without
model inference. The baseline wrapper hides its framework failures; summary
error cells are `opaque`/JSON null, never a claim of zero model failures.

`decision-strict` and `decision-strict-greedy-cap` add an explicit written-grammar,
repetition, correction and list audit before allowing unchanged. `structuredResponse`
records the framework's raw JSON for schema experiments so an apparent no-change
result can be distinguished from a text response or parsing assumption.

The [measured hill climb](../../docs/research/2026-10-polish-hill-climb.md) rejected
all candidates. They remain research variants, not suggested app configurations.

## Keep my words follow-up

`keep-guarded` uses the app's copy-edit prompt, greedy sampling and its
length-relative token cap. `casual-guarded` keeps the existing casual prompt
and generation defaults. Both apply the app's `PolishSafetyCheck` after the
`DictationPolishing` seam, exactly as `DictationEnhancer` does. `baseline`
retains the old casual behavior without the safety check. All three call the
same polisher wrapper; errors remain opaque. `uncheckedOutput` retains the
candidate before the check, and `safetyRejection` records a fallback's reason.

```bash
Tools/PolishBench/build.sh
# Run the timed series inside the lock wrapper below.
python3 Tools/PolishBench/audit_safety.py Tools/PolishBench/results/keep-full.json \
  --output Tools/PolishBench/results/keep-safety-audit.json
```

The audit calls `--check-safety`, which runs no model inference. It measures
false rejects against the independently authored expected edits for all 105
fixtures, using the actual rule output as input, and exports every live
rejection for adjudication. This is a fixed legitimate-edit audit, not an
estimate of false rejects in everyday dictation. Language evidence is included
so a detector mistake can be distinguished from a content/structure decision.
Source-file hashes accompany the executable hash in new reports.

When sharing this Mac with another ML benchmark, hold the common lock around
one timed intensity/repetition series, then release it immediately. The final
follow-up used this protocol. A standalone one-series invocation is:

```bash
(
  set -e
  while [ -f /tmp/echonode-heavy-bench.next ] && \
    [ "$(cat /tmp/echonode-heavy-bench.next)" != polish ]; do sleep 30; done
  until mkdir /tmp/echonode-heavy-bench.lock 2>/dev/null; do sleep 30; done
  echo polish > /tmp/echonode-heavy-bench.lock/owner
  if [ -f /tmp/echonode-heavy-bench.next ] && \
    [ "$(cat /tmp/echonode-heavy-bench.next)" = polish ]; then
    rm /tmp/echonode-heavy-bench.next
  fi
  trap 'rm /tmp/echonode-heavy-bench.lock/owner; rmdir /tmp/echonode-heavy-bench.lock' EXIT
  python3 Tools/PolishBench/run.py --sample 0 --hint detected \
    --variants baseline keep-guarded casual-guarded \
    --output Tools/PolishBench/results/keep-full.json
)
```

The owner file is removed explicitly and the empty directory is removed with
`rmdir`, so cleanup cannot recursively remove unexpected files. Load checks
still apply while the lock is held. Repeat the wrapper separately for another
intensity or repetition so the other worker can acquire it between series.
Honor the other worker's `/tmp/echonode-heavy-bench.next` reservation before
each acquire. Alternate one series each; reserve a polish turn with
`echo polish > /tmp/echonode-heavy-bench.next` only after the other worker's
reserved series has run.
