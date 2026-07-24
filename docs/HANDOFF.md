# Agent handoff

Read this first if you are picking up development. It captures the current state, the standing rules, and exactly what to do next — and it is deliberately short enough to read in one pass. The full milestone-by-milestone history (every "Built in Mxx" section) lives in [`HANDOFF-ARCHIVE.md`](HANDOFF-ARCHIVE.md); implementation facts, known gotchas, and latent items live in [`CODEBASE-NOTES.md`](CODEBASE-NOTES.md). Any pointer elsewhere in the docs to a "Built in …" or "Fixed in …" section resolves in the archive.

**Last updated:** 2026-07-23, after M46 (Validation Harness 2.0) — the M45–M57 arc's referee is live: 448-item corpus (synthetic + multi-voice + degraded + FLEURS real speech), WER benchmarking, a 175-cell checked-in baseline, the `make validate` pre-tag gate, and two candidate-model columns run to completion. **Read [`M46-BENCH-REPORT.md`](M46-BENCH-REPORT.md) before making any engine or language decision** — it pre-answers two M47 questions (no default switch; the M44 Spanish bug is a synthetic-voice artifact).

## Where things stand

- **Shipped:** `v2.8.1` (tagged, released, notarized — 2026-07-22). M0–M32, M34–M39, and M44 are done; M40–M42 closed research-only (no build); M33 was the umbrella research arc that produced M34–M44; M43 is deferred, trigger-based. 165+ commits, 354 tests green, ~11k lines of Swift.
- **What the app is:** a fully local macOS menu-bar dictation app (`LSUIElement`, Swift 6 / SwiftUI, macOS 26). Hold a hotkey (Fn / custom shortcut / mouse button, per-source tap-toggle-hold-hybrid modes) → speak → VAD-trimmed audio → one of **five engines** (Parakeet default, Whisper, Nemotron streaming, Apple Speech, Apple Speech Streaming) → language-aware cleanup pipeline (en/nl verified; de/fr/es unverified — see standing flags) → optional Foundation Models polish → AX insertion with paste fallback → searchable SwiftData history. Plus: Command Mode, Transforms, Casing, scratchpad, per-app + per-URL overrides, file transcription, Insights, vocabulary boosting (CTC rescoring + `contextualStrings` + Whisper prompt hints), per-word confidence (Experimental highlight), standing instructions, App Intents, crash recovery, whisper mode, mute-while-dictating.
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

## Next up: M47 (engine consolidation & default decision) — research phase done, decisions pending

**M47's research is complete and the owner made all five build decisions (2026-07-24)** — see the M47 entry in `ROADMAP.md` for each decision with its data, and `M47-MODEL-LANDSCAPE.md` / `M46-BENCH-REPORT.md` for the evidence. The build queue, in order:

1. ✅ **Settings-migration test** (M47-0) — `init(persisted:)` migrates retired engine raw values; 6 new tests.
2. ✅ **Merged the two Apple Speech engines** (M47-1) — one `.appleSpeech`, streaming live + batch for files; picker 5→4.
3. ✅ **Demoted Nemotron to Experimental** (M47-2) — `isExperimental` + `showExperimentalEngines`; kept, not dropped.
4. ✅ **Whisper: switched to the `turbo_632MB` quant** (M47-3) — verified byte-identical transcripts to shipped turbo at ~40% the disk; one-line variant swap. The build wave is complete.
5. ⏳ **Qwen3-ASR 1.7B-8bit: spike speech-swift's `StreamingASR`** — greenlight as a 6th engine (first MLX dependency) only if streaming is reliable, else park. Not started.

The **M47 build wave (M47-0 through M47-3) is done**; `[Unreleased]` in CHANGELOG. Default stays Parakeet. **Cohere Transcribe is a pursued local-runtime track** (owner: "too good to just let go") — test the untested CoreML community conversions first (`BarathwajAnandan/cohere-transcribe-03-2026-CoreML-6bit`), custom adapter only if those are also broken. A language-locking ARK release is a standing re-audition trigger. No tag until the owner asks.

**New standing flags from the M47 build wave:**
- **None of the M47 engine changes are real-mic-verified** (no session has a mic) — verified by build + 360 tests + code trace + byte-identical harness transcripts. A few real dictations (merged Apple Speech live, a Whisper file transcription, confirm Nemotron still selectable via the Experimental toggle) are the owner's to run.
- **Possible latent bug: Whisper word-confidence (M34) may not extract** — the validation harness got 0 word-confidences for *both* the shipped turbo and the new quant via the app's exact extraction code (`compactMap(\.words)` with `wordTimestamps` on). Could be a harness batch-path artifact vs. the app's live path — but worth a real check that M34's confidence highlighting actually lights up on a Whisper dictation. Orthogonal to the quant switch (identical before/after).
- **Old full-precision turbo model (~1.5 GB) is still on disk** at `~/Library/Application Support/EchoNode/Models/.../openai_whisper-large-v3-v20240930_turbo` — superseded by the quant; the running Debug app still references it until rebuilt/relaunched. Reclaimable once the owner relaunches on the new build.

The **M45–M57 road to `v3.0.0`** is the plan of record — see `ROADMAP.md`'s "Post-v2.8.1 roadmap" section. M45 and M46 are done; **M47 is next**, and its evidence base already exists in `M46-BENCH-REPORT.md`: merge the two Apple Speech engines (keep the batch path for file transcription — the streaming path measured worse on real speech), keep Parakeet as default (the zero-download switch failed its benchmark test), settle Nemotron's status with the Spanish finding reframed, weigh the now-measured Qwen3-ASR 1.7B-8bit adoption question (Whisper-class-or-better in *every* shipped language — en 3.9/nl 7.3/de 3.9/fr 4.6/es 4.5 FLEURS WER, 0 errors across 1,344 transcriptions; costs: 2.5GB, ~1.5× Whisper latency, first MLX dependency — spike its streaming path first if pursued), and ship the settings-migration test before any engine enum change. M43 stays deferred until a real user report triggers it. Re-run `make validate` before any tag (standing gate as of M46).

**Standing flags carried into this arc** (each resolves inside a scheduled milestone — don't re-discover them as new):

- **M21's German/French/Spanish cue tables are still unverified by any native speaker** — a wrong cue strip is silent text corruption. Resolution scheduled: M48 validates them against real Common Voice speech.
- **Real-microphone verification** of the M25 streaming-race/decoder-state fixes, M26's silence-priming fix, and M24's spoken Code-category path has never happened (no session has a mic). These remain the owner's own to run at their convenience; treat any fresh report of dropped words in Nemotron streaming as this resurfacing.
- **Nemotron + explicit Spanish empty transcripts (M44 finding 3) — reframed by M46 at scale**: Nemotron scores 6.4% WER on real Spanish speech (its best FLEURS language); the catastrophic failures are specific to synthesized Mónica-voice audio (Parakeet shows the same signature). A synthetic-audio artifact class, not a language gate. Diagnostic log warning remains; auto-fallback decision still lives in M47, at lower severity.
- **Nemotron's per-word confidence is hardcoded to 1.0 upstream** (FluidAudio); the confidence highlighter skips it. A concrete upstream patch is drafted in a prior session's scratchpad — submitting it is a public action needing the owner's explicit go-ahead (decision point scheduled in M49).
- **M29's standing-instruction limits**: an adversarial user instruction can override the language rule (documented, probabilistic ceiling). If a user reports mistranslation with a standing instruction set, it's this.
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
