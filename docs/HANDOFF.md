# Agent handoff

Read this first if you are picking up development. It captures the current state, the standing rules, and exactly what to do next — and it is deliberately short enough to read in one pass. The full milestone-by-milestone history (every "Built in Mxx" section) lives in [`HANDOFF-ARCHIVE.md`](HANDOFF-ARCHIVE.md); implementation facts, known gotchas, and latent items live in [`CODEBASE-NOTES.md`](CODEBASE-NOTES.md). Any pointer elsewhere in the docs to a "Built in …" or "Fixed in …" section resolves in the archive.

**Last updated:** 2026-07-28, after M49 (Insertion-time confidence) — M45–M49 are all fully done (docs restructure, Validation Harness 2.0, engine consolidation + both Cohere/Qwen3 spikes + the streaming reframe, language-parity cue-table validation + feature matrix, and now the two low-confidence-marker/review-before-insert toggles). **Read [`M46-BENCH-REPORT.md`](M46-BENCH-REPORT.md)** for the engine/language data behind M47's decisions, **[`M48-LANGUAGE-PARITY-REPORT.md`](M48-LANGUAGE-PARITY-REPORT.md)** before touching any German/French/Spanish cleanup cue table, and `ROADMAP.md`'s M49 entry before touching `LowConfidenceReviewGate.swift`, `AppPhase.reviewingLowConfidence`, or `InsertionService`.

## Where things stand

- **Shipped:** `v2.8.1` (tagged, released, notarized — 2026-07-22). M0–M32, M34–M39, and M44 are done; M40–M42 closed research-only (no build); M33 was the umbrella research arc that produced M34–M44; M43 is deferred, trigger-based. 165+ commits, 354 tests green, ~11k lines of Swift.
- **What the app is:** a fully local macOS menu-bar dictation app (`LSUIElement`, Swift 6 / SwiftUI, macOS 26). Hold a hotkey (Fn / custom shortcut / mouse button, per-source tap-toggle-hold-hybrid modes) → speak → VAD-trimmed audio → one of **four engines** (Parakeet default, Whisper, Apple Speech — streaming live + batch for files, Nemotron — Experimental tier) → language-aware cleanup pipeline (en/nl verified; de/fr/es cue tables validated against real text as of M48, one bug found and fixed — see standing flags; AI-polish/vocabulary-boosting/confidence parity for de/fr/es still unverified) → optional Foundation Models polish → AX insertion with paste fallback → searchable SwiftData history. Plus: Command Mode, Transforms, Casing, scratchpad, per-app + per-URL overrides, file transcription, Insights, vocabulary boosting (CTC rescoring + `contextualStrings` + Whisper prompt hints), per-word confidence (Experimental highlight), standing instructions, App Intents, crash recovery, whisper mode, mute-while-dictating.
- **Repo:** `jmpijll/echonode`, must stay **private**, linear conventional-commit history on `main`, tags through `v2.8.1`.
- **Environment (owner's machine):** Apple M4, 16 GB RAM, macOS 26.5.1, Xcode 26.6, `gh` authenticated as `jmpijll`. Homebrew: `xcodegen`, `swiftlint`, `swiftformat`, `create-dmg`, `librsvg`, `actionlint`. This machine is the owner's **real, shared testing environment, not a disposable sandbox** — never run destructive resets (`defaults delete`, store deletions) against real app state without asking first.
- **Signing:** local builds sign with the real Developer ID cert (ADR 0008), so TCC grants survive rebuilds. Never handle signing/notarization credentials directly — not even to pipe them through a tool.

## GitHub Actions paused — read before pushing or tagging

Both `CI` and `Release` workflows are **disabled** (`disabled_manually`, since 2026-07-17, low Actions minutes). A push triggers nothing and costs nothing. Consequences:

- `make generate build test lint` is the **only** verification a push gets — run it every time; it is load-bearing.
- Releases go through `NOTARY_PROFILE=echonode-notary make release-local VERSION=X.Y.Z` (`scripts/release-local.sh`); the `vX.Y.Z` tag must already exist and be pushed first. Verify `MARKETING_VERSION` in `project.yml` was bumped before any tag.
- Re-enable only when the owner says credits are back: `gh workflow enable CI` + `gh workflow enable Release`. Don't re-enable proactively; the owner declined a reminder.

## Standing rules (distilled from ~45 milestones of working style)

1. **Real user bug reports and feature requests jump the queue** ahead of any numbered milestone, always.
2. **Tag releases only on the owner's explicit in-session ask.** A plain "next milestone" / "continue" instruction *does* carry the complete-phase-commit-verify-push expectation forward; tagging does not.
3. **Design forks within a milestone get asked about before code is written** (`AskUserQuestion`), even mid-flow. Guessing wrong on a fork means redoing real work; asking costs a minute.
4. **Research-first is the default** for any milestone whose entry flags it — and "continue with the milestone research" and "build it" are two different instructions when the owner's wording distinguishes them (the M23 two-step pattern).
5. **Verification is against real behavior, not documentation** — real SDK interfaces (`.swiftinterface`), real model output, real API calls via standalone scripts or `Tools/ValidationHarness` when the app's own UI path is blocked. The M44 lesson: verifying the Settings UI is not verifying the mechanism.
6. **After tagging any release, rebuild and relaunch the locally-running EchoNode** so the owner always tests current code.
7. **Every user-facing string ships with `en` + `nl` entries in the same commit** — and the Dutch must be native-register, not literal (see the archive's v1.5.1 section for the register rules).
8. **The M45–M57 arc's own principles** (set 2026-07-23, listed in `ROADMAP.md`): benchmarks decide claims; prove multilingual or prune; the gauntlet gates every new feature into Experimental / production / deferred; testing stays synthetic for now (real-mic passes are the owner's own); Dutch is a quiet engineering focus, not a marketing headline.

## Next up: M49 is done — v3.0.0 arc continues at M50

**M49 (Insertion-time confidence) is fully complete (2026-07-28).** Two new Settings → Experimental toggles, both off by default: `insertionConfidenceMarkerEnabled` (passive HUD flash after inserting) and `reviewLowConfidenceBeforeInsertEnabled` (pauses insertion for an explicit Insert Anyway/Discard choice via a new `AppPhase.reviewingLowConfidence`). A real constraint shaped the design — insertion is plain-text only, so no marker can be embedded in the actually-inserted text — and a real architectural risk was traced and closed: the review panel had to stay a non-activating `NSPanel` (mouse-only buttons, no keyboard shortcut) because becoming key would have broken `InsertionService`'s clipboard-paste fallback for every app needing it. Nemotron is excluded by construction (hardcoded 1.0 confidence never triggers the shared threshold check), no separate code needed. Settings UI live-verified in English and Dutch via real AppleScript clicks + screenshots; the review-panel/marker HUD states themselves aren't real-mic-verified (no session has a mic — standing limitation). `DictationCoordinator` split further (`LowConfidenceReviewGate.swift`, `DictationCoordinator+History.swift`) to stay under the file-length lint ceiling. 13 new tests (376 total). Full detail in `ROADMAP.md`'s M49 entry.

**M48 (Language parity: prove or prune) is fully complete (2026-07-28).** M47 (below) closed 2026-07-24.

- Cue tables (German/French/Spanish filler-word, self-correction, list-ordinal, enter-command) validated against 148k real Common Voice sentences: one real bug found and fixed (German `"ich meine"` silently truncating sentences), the other three tables came back clean.
- Feature × language matrix: vocabulary boosting, confidence, and streaming have no language-specific risk to test (checked directly — no per-language code branching, already covered by existing generic/M46/M47-3 validation). AI polish's language preservation is solid for de/fr/es; its existing "never answer" guardrail (already known probabilistic, M29) turned out measurably worse for French/Spanish than English/German/Dutch on adversarial questions — a real, quantified, but small-sample finding, not fixed (no evidence a prompt tweak would help, per M29's own prior attempt at a similar leak).
- No language reduction/removal — nothing found clears the "fails parity" bar.

Full detail and methodology for both passes: `docs/M48-LANGUAGE-PARITY-REPORT.md`. **M49 (Insertion-time confidence) is next per `ROADMAP.md`.** No tag until the owner asks.

### M47 recap (fully closed, 2026-07-24)

**M47's research, decisions, build wave, and both follow-up spikes are all complete (2026-07-24)** — see the M47 entry in `ROADMAP.md` for every decision with its data, and `M47-MODEL-LANDSCAPE.md` for the full spike writeups.

1. ✅ **Settings-migration test** (M47-0) — `init(persisted:)` migrates retired engine raw values; 6 new tests.
2. ✅ **Merged the two Apple Speech engines** (M47-1) — one `.appleSpeech`, streaming live + batch for files; picker 5→4.
3. ✅ **Demoted Nemotron to Experimental** (M47-2) — `isExperimental` + `showExperimentalEngines`; kept, not dropped.
4. ✅ **Whisper: switched to the `turbo_632MB` quant** (M47-3) — verified byte-identical transcripts to shipped turbo at ~40% the disk; one-line variant swap.
5. ✅ **Qwen3-ASR 1.7B streaming spiked — parked, not adopted.** `speech-swift`'s `StreamingASR` takes the whole recording up front (no incremental-append API matching EchoNode's own streaming protocol) — a real architecture mismatch found by reading the source, independent of any live test. Live latency numbers weren't obtained (the model download stalled indefinitely via `speech-swift`'s own downloader, twice, on two different model sizes — an unresolved environment issue, not a code bug). Qwen3's excellent *batch* accuracy (M46 finding) is unaffected; only live-streaming adoption is closed for now.
6. ✅ **Cohere Transcribe — a working local CoreML adapter was built from scratch and validated.** Found the Apache-2.0 4-bit community conversion (its 6-bit/8-bit/fp16 siblings from the same uploader are GPL-3.0 — a real license constraint, avoided). No ready-made Swift driver existed, so one was built: exact tensor shapes + the prompt-token template were reverse-engineered from the model's manifest + live introspection. Worked on the first real run (byte-perfect transcripts), then validated against 75 real FLEURS clips: **en 4.8% / nl 7.6% / de 2.9% / fr 7.2% / es 4.2% WER — the best German result of any engine measured in this whole arc.** ~1.2–1.3s warm latency (~3x real-time), unoptimized. Preserved as reference code in `Tools/CohereCoreMLSpike/` (no weights committed).
7. ✅ **Cohere round two — FluidAudio's own first-party pipeline checked, then parked.** Before wiring the adapter above into a real engine, found FluidAudio v0.15.5 (already pinned) ships its own `CoherePipeline` — a better foundation (first-party, no GPL question, same `ModelHub` infra as Parakeet) — so validated that instead. FLEURS (n=10/lang): de 0.8% / en 5.8% / es 3.1% / fr 4.2% / **nl 9.6%** — much better de/fr than the from-scratch adapter, but worse on Dutch (the one language this project tracks deliberately) and worse than Whisper's 6.6–6.7%. Root-caused the >35s chunking bug: `CohereAsrConfig.maxSeqLen = 108` is a hard constant sizing the decoder's KV-cache to 108 total tokens per chunk — dense speech overruns it before a chunk finishes its own sentence, so lost content was never generated, not mismerged; no caller-side fix exists, only a decoder re-export would do it. EchoNode's own recording cap is 20 minutes, so this isn't an edge case. **Decision: parked, not shipped.** Full detail in `M47-MODEL-LANDSCAPE.md`.

**Everything through item 4 is committed** ([e8e1e63](https://github.com/jmpijll/echonode/commit/e8e1e63), [f3a7358](https://github.com/jmpijll/echonode/commit/f3a7358)); `[Unreleased]` in CHANGELOG. Items 5–7 are docs-only findings (spike code preserved as reference, not wired into the app) — see [729e74a](https://github.com/jmpijll/echonode/commit/729e74a). Default stays Parakeet.

**8. Streaming reframed as a picker preference, not an adoption gate.** The owner pointed out (correctly — `DictationCoordinator` already branches per-engine on `isStreaming`) that streaming was never actually required for an engine to be pickable. Built `SettingsStore.groupedSelectableEngines` — a soft-filter "Live text" / "Best quality" grouping with a `preferLiveTextEngines` ordering toggle, applied to all three picker surfaces (Settings, onboarding, menu bar). Both groups always show every matching engine; nothing is hidden. 3 new tests (363 total).

**Cohere is now closed for this arc** — both the license-clean model source and FluidAudio's own first-party pipeline have real, checked findings; neither clears the bar (chunking ceiling is architectural, no Dutch win). A language-locking ARK release and a working Qwen3-streaming retry (once the download environment cooperates) are the remaining standing re-audition triggers. No tag until the owner asks.

**New standing flags from the M47 build wave:**
- **None of the M47 engine changes are real-mic-verified** (no session has a mic) — verified by build + 360 tests + code trace + byte-identical harness transcripts. A few real dictations (merged Apple Speech live, a Whisper file transcription, confirm Nemotron still selectable via the Experimental toggle) are the owner's to run.
- **The "possible latent Whisper-confidence bug" flagged right after M47-3 was a false alarm, resolved same-day.** The harness's own `BenchRecord` type has no `wordConfidences` field, so the original 0/300 check was reading a column that can't exist — not a real signal. Re-verified directly against 20 real FLEURS clips across all 5 languages: confidence extraction works correctly (0.70–1.0 range) on the switched quant. No app code changed; nothing to revisit here.
- **Old full-precision turbo model (~1.5 GB) is still on disk** at `~/Library/Application Support/EchoNode/Models/.../openai_whisper-large-v3-v20240930_turbo` — superseded by the quant; the running Debug app still references it until rebuilt/relaunched. Reclaimable once the owner relaunches on the new build.

The **M45–M57 road to `v3.0.0`** is the plan of record — see `ROADMAP.md`'s "Post-v2.8.1 roadmap" section. M45–M49 are done; **M50 (Second-opinion ensemble, research-first) is next**. M43 stays deferred until a real user report triggers it. Re-run `make validate` before any tag (standing gate as of M46).

**Standing flags carried into this arc** (each resolves inside a scheduled milestone — don't re-discover them as new):

- **M21's German/French/Spanish cue tables — validated against real Common Voice text (M48, 2026-07-28), one confirmed bug, fixed.** German self-correction's `"ich meine"` cue was silently truncating real sentences 79% of the time it fired (collided with the possessive "meine") — fixed by requiring a real clause boundary before it matches; 4 new tests, 367 total, not yet real-mic verified. Filler-word, enter-command, and French/Spanish self-correction tables came back clean, no changes needed. Residual, text-unprovable risk: German "dann"/French "enfin" list-ordinal double-triggering across a multi-sentence dictation — added to the real-mic verification backlog below. See `docs/M48-LANGUAGE-PARITY-REPORT.md`.
- **Real-microphone verification** of the M25 streaming-race/decoder-state fixes, M26's silence-priming fix, M24's spoken Code-category path, and M47's engine changes has never happened (no session has a mic). These remain the owner's own to run at their convenience; treat any fresh report of dropped words in Nemotron streaming as this resurfacing. **New from M48:** whether German "dann" / French "enfin" narrated across two spoken sentences in one dictation double-triggers `ListFormatter` into an unwanted numbered list — not provable from a one-sentence-per-line text corpus (M48's own validation showed 0 same-sentence double-triggers, but that's a different question). **New from M49:** the two low-confidence UI states themselves — the post-insertion marker flash and the `reviewingLowConfidence` panel's real appearance/click behavior with real low-confidence audio — were only verified via the state machine's tests, code trace, and a Settings-UI screenshot pass (en/nl); no real dictation has actually triggered either one yet.
- **Nemotron + explicit Spanish empty transcripts (M44 finding 3) — reframed by M46 at scale**: Nemotron scores 6.4% WER on real Spanish speech (its best FLEURS language); the catastrophic failures are specific to synthesized Mónica-voice audio (Parakeet shows the same signature). A synthetic-audio artifact class, not a language gate. Diagnostic log warning remains; auto-fallback decision still lives in M47, at lower severity.
- **Nemotron's per-word confidence is hardcoded to 1.0 upstream** (FluidAudio); the confidence highlighter skips it, and (M49) both new insertion-time-confidence toggles skip it too, for the same reason, with no separate code needed either time. A concrete upstream patch is drafted in a prior session's scratchpad — submitting it is a public action needing the owner's explicit go-ahead. M49 came and went without deciding this (deliberately out of scope for that milestone); still an open decision point, not tied to a specific future milestone.
- **M29's standing-instruction limits**: an adversarial user instruction can override the language rule (documented, probabilistic ceiling). If a user reports mistranslation with a standing instruction set, it's this.
- **AI polish's "never answer, just reword" guardrail is measurably less reliable for French/Spanish than English/German/Dutch (M48, 2026-07-28)** — live-tested against the real on-device model with adversarial arithmetic questions: answered instead of reworded 0/3 (en/de/nl) vs 2/3 (fr) / 2/5 (es). Small samples; same probabilistic-ceiling class as the M29 finding above, not fixed (no evidence a prompt change would help). If a user reports a dictated French or Spanish question getting answered instead of transcribed, this is why.
- **Shortcut-recorder Dutch-placeholder truncation** (M13): upstream `KeyboardShortcuts` limitation, no workaround found yet.
- **`confidenceHighlightingEnabled` is on** in the owner's real defaults (left from M34's verification; documented default is off). Harmless; owner can toggle it in Settings → Experimental.
- **`docs/BETA-TESTING.md` is retired** (owner's call, M45): no tester loop ever materialized. The per-milestone update obligation is gone. Revive only when real testers exist.

## Verify before starting

```bash
git log --oneline -10                            # linear conventional commits
gh repo view jmpijll/echonode --json isPrivate   # must be true
make generate build test lint                    # must pass locally — the only gate while Actions are paused
```

## Read in this order

1. [`AGENTS.md`](../AGENTS.md) — hard rules: commits, push-once-per-phase, never-commit list, TCC constraints, localization conventions.
2. [`CODEBASE-NOTES.md`](CODEBASE-NOTES.md) — implementation facts and gotchas you'd otherwise rediscover slowly. Read before writing code.
3. [`ROADMAP.md`](ROADMAP.md) — the full milestone history M0–M44 and the M45–M57 arc (plan of record).
4. [`M44-VALIDATION-REPORT.md`](M44-VALIDATION-REPORT.md) — the gauntlet's findings; read before touching `VocabularyBoostingModel.swift`, `VocabularyBooster.swift`, `NemotronStreamingEngine.swift`, or `FileTranscriptionCoordinator.swift`.
5. [`ARCHITECTURE.md`](ARCHITECTURE.md) — pipeline layers, module map, directory layout.
6. [`decisions/`](decisions/) — ADRs; 0002 (engines), 0003 (enhancement), 0006 (Command Mode) matter most.
7. [`RESEARCH.md`](RESEARCH.md) — every research pass with sources, from the original landscape survey through M44.
8. [`HANDOFF-ARCHIVE.md`](HANDOFF-ARCHIVE.md) — the full history; consult the relevant "Built in Mxx" section before modifying that milestone's code.

## Keep it current

Update **this file** (state, standing flags, next up) as part of the final commit of every work phase — but keep it lean: new history goes into `HANDOFF-ARCHIVE.md` as a short appended "Built in Mxx" section, new code knowledge goes into `CODEBASE-NOTES.md`, and this file only ever points at both. If this file stops fitting in one read again, that's a bug in the process — fix it in the same phase.

## Built in M45 (2026-07-23): docs restructure & agent ergonomics

The first milestone of the M45–M57 arc, moved to the front at the owner's request. (Recorded here rather than the archive since it's this file's own origin story; future milestones append to the archive.)

- Split the 448KB pre-M45 `HANDOFF.md` into this lean file + [`HANDOFF-ARCHIVE.md`](HANDOFF-ARCHIVE.md) (full history, verbatim) + [`CODEBASE-NOTES.md`](CODEBASE-NOTES.md) (implementation facts / gotchas / latent items, maintained as living reference).
- Retired `docs/BETA-TESTING.md` (owner's explicit choice over backfilling the seven-release gap or freezing): retirement banner added, update obligation removed from every doc that carried it. The beta-feedback issue template stays (harmless, still routes correctly if a report ever arrives).
- Agent ergonomics: verified `make generate build test lint` green headless (354 tests) and `Tools/ValidationHarness` builds standalone (`swift build` in that directory); added `.claude/settings.json` pre-approving the safe, read-only/build commands agents run constantly; `AGENTS.md` updated for the new doc structure.
- README: documentation table updated for the split; Dutch positioning softened to match the arc's "quiet focus" principle.
