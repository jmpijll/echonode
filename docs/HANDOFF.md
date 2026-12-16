# Agent handoff

Read this first. It is the current state in one pass: what shipped, what is open, the rules that keep this repo
sane, and how to verify a change. History is not here — the append-only record is
[`archive/HISTORY.md`](archive/HISTORY.md) (every "Built in Mxx" section, plus the shipped roadmap M0–M61);
implementation facts and gotchas are in [`CODEBASE-NOTES.md`](CODEBASE-NOTES.md).

**Last updated:** 2026-12-14 (4.4.0).

## Where things stand

- **Release:** `v4.4.0` ships 13 post-`4.3.1` quality, resilience, and UX PRs (#111–#116, #122–#126, #129–#130) plus final Reduce Motion / accessibility polish, lifting all six independent audit axes to ≥ 9.0/10 (9.02 average). The repo is private.
- **Verification:** 1,653 app tests across 175 suites pass (including full `Localizable.xcstrings` catalog/source/format-specifier integrity across 489 keys and bidirectional recursive Settings search-anchor coverage), 51 `ValidationHarness` tests pass (22 gate + 29 core), `make validate` passed all 35/35 clean engine × language cells and 58/58 items, `PolishBench --self-test` passes, `make lint` reports 0 SwiftLint violations across 451 files and 0 SwiftFormat issues, and Debug + Release app and Release harness builds succeed. An opt-in `make coverage` target (`scripts/check_coverage.py`) reports per-layer `Core/`/`App/`/`UI/` coverage via `xccov`.
- **4.4.0 highlights:**
  - **Concurrency, durability & recovery:** `ModelManager` operations serialize with retiring-preparation fences, partial-delete disk truth, and Whisper tokenizer parity; `AudioFileDecoder` enforces true-EOF, fixed codec padding, and safe duration/byte pre-allocation budgets; `AudioTapProcessor` drains active callbacks through publication before flushing the resampler; History deletion commits SwiftData before removing audio with rollback + reconciliation and alerts on Clear All/delete/save failure; launch recovery claims per-session `recovery-<UUID>.raw` spools synchronously before hotkeys and reads PCM lazily off `@MainActor` with `O_NOFOLLOW | O_NONBLOCK`, `recoveryID` deduplication, a 3-attempt hardened `.meta.json` quarantine budget (`QuarantinedRecovery/`), volatile storage isolation, and a Menu Bar discard action; `AppLifecycleTasks` owns joinable launch tasks.
  - **Command Mode, Meeting Notes, Settings & HUD:** typed `CommandModelResult` + localized Command Mode failure messages; run-scoped serialized Meeting Notes exports with truthful save warnings and VoiceOver labels; `HUDDragGate` strict held-button drag persistence, session-keyed waveform history, and clean post-Transform dismiss; single-flight non-blocking `InstalledApplicationDirectory` and async `AppIconCache` (`Core/Apps/`) + async `HistoryInsights.loadDisplayNames` (no cooperative-pool semaphore waits); immutable `CrossLanguagePreparationAttempt` identity; Settings `"Languages you speak"` editor; Meeting Notes excluded from dictation Insights/Coach; event-tap release-only recovery; streaming error propagation; `release-local.sh` `xcodegen dump` version/tag/clean-tree checks + `hdiutil verify`/`codesign`/version verification + artifact-preserving `EXIT` trap.
- **4.3.0 responsiveness & 4.2.0 polish:** Ultra/Keep my words prepares guarded sentence groups from whole-prefix recognition while recording, reusing ASR only for byte-identical final audio. Context/security/readback use 100 ms budgets; uncertain writes verify at original selection or copy with HUD notice. Apple Foundation Models remains default; idle timers and launch/wake model preloads remain rejected. See [2026-11-stop-to-text-latency.md](research/2026-11-stop-to-text-latency.md), [2026-11-long-dictation-polish.md](research/2026-11-long-dictation-polish.md), and [2026-10-polish-keep-warm.md](research/2026-10-polish-keep-warm.md).
- **Speech engines:** FluidAudio 0.18.7 (`Diarizer` trait), argmax-oss-swift 1.1.1, KeyboardShortcuts 3.1.0. Parakeet Ultra is default; Nemotron Unified 0.6B (experimental, 25 languages, 6.86% explicit / 7.11% Auto mean FLEURS WER) has real token confidences. Whisper tokenizer lives under `EchoNode/Models/whisper-tokenizer` (shared by harness). See [2026-12-model-watch.md](research/2026-12-model-watch.md).
- **Product:** fully local macOS menu-bar dictation (`LSUIElement`, Swift 6 / SwiftUI, macOS 26+), five engines, language-aware cleanup, optional Foundation Models polish, AX insertion with paste fallback, searchable SwiftData history, six Settings panes, Meeting Notes, optional 7-day recordings, correction learning, undo cleanup, language suggestions, and ranked microphones. See [`FEATURES.md`](FEATURES.md).
- **Unreleased distribution:** the app target builds for Apple silicon in Debug and Release. Settings → General → About → Acknowledgements displays package licenses and credits for speech models and the Whisper tokenizer. The notices check in `make lint` reads the generated app lockfile and verifies exact versions and license text.
- **Repo & environment:** `jmpijll/echonode` stays private until the owner flips it (#16). Conventional commits on `main`; tags through `v4.4.0`. GitHub Actions remain paused (`disabled_manually`); local gates are the only verification. Machine: Apple M4, 16 GB RAM, macOS 27.2.1, Xcode 27.2. Local builds sign with Developer ID (ADR 0008); hosted tests disable startup (`AppInfo.isHostedByTests`) and never touch real defaults, SwiftData, or recovery spools.

## What is open

- **Model watch (#104 — Conditional Go, experimental only):** [Issue #104](https://github.com/jmpijll/echonode/issues/104) completed its isolated XcodeGen Release packaging smoke and paired offline M4 evaluation of full Cohere Transcribe 2 6-bit on `mlx-audio-swift 0.2.2` ([evaluation report](research/2026-12-cohere-transcribe-eval.md)). **Verdict:** Parakeet Ultra stays default (live partials, 4–6× faster, 7× smaller, 25 languages); Cohere 2 6-bit is viable as an opt-in experimental engine (4.72% vs. 7.33% paired WER, 2.14 GiB flat footprint, 26× realtime, clean Release `.app` metallib packaging) once four conditions are met: explicit `xcodebuild` `MTL_MATH_MODE=SAFE` / `MTL_MATH_FP32_FUNCTIONS=PRECISE` flags + release metallib check, post-download warm-up for the 3.5–4.2 s Metal pipeline compile, strict 9-language gating using only the throwing `generate` overload, and 2.10 GB download / footprint disclosure + owner spontaneous-speech check.
- **Public launch preparation (#16):** preparation PR merged as #98 (`docs/public-launch-readiness`). Visibility flip, history decisions, repo description/topics, and Sparkle updates ("Check for Updates…" stays hidden until public) wait on the owner.
- **Owner-run hardware checks:** real microphone capture/insertion timing, Command Mode, Nemotron mic/AX smoke, Meeting Notes end-to-end (including Dutch window), VoiceOver on HUD and ⓘ popovers, microphone ranking/fallback, and long Dutch/English release-to-visible-text under memory pressure. See [`DEVELOPMENT.md`](DEVELOPMENT.md).
- **Polish & cold-model limits:** AI polish safety check is heuristic with conservative rule-cleanup fallback; 5-min idle cold polish remains ~4.6 s (keep-warm timers remain rejected). Heavy model runs must hold `/tmp/echonode-heavy-bench.lock`, honor `/tmp/echonode-heavy-bench.next`, and start below 1-min load 3.0 (`Tools/PolishBench/README.md`).
- **Trigger-based or parked work:** M43 per-term vocabulary sensitivity, M59 Whisper vocabulary hints (WhisperKit `promptTokens` still breaks short utterances with word timestamps and Dutch/German text — verify via `ValidationHarness whisper-prompt-matrix` before touching), MCP server, voice-driven actions, and automatic updates remain parked/blocked in [`ROADMAP.md`](ROADMAP.md).
- **SDK pins:** FluidAudio `0.18.7` (`Diarizer`), argmax-oss-swift `1.1.1`, KeyboardShortcuts `3.1.0` are pinned in `project.yml`, `Tools/ValidationHarness/Package.swift`, and `Tools/ModelWatch/Package.swift` (checked by `make lint`).

## GitHub Actions paused — read before pushing or tagging

Both workflows are **disabled** (`disabled_manually`, since 2026-07-17, low Actions minutes), so a push triggers nothing: `make generate build test lint` is the **only** verification a push gets — run it every time. Releases go through `NOTARY_PROFILE=echonode-notary make release-local VERSION=X.Y.Z` (`scripts/release-local.sh`), with the `vX.Y.Z` tag already pushed and `MARKETING_VERSION` bumped in `project.yml` first. Re-enable only when the owner says credits are back (`gh workflow enable CI` + `gh workflow enable Release`); never proactively.

## Standing rules

1. **Real user bug reports and feature requests jump the queue** ahead of any numbered milestone, always.
2. **Tag releases only on the owner's explicit in-session ask.**
3. **Design forks get asked about before code is written**, even mid-flow.
4. **Research-first is the default** where a milestone says so.
5. **Verify against real behavior, not documentation**: real SDK interfaces, real model output, real API calls through `Tools/ValidationHarness`.
6. **After tagging a release, rebuild and relaunch the locally running EchoNode** so the owner tests current code.
7. **Every user-facing string ships with `en` + natural `nl` entries in the same commit** (enforced by `LocalizationIntegrityTests`).
8. **Benchmarks decide claims; prove multilingual or prune.**

## Open gaps (carried forward — don't rediscover them as new)

- **Real-microphone verification has never happened** — no session on this machine has had a mic; a real pass is the owner's to run.
- **Whisper + saved vocabulary** stays disabled until `whisper-prompt-matrix` is clean (`ROADMAP.md`, M59).
- **Nemotron Unified** inherits the 0.7 uncertainty threshold; Auto has no recent-language prior and recommends explicit language for short/uncertain openings.
- **AI polish's "never answer, just reword" guardrail** is weaker for French and Spanish than for English, German, and Dutch (probabilistic ceiling).
- **Shortcut-recorder Dutch placeholder truncation** is an unfixed `KeyboardShortcuts` limitation.
- **Owner's real defaults** carry migrated "Uncertain words: Highlight in History" (documented default is Off; harmless).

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
4. [`ROADMAP.md`](ROADMAP.md) & [`decisions/`](decisions/) — open/parked work and ADRs (0002, 0003, 0006).
5. [`DEVELOPMENT.md`](DEVELOPMENT.md) & [`SIGNING.md`](SIGNING.md) — setup, build, coverage, release signing.
6. [`archive/reports/`](archive/reports/) & [`archive/HISTORY.md`](archive/HISTORY.md) — milestone reports and history.

## Keep it current

Update **this file** (state, standing rules, open gaps) in the final commit of every work phase, and **rewrite, don't append**. Every release commit updates "Where things stand" and "What is open" in the same commit.
