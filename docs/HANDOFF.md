# Agent handoff

Read this first. It is the current state in one pass: what shipped, what is open, the rules that keep this repo
sane, and how to verify a change. History is not here — the append-only record is
[`archive/HISTORY.md`](archive/HISTORY.md) (every "Built in Mxx" section, plus the shipped roadmap M0–M61);
implementation facts and gotchas are in [`CODEBASE-NOTES.md`](CODEBASE-NOTES.md).

**Last updated:** 2026-10-28 (4.1 in progress).

## Where things stand

- **Release:** `v4.0.0` is tagged and published (2026-10-27, notarized DMG on GitHub Releases; the release body is
  the short user-facing notes, the full list is the CHANGELOG's 4.0.0 section). 4.0.0 is the cleanup release planned
  in the `release:next` issues (#1–#14), all merged: five-pane Settings and a short menu, a first run that ends in a
  working dictation, Esc to cancel, a Liquid Glass HUD, Parakeet Ultra as the default for new installs, exclusive
  microphone ownership for enrollment and recovery, idle-engine unloading, safer text insertion, offline Whisper, and
  a release gate that now covers all six engine entries. 727 tests; `make validate` passes 30/30 cells.
- **Shipped arcs:** M0–M39, M44–M57, M58/M60/M61 and the v4.0.0 cleanup are done. M40–M42 were research-only; M43
  is deferred; M50, M52, M53 and M56 were parked or deferred rather than built; M59 is trigger-based (below).
- **Product:** a fully local macOS menu-bar dictation app (`LSUIElement`, Swift 6 / SwiftUI, macOS 26+). Hotkey →
  speech → VAD-trimmed audio → one of five engines (Parakeet Ultra default for new installs, Parakeet, Whisper,
  Apple Speech, Nemotron behind "Show experimental Speech Engines") → language-aware cleanup → optional Foundation Models polish → AX insertion
  with a paste fallback → searchable SwiftData history. Settings is six panes (General, Dictation, Cleanup, Words,
  Apps, Library) and the menu is short, with the rarely used actions under More. The wider surface (Command Mode,
  Transforms, Casing, overrides, file transcription, Insights, uncertain words, voice lock, translation) is described in the README.
- **Repo:** `jmpijll/echonode` — **must stay private** until #16, linear conventional commits on `main`, tags
  through `v4.0.0`.
- **Environment (the owner's machine):** Apple M4, 16 GB RAM, macOS 27.0.1, Xcode 27.2, `gh` as `jmpijll`.
  Homebrew: `xcodegen`, `swiftlint`, `swiftformat`, `create-dmg`, `librsvg`, `actionlint`. This is the owner's
  real, shared testing environment, not a disposable sandbox — never run destructive resets (`defaults delete`,
  store deletions) against real app state without asking first.
- **Whisper tokenizer storage:** the tokenizer now downloads under `EchoNode/Models/whisper-tokenizer` with the model download UI. Migration recovers complete backup/staged sets before any fetch, publishes a verified directory as a whole, and cleans up contained leftovers while protecting the live symlink target and unlinking leftover symlinks only. Tokenizer fetch errors remain download failures even with cached weights; cancelled tasks remain cancellation even when Hub returns an opaque error. Only materialized legacy tokenizer files are copied; the old Documents cache stays untouched. The harness uses the same layout without legacy migration, and accepts `ECHONODE_VALIDATION_MODELS_DIRECTORY` for checks against temporary weight copies; `whisper-offline --cpu-only` avoids ANE compilation for that storage check.
- **Signing:** local builds sign with the real Developer ID certificate (ADR 0008), so TCC grants survive
  rebuilds. Never handle signing or notarization credentials directly, not even through a tool.
- **Test host:** `make test` runs hosted by the app with its startup switched off (`AppInfo.isHostedByTests`,
  `CODEBASE-NOTES.md`), so tests never touch the real defaults, store or recovery spool.

## What is open

- **Speed pass (#47), measurement phase:** streaming capture retains opening audio while the engine prepares; DEBUG file-replay probes and the [latency report](research/2026-10-speed-pass.md) record cold/warm timings and variance. Rebased on #80’s tokenizer fix. Before/after regression gates pass 30/30 cells and 58/58 items; 1,277 app tests and 37 harness tests pass. Compute and prewarm controls are retained as measurements, with original runtime settings unchanged. Physical capture and insertion remain documented owner follow-ups.

- **Meeting notes step 1 (#68):** file-based speaker transcription and draft notes are implemented on its branch. Apple Speech run boundaries and punctuation have offline synthetic fixture coverage; the real meeting pipeline and Dutch UI still need a manual verification. Live capture remains gated on an owner real-call test.

- **Owner smoke test of 4.0.0** on a real microphone: the checklist in [`DEVELOPMENT.md`](DEVELOPMENT.md). The
  locally running copy was rebuilt and relaunched from the tag (standing rule 6).
- **4.1, planned** (tracking issue #49, `release:next` #41–#47): a silent-microphone warning, ranked microphones
  with fallback, a language suggestion, undo cleanup, learning names from corrections (opt-in, local), keeping
  recordings for 7 days (opt-in), and a latency pass. #48 is research only (a local meeting-notes mode). UI
  languages stay English + Dutch (owner, 2026-10-27).
  The UX round's Phase 1 report (#51: audit with screenshots, 11 clear fixes and 8 taste proposals) is
  [`research/2026-10-ux-round.md`](research/2026-10-ux-round.md); the owner picked, and implementation issues #62–#67 are filed.
- **#16 — public launch** (needs the owner): secrets/PII scan of the full git history and a decision on shipping
  `docs/archive/`, a LICENSE/README pass for a public audience, then Sparkle updates (EdDSA-signed appcast hosted
  on GitHub, signed by `release-local.sh`, "Check for Updates…" restored via `AppInfo.offersUpdateCheck`). The
  same change updates AGENTS.md and this file, which say the repo must stay private. CI stays paused unless the
  owner wants it back.
- **Trigger-based, not scheduled** ([`ROADMAP.md`](ROADMAP.md)): M43 per-term vocabulary sensitivity (when a real
  report asks), M59's Whisper vocabulary hints, the standing engine re-audition triggers. The MCP server,
  voice-driven actions and an automatic update check (blocked on #16) are parked or blocked there.

Two upstream items to keep an eye on:

- **The SDKs are pinned exactly** (FluidAudio 0.17.7, argmax-oss-swift 1.1.1, KeyboardShortcuts 3.1.0, in
  `project.yml` and `Tools/ValidationHarness/Package.swift`; `make lint` checks they agree). A bump means both
  files, `make validate`, and a deliberate baseline re-record. #805's `CandidateEvidence` API does not reopen M52
  by itself (see `ROADMAP.md`'s M59).
- **Whisper vocabulary hints stay disabled.** WhisperKit #514 shipped in 1.1.0 but
  `ValidationHarness whisper-prompt-matrix` still finds empty transcripts with word timestamps on and corrupted
  Dutch/German text with short term lists. Re-enabling is verification work, not a one-line revert.

Re-check both against the live upstream before acting. After any SDK bump or macOS update, run the owner smoke test in
[`DEVELOPMENT.md`](DEVELOPMENT.md) — nothing automated can drive a real microphone.

## GitHub Actions paused — read before pushing or tagging

Both workflows are **disabled** (`disabled_manually`, since 2026-07-17, low Actions minutes), so a push triggers
nothing: `make generate build test lint` is the **only** verification a push gets — run it every time. Releases go
through `NOTARY_PROFILE=echonode-notary make release-local VERSION=X.Y.Z` (`scripts/release-local.sh`), with the
`vX.Y.Z` tag already created and pushed and `MARKETING_VERSION` bumped in `project.yml` first. Re-enable only when
the owner says credits are back (`gh workflow enable CI` + `gh workflow enable Release`); never proactively.

## Standing rules

1. **Real user bug reports and feature requests jump the queue** ahead of any numbered milestone, always.
2. **Tag releases only on the owner's explicit in-session ask.** A plain "continue" carries the
   commit-verify-push expectation forward; tagging does not.
3. **Design forks get asked about before code is written**, even mid-flow. Guessing wrong costs real work.
4. **Research-first is the default** where a milestone says so — "research this" and "build it" are different asks.
5. **Verify against real behavior, not documentation**: real SDK interfaces, real model output, real API calls
   through `Tools/ValidationHarness` when the app's own UI path is blocked. A Settings UI is not a mechanism.
6. **After tagging a release, rebuild and relaunch the locally running EchoNode** so the owner tests current code.
7. **Every user-facing string ships with `en` + `nl` entries in the same commit**, and the Dutch must be
   native-register, not literal.
8. **Benchmarks decide claims; prove multilingual or prune.** No engine change or quality claim without numbers,
   no half-supported language. Dutch is a quiet engineering focus, not a marketing headline.

## Open gaps (carried forward — don't rediscover them as new)

- **Real-microphone verification has never happened** — no session on this machine has had a mic. Unverified end
  to end: voice lock's enroll → extract → match pipeline, both insertion-time-confidence UI states, the M47 engine
  changes, M25's streaming-race fixes, M26's silence priming, M24's spoken Code path, and whether German "dann" /
  French "enfin" double-trigger list formatting across sentences. A real pass is the owner's to run.
- **Whisper + saved vocabulary** is disabled: #372 / #514 fixed the empty transcript for plain decoding, but the
  prompt still empties short utterances with word timestamps on and corrupts Dutch/German text; don't restore
  `promptTokens` until `whisper-prompt-matrix` is clean (`ROADMAP.md`, M59).
- **Nemotron's per-word confidence is hardcoded to 1.0 upstream**, so the confidence highlighter and both
  insertion-time levels skip it by construction. An upstream patch is drafted but unsubmitted — a public action
  needs the owner's go-ahead.
- **AI polish's "never answer, just reword" guardrail is weaker for French and Spanish** than for English, German
  and Dutch (M48, small samples) — a probabilistic ceiling, not a bug to fix blind. M29's leaked-instruction
  ceiling is the same class: an adversarial standing instruction can override the language rule.
- **Shortcut-recorder Dutch placeholder truncation** is an unfixed `KeyboardShortcuts` limitation.
- **The owner's real defaults carry "Uncertain words: Highlight in History"** — the old `confidenceHighlightingEnabled` left over from M34 verification, migrated to the new picker; the documented default is Off. Harmless, and the owner can change it.
- **`archive/BETA-TESTING.md` is retired** (owner's call, M45). Revive only when real testers exist.

## Verify before starting

```bash
git log --oneline -10                            # linear conventional commits
gh repo view jmpijll/echonode --json isPrivate   # must be true
make generate build test lint                    # the only gate while Actions are paused
```

## Read in this order

1. [`AGENTS.md`](../AGENTS.md) — hard rules: commits, push-once-per-phase, never-commit list, TCC, localization.
2. [`CODEBASE-NOTES.md`](CODEBASE-NOTES.md) — implementation facts and gotchas; read before writing code.
3. [`ARCHITECTURE.md`](ARCHITECTURE.md) — pipeline layers, module map, directory layout.
4. [`ROADMAP.md`](ROADMAP.md) — what is open, parked, or deliberately out of scope. [`decisions/`](decisions/) —
   ADRs; 0002 (engines), 0003 (enhancement), 0006 (Command Mode) matter most.
5. [`DEVELOPMENT.md`](DEVELOPMENT.md) and [`SIGNING.md`](SIGNING.md) — setup, build, release signing.
6. Before touching a subsystem, its report in [`archive/reports/`](archive/reports/) — the load-bearing ones:
   [M44](archive/reports/M44-VALIDATION-REPORT.md) (vocabulary boosting, Nemotron, file transcription),
   [M46](archive/reports/M46-BENCH-REPORT.md) (engine/language numbers behind M47),
   [M48](archive/reports/M48-LANGUAGE-PARITY-REPORT.md) (de/fr/es cue tables),
   [M51](archive/reports/M51-VOICELOCK-REPORT.md) (voice lock),
   [M52](archive/reports/M52-AMBIENT-VOCAB-REPORT.md) (ambient vocabulary, and Whisper's `promptTokens` bug),
   [M53](archive/reports/M53-LIVE-INSERTION-REPORT.md) (live insertion). M47, M50, M54 and M56 are there too.
7. [`archive/HISTORY.md`](archive/HISTORY.md) — the full history; consult the relevant "Built in Mxx" section
   before modifying that milestone's code.

## Keep it current

Update **this file** (state, standing rules, open gaps) in the final commit of every work phase, and **rewrite,
don't append**: if it stops fitting in one read, that is a process bug — move the story to `archive/HISTORY.md` as
a short "Built in Mxx" section and leave a pointer. New code knowledge goes to `CODEBASE-NOTES.md`.

**Every release commit updates this file's "Where things stand" and "What is open" in the same commit.** The
`v3.1.0` release updated CHANGELOG, README, ROADMAP and `project.yml` but not this file — which is exactly how the
handoff ended up stale by one release.
