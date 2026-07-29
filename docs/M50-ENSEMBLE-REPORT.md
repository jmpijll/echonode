# M50 — Second-opinion ensemble spike: real WER delta and latency cost

**Date:** 2026-07-29 · **Corpus:** 150 FLEURS real-speech clips (30/language × 5 languages) · **Method:** Parakeet as baseline, Whisper as second opinion on segments where Parakeet's own per-word confidence dips below 0.7, reconciled back into the transcript, WER measured before/after.

The idea, per `ROADMAP.md`'s M50 entry: "where confidence dips on a segment, re-run just that segment through a second engine and reconcile." Nobody in the category does this locally; the models are already on disk. This spike's job was to find out honestly whether it's worth building — "build only if the data pays," the same discipline that closed M40–M42 and M47's Cohere round two.

**Verdict: parked, not built.** The mechanism works and does improve accuracy on average, but the win is small, inconsistent across languages (it actively *hurts* English and French), costs real per-dictation latency, and has a genuine, only-partially-closable correctness gap from cross-engine timing misalignment. Full data and reasoning below.

## What was built

`Tools/ValidationHarness`'s new `ensemble` mode (`EnsembleSpike.swift`):

1. Transcribe a FLEURS clip with Parakeet (the app's shipped default), keeping its per-token confidence and timing.
2. Group tokens below the confidence threshold (0.7, same cutoff as `ConfidenceHighlighter.lowConfidenceThreshold`) into segments — adjacent flagged tokens within 1s merge into one segment — then extend each segment outward to whole-word boundaries.
3. For each segment, extract the corresponding audio (±0.75s padding for acoustic context) and re-transcribe it with Whisper.
4. Reconcile: replace only the words in Parakeet's output that the flagged segment actually covers with only the words in Whisper's output that fall within that same span, rebuilt from Parakeet's own ordered token list (not text search — see below).
5. Compute WER before and after reconciliation against the FLEURS reference.

## Real bugs found while building this — each is a genuine finding, not just spike debris

**1. WhisperKit silently no-ops on short clips — no error, ~1ms return, empty transcript.** `DecodingOptions.windowClipTime` defaults to 1.0s (an anti-hallucination trim off the end of the decode window); its decode loop's own guard (`seek < seekClipEnd - windowPadding` in `TranscribeTask.run`) never executes at all for a clip at or under that length. A first attempt at 0.3s padding (clips as short as ~0.6–1.5s) reproduced this on every single triggered segment: 0/6 got a real second opinion, all silently fell back to the untouched baseline. Fixed by widening padding to 0.75s each side (≥1.5s total even for a single-token segment) — load-bearing, not just generous.

**2. Parakeet's real word-boundary marker is a literal space, not "▁".** `ConfidenceHighlighter`'s own cleaning (`replacingOccurrences(of: "▁", with: "")`) was reused as a first guess for rebuilding word spacing — and produced a transcript with almost no spaces at all ("ChicamoamoValley-Chile'spremierclimbingdestination..."). The shipped Parakeet is the TDT v3 model, whose tokenizer marks a word start with a plain leading space (confirmed by reading FluidAudio's own exported `isWordBoundary`/`stripWordBoundaryPrefix`, which check *both* forms for exactly this reason). `ConfidenceHighlighter` never caught this because it only ever strips a marker for *display* highlighting, never rebuilds word boundaries from scratch — this spike is the first code in the codebase to actually need that.

**3. Splicing a second opinion's whole-clip transcript over a narrow flagged span duplicates neighboring correct words.** The second-opinion engine necessarily transcribes the *entire* padded clip (it needs that context to produce anything at all, per bug 1) — an early version spliced that entire output over the flagged span, producing whole-clause duplication ("herstellen.et massale autobezit..."). Fixed by using WhisperKit's own clip-relative word timestamps (`wordTimestamps = true`) to isolate only the words actually inside the flagged span.

**4. A flagged run starting mid-word leaves its confident prefix already emitted, and the second opinion re-transcribes the whole word — prefix included — producing visible duplication** ("Ch Chicamoamo", "l'ass l'assouplissementplissement"). Fixed by extending every segment outward to whole-word boundaries (via `isWordBoundary`) before it's ever sent to the second opinion, so the replacement always covers complete words, never fragments.

**5. Whisper's own word-boundary timestamps don't align exactly with Parakeet's — even a few tens of milliseconds of edge overlap pulls a neighboring, already-correct word into the second opinion too**, duplicating it once spliced ("de de sociaalste katten. katten en", "with with a heel"). Tightened the overlap test from "any overlap" to "the word's *midpoint* falls inside the flagged span," which fixed most but — importantly — not all of these (see Verdict below).

**6. Found in passing: `Tools/ValidationHarness`'s `loadWhisper()` was still downloading the pre-M47-3 full-precision Whisper variant** (`large-v3-v20240930_turbo`, ~1.5GB), not the shipped quant (`large-v3-v20240930_turbo_632MB`). Harmless to any prior WER number (M47-3 already verified the two are byte-identical), but wasteful and not testing what actually ships. Fixed as part of this spike since it depends directly on `loadWhisper()`.

## Results (150 items, 82 triggered ensemble reconciliation — 55%)

| | Baseline WER | Reconciled WER |
| --- | --- | --- |
| All 150 items | 6.23% | 5.85% |
| 82 triggered items only | 8.99% | 8.30% |

Per-language, triggered items only:

| Language | n | Baseline WER | Reconciled WER | Verdict |
| --- | --- | --- | --- | --- |
| de | 21 | 11.49% | **7.64%** | Clear win |
| es | 12 | 6.20% | **2.29%** | Clear win (one large outlier: 54.8%→2.4%) |
| nl | 18 | 8.99% | 9.32% | Roughly neutral |
| fr | 16 | 6.05% | **8.42%** | Net loss |
| en | 15 | 10.86% | **12.67%** | Net loss |

Outcome distribution across the 82 triggered items: **29 improved (35%), 32 unchanged (39%), 21 regressed (26%)**. Of the 32 unchanged, 18 were byte-identical text (Whisper agreed exactly with Parakeet — the mechanism correctly no-ops), 14 had different wording at the same WER.

**Latency cost, real and per-dictation:** mean 1.19s of added second-opinion transcription per triggered item (up to 5.18s for a 7-segment item), amortized to 0.65s across *all* items given the 55% trigger rate. This is added to every dictation that triggers, on top of Parakeet's own baseline transcription time — a real, user-perceptible delay for a feature meant to feel instant.

**The cross-engine timing-alignment problem is only partially closable, not a simple bug.** Even after fixes 3–5 above, **18/82 triggered items (22%) still show a new word-duplication artifact** the baseline didn't have (checked directly: consecutive repeated words present in the reconciled transcript but absent from baseline). Root cause: Parakeet's and Whisper's word-level timestamps are each independently estimated by a different model with a different internal frame rate and decoding process — they simply don't agree to the sub-100ms precision this reconciliation needs, and no amount of threshold-tuning on the *overlap test* fully closes that gap. A real fix would mean genuine cross-engine time alignment (e.g. forced alignment, or constraining the second opinion to decode only within a hard-locked frame window) — a materially bigger engineering effort than a spike, and its own uncertain payoff.

## Verdict

**Parked, not built**, per the roadmap's own "build only if the data pays" discipline:

- The average WER improvement is real but small (6.23%→5.85% across all items), and it's not a broad win — it actively **hurts English and French**, the two most load-bearing languages for this app's actual usage, while helping German and Spanish substantially.
- Real added latency (0.65s amortized, up to several seconds for a heavily-flagged dictation) for a feature that's supposed to feel instant.
- A genuine, only-partially-closable correctness gap (22% residual duplication rate) that would need real additional engineering — cross-engine time alignment — not just more tuning, to close properly.
- Compare to M46's finding that Whisper alone is already the strongest or near-strongest engine in nearly every language/category measured: for a user who wants **maximum accuracy specifically**, switching the *whole* dictation to Whisper (already a supported engine choice, no new code) gets most of this benefit today with none of the added latency or duplication risk. The ensemble's only real edge case — fixing just the *worst* words of an otherwise-good Parakeet transcript — isn't reliable enough yet to be worth its cost.

No language-locking ARK-style re-audition trigger applies here; this is a closed spike, not a standing watch item. Revisit only if a future milestone needs cross-engine forced alignment for some other reason and this becomes a much cheaper follow-on.
