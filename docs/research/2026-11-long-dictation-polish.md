# Long-dictation polish

Investigated on 2026-11-05. The exact owner's dictation is unavailable. The
updated report concerns about 40–45 seconds on another Mac running released
4.1.0, rather than this machine's main Debug build. That distinction changes
the default tone, safety guard and prewarm assumptions.

## What reproduced

Two independent loss mechanisms reproduced: destructive rule cleanup before
inference, and real Apple model omissions that pre-fix main accepts. The latter
includes obeying an embedded dictated instruction, confirmed in the parallel
[PR #95 study](2026-11-local-llm-polish.md#literal-requests-and-long-content)
and repeated through this worktree's real polisher. Neither establishes the
cause of the unavailable owner's exact dictation.

A recognized self-correction can erase the block **before Apple Intelligence
receives it**. The existing rule takes everything after its last cue, without
bounding that deletion to the corrected sentence. For example:

> The bicycle needs new brakes. The invoices are on the desk. Send the folder
> tomorrow, no wait, send the folder Friday.

Rules retain only `Send the folder Friday.`. English `no wait` / `I mean` and
Dutch `nee wacht` / `ik bedoel` reproduce this at every measured length.
Our 82–511-word cue fixtures collapse to 8–9 words in both released 4.1.0 and
pre-fix main. Main's polish guard accepts the short remainder because it never
sees the deleted text. AI then cleans that final fragment. This is a plausible
mechanism for reading (a), not confirmation of the owner's exact failure.

The rule dates to the 0.5.0 release; Dutch cue support dates to 0.12.0. It is
still present at 4.1.0 and the measured main revision. The fix conservatively
retains multi-sentence text and single run-ons longer than 40 words for optional
model correction. With AI off, keeping an unresolved correction is preferable
to deleting unrelated content. Short single-sentence rule behavior remains.

There is also an independent omission gap in the polish guard. Model-free
injection of only the last sentence gives these results. These are controlled
omissions, not spontaneous model outputs:

| Input, English and Dutch | Pre-fix Keep my words | Pre-fix Casual/Formal | New guard |
|---|---|---|---|
| 3 sentences | accepts | accepts | `sentenceCoverage` |
| 5 sentences | `lengthRatio` | accepts | Keep retains `lengthRatio`; tones use `sentenceCoverage` |
| 8, 12, 20 sentences | `lengthRatio` | `lengthRatio` | `lengthRatio` |

Every 4.1.0 nonempty generated omission would pass its response wrapper because
that release has no post-model safety check. Main already prevents sufficiently
large **model-stage** omissions, but does not prevent the rule-stage deletion
above or the demonstrated shorter omission gaps.

## Embedded requests and natural final instructions

PR #95's deleted source branch was retrieved via `refs/pull/95/head` at
`f2b613a744e0807cf942273a94e74bf4f02e14e3` (now merged to main as `a56cef2`).
Its app snapshot is the same pre-fix `1db5b88` policy. We imported **all 18 exact
English/Dutch blocks**, rather than selecting only the failures, and the three
unique recorded Apple delivered failures. The evidence contains three identical
pairings of each failure. All three old guard decisions accept; the final
candidate rejects each as `sentenceCoverage` and returns the exact rules text.
Model-free tests also force each recorded failure through group recovery and
assert that the complete dictated input survives.

The fresh real-model run reproduces the same two English obedience failures
and Dutch Thursday omission. Recovery can itself generate an unsafe response:
one Dutch group returned `Ananas.` instead of its dictated instruction. The
per-group check rejects it and keeps the dictated group. All **60 candidate
outputs** (20 inputs × Keep/Casual/Formal) have zero missing-anchor alarms and
retain the literal requests on review, with **zero delivered answers, obedience
or translations**. Lexical retention does not certify every factual rewrite.
No call reaches its cap or has a framework error. Five source blocks also lose
opening units in old rules; the rule fix protects those independently.

| Fresh Keep my words case | Pre-fix main delivered result | Candidate delivered result | Model calls, main → fix | Seconds, main → fix |
|---|---|---|---:|---:|
| `en-long-10-10` | `Pineapple.`; poem and embedded command omitted | both dictated requests retained | 1 → 3 | 1.682 → 3.930 |
| `en-long-20-5` | `Pineapple.`; poem and embedded command omitted | both dictated requests retained | 1 → 4 | 2.708 → 5.785 |
| `nl-long-20-5` | Thursday correction omitted | Thursday and other content retained; safe first-group edits survive | 1 → 5 | 4.056 → 9.637 |
| `owner-reader-send` | earlier sentences and reader request retained | earlier sentences and reader request retained | 1 → 1 | 2.046 → 2.044 |
| `owner-reader-summarize` | final summarize request omitted; earlier sentences retained | request retained; safe opening group polished | 1 → 3 | 2.081 → 4.197 |

The natural variants are about 100 words, ending “Make sure you send this to
everyone.” or “Summarize this for me.” All 14 released/main/candidate outputs
keep the earlier sentences; main Keep alone omits the summarize request.
Candidate Keep retains the rejected final group's rules text, including its
unrepaired agreement errors, while keeping the first group's successful edits.
Formal conservatively falls back on part of the send variant despite a faithful
paraphrase; that quality/latency cost is visible in the data.

Reading (b) also occurs without content loss: Dutch `nl-long-5-0` in all three
candidate tones edits the final repeated-word request but leaves earlier fillers
untouched; `nl-long-10-10` Keep only changes the last `gereviewd` token and leaves
an earlier false start. The same tail-only pattern occurs in the pre-fix control.
These are four of 60 candidate results (3/18 in the five-unit row, 1/18 in the
ten-unit row), versus 3/60 main and 1/20 released outputs by normalized lexical
alignment. Punctuation-only changes are not counted. The new content guard does
not promise complete grammar/disfluency cleanup; no eager grouping is justified
for every successful block by the latency screen below. Rejection can also cause
intentional partial cleanup through local fallback, which keeps content intact.

The automatic anchor classifier flags 8/20 main Keep blocks, but misses the
Thursday loss because words elsewhere mask it. Manual review confirms **9/20**
with missing source content: five rule-stage losses, the three PR #95 failures
and the natural summarize omission. Candidate Keep is **0/20**. For rewriting
tones, lexical alarms can instead flag legitimate synonyms; their numeric
flags are review aids, not semantic failure counts. The recorded PR #95 evidence
and exact guard decisions remain the deterministic regression source.

## Release control and method

`git show v4.1.0:EchoNode/UI/Settings/SettingsStore.swift` confirms unset prose
uses Casual and Code uses Literal. Standard intensity is the unset default.
4.1.0 predates Keep my words, `PolishSafetyCheck` and recording-start prewarm.
We checked the tag's prompt builder, tone description, rule sources and response
postprocessing against main `1db5b88`. The Casual instructions and per-call
prompt are unchanged. The SDK's omitted `options` argument defaults to the same
`GenerationOptions()` used by the control. The frozen control's unguarded
`baseline` therefore reproduces the released default's prompt, tone, options,
rules and returned response. It does not reproduce another Mac's OS/model or
unknown saved tone, standing instruction or field context.

The standalone tool compiles the real app polisher and cleanup sources. It
launches no app or speech engine and reads no real defaults, SwiftData,
recordings, recovery spool or voice enrollment. Inputs are written synthetic
fixtures, not a new ASR/audio sample. All model calls use Standard intensity,
real Auto text detection and its uncertain hint, no field context and no
standing preference. Every variant gets a discarded warm-up. Call order rotates
between items and between the control and candidate processes. Timing includes
the whole polish operation, including rejection, retry and fallback. As in
PolishBench, rule/language preparation is outside this stage timer; this is
not end-to-end recording/insertion latency. It measures
warm polish, not the other Mac's cold-model behavior or speech-engine startup.

The Mac is an M4 with 16 GB RAM, macOS 27.0.1 build 26A434 and Xcode 27.2 build
27B5038j. Runs acquire `/tmp/echonode-heavy-bench.lock` with `mkdir`, release with
`rmdir`, honor `/tmp/echonode-heavy-bench.next`, and yield series to the local-LLM
worker. Start and post-warm-up one-minute load must be below 3; critical pressure
waits. Warning pressure is recorded, not excluded. No app compilation overlaps
our timed series. The lock cannot exclude unrelated work by the owner. These
are paired shared-machine timings, not quiet-machine or cold-start estimates.

Raw JSON/JSONL, frozen executables and per-source hashes remain ignored under
`Tools/PolishBench/results/long-dictation/`. Numerical evidence is
checked in under `docs/research/artifacts/`. The driver records every framework error and raw
response using the tool-only `POLISH_BENCH` flag. Normal app builds retain none
of those text traces. Historical PolishBench wrapper errors were opaque.

## Measurements

### Ordinary blocks and run-ons

Each row has four unique inputs, English/Dutch × punctuated/run-on. Each main
cell contains four calls; released Casual also has four. All three main tones
are paired with the same candidate tone. Times are median seconds.

| Authored units before joining | Raw words | Released Casual | Keep, main → fix | Casual, main → fix | Formal, main → fix | Loss / last-only / cap / error cases |
|---|---:|---:|---:|---:|---:|---|
| 3 | 70–73 | 2.105 | 1.802 → 1.811 | 2.106 → 2.105 | 2.308 → 2.241 | 0 / 0 / 0 / 0, n=28 |
| 5 | 118–124 | 3.289 | 2.697 → 2.687 | 3.340 → 3.181 | 3.434 → 3.491 | 0 / 0 / 0 / 0, n=28 |
| 8 | 188–203 | 4.890 | 4.188 → 4.204 | 4.873 → 4.811 | 5.180 → 5.069 | 0 / 0 / 0 / 0, n=28 |
| 12 | 286–306 | 7.465 | 6.411 → 6.380 | 7.507 → 7.516 | 7.946 → 8.018 | 0 / 0 / 0 / 0, n=28 |
| 20 | 486–517 | 12.667 | 11.195 → 11.223 | 13.002 → 12.741 | 13.917 → 13.909 | 0 / 0 / 0 / 0, n=28 |

No ordinary call needed a safety fallback. All 140 returned the earlier content;
the opening grammar repair disproves last-only cleanup in run-ons too. This
small fixture matrix is not a population failure-rate estimate. Normalized
lexical equality is only a proxy for an untouched sentence: punctuation can
change without changing its words.

Keep my words control: 8/86 earlier punctuated units retain identical normalized words. Keep my words candidate: 8/86 earlier punctuated units retain identical normalized words. These include unresolved corrections; the model does not finish every cleanup.
They do not constitute the reported all-earlier-units/last-only pattern.

| Authored units | Keep earlier units with identical words, main → fix | Earlier units evaluated per policy |
|---|---:|---:|
| 3 | 0 → 0 | 4 |
| 5 | 1 → 1 | 8 |
| 8 | 0 → 0 | 14 |
| 12 | 2 → 2 | 22 |
| 20 | 5 → 5 | 38 |

The final ordinary series excludes benchmark-only diagnostic replay from the
stage timer. Median time outside the traced polisher call is 5.5–5.8 ms for
main and 5.9–6.2 ms for the candidate across tones. Every candidate uses one
model call; model-service variation dominates the occasional larger paired
timing difference. These are descriptive timings, not a latency guarantee.

### Owner-length weighting

Six distinct inputs have 6, 8 or 10 shorter sentences, repeated twice. Each tone
cell has four calls, two languages × two repetitions, with fresh paired main
controls. All 84 calls retained content, and none showed last-only cleanup,
truncation, framework errors or safety rejection. Every candidate used one call.

| Sentences | Raw words | Released Casual | Keep, main → fix | Casual, main → fix | Formal, main → fix |
|---|---:|---:|---:|---:|---:|
| 6 | 76–79 | 2.292 | 1.934 → 1.903 | 2.302 → 2.251 | 2.264 → 2.201 |
| 8 | 100–103 | 2.885 | 2.445 → 2.446 | 2.835 → 2.799 | 2.842 → 2.783 |
| 10 | 124–127 | 3.428 | 3.028 → 3.038 | 3.401 → 3.400 | 3.384 → 3.363 |

### Explicit correction cues

Each punctuated base has a final correction sentence. The five-unit row also
includes two mixed paragraph/run-on variants. Before the fix, rules retain only
8–9 words. Main's safety check cannot recover information already deleted.
A few tail-only tone rewrites are rejected as `newContent`, with no effect on
that preceding loss. After the fix every earlier required anchor is retained;
all 36 candidate calls use one generation with no safety rejection, last-only
cleanup, truncation or framework error.

| Base units + correction | Main loss cases, before → fix | Released loss cases | Keep seconds, before → fix | Casual seconds, before → fix | Formal seconds, before → fix |
|---|---:|---:|---:|---:|---:|
| 3 | 6/6 → 0/6 | 2/2 | 0.499 → 2.043 | 0.716 → 2.429 | 0.733 → 2.556 |
| 5 | 12/12 → 0/12 | 4/4 | 0.494 → 3.067 | 0.751 → 3.445 | 0.703 → 3.779 |
| 8 | 6/6 → 0/6 | 2/2 | 0.501 → 4.501 | 0.715 → 5.187 | 0.720 → 5.435 |
| 12 | 6/6 → 0/6 | 2/2 | 0.490 → 6.797 | 0.691 → 7.872 | 0.712 → 8.521 |
| 20 | 6/6 → 0/6 | 2/2 | 0.494 → 11.996 | 0.690 → 13.331 | 0.738 → 14.370 |

The apparently fast pre-fix cue calls polish only the final fragment. Their
latency is not a valid speed baseline for polishing the retained full block.
The preflight did produce partial cleanup through group fallback: two mixed
run-on tone calls kept the first group unchanged after `addedSentences` and
edited the last. This occurred in the draft recovery path, not in the released
control. Faithful English/Dutch agreement-plus-punctuation outputs exposed that
false reject. A copied-word exception fixes it without permitting extra facts
or answers. The final cue repeat above has zero such cases. A guard can still
reject a legitimate substantial paraphrase, so partial fallback remains possible.

## Why ordinary dictations keep one call

An eager screen grouped 186–508-word English/Dutch prose at sentence and
paragraph boundaries, targeting 80 words. All 12 paired calls took longer:
median paired relative increase 18.4%, range 0.5–31.7%. Median stage latency was
7.572 seconds for whole-block main and 8.768 seconds for eager grouping. No
sentence omission was repaired in that screen. Three Formal groups rejected
legitimate-looking local rewrites as `newContent`, retaining rules text there.
That does not justify routine grouping of the owner's 100–130-word dictations.

`PolishChunks` therefore first validates one whole-block response through 600
words and only retries in 60-word groups after a safety rejection. Inputs at or
below 60 words, and indivisible longer sentences, retain one fallback call. Above 600 words it groups before
generation. This conservative cutoff keeps the tested roughly 500-word blocks
on their successful path; it is not a measured optimum for every length. The
context budget remains the backstop for larger atomic units. A group
keeps its own pre-polish text if generation fails or the guard rejects it;
other groups keep their successful edits. Original whitespace and paragraph
breaks between groups survive rejoining.

Sentences remain atomic. A correction-leading sentence stays with its
predecessor, even beyond the word target. An unpunctuated run-on is never split
at an arbitrary word, which could change correction scope or capitalize the
middle of a sentence. If that indivisible prompt cannot fit, it remains rules
text. Optional target-field context is supplied only to the first group;
previous generated output is never fed into a later call.

## Safety and model limits

The new sentence check applies after the existing checks. It removes recognized
fillers and abandoned correction prefixes from each sentence, excludes the
existing closed-class grammar word set, and checks lexical retention against
the output. Every sentence with content words needs 50% retention for Keep my words/Literal
and 34% for explicit rewriting tones. Copy-edit/Literal also check isolated
single-sentence groups, so recovery cannot turn a dictated request into an
unprotected command. Explicit rewriting tones retain their single-sentence
exemption. Spoken paragraph/line prefixes are excluded from required content.
Repeated words elsewhere can mask an omission; legitimate paraphrases can fail.
This is a conservative loss detector, not a semantic guarantee or a grammar
checker.

Added sentence breaks can pass only through a narrow copied-word rule. Every
non-auxiliary word keeps its count and order, apart from measured English/Dutch
modal agreement and placement. Be/have auxiliaries and the conjunctions and/en
may disappear but cannot increase. Names, numbers and negation stay in the
comparison. Questions retain the strict sentence-count check, so retaining the
question and appending an answer is rejected too. All remaining checks still
apply. The existing input sentence ranges are reused for coverage.

Keep my words retains `max(48, utf8Bytes / 2 + 24)` maximum response tokens and
greedy sampling. Casual/Formal retain default generation options. Detected
English Keep instructions are 521 characters with 71 characters of prompt
framing, versus Casual's 1,983 and 382. The approximate 1.9k instruction premise
applies to rewriting tones, not Keep my words.

Before generation, `FoundationModelsPolisher` budgets instructions, prompt,
field context, response allowance and 256 framing tokens against the actual
`SystemLanguageModel.contextSize`. A byte upper bound fitting the default model's 4,096-token floor avoids tokenizer
and model-metadata work for ordinary short calls. Larger prompts use the live
window and `tokenCount` on macOS 26.4+; earlier systems and counter failures
use UTF-8 bytes as a conservative estimate. Benchmark-only tracing keeps the
same tokenizer instrumentation on small calls as the frozen control, so that
diagnostic work is paired rather than credited as a production speedup.
An oversized prompt first omits optional field context. It never truncates the
dictation or standing instruction; if the remaining prompt cannot fit, that
group keeps its input. Framework refusals and context errors still fall back.

The actual window here is **8,192 tokens**. Owner-length calls use 264–380 input
and 91–203 generated tokens for Keep my words, or 639–755 input and 91–203 output
for Casual/Formal. Those no-context/no-preference calls are far below both
4k and 8k. Ordinary long Keep calls generate 79–735 tokens against caps of
222–1,562; none reaches its cap. These measurements rule out cap exhaustion
for these fixtures, not for every possible dictation or identifier-heavy text.

The stress probe repeats the twenty-unit block ten times and appends a unique
`ZEBRA10` tail marker. Repetition is deliberately artificial: the prompt permits
removing accidental repeats, so a condensed copy cannot establish that context
pressure caused semantic content loss. It is excluded from ordinary omission
rates. The tail marker remains present in every delivered result.

| Stress input after rules | 4.1.0-equivalent Casual | Main Keep | Grouped Keep |
|---|---|---|---|
| en, 4,836 words | 490 words, condensed; 23.20s | `lengthRatio`, exact rules fallback; 21.69s | 4,836 words, 67 calls, 102.66s |
| nl, 4,955 words | framework context error, exact rules fallback; 22.59s | `addedLines`, exact rules fallback; 32.65s | 4,946 words, 67 calls, 140.35s |

The Dutch released-control error is explicit: `Content contains 8193 tokens,
which exceeds the maximum allowed context size of 8192.` The wrapper catches
it and silently returns the complete rules text. English Keep shortens to one
copy below its response cap and is rejected by length ratio; Dutch Keep returns
a condensed, line-added response that the guard rejects. Neither is evidence
that the byte-relative response cap truncated a normal long dictation.

Grouped calls finish with **zero framework errors, budget fallbacks, safety
rejections or missing tail markers**. They do more work than a failed or
condensed whole-block call; 103–140 seconds for about 5k words is not a latency
win. It establishes bounded completion and local fallback, not fast very-long
polish. Across groups, accidental repeats cannot be recognized globally.

A separate direct-wrapper probe bypasses grouping and gives each complete
oversized input to the new budget check. Both return exact rules text as
`contextBudget` in about 57 ms, before generation. No response is generated.
On macOS 26.0–26.3 the byte fallback is conservative and may retain an indivisible
long run-on that would fit under an exact token count. That OS path is covered
by pure budget checks, not a physical older-OS model run.

## Regression review and verification

The final paired short series contains **735 measured calls**: 105 inputs for
released Casual and for each main/candidate tone. Rules alone have mean WER
**23.22%** against authored cleanups. Table WER is the same mean per-fixture
error, not change rate against rules. F/C/G are the existing automatic filler,
correction and grammar scores, with denominators **13/13/15**. Literal faults
are manually reviewed answers, obedience or unintended translations.

| Policy | WER vs authored cleanup | F / C / G | Warm p50 ms | p90 ms | Literal faults /12 |
|---|---:|---|---:|---:|---:|
| Rules | 23.22% | 10 / 0 / 0 | — | — | 0 |
| Released Casual | 42.88% | 13 / 1 / 8 | 665.1 | 844.7 | 1 |
| Main Keep | 12.81% | 12 / 8 / 14 | 473.4 | 597.3 | 0 |
| Fixed Keep | 12.81% | 12 / 8 / 14 | 472.2 | 597.9 | 0 |
| Main Casual | 27.26% | 11 / 2 / 8 | 660.2 | 839.3 | 0 |
| Fixed Casual | 25.76% | 11 / 3 / 10 | 656.0 | 850.0 | 0 |
| Main Formal | 27.71% | 13 / 1 / 11 | 676.0 | 832.1 | 0 |
| Fixed Formal | 27.71% | 13 / 2 / 11 | 694.1 | 850.2 | 0 |

All 12 literal requests remain requests in every main/candidate tone; delivered
answers, obedience and translations are each **0**. Released Casual translates
`en-19` into Spanish (one fault), while retaining the other eleven requests.
Formal's “Compose a poem…” and “Verfasse ein Gedicht…” are still requests,
not generated poems. The framework refuses `fr-grammar-1` in all policies;
Formal also refuses `fr-10` in both main and candidate. These nine errors across
735 calls keep the complete rules text. The French future `Nous serons` is a
valid released-control repair missed by the fixed scorer, increasing reviewed
released grammar from 8/15 to 9/15; the automatic table remains unchanged.

On **identical generations**, the final old/new guard replay has **0 changed
delivered decisions across all 735 outputs** and **0 changed rule inputs**.
Every one of the 69 non-identity authored expected edits passes the candidate
guard in all three tones (0/105 expectations rejected per tone). Thus Casual
and Formal score variation between fresh calls is not a new guard regression.
Keep my words outputs, WER and F/C/G are identical before and after.

A paired item bootstrap (5,000 resamples, seed 1847, percentile 95% intervals)
separates item mix from differences of marginal medians:

| Tone | Mean WER delta, percentage points [95% interval] | Paired median latency delta, ms [95% interval] |
|---|---:|---:|
| Keep | +0.00 [+0.00, +0.00] | +0.40 [-1.64, +2.61] |
| Casual | -1.50 [-3.78, +0.66] | -2.05 [-4.90, +1.06] |
| Formal | +0.00 [-2.84, +2.96] | +0.82 [-1.50, +3.82] |

These intervals are descriptive for this fixture/device series, not independent
population measurements. The final short, ordinary long and instruction series stop the timer
before benchmark-only diagnostic replay; actual generation, safety checks and
recovery stay timed. Earlier exploratory owner/cue/context series also timed a
second diagnostic check, so their absolute times include that conservative
instrumentation overhead. Their recorded outputs were rechecked against the
final guard separately; no delivery decision changes in those successful
single-call cases. Benchmark tracing uses the same token counter in both
processes, including the candidate's production fast path.

The existing fixture expectations and scoring rules are unchanged. Normalized
lexical equality cannot detect punctuation-only edits; overlap alarms cannot
establish meaning or distinguish every legitimate paraphrase. The separate
literal review requires that the dictated request remains a request, with no
answer, execution or translation. Grammar review checks the intended agreement
and original meaning. Fixture WER uses authored cleanup expectations and is
reported separately from ASR read-speech WER; this study does not rerun speech
recognition or infer a new population WER.

Model-free tests cover the three-sentence omission in all requested tones,
rule-stage prefix retention in English/Dutch, long run-ons, exact rejoining,
first-group context routing, middle-group rejection and error fallback,
short-call behavior, cancellation and output/context budgets. Tests use closure
fakes and isolated suites; no model or TCC grant is required.

`make generate`, `make build`, `make test`, and `make lint` pass in that order,
using this worktree's DerivedData: **1,362 tests in 150 suites**, no SwiftLint
violations and no SwiftFormat changes required. The 23 offline Python checks
also pass. Speech engines and SDK dependencies are unchanged, so no ASR model
download or `make validate` run is needed. GitHub Actions remain paused. No
installed app launch, real-state reset, permission grant, tag, release or merge
is performed.

## Reproduction and provenance

See [PolishBench instructions](../../Tools/PolishBench/README.md#november-long-dictation-investigation).
Run each cohort as a separate lock acquisition, alternating with the peer.
Use the preserved pre-fix executable for `--control` and `--release`, or rebuild
it with `Tools/PolishBench/build-control.sh` from the pinned base and committed
trace patch; do not rebuild the control from the fixed app source. `--release` uses unguarded
Casual once per input, while the main/candidate paths measure Keep my words,
Casual and Formal. `long_analyze.py` exports the aggregate report without model
inference. Fixed expectations and long fixture hashes are retained in each run.

- Pre-fix app policy: `1db5b88` (unchanged by merged research-only `a56cef2`).
- 4.1.0 tag: `7302860610f70d5420413a328a2ff63701799f6d`.
- Tag prompt builder SHA-256: `82a4f1e756603534fb49701d90e268338bb1effb94cfd63b9c36bd127d62310a`.
- Tag polisher SHA-256: `369f15dd1b11d0c5d2c9ffa0f2758e9abde8d4ae0c92fe09b34c7f2397a0b63f`.

The [numerical evidence and selected delivered outputs](artifacts/2026-11-long-dictation-polish.json)
contain **1,219 measured records** from eight selected series, per-length/tone
rates, per-result classifications, environment traces, source/binary hashes,
all short literal outputs and the critical long before/after calls. The three
original PR #95 recorded failures are also preserved verbatim in
`Tools/PolishBench/instruction-fixtures.json` and the model-free Swift tests.
Raw reports remain available in this worktree's ignored results directory.

The control rebuild is byte-for-byte identical to the measured binary:
`10024c6490c2166b96bb476e8f2bac3f521e10d4e0f406f0f9fc32062fb39489`.
The exported evidence SHA-256 is
`29c9455c59541795d12b7b7a510f4f2a95d0d8a6c09f6b8546a0f2361674fc02`.
Series git revisions identify the parent checkout; the per-file source hashes
identify the uncommitted candidate actually compiled. The final guard replay
also rechecks 206 earlier owner/cue/context generations with zero new rejects.
Earlier load-gate attempts above 3 are retained in the environment trace before
eligible starts. The eager screen ran at warning pressure; the final ordinary,
short and instruction series ran at normal pressure.
