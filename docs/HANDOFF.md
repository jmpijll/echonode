# Agent handoff

Read this first. It is the current state in one pass: what shipped, what is open, the rules that keep this repo
sane, and how to verify a change. History is not here — the append-only record is
[`archive/HISTORY.md`](archive/HISTORY.md) (every "Built in Mxx" section, plus the shipped roadmap M0–M61);
implementation facts and gotchas are in [`CODEBASE-NOTES.md`](CODEBASE-NOTES.md).

**Last updated:** 2026-10-25.

## Where things stand

- **Latest release:** `v3.1.0` (2026-07-30) — M58, M60 and M61, the backlog seeded by the 2026-07-30 full
  codebase audit ([`archive/AUDIT-2026-07-30.md`](archive/AUDIT-2026-07-30.md)): excellent health, zero
  correctness bugs, findings quality/efficiency/staleness-level. 437 tests green at the tag.
- **Shipped arcs:** M0–M39, M44–M57 and M58/M60/M61 are done and tagged. M40–M42 were research-only; M43 is
  deferred; M50, M52, M53 and M56 were parked or deferred rather than built; M59 is trigger-based (below).
- **Product:** a fully local macOS menu-bar dictation app (`LSUIElement`, Swift 6 / SwiftUI, macOS 26+). Hotkey →
  speech → VAD-trimmed audio → one of five engines (Parakeet Ultra default for new installs, Parakeet, Whisper, Apple Speech, Nemotron
  behind Advanced) → language-aware cleanup → optional Foundation Models polish → AX insertion with a paste fallback
  → searchable SwiftData history. The wider surface (Command Mode, Transforms, Casing, overrides, file
  transcription, Insights, the Advanced features) is described in the README.
- **Repo:** `jmpijll/echonode` — **must stay private**, linear conventional commits on `main`, tags through `v3.1.0`.
- **Environment (the owner's machine):** Apple M4, 16 GB RAM, macOS 27.0.1, Xcode 27.2, `gh` as `jmpijll`.
  Homebrew: `xcodegen`, `swiftlint`, `swiftformat`, `create-dmg`, `librsvg`, `actionlint`. This is the owner's
  real, shared testing environment, not a disposable sandbox — never run destructive resets (`defaults delete`,
  store deletions) against real app state without asking first.
- **Signing:** local builds sign with the real Developer ID certificate (ADR 0008), so TCC grants survive
  rebuilds. Never handle signing or notarization credentials directly, not even through a tool.
- **Toolchain:** Xcode 27.2 / the macOS 27 SDK broke the test build on its stricter default-actor inference
  (`TranscriptionEngine` was inferred `@MainActor` from the test module, so the actor engines could not conform).
  Issue #1 fixed it on 2026-10-25 — `make test` compiles and runs on this toolchain again, so a red test build is
  now news, not the known baseline.

## What is open

A **cleanup release is in progress**, planned and tracked entirely in GitHub issues labelled `release:next`
(#1–#14; #1, the Xcode 27.2 test build, landed 2026-10-25): docs, insertion safety, streaming correctness,
dependency bumps, efficiency, memory, an engine audition, first-run UX, settings IA, dead-code cleanup, release
prep. Read the issues, not a prose plan — they are the plan of record, and each states its own done-when.

Two upstream items to keep an eye on:

- **The SDKs are pinned exactly** (FluidAudio 0.17.7, argmax-oss-swift 1.1.1, KeyboardShortcuts 3.1.0, in
  `project.yml` and `Tools/ValidationHarness/Package.swift`; `make lint` checks they agree). A bump means both
  files, `make validate`, and a deliberate baseline re-record (last done 2026-10-25 on these versions; `make validate`
  passes against it). #805's `CandidateEvidence` API does not reopen M52
  by itself (see `ROADMAP.md`'s M59).
- **Whisper vocabulary hints stay disabled.** WhisperKit #514 shipped in 1.1.0 but
  `ValidationHarness whisper-prompt-matrix` still finds empty transcripts with word timestamps on and corrupted
  Dutch/German text with short term lists. Re-enabling is verification work, not a one-line revert.

Re-check both against the live upstream before acting. After any SDK bump or macOS update, run the owner smoke test in
[`DEVELOPMENT.md`](DEVELOPMENT.md) — nothing automated can drive a real microphone. M43 (per-term vocabulary sensitivity) stays deferred until a real user report asks.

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
