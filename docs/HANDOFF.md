# Agent handoff

Read this first. It is the current state in one pass: what shipped, what is open, the rules that keep this repo
sane, and how to verify a change. History is not here — the append-only record is
[`archive/HISTORY.md`](archive/HISTORY.md) (every "Built in Mxx" section, plus the shipped roadmap M0–M61);
implementation facts and gotchas are in [`CODEBASE-NOTES.md`](CODEBASE-NOTES.md).

**Last updated:** 2026-12-14 (4.3.1).

## Where things stand

- **Release:** 4.3.1 updates FluidAudio and repairs custom vocabulary metadata and brief Unified dictations. The repo is private.
- **Unreleased (#109, in review):** Clear All deletes kept recordings off the main actor, and uncertain-word highlighting indexes the transcript instead of rescanning it per token (208 ms → 4.7 ms on a 35k-character, 4,000-token transcript) and caches the decoded timings and rendering per row. What is highlighted is unchanged.
- **Verification:** 1,407 app tests passed. All seven recognition paths completed 448 clips each. The release gate passed all 35 engine/language combinations and all 58 required recordings against the existing baseline. See the [December measurements](research/2026-12-model-watch.md).
- **4.2.0:** long dictations retain earlier sentences and long run-on openings around spoken self-corrections. AI polish checks sentence coverage and context size, with independent recovery groups and rule-cleanup fallback for unsafe results. Keep my words is the default for unset prose categories, saved tones are preserved, and Code stays Literal. The safety check applies to every tone. See the [long-dictation investigation](research/2026-11-long-dictation-polish.md) and [guarded copy-edit measurements](research/2026-10-keep-my-words.md).
- **4.3.0 responsiveness:** Ultra/Keep my words prepares guarded sentence groups from whole-prefix recognition while recording. Release keeps the active prediction and reuses ASR only for byte-identical final audio; otherwise it decodes the complete clip. Exact words, instructions and field context control polish reuse, with group and document coverage checks. Context/security/readback use 100 ms budgets; capability checks and setters each get two seconds. Uncertain writes are verified at the original selection or copied with a HUD notice, never automatically pasted or submitted. Command selection and target-focus reads retain platform defaults. The [full release-path investigation](research/2026-11-stop-to-text-latency.md) records before/after stages and physical-test limits. Recording-start polish prewarming, launch VAD preload and Command Mode warm-up remain; speculative prewarming skips pressure. Idle timers and launch/wake model preparation remain rejected. Apple Foundation Models remains the default after the [local-model comparison](research/2026-11-local-llm-polish.md); see the [idle report](research/2026-10-polish-keep-warm.md) before adding timers.
- **Speech engines:** the app uses FluidAudio 0.18.7 with `Diarizer`. Custom vocabulary verifies and repairs the small 110M metadata files on preparation. A healthy cache loads offline. Experimental Nemotron uses Unified 0.6B across 25 European languages at 1.12 s streaming latency, with real confidence scores. Auto keeps live text stable and can replay confident English, French or Spanish openings for the final transcript. Mean FLEURS WER is 6.86% with explicit languages and 7.11% with Auto, down from 8.00% for unassisted Auto. Short/uncertain openings and vocabulary sessions keep Auto. See the [integration](research/2026-10-nemotron-unified-integration.md), [Auto measurements](research/2026-10-nemotron-auto-lock.md) and [SDK audit](research/2026-10-fluidaudio-0.18.0.md).
- **Product:** fully local macOS menu-bar dictation (`LSUIElement`, Swift 6 / SwiftUI, macOS 26+), with five engines, language-aware cleanup, optional Foundation Models polish, AX insertion with paste fallback and searchable SwiftData history. Parakeet Ultra is the default for new installs; Nemotron is experimental. Settings has six panes. Meeting Notes, optional seven-day recordings and correction learning, undo cleanup, language suggestions and ranked microphones shipped in 4.1.0. [`FEATURES.md`](FEATURES.md) describes the full surface.
- **Shipped arcs:** M0–M39, M44–M57, M58/M60/M61 and the v4.0.0 cleanup are done. M40–M42 were research-only; M43 is deferred; M50, M52, M53 and M56 were parked or deferred; M59 is trigger-based.
- **Repo:** `jmpijll/echonode` must stay private until the owner flips it (#16); the preparation PR (README, docs, templates, history audit) merged as #98. Pre-public cleanup (2026-11-09, owner's call): GitHub Releases before 4.2.0 were deleted (all 54 tags kept; CHANGELOG is the version record), one-off spike tools and the July review/audit/beta docs were removed (still at tag `v4.2.0`), and competitor-rating passages were cut from `archive/RESEARCH.md`. Conventional commits on `main`; tags through `v4.3.1`. EchoNode commits use the GitHub noreply address (local git config); the owner declined rewriting older history. GitHub Actions remain paused; local gates are required before pushing.
- **Environment:** Apple M4, 16 GB RAM, macOS 27.2.1, Xcode 27.2, `gh` as `jmpijll`. Homebrew has `xcodegen`, `swiftlint`, `swiftformat`, `create-dmg`, `librsvg` and `actionlint`. This is the owner's shared machine. Never reset real defaults, stores or recovery state without asking.
- **Whisper tokenizer:** downloaded with its model under `EchoNode/Models/whisper-tokenizer`. Migration recovers complete staged/backup sets and copies only materialized legacy files, leaving Documents untouched. Fetch failures remain download failures; cancellation stays cancellation. The harness uses the same layout without migration and supports `ECHONODE_VALIDATION_MODELS_DIRECTORY` and `whisper-offline --cpu-only` for isolated storage checks.
- **Signing and tests:** local builds use the existing Developer ID configuration (ADR 0008). Never handle signing or notarization credentials directly. Hosted tests disable app startup (`AppInfo.isHostedByTests`) and must use fakes or in-memory stores, never real defaults, SwiftData or recovery state.

## What is open

- **Model watch:** [Issue #104](https://github.com/jmpijll/echonode/issues/104) tracks native offline dictation with full Cohere Transcribe 2 on its supported languages. See the [December measurements](research/2026-12-model-watch.md) for native integration requirements and other candidate decisions.

- **Owner check after 4.3.0:** confirm release-to-visible-text on the owner's long Dutch/English microphone dictation, actual target field and memory-warning conditions. The corrected file-fed replay reaches the warm 45 s target, but the original ~20 s report is not reproduced. Physical stop/unmute, event queuing and external application paint cannot be certified by an in-memory delivery probe. The selected Ultra graph decoded 45 s Dutch in 0.398 s after 20 min idle under sampled normal pressure; forced eviction/pressure was not tested. See the [wait inventory and remaining limits](research/2026-11-stop-to-text-latency.md).

- **Public launch preparation (#16):** merged as #98 (`docs/public-launch-readiness`): README rewritten to the owner's house format (feature list, FAQ, privacy detail, milestone table and credits moved to `docs/` and `THIRD_PARTY.md`), screenshots retaken, CONTRIBUTING/PR/issue templates, and a history audit whose findings are in the PR body. Visibility, history rewriting, tagging and the repo description/topics stay the owner's calls.
- **Owner-run checks:** physical microphone-start and external-app AX/paste insertion timing from #78 and Command Mode; Nemotron microphone/AX smoke; a real recording through Meeting Notes, including the Dutch window; VoiceOver on the HUD; keyboard and VoiceOver on ⓘ popovers; microphone ranking/fallback and no-sound behavior on real hardware. See [`DEVELOPMENT.md`](DEVELOPMENT.md).
- **Polish limits:** the safety check is heuristic and can reject legitimate copy-edits. The original owner's long dictation and other Mac were unavailable, so the November fix reproduces the failure mechanism rather than replaying that exact report. Conservative fallbacks remain necessary. Further model runs must hold `/tmp/echonode-heavy-bench.lock`, release it promptly, honor `/tmp/echonode-heavy-bench.next`, alternate one series each and start below one-minute load 3.0. See the [tool instructions](../Tools/PolishBench/README.md).
- **Cold-model limits:** five-minute-idle polish still took 4.63 s in #91's replay. An opt-in keep-warm setting (#93) was rejected after slower paired idle responses and warning memory pressure. The owner declined a polish deadline. Consult the [idle report](research/2026-10-polish-keep-warm.md) before adding timers.
- **Nemotron limits:** explicit language remains recommended for short/uncertain openings and the empty French clip. Auto final replay adds decoding work; mixed-language sessions remain a limitation. Nemotron 3.5 Transcribe stays rejected. New candidates audition in isolated `Tools/ModelWatch` packages.
- **#16, flipping public:** owner decisions in the preparation PR (history email, `docs/archive/`, dictionary example, Actions secrets, private vulnerability reporting), then the flip itself, which also means rewriting AGENTS.md's "must stay private" rule and this file in the same change. Sparkle updates follow the flip; "Check for Updates…" stays hidden until then.
- **Paused GitHub Actions:** both workflows stay disabled until the owner's say-so. Local verification is the only gate; see the instructions below.
- **Trigger-based or parked work:** M43 per-term vocabulary sensitivity, M59 Whisper vocabulary hints and engine re-auditions wait for their documented triggers. The MCP server, voice-driven actions and automatic update check remain parked or blocked in [`ROADMAP.md`](ROADMAP.md).

Two upstream items to keep an eye on:

- **The SDKs are pinned exactly** (FluidAudio 0.18.7, argmax-oss-swift 1.1.1, KeyboardShortcuts 3.1.0, in
  `project.yml`, `Tools/ValidationHarness/Package.swift` and `Tools/ModelWatch/Package.swift`; `make lint` checks the app/harness agreement). A bump means updating all
  affected files, `make validate`, and a deliberate baseline review, re-recording only when measured cells change.
  #805's `CandidateEvidence` API does not reopen M52 by itself (see `ROADMAP.md`'s M59).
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
- **Nemotron Unified supplies real token confidences.** The existing 0.7 uncertainty threshold is inherited, not calibrated anew for this model. Auto final replay improves mean FLEURS WER to 7.11%, but the empty French clip has no partial-text evidence to lock from, and the UI still recommends selecting a language for short/uncertain cases. No recent-language prior ships. See the Auto report before treating it as equivalent to an explicit prompt.
- **AI polish's "never answer, just reword" guardrail is weaker for French and Spanish** than for English, German
  and Dutch (M48, small samples) — a probabilistic ceiling, not a bug to fix blind. M29's leaked-instruction
  ceiling is the same class: an adversarial standing instruction can override the language rule.
- **Shortcut-recorder Dutch placeholder truncation** is an unfixed `KeyboardShortcuts` limitation.
- **The owner's real defaults carry "Uncertain words: Highlight in History"** — the old `confidenceHighlightingEnabled` left over from M34 verification, migrated to the new picker; the documented default is Off. Harmless, and the owner can change it.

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
