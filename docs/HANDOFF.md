# Agent handoff

Read this first. It is the current state in one pass: what shipped, what is open, the rules that keep this repo
sane, and how to verify a change. History is not here — the append-only record is
[`archive/HISTORY.md`](archive/HISTORY.md) (every "Built in Mxx" section, plus the shipped roadmap M0–M61);
implementation facts and gotchas are in [`CODEBASE-NOTES.md`](CODEBASE-NOTES.md).

**Last updated:** 2026-12-16 (4.4.1 is the latest release).

## Where things stand

- **Release:** `v4.4.1` (2026-12-16) is the latest, the first release of the public repository. It adds Settings → General → About → Acknowledgements, builds for Apple silicon only, renames voice lock to "Check my voice before inserting", deletes set-aside recovery audio after seven days, and aligns the privacy docs with what the app does. `v4.4.0` (2026-12-14) stays on GitHub Releases as the rollback. The [CHANGELOG](../CHANGELOG.md) has the details.
- **Repository:** `jmpijll/echonode` is public. Commits are linear and conventional on `main`; tags run through `v4.4.1`. CI (`.github/workflows/ci.yml`) runs on every pull request and every push to `main`. The Release workflow (`.github/workflows/release.yml`) runs on `vX.Y.Z` tags. Both run on GitHub's `xcode-27` image (macOS 27, Xcode 27.2), matching local release builds. CI has been green on `main` since 2026-12-16. The Release workflow has not published a tag since it was re-enabled, so check the first tag-built DMG before announcing it. Both release paths package the DMG with `scripts/make-dmg.sh` (plain `hdiutil`, no Finder scripting).
- **Product:** a fully local macOS menu-bar dictation app (`LSUIElement`, Swift 6 / SwiftUI, macOS 26+). Five speech engines, language-aware cleanup, optional Apple Foundation Models polish, Accessibility insertion with a paste fallback, searchable History, six Settings panes, Meeting Notes, optional 7-day recordings, correction learning, undo cleanup, language suggestions and ranked microphones. See [`FEATURES.md`](FEATURES.md).
- **Speech engines:** Parakeet Ultra is the default. Nemotron Unified 0.6B is experimental (25 languages, with real token confidences). Pinned SDKs: FluidAudio 0.18.8 (`Diarizer` trait), argmax-oss-swift 1.2.0, KeyboardShortcuts 3.1.0. The Whisper tokenizer is stored with the models, in `~/Library/Application Support/EchoNode/Models/whisper-tokenizer`, and the validation harness uses the same location. See [2026-12-model-watch.md](research/2026-12-model-watch.md).
- **Latency design:** Ultra and "Keep my words" prepare guarded sentence groups while you record and reuse the recognition only for byte-identical final audio. Idle timers and launch or wake model preloads were tried and rejected. See [2026-11-stop-to-text-latency.md](research/2026-11-stop-to-text-latency.md), [2026-11-long-dictation-polish.md](research/2026-11-long-dictation-polish.md) and [2026-10-polish-keep-warm.md](research/2026-10-polish-keep-warm.md).
- **Updates:** one Sparkle updater (`Core/Updates`), started from `AppDependencies.startServices()`, never in tests, and never in a Debug build without `-EchoNodeStartUpdater`. It defers scheduled checks, the consent prompt and the install relaunch while the app is busy. Versions up to 4.4.1 have no updater. `CFBundleVersion` is the marketing version. Both release paths sign Sparkle's helpers, generate and verify a signed `appcast.xml` and publish through a draft release (`scripts/sparkle-tools.sh`, `sign-sparkle.sh`, `make-appcast.sh`, `verify-appcast.swift`, `publish-release.sh`; [`SIGNING.md`](SIGNING.md)). None of it has run against real GitHub or Apple yet.
- **Distribution:** the app target builds for Apple silicon in Debug and Release. `EchoNode/Resources/ThirdPartyNotices.txt` backs the Acknowledgements sheet. `make lint` includes a notices check that reads the generated app lockfile and verifies exact versions, license labels, sources, license text and the model credits.
- **Signing:** local builds sign with Developer ID (ADR 0008). Hosted tests disable app startup (`AppInfo.isHostedByTests`) and never touch real defaults, SwiftData or recovery spools.

## What is open

- **In-app updates (#16):** the app side ([ADR 0009](decisions/0009-sparkle-in-app-updates.md)) and the release tooling are in, and both release paths use the same scripts. What is left needs the owner or a real tag: (1) the owner generates the update signing key, puts its public half in `SPARKLE_PUBLIC_ED_KEY` (a placeholder now, and both release paths refuse to build with it), sets the `SPARKLE_ED_PRIVATE_KEY` Actions secret and backs the key up, all in their own terminal ([`SIGNING.md`](SIGNING.md)); (2) the first real tag is the first real run of signing Sparkle's helpers with Developer ID, notarizing the result, the draft publish and the anonymous feed check, so check that release's `appcast.xml` and DMG before announcing it; (3) the two-version install and relaunch test, since nothing in the app has been checked against a real feed; (4) the DMGs are not code signed, so Sparkle's key-rotation fallback cannot recover a lost key (a manual install would be needed). See [`ROADMAP.md`](ROADMAP.md).
- **Model watch (#104, conditional go, experimental only):** full Cohere Transcribe 2 6-bit measured better than Parakeet Ultra on paired clips (4.72% vs 7.33% WER) but is larger and slower, and needs a warm-up after download. Parakeet Ultra stays the default. Four conditions must be met before it ships as an opt-in engine; they are in the [evaluation report](research/2026-12-cohere-transcribe-eval.md) and the roadmap.
- **Owner-run hardware checks:** real microphone capture and insertion timing, Command Mode, Nemotron microphone and Accessibility smoke test, Meeting Notes end to end (including a Dutch window), VoiceOver on the pill and ⓘ popovers, microphone ranking and fallback, and long Dutch and English release-to-visible-text under memory pressure. See [`DEVELOPMENT.md`](DEVELOPMENT.md).
- **Polish limits:** the AI polish safety check is heuristic and falls back to rule-based cleanup. A cold polish after five idle minutes still takes about 4.6 s. Heavy model runs must hold `/tmp/echonode-heavy-bench.lock`, honor `/tmp/echonode-heavy-bench.next`, and start below a 1-minute load of 3.0 (`Tools/PolishBench/README.md`).
- **Parked or trigger-based:** per-term vocabulary sensitivity (M43), Whisper vocabulary hints (M59; WhisperKit `promptTokens` still breaks short utterances with word timestamps and Dutch or German text, so run `ValidationHarness whisper-prompt-matrix` before touching it), an MCP server, voice-driven actions. See [`ROADMAP.md`](ROADMAP.md).
- **Recovery acknowledgement (#134):** acknowledging a recovered spool should keep the file's device and inode identity from claim through read to delete, so a replaced recovery directory cannot redirect the delete. Low risk (it needs a process running as the same user).
- **Menu-bar screenshot (#135):** `scripts/retake-screenshots.sh` cannot capture the menu on macOS 27 (`CGWindowListCreateImage` returns nothing), so `docs/images/menu-bar.png` is from October 2026. The Settings screenshots are current.
- **SDK pins** live in `project.yml`, `Tools/ValidationHarness/Package.swift` and `Tools/ModelWatch/Package.swift`. `make lint` checks that the app and the harness agree; ModelWatch is a sandbox and may differ on purpose.

## Releasing

1. Bump `MARKETING_VERSION` in `project.yml`, add the version's section to `CHANGELOG.md`, update this file, and merge to `main` with a green CI run.
2. Run `make validate` on a machine with the downloaded models. It is the pre-tag regression gate.
3. **Choose the path before pushing the tag.** Pushing the tag starts the Release workflow, and disabling it afterwards cannot stop a run that already started. Both paths create the GitHub Release, so one tag uses exactly one of them.
4. **Default:** tag the merge commit (`git tag -a vX.Y.Z -m '...'`) and push the tag. The workflow builds, signs, notarizes, verifies and publishes the DMG and a signed `appcast.xml` (it needs the `SPARKLE_ED_PRIVATE_KEY` secret). Check the DMG and the appcast on the GitHub Release before announcing it.
5. **Manual:** `gh workflow disable Release`, push the tag, `make release-local VERSION=X.Y.Z` (see [`SIGNING.md`](SIGNING.md); it needs the Sparkle key in the login Keychain), then `gh workflow enable Release`, also when the script fails. Both paths use `gh release create --verify-tag`, so a tag that is not pushed is an error.
6. Only the newest release and one rollback stay on GitHub Releases. All git tags stay.

## Standing rules

1. **Real user bug reports and feature requests jump the queue** ahead of any numbered milestone.
2. **Tag releases only on the owner's explicit in-session ask.**
3. **Design forks get asked about before code is written**, even mid-flow.
4. **Research first** where a milestone says so.
5. **Verify against real behavior, not documentation:** real SDK interfaces, real model output, real API calls through `Tools/ValidationHarness`.
6. **After tagging a release, rebuild and relaunch the locally running EchoNode** so the owner tests current code.
7. **Every user-facing string ships with `en` and natural `nl` entries in the same commit** (enforced by `LocalizationIntegrityTests`).
8. **Benchmarks decide claims; prove multilingual or prune.**
9. **The repo is public.** Never commit secrets, signing material, personal data or local paths (see `AGENTS.md`).

## Open gaps (carried forward — don't rediscover them as new)

- **Real-microphone verification has not happened in an agent session.** A real pass is the owner's to run.
- **Whisper plus saved vocabulary** stays disabled until `whisper-prompt-matrix` is clean (M59).
- **Nemotron Unified** inherits the 0.7 uncertainty threshold. Auto has no recent-language prior and recommends an explicit language for short or uncertain openings.
- **AI polish's "never answer, just reword" guardrail** is weaker for French and Spanish than for English, German and Dutch.
- **The shortcut recorder's Dutch placeholder is truncated.** This is a `KeyboardShortcuts` limitation, not fixed here.
- **The owner's real defaults** carry a migrated "Uncertain words: Highlight in History" setting (the documented default is Off; harmless).

## Verify before starting

```bash
git log --oneline -10                  # linear conventional commits
make generate build test lint          # the local gate; CI runs the same steps
```

## Read in this order

1. [`AGENTS.md`](../AGENTS.md) — hard rules: commits, never-commit list, TCC, localization.
2. [`CODEBASE-NOTES.md`](CODEBASE-NOTES.md) — implementation facts and gotchas; read before writing code.
3. [`ARCHITECTURE.md`](ARCHITECTURE.md) — pipeline layers, module map, directory layout.
4. [`ROADMAP.md`](ROADMAP.md) and [`decisions/`](decisions/) — open and parked work, and the ADRs (0002, 0003, 0006 in particular).
5. [`DEVELOPMENT.md`](DEVELOPMENT.md) and [`SIGNING.md`](SIGNING.md) — setup, build, coverage, release signing.
6. [`archive/reports/`](archive/reports/) and [`archive/HISTORY.md`](archive/HISTORY.md) — milestone reports and history.

## Keep it current

Update **this file** (state, standing rules, open gaps) in the final commit of every work phase, and **rewrite, don't append**. Every release commit updates "Where things stand" and "What is open" in the same commit.
