# Agent handoff

Read this first. It is the current state in one pass: what shipped, what is open, the rules that keep this repo
sane, and how to verify a change. History is not here — the append-only record is
[`archive/HISTORY.md`](archive/HISTORY.md) (every "Built in Mxx" section, plus the shipped roadmap M0–M61);
implementation facts and gotchas are in [`CODEBASE-NOTES.md`](CODEBASE-NOTES.md).

**Last updated:** 2026-10-30 (opt-in polish retention).

## Where things stand

- **Release:** `v4.1.0` is the latest published release (2026-10-28, notarized DMG on the GitHub release). The 4.1 work includes file-based Meeting Notes, opt-in
  seven-day recordings and correction learning, undo cleanup, language suggestions, ranked microphones with
  fallback and a no-sound warning, plus the six-pane Settings, onboarding, menu and accessible HUD improvements.
  PR #78 is integrated: live-text capture retains opening words during engine startup, and cancelled startup
  can be retried safely. The [speed-pass findings](research/2026-10-speed-pass.md) record cold/warm variance;
  the measured alternatives did not justify changing compute or session reuse. The subsequent
  [cold-start replay](research/2026-10-cold-start.md) found an idle polish delay: #91 prepares polish
  while speaking and preloads VAD after the selected engine at launch. Command Mode now uses the
  same recording-start pattern, with a fresh prepared session consumed once per command.
  The [polish hill climb](research/2026-10-polish-hill-climb.md) adds `Tools/PolishBench` and 105 multilingual
  fixtures. The [guarded copy-edit follow-up](research/2026-10-keep-my-words.md) makes Keep my words the default for unset categories and adds a safety check for all tones. Code stays Literal; saved tones, including Casual, are kept. Its final paired 405-item run kept all 12 literal requests, improved correction/grammar scores and reduced median polish latency by 24.1%. Orchestrator review accepted the two marginal speed/WER-interval misses following the owner's option-B decision. Generate/build/test/lint pass, with 1,318 tests in 144 suites.
- **FluidAudio 0.18.0 is verified and pinned** with `Diarizer` enabled. The SDK audit's full benchmark covered 448 items / 2,688 recognitions with zero errors and unchanged FluidAudio WER. The subsequent Nemotron changes and current gate coverage are described below. [SDK audit](research/2026-10-fluidaudio-0.18.0.md).
- **Next release:** #83's experimental Nemotron backend uses Unified 0.6B at 1.12 s, with real confidence and explicit-language advice. #87 keeps Auto live text and uses a confident early English, French or Spanish signal for an explicit final replay: FLEURS mean WER is 7.11% vs 8.00%, with no language worse, zero live rewrites and unchanged paired release latency. Extra decoding costs about 46% more total decode time in the corpus run; short/uncertain and vocabulary sessions keep Auto. Generate/build/test/lint pass, 1,326 tests in 145 suites. `make validate` passes 35/35 cells and 58/58 items (406 results, zero errors); the new Auto column adds only five clean baseline cells. The empty French case is explained; owner microphone/AX checks remain. [Integration](research/2026-10-nemotron-unified-integration.md), [Auto measurements](research/2026-10-nemotron-auto-lock.md).
- **Foundation Models idle work:** the owner chose opt-in retention, off by default, with one retained empty session at a 45-second target cadence, five seconds of timer tolerance and a 15-minute activity window. Pressure, Low Power Mode on battery, sleep, lock, disabled polish and unavailability release it; AC honors the opt-in even with Low Power Mode on. The candidate skips a duplicate recording hint for ten seconds after an idle hint, defers new idle hints around recording start and releases both preparation references at demand. Fresh generation sessions and all stops remain. [The phase sweep](research/2026-10-polish-keep-warm.md#phase-sweep-after-orchestrator-review) has n=3 at each offset after three background-only hints: five-second demand was 1.65 s; later-offset medians were 2.28–2.47 s, while two seconds had an early slow tail. Repeated wired rises were about 1.55 GiB, returning near baseline after 8.3 s at the median. These are memory proxies, not a service-completion signal. Generate/build/test/lint pass, 1,370 tests in 150 suites. Matched n=3 on/off work is incomplete. The guard-only candidate still regressed at five/ten minutes despite zero recording hints; dropping the idle session at demand did not improve its first two cells. The worker unnecessarily stopped the last ten-minute interval after an AC Low Power Mode change. Both AC states are valid; future on/off pairs match their recorded state. Fourteen opportunistic starts all aborted, thirteen at warning pressure during startup model work and one on load, before any idle response completed. The wrapper now starts only after ten minutes of HID idle plus five minutes of normal pressure/load below 3, aborts when the owner returns, and backs off thirty minutes after pressure. It stops at 08:00 CET on 31 October or twelve further aborts, then publishes whatever completed. The owner's concurrent work/settings remain untouched. PR #93 stays draft pending repeated validation. The worker changed no system power setting. Current evidence does not justify shipping this setting. No speech engine or SDK changes.
- **Shipped arcs:** M0–M39, M44–M57, M58/M60/M61 and the v4.0.0 cleanup are done. M40–M42 were research-only; M43
  is deferred; M50, M52, M53 and M56 were parked or deferred rather than built; M59 is trigger-based (below).
- **Product:** a fully local macOS menu-bar dictation app (`LSUIElement`, Swift 6 / SwiftUI, macOS 26+). Hotkey →
  speech → VAD-trimmed audio → one of five engines (Parakeet Ultra default for new installs, Parakeet, Whisper,
  Apple Speech, Nemotron behind "Show experimental Speech Engines") → language-aware cleanup → optional Foundation Models polish → AX insertion
  with a paste fallback → searchable SwiftData history. Settings is six panes (General, Dictation, Cleanup, Words,
  Apps, Library) and the menu is short, with the rarely used actions under More. The wider surface (Command Mode,
  Transforms, Casing, overrides, file transcription, Insights, uncertain words, voice lock, translation) is described in the README.
- **Repo:** `jmpijll/echonode` — **must stay private** until #16, linear conventional commits on `main`, tags
  through `v4.1.0`.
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

- **Releases:** never tag, run `make release-local`, notarize or publish without the owner's explicit go.
- **Polish guard limits:** Keep my words is now the default for unset prose categories. The final candidate measured WER +0.48 points against rules with a +0.03 to +1.01 paired interval, and 14/15 grammar cases. The guard also rejected five legitimate copy-edits in the 405-item run, so it remains a heuristic rather than a semantic guarantee. See the [follow-up and full manual review](research/2026-10-keep-my-words.md). Further model runs must hold `/tmp/echonode-heavy-bench.lock` per series, release it promptly, honor the other worker's `/tmp/echonode-heavy-bench.next` reservation and alternate one series each. Still start below one-minute load 3.0; the [tool instructions](../Tools/PolishBench/README.md) show the wrapper.
- **Cold-model limits:** “Keep AI polish ready” remains off by default and PR #93 stays draft. It targets 45-second idle refreshes within 15 minutes of dictation; Low Power Mode blocks it only on battery. The phase sweep found a brief fast window and an early slow tail, without a deterministic reload penalty. The candidate avoids duplicate recording-start hints for ten seconds, while the framework still owns any already-issued work. Matched n=3 results are required before a merge recommendation: the exploratory controls/candidates are still n=1. The completed candidate cells did not establish a gain. Both Low Power Mode states are accepted on AC and matched within pairs; only battery invalidates a series for power-source reasons. The wrapper seeks n≥3 matched pairs only while the owner is away, with a thirty-minute pressure backoff. Collection ends at 08:00 CET on 31 October or twelve additional aborts; partial work and all attempt outcomes must then be published. Loading polish itself routinely tipped this 16 GB Mac into warning pressure under the normal workload, where retention pauses by design. Do not merge on the current evidence. [The research addendum](research/2026-10-polish-keep-warm.md) preserves the earlier mixed n=1 table, phase medians/ranges, memory timelines and censored attempts. The owner explicitly rejected a polish deadline/fallback. Command Mode's physical recording/insertion check remains owner-run.
- **Owner-run checks:** physical microphone-start timing and external-app AX/paste insertion timing using
  the steps in [`DEVELOPMENT.md`](DEVELOPMENT.md) from #78; a real meeting recording end-to-end through
  Meeting Notes, including the Dutch window; a live VoiceOver pass on the HUD; and the ⓘ popovers with
  keyboard and VoiceOver. Microphone ranking/fallback and no-sound behavior still need real hardware checks.
- **#16, public launch:** scan the full history for secrets and personal information, including the old
  owner-name mention in #57's history and a dictionary example string. Decide whether to ship `docs/archive/`,
  review LICENSE/README for a public audience, then add Sparkle updates and revisit the private-repo rule.
- **Paused GitHub Actions:** both workflows stay disabled. Re-enable only on the owner's say-so; local
  verification is the only gate until then. See the paused-workflow instructions below.
- **Model watch** ([`ROADMAP.md`](ROADMAP.md)): #83/#87's Nemotron Unified replacement and Auto final replay are implemented for the next release. Explicit FLEURS mean WER is 6.86%; Auto improves from 8.00% to 7.11% while keeping live text stable. Selecting a language remains recommended for short/uncertain openings and the empty French clip. Extra decoder work and mixed-language sessions remain limitations; owner-run microphone/AX smoke is still open. [Auto checks](research/2026-10-nemotron-auto-lock.md). Nemotron 3.5 Transcribe remains rejected. New candidates audition in `Tools/ModelWatch`.
- **Trigger-based, not scheduled** ([`ROADMAP.md`](ROADMAP.md)): M43 per-term vocabulary sensitivity (when a real
  report asks), M59's Whisper vocabulary hints, the standing engine re-audition triggers. The MCP server,
  voice-driven actions and an automatic update check (blocked on #16) are parked or blocked there.

Two upstream items to keep an eye on:

- **The SDKs are pinned exactly** (FluidAudio 0.18.0, argmax-oss-swift 1.1.1, KeyboardShortcuts 3.1.0, in
  `project.yml` and `Tools/ValidationHarness/Package.swift`; `make lint` checks they agree). A bump means both
  files, `make validate`, and a deliberate baseline review, re-recording only when measured cells change.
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
