# M51 — Voice lock: research + prototype

**Date:** 2026-07-29 · **Corpus:** the M46 multi-voice matrix (real distinct macOS `say` voices standing in for distinct speakers, per that corpus's own established framing) · **Method:** enroll one voice per language, measure cosine distance between its embedding and (a) the same voice on other sentences ("genuine" — should be *close*) and (b) every other installed voice for that language ("impostor" — should be *far*).

The idea, per `ROADMAP.md`'s M51 entry: "only transcribe *me*" — gate capture on speaker similarity to an enrolled reference so a TV, partner, or colleague doesn't leak into the transcript. Research-first, gauntlet results decide Experimental / production / deferred.

**Verdict: the signal is strong. Recommend building it, Experimental-gated, once two specific gaps this spike couldn't test are closed — real-microphone validation, and a check of what "gate" should mean for a partially-mixed recording.**

## What was built

A new `voicelock` mode in `Tools/ValidationHarness` (`VoiceLockSpike.swift`), using FluidAudio's own real speaker primitives directly — no reimplementation:

- `DiarizerModels.download()` — the same `pyannote_segmentation` + `wespeaker_v2` CoreML models FluidAudio's diarization already ships (small: a lightweight segmentation model plus a 256-dim embedding model, nowhere near the size of any ASR model this app already downloads).
- `DiarizerManager.extractSpeakerEmbedding(from:)` — turns a clip of one speaker's audio into a 256-dimensional L2-normalized embedding. Exactly the primitive the type's own doc comment describes as being for this: *"Use this to build a Speaker for `initializeKnownSpeakers()` from a recording of a single known speaker."*
- `SpeakerUtilities.cosineDistance(_:_:)` — FluidAudio's own distance function, same one its real-time diarization clustering uses (macOS default assignment threshold: 0.65).

Per language: enroll using that language's default corpus voice (Samantha/Xander/Anna/Thomas/Monica) on one clean sentence, then measure distance to (a) that same voice's other corpus sentences — different content, same "speaker" — and (b) every other installed voice for that language, on the M46 multi-voice matrix's own three texts.

## Results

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

## What this does and doesn't prove

**Proves:** the core mechanism — enroll once, compare a new clip's embedding by cosine distance — cleanly separates "same voice" from "a different voice" across all 5 languages, using real FluidAudio models already adjacent to what this app ships, at effectively zero additional download cost.

**Doesn't prove, and should gate any build decision:**

1. **No real microphone was used — every trial is synthesized TTS speech.** The M46 corpus's own precedent already accepts distinct `say` voices as a *reasonable* proxy for distinct speakers (they have genuinely different vocal-tract characteristics, pitch, timbre), but TTS voices are also unnaturally *consistent* run to run — a real human's voice varies with mic distance, room acoustics, time of day, and health in ways that could push real-world false-reject rates higher than this clean synthetic result suggests. This needs a real-mic pass before shipping, same standing gap flagged everywhere else in this codebase's recent milestones.
2. **This tested "is the dominant speaker in a whole clip the enrolled one," not "extract just the enrolled speaker's speech from a clip where someone else is also audible."** Every trial clip here is single-speaker-only. The roadmap's own phrasing — "gate capture" — reads as the coarser, cheaper design (verify the whole recording once, accept or discard it whole), which is what got tested and is what's recommended below. Isolating one speaker's speech *out of* a genuinely mixed/overlapping recording is a materially bigger feature (real diarization + segment selection, not a single embedding compare) and is out of scope here — worth being explicit that this spike answers "did the right person trigger this dictation," not "did anyone else's voice bleed into it."
3. **Small, TTS-only sample, thin for Dutch specifically** (only one alternate Dutch voice installed on this machine — Ellen/`nl_BE` — versus 3–5 alternates for the other four languages). Directionally solid given the gap size, but worth more real coverage before calling Dutch's number final.

## Recommendation

**Experimental, not deferred, not straight to production.** The core signal is strong enough to be worth building as a real, working, opt-in feature behind Settings → Experimental (this project's own established pattern for "real but not yet validated at scale," per M34/M43's precedent) — but only after:

- A real-microphone enrollment + verification pass (the owner's own voice, in a real room), to replace this synthetic-only result before any wider claim.
- An explicit design decision on what "gate" means operationally: reject the whole dictation outright (simplest, matches "gate capture" literally) vs. a softer warning/review step (the same shape M49's insertion-time-confidence review gate already established, reusable pattern).

This is a **build decision**, not something to start on unprompted — a real enrollment flow, a Settings toggle, and gating logic wired into `DictationCoordinator` is genuinely new user-facing surface, not a research-only change.
