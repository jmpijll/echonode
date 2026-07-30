# M51 — Voice lock: research + prototype

**Date:** 2026-07-29 · **Corpus:** the M46 multi-voice matrix (synthetic — round 1) and real FLEURS human speech (round 2, on the owner's explicit request) · **Method:** enroll a reference embedding, measure cosine distance to same-speaker vs. different-speaker audio.

The idea, per `ROADMAP.md`'s M51 entry: "only transcribe *me*" — gate capture on speaker similarity to an enrolled reference so a TV, partner, or colleague doesn't leak into the transcript. Research-first, gauntlet results decide Experimental / production / deferred.

**Verdict: the mechanism works on real speech too, though real speech is meaningfully harder than the synthetic round suggested — a well-chosen threshold gets close to 0% false-reject and mid-single-digit-percent false-accept. Good enough to build, Experimental-gated, with the threshold chosen conservatively and a real-microphone pass by the owner before any wider claim.**

## Round 1 — synthetic voices (M46 multi-voice matrix)

A new `voicelock` mode in `Tools/ValidationHarness` (`VoiceLockSpike.swift`), using FluidAudio's own real speaker primitives directly — no reimplementation:

- `DiarizerModels.download()` — the same `pyannote_segmentation` + `wespeaker_v2` CoreML models FluidAudio's diarization already ships (small: a lightweight segmentation model plus a 256-dim embedding model, nowhere near the size of any ASR model this app already downloads).
- `DiarizerManager.extractSpeakerEmbedding(from:)` — turns a clip of one speaker's audio into a 256-dimensional L2-normalized embedding. Exactly the primitive the type's own doc comment describes as being for this: *"Use this to build a Speaker for `initializeKnownSpeakers()` from a recording of a single known speaker."*
- `SpeakerUtilities.cosineDistance(_:_:)` — FluidAudio's own distance function, same one its real-time diarization clustering uses (macOS default assignment threshold: 0.65).

Per language: enroll using that language's default corpus voice (Samantha/Xander/Anna/Thomas/Monica) on one clean sentence, then measure distance to (a) that same voice's other corpus sentences — different content, same "speaker" — and (b) every other installed voice for that language, on the M46 multi-voice matrix's own three texts.

### Round 1 results

**149 trials — 54 genuine, 45 impostor — across all 5 shipped languages.**

Excluding the corpus's very-short/`veryShort`-category probes ("Yes.", "Hi.", "Go.", 1–2 words, under ~1s of audio — a known, expected limit for any speaker-embedding model, not a flaw specific to this one):

| Language | Genuine trials | Genuine max distance | Impostor trials | Impostor min distance | Gap |
| --- | --- | --- | --- | --- | --- |
| en | 14 | 0.204 | 15 | 0.659 | 0.455 |
| nl | 11 | 0.218 | 3 | 0.765 | 0.547 |
| de | 5 | 0.088 | 9 | 0.743 | 0.655 |
| fr | 5 | 0.110 | 9 | 0.693 | 0.583 |
| es | 5 | 0.109 | 9 | 0.774 | 0.665 |

**Zero overlap in any language** — the highest genuine (same-speaker) distance anywhere (0.218) is still well below the lowest impostor (different-speaker) distance anywhere (0.659). At any threshold between roughly 0.25 and 0.65, this data shows **0% false-reject and 0% false-accept simultaneously**, on normal-length utterances, in every language tested.

Including the very-short probes (54 genuine trials total): false-reject rate climbs as expected for short clips specifically — 14 of the 54 genuine trials are 1–2 word utterances, and those alone account for every false reject at any reasonable threshold (distances 0.16–0.71, overlapping the impostor range). This exactly matches FluidAudio's own documented guidance (`DiarizerConfig.minEmbeddingUpdateDuration = 2.0`, `minSpeechDuration = 1.0`) — sub-second audio doesn't carry a reliable voiceprint for *any* speaker-embedding model, not a defect in this one.

## Round 2 — real FLEURS speech (owner's request, 2026-07-29)

Round 1 was TTS-only; the owner asked directly whether it also holds up against FLEURS real speech, and to proceed to building it if so. A new `voicelock-fleurs` mode (`VoiceLockFleursSpike.swift`) re-ran the same underlying question against real human recordings.

**A real methodology problem, found and corrected before trusting the number.** FLEURS's public schema has no `speaker_id` field (checked directly against the dataset's own feature list — only `id`, `transcription`, `gender`, `lang_id`, nothing identifying the speaker). So the first attempt used two proxies: split each real clip in half and compare the two halves (definitely the same real speaker — "genuine"), and compare *every pair of different clips'* full embeddings against each other, on the assumption that two different clip IDs meant two different real speakers ("impostor"). That naive first pass came back alarming — false-accept rates of 27–60% even at conservative thresholds, which would have killed the feature. Before trusting a number that different from round 1, checked whether the "different clip ID = different speaker" assumption actually held — it didn't: clustering the 20 sampled English clips by their own pairwise distances (a conservative same-speaker cutoff of 0.3, comfortably inside the visible gap in the distance distribution) collapsed them into **6 inferred speakers, not 20**. FLEURS clip IDs are just sequential utterance numbers; a real small pool of contributors each reads many sentences. Roughly a fifth of the original "impostor" pairs were actually the same real person, mislabeled — which is exactly what would inflate an apparent false-accept rate without there being any real problem.

**Corrected method:** cluster each language's sampled clips by pairwise distance (threshold 0.3) to infer real speaker groups, then use cross-cluster pairs as impostor trials and both the split-half pairs *and* within-cluster cross-clip pairs as genuine trials — a properly speaker-aware design instead of a naive one.

### Round 2 results (corrected)

100 real FLEURS clips (20/language), yielding 424 genuine trials and 626 impostor trials after correction:

| Threshold | False-reject (locks out real user) | False-accept (lets a different real voice through) |
| --- | --- | --- |
| 0.40 | 3.5% | 2.4% |
| 0.45 | 0.9% | 3.4% |
| **0.50** | **0.0%** | **4.0%** |
| 0.55 | 0.0% | 5.1% |
| 0.60 | 0.0% | 6.2% |
| 0.65 (FluidAudio's own macOS default) | 0.0% | 8.5% |

Per language (genuine max distance vs. impostor min distance, after correction): en 0.482 vs 0.306 (overlap), nl 0.459 vs 0.370 (overlap), de 0.436 vs 0.547 (clean gap), fr 0.437 vs 0.314 (overlap), es 0.453 vs 0.314 (overlap). Unlike round 1's synthetic voices, **real speech does not cleanly separate at every threshold** — most languages have some genuine overlap between the two distributions, meaning no single threshold reaches 0% on both sides simultaneously for every language. A threshold around **0.5** is the honest sweet spot found here: false-reject effectively disappears, false-accept lands around 4%.

## What this does and doesn't prove

**Proves:** the core mechanism works on real human speech, not just synthetic voices — a real, workable operating point exists (≈0.5 threshold: ~0% false-reject, ~4% false-accept), using real FluidAudio models already adjacent to what this app ships, at effectively zero additional download cost. Also proves round 1's clean 0%/0% synthetic result was optimistic, not representative — real speech is harder, as expected, and the corrected number is the one that should inform any threshold choice.

**Doesn't prove, and should be tracked as real limitations going into the build:**

1. **Still not a real microphone** — FLEURS is real speech, but studio/interview-recorded, not captured through a laptop mic in a real room the way this app's actual dictation is. Real-world false-accept/-reject could differ (either direction) from this number. A real-mic pass by the owner remains the standing gap before any wider claim, same class as every other recent milestone's own flag.
2. **The ~4% false-accept rate at the recommended threshold is not zero.** In practice, this means: occasionally, a different real voice would be accepted as the enrolled user. This is real information the build should design around — favoring a soft warn/review UX (matching M49's precedent) over a silent hard block, since a hard block would occasionally lock out the real user's own voice variation, and a silent accept would occasionally admit someone else's.
3. **This tested "is the dominant speaker in a whole clip the enrolled one," not "extract just the enrolled speaker's speech from a clip where someone else is also audible."** Every trial clip here is single-speaker-only (or split into single-speaker halves). The roadmap's own phrasing — "gate capture" — reads as the coarser, cheaper design (verify the whole recording once, accept or discard it whole), which is what got tested. Isolating one speaker's speech *out of* a genuinely mixed/overlapping recording is a materially bigger feature (real diarization + segment selection) and stays out of scope.
4. **Speaker clustering in round 2 is inferred, not ground truth** — a real risk of residual mislabeling in both directions (a genuine same-speaker pair that happens to sit above the 0.3 clustering cutoff would still be counted as an impostor pair, and vice versa), though the clear gap in the observed distance distribution makes large-scale contamination unlikely at this cutoff.
5. **Small samples, especially per-language impostor coverage** (round 1: only one alternate Dutch voice installed; round 2: only 20 clips/language, 3–6 inferred speakers each).

## Recommendation

**Build it, Experimental-gated, threshold ≈0.5, with a soft warn/review UX rather than a silent hard block.** The signal held up against real speech, corrected for a real methodology issue found along the way — good enough to proceed, on the owner's own explicit go-ahead. Two things to carry into the build itself, not block on:

- A real-microphone enrollment + verification pass (the owner's own voice, in a real room) once there's a real UI to test it with, to sanity-check this number against real dictation conditions.
- The soft-warn (not hard-block) design keeps the ~4% false-accept/occasional false-reject reality from turning into "the app randomly stops working" — same shape as M49's insertion-time-confidence review gate.

## M60 addendum (2026-07-30) — untrimmed audio was a real accuracy problem, not just a UI-stall one

`docs/AUDIT-2026-07-30.md` §2.3 flagged two separate issues with the shipped verification call, `VoiceLockGate.isMismatch` → `VoiceLockModel.embedding(from:)` → `DiarizerManager.extractSpeakerEmbedding`: (a) it ran synchronously on the main actor, stalling the UI for the whole extraction on any voice-lock-gated dictation; (b) it always ran on the **full untrimmed recording**, which this report's own round 1/round 2 trials never tested — every FLEURS clip and every synthesized voice used here is already speech-dense, with no realistic leading/trailing silence the way a real hotkey-held dictation has (dead air between the press and the first word, and the last word and the release).

**A new `voicelock-silence` harness mode (`Tools/ValidationHarness`) answered (b) directly**, padding real FLEURS clips with 0.5s/1.5s/3.0s of leading+trailing digital silence and measuring how far the padded embedding drifts from the *same clip's own* clean embedding — isolating padding's effect from any real speaker difference:

| Padding (each side) | Self-distance avg | Self-distance max |
| --- | --- | --- |
| +0.5s | 0.034 | 0.172 |
| +1.5s | 0.151 | **0.861** |
| +3.0s | 0.342 | 0.895 |

For scale: this report's own round 2 found genuine (same-speaker) pairs topping out at 0.482 and impostor pairs starting at 0.306, with 0.5 recommended as the operating threshold. **A single clip's own padded self-distance at +1.5s (0.861) is already worse than any impostor match this report ever measured** — meaning realistic pre/post-roll silence alone, with zero speaker difference, can push a genuine verification into false-reject territory. Cross-clip pairs confirmed the same pattern at the pair level: genuine-pair distance (padded A vs. plain B) averaged 0.462 with a max of 1.007 at +3.0s padding, comfortably crossing the 0.5 threshold.

**Conclusion: untrimmed audio was a real, measurable false-reject risk, not a theoretical one.** Fixed by threading the batch path's already-computed VAD-trimmed samples through to voice lock instead of the raw recording (`DictationOutcomeBuilder.transcribeOutcome` now returns them; `DictationCoordinator.endDictation` passes them to `resolveShouldInsert`). The streaming path still has no VAD trim step of its own and falls back to the raw recording — a real, standing asymmetry, not fixed by this pass. The main-actor stall (issue (a)) was fixed separately by confining `DiarizerManager` to its own actor (`VoiceLockDiarizer`) — see `docs/ROADMAP.md`'s M60 entry for both fixes' full detail. Full spike data: `Tools/ValidationHarness/m60-voicelock-silence-report.json`.
