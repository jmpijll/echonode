# Development

## Setup

```bash
git clone https://github.com/jmpijll/echonode.git
cd echonode
./scripts/bootstrap.sh
```

The bootstrap script installs `xcodegen` via Homebrew, installs SwiftLint and SwiftFormat at the pinned versions (below), and generates `EchoNode.xcodeproj`. Requirements: Apple Silicon Mac, macOS 26+, Xcode 26.6+.

**Lint tool versions.** `make lint` needs exactly **SwiftLint 0.65.0** and **SwiftFormat 0.62.1**. Newer releases flag different things, and Homebrew can only install the latest. The versions, download URLs and SHA-256 hashes are in `scripts/lint-tools.sh`. `scripts/lint-tools.sh install` downloads the official release binaries into `.tools/bin` (gitignored; `make` puts it first on `PATH`), and `make lint` fails with a clear message if the tools it finds are a different version. CI installs the same versions the same way. To bump one, change the version and hash in that script and fix any new findings in the same PR.

## XcodeGen workflow

The Xcode project is **generated, not committed**. `project.yml` is the single source of truth — it also produces `Support/Info.plist` and `Support/EchoNode.entitlements` (all gitignored).

- After adding, removing, or renaming source files: `make generate` (source directories are globbed, so no `project.yml` edit is needed — just regenerate).
- After changing build settings, Info.plist keys, or entitlements: edit `project.yml`, then `make generate`.
- Never edit the `.xcodeproj` or anything in `Support/` directly; changes will be lost on the next generation.

## Make targets

| Target | What it does |
| --- | --- |
| `make generate` | Regenerate `EchoNode.xcodeproj` from `project.yml` via `scripts/generate-project.sh`, which refuses XcodeGen older than 2.46.0 and fails unless the generated project carries the package traits `project.yml` declares |
| `make build` | Generate + `xcodebuild build` (arm64; signs with the Developer ID certificate if it is in the keychain, ADR 0008; otherwise falls back to an unsigned ad-hoc build automatically, see below) |
| `make test` | Generate + `xcodebuild test` (unit tests, Swift Testing) |
| `make coverage` | Optional: runs the same tests with code coverage into a throwaway result bundle, prints per-layer line coverage for `Core/`, `App/` and `UI/` via `scripts/check_coverage.py`, and fails when `MIN_CORE` / `MIN_APP` percentage floors are given and missed (`make coverage MIN_CORE=80 MIN_APP=70`). Deliberately separate from `make test` so the normal suite stays fast. |
| `make lint` | `check-lint-tools` (SwiftLint 0.65.0 and SwiftFormat 0.62.1 exactly, plus the offline self-tests of the CI Xcode picker, `scripts/make-dmg.sh`, `scripts/verify-appcast.swift` and `scripts/publish-release.sh`), `check-pins`, `check-notices`, then `swiftlint --strict` + `swiftformat --lint .` |
| `make check-pins` | Offline pin check (`scripts/check_dependency_pins.py`, fails closed): `project.yml` and `Tools/ValidationHarness/Package.swift` (read through `swift package dump-package`, so multi-line declarations count) must both declare FluidAudio and argmax-oss-swift with the same exact version and traits, `project.yml` must pin KeyboardShortcuts exactly, and the harness `Package.resolved` must record them. It also runs the checker's own negative probes against mutated copies. |
| `make format` | Apply SwiftFormat to the whole repo |
| `make validate` | M46's pre-tag regression gate: the synthetic clean corpus through every recognition path (seven gate entries / 35 cells: Parakeet, Parakeet Ultra, Whisper, Apple Speech batch and streaming, and Nemotron explicit and `Nemotron (Auto)`), mean WER per engine × language diffed against `Tools/ValidationHarness/baseline.json`. Fails closed (exit 2) on a missing baseline, a cell absent from the run, skipped input, an engine/recognition error, or any cell regressing beyond tolerance. Needs this machine's downloaded models — local only, never CI. Run before tagging. |
| `make release-local VERSION=X.Y.Z` | Archive, sign, notarize (`NOTARY_PROFILE=...` is required), package a DMG, and publish a GitHub Release — see [SIGNING.md](SIGNING.md). The manual alternative to the tag-triggered `.github/workflows/release.yml`. Choose before pushing the tag: for a manual release, run `gh workflow disable Release` first, and `gh workflow enable Release` afterwards, also when the release fails (see [SIGNING.md](SIGNING.md)). |

`make coverage` reports line coverage from `xcrun xccov view --report --json` without changing `make test`. The reporter script's parsing and gate logic have offline checks: `python3 -I scripts/check_coverage.py --self-test`.

## Dependency pins

The app resolves its Swift packages through `project.yml`, whose generated `.xcodeproj` (and its lock file) is gitignored. Every package there is therefore pinned with `exactVersion:`, never `from:`, so a clean checkout builds the SDKs the release gate validated. `Tools/ValidationHarness/Package.swift` pins FluidAudio and argmax-oss-swift to the same versions with `exact:`, and `make check-pins` (part of `make lint`) fails when the two disagree, when either side uses a range, or when the harness `Package.resolved` differs.

To bump a package: change the version in `project.yml` and in `Tools/ValidationHarness/Package.swift`, run `swift package resolve` in the harness directory, `make check-pins`, then `make generate build test lint` and `make validate`. Re-record `baseline.json` only deliberately (`bench --write-baseline`), with the reason in the commit body.

FluidAudio also bundles TTS and a prebuilt text-normalisation library (NemoTextProcessing) that EchoNode does not use. Both manifests enable only `traits: ["Diarizer"]` (`traits: [Diarizer]` in `project.yml`) on FluidAudio so voice lock and Meeting Notes keep diarization while TTS and NemoTextProcessing stay disabled. `traits:` in `project.yml` needs XcodeGen 2.46.0 or newer; older versions accept the key and silently drop it. `scripts/generate-project.sh` (what `make generate`, `release-local.sh` and CI run) refuses an older XcodeGen and then checks the generated `project.pbxproj` for the trait, so a dropped opt-out fails generation instead of shipping 22 MB larger. `scripts/bootstrap.sh` upgrades an older Homebrew XcodeGen.

## Owner smoke test for macOS 27

Automation cannot drive a real microphone or the Neural Engine from a background app, so after any SDK bump or macOS update run this by hand. Use a signed local build (`make build`) launched on its own, with another app (TextEdit is enough) frontmost while you dictate.

1. **Neural Engine from the background.** Apple's macOS 27 release notes say the system restricts background Neural Engine access, and EchoNode is an `LSUIElement` app that transcribes while another app is in front. Dictate a sentence into TextEdit with Parakeet, then again with Nemotron (Settings → Dictation → Show experimental Speech Engines). Each should insert text within about a second of releasing the hotkey. A hang, or a stall far beyond the `make validate` timings, means the encoder is being denied the Neural Engine. Check Console.app for `ANE` or `Neural Engine` messages; the options are `.cpuAndGPU` for the encoder or the `com.apple.developer.background-tasks.continued-processing.inference` entitlement.
2. **Real-microphone dictation per engine.** Dictate one English sentence with each of Parakeet, Whisper, Apple Speech and Nemotron. For Whisper, confirm a dictation is inserted at all; Whisper ignores saved vocabulary terms for now, so the term itself is not expected to be corrected.
3. **Dutch dictation.** Switch the language to Dutch and repeat step 2 for Parakeet, Whisper and Apple Speech. Diacritics and Dutch number words should come through.
4. **Menu bar menu.** Open the menu and its Speech Engine and Language submenus: the current choice must show a checkmark. macOS 27 hides menu item images, so a missing checkmark means the selection indicator regressed to an image.
5. **HUD and onboarding.** Start a dictation and check the HUD appears, shows live feedback, and Esc cancels it without inserting text. Then open Setup & Permissions… from the menu and step through onboarding; the engine step must offer the engines and download, and finish without a stuck state.
6. **Paste fallback.** Dictate into an app where Accessibility insertion is refused (a terminal or Electron app, say) and confirm the paste fallback works without a pasteboard prompt, or that macOS shows one the first time.

## README screenshots

```bash
scripts/retake-screenshots.sh        # writes docs/images/{menu-bar,settings-*}.png
SCREENSHOT_SCENES=hud scripts/retake-screenshots.sh /tmp/hud   # the pill states; the README uses hud-recording-live.png and hud-undo-offer.png (copied to docs/images as hud-recording.png and hud-undo.png)
```

Builds the Debug app, then runs a copy of it under a throwaway bundle ID with `-EchoNodeScreenshots <dir>` (`EchoNode/App/ScreenshotRun.swift`, `#if DEBUG` only). That mode skips the real startup like the test host does: sample data in an in-memory store, fake "ready" models and granted permissions, no audio, shortcuts, recovery or network. It opens each Settings pane and the menu bar menu, saves their windows as @2x PNGs (light appearance, English) and quits. It needs no permission, but the window briefly takes focus while it runs, so leave the Mac alone for about 20 seconds. Never launch the installed app with that flag: the run erases its own defaults domain, so it refuses to start as `com.jmpijll.EchoNode`. Edit the sample data in `EchoNode/App/ScreenshotFixture.swift`. `SKIP_BUILD=1` reuses the last build; Pillow, if installed, recompresses the PNGs losslessly.

### UX capture scenes

For UX reviews the same run can photograph more than the README set: `SCREENSHOT_SCENES` takes a list of scenes (`settings hud onboarding scratchpad menu-typical menu-errors menu-recording menu-permissions menu-icons`, or `all`; `hud-variants` draws every alternative of the pill's button style and elapsed timer and is not part of `all`), each its own app launch; `SCREENSHOT_LANG=nl` and `SCREENSHOT_APPEARANCE=dark|contrast` change the language and appearance.

```bash
SCREENSHOT_SCENES=all SCREENSHOT_LANG=nl scripts/retake-screenshots.sh /tmp/shots-nl
```

The HUD is shot over a fake document with the real `HUDPanelController`; onboarding steps run in a hosted `OnboardingView(initialStep:)` with ungranted permissions and no downloads. Limits: the menus capture only their first level (submenus and right-click menus need a pointer), nothing clicks into SwiftUI disclosure groups, and `contrast` swaps `NSApp.appearance` for the high-contrast Aqua appearance, which AppKit controls follow but the HUD's `colorSchemeContrast` check does not appear to. Reduce Transparency has no per-process switch at all. Leave the Mac alone while a run is going: other windows taking focus spoil captures, and two runs at once corrupt each other.

## Commit conventions

- **[Conventional Commits](https://www.conventionalcommits.org/)**: `feat:`, `fix:`, `docs:`, `ci:`, `build:`, `refactor:`, `test:`, `chore:`.
- **One logical change per commit.** Write a body when the rationale isn't obvious from the diff.
- Update `CHANGELOG.md` (and `docs/MILESTONES.md` and the ROADMAP status when a milestone completes) in the same commit as the user-facing change.
- **Push at the end of a work phase** rather than after every commit; every push runs CI.
- Before pushing, everything in the next section must pass locally.

## Verifying locally

```bash
make generate   # project must generate cleanly
make build      # app must build
make test       # unit tests must pass
make lint       # swiftlint --strict and swiftformat --lint must be clean
```

CI (`.github/workflows/ci.yml`) runs the same steps on GitHub's `xcode-27` runner image (macOS 27 with Xcode 27) for every pull request and every push to `main`, using `build-for-testing` + `test-without-building` so the app and tests share one build. It runs `make lint` (including the dependency-pin check) before it builds. `scripts/ci-select-xcode.sh` picks the newest stable Xcode on the runner image and fails if none is 27.0 or newer. The release workflow uses the same image, so a tag build gets the same SDK as a local Xcode 27 release, including the macOS 27 code paths. CI builds unsigned, downloads no models and needs no secrets. Run the commands above locally first; CI is the backstop, not the first check.

## Trying the updater

A Debug build never starts the updater, so developing the app schedules no check and shows no consent prompt. To exercise it, launch the built Debug app with `-EchoNodeStartUpdater`. That is the real startup path, against the real feed, so use it only when you mean to. The consent prompt appears on the second launch, **More › Check for Updates…** checks at once, and these three commands reset Sparkle's state, one key each because `defaults delete` takes a single key (this build shares the real app's defaults domain): `defaults delete com.jmpijll.EchoNode SUHasLaunchedBefore`, `defaults delete com.jmpijll.EchoNode SUEnableAutomaticChecks`, `defaults delete com.jmpijll.EchoNode SULastCheckTime`. While `SPARKLE_PUBLIC_ED_KEY` in `project.yml` is the placeholder, Sparkle reports a configuration error instead of checking. Tests never start it: `UpdateDeferralTests` covers when it may interrupt, and `UpdaterConfigurationTests` the keys in the built Info.plist.

## Sparkle release tooling

The release paths sign Sparkle's helpers, generate and verify a signed `appcast.xml`, and publish through a draft release (details and key handling in [SIGNING.md](SIGNING.md)). The pieces are separate scripts, each runnable on its own:

- `scripts/sparkle-tools.sh install` downloads Sparkle's 2.11.0 release archive into the gitignored `.tools/sparkle` when it is missing or its SHA-256 does not match the pin, and on every run unpacks `generate_appcast`, `sign_update` and `generate_keys` from it into `.tools/sparkle/bin`, so an edited tool is never reused. `scripts/check_dependency_pins.py` (`make check-pins`) fails if its `SPARKLE_VERSION` differs from the Sparkle pin in `project.yml`, so bump both together, with the new archive's SHA-256.
- `scripts/make-appcast.sh <X.Y.Z> <app> <dmg> <notes.md> <out>` runs `generate_appcast` and then `scripts/verify-appcast.swift`; the output file only exists if the verifier accepted it. Never point it at the real key to try it: use a throwaway Ed25519 key, an app whose `SUPublicEDKey` is its public half, and `SPARKLE_ED_PRIVATE_KEY` set for that one command.
- `scripts/verify-appcast.swift <appcast.xml> <dmg> <app> <X.Y.Z>` and `--self-test` (needs only the Swift toolchain, about a second).
- `scripts/publish-release.sh --self-test` runs the publish flow against stub `gh` and `curl`. Never run the script itself without meaning to publish.

## Running the app

`make build` products land in Xcode's default DerivedData. Easiest during development: open the project in Xcode and run the `EchoNode` scheme. The app is menu-bar-only (`LSUIElement`) — look for the waveform icon in the menu bar, not the Dock.

Local builds sign with the owner's Developer ID certificate (ADR 0008), so Microphone/Accessibility grants persist across rebuilds. On a machine without that certificate, `make build`/`make test` add `CODE_SIGNING_ALLOWED=NO` automatically (the ad-hoc path CI uses; override with `SIGNING_FLAGS=`) — then grants drop on every rebuild; re-run onboarding from the menu ("Setup & Permissions…") after rebuilding. See [SIGNING.md](SIGNING.md).

## Testing

Unit tests use **Swift Testing** (`import Testing`, `@Test`/`#expect`) and live in `EchoNodeTests/`. Keep logic that doesn't need UI (state machines, rule pipelines, mappers) in plain types so it stays testable without the app running. No test may depend on network access, TCC permission grants, or downloaded models — CI has none of those.

Streaming preparation has a 60-second deadline, covering both model preparation
and session setup. A stuck SDK operation reports the existing preparation error
and releases the recording reservation, including after key release. Cancel and
Quit release it synchronously and cancel preparation. ModelManager cancels its
shared load when its last waiter withdraws, restores the previous model state,
and allows retry even if the cancelled SDK call has not returned. A shared load
with no progress for ten minutes is also abandoned, so an unattended launch or
Settings waiter cannot hold the engine forever. Download progress refreshes
that deadline. Late progress and results cannot change a newer preparation
generation. Each live session holds an engine-wide lease through feed drain and
cleanup; ModelManager's command and file transcriptions acquire the same lease.
A batch caller queues until abandoned session creation/cleanup returns and may
withdraw while queued. Removal and idle unloading also respect the lease.
Late completion cannot update live text, insert, or close a newer session.
`StreamingPreparationTests` and `SharedModelPreparationTests` hold continuations and advance
a manual clock to verify these paths without microphone access or wall-clock
thresholds.

## Backend publication after cancellation

An ASR engine checks its actor-local `LoadGeneration` immediately before
publishing a backend, with no intervening suspension. A cancelled task or an
obsolete generation throws `CancellationError` and cleans up its own candidate.
Unload/removal invalidates the generation and detaches the old backend before
awaiting cleanup. It cannot clear a backend published by a later load.

The publication audit covers these paths:

| Path | Ownership and publication |
| --- | --- |
| Nemotron | Guard after the shared models and manager finish loading; rejected candidates call `cleanup`. |
| Parakeet v3 / Ultra | Both use the same guarded engine type; rejected ASR managers call `cleanup`. Neither streams in this app. |
| Whisper | Guard both cached and downloaded loads, including tokenizer preparation and resolved-folder publication; rejected pipes unload their models. |
| Apple streaming | Guard session factory completion. Each analyzer, feed and results task belongs to a separate session object; rejected candidates cancel that object. Late finalization cannot clear a newer session. |
| Apple batch | Analyzer, transcriber and results are call-local, with no shared backend assignment. Cancellation is checked after asset preparation. |
| Vocabulary boosting / voice lock | Their private single-flight tasks are never detached or superseded. Vocabulary removal refuses an in-flight load; voice-lock initialization publishes synchronously on its actor. No replacement load can overlap. |
| Vocabulary rescorer | `LatestValueCache` already checks its invalidation generation before caching an async result. |
| Silero VAD / meeting diarization | VAD returns a call-local manager for processing (separate fixed normal/whisper caches); meeting diarization owns its manager per file. Neither rereads a replaceable backend during a live session. |

`BackendPublicationTests` injects empty SDK holders or fake Apple sessions into
the real engines: cancellation, supersession and unload are deterministic, with
no assets, microphone, network or wall-clock thresholds. The Whisper cases cover
both disk-cache and download branches using temporary placeholder files and a
fake downloader. `LateBackendPublicationTests` covers the held-loader scenario
through the real ModelManager and streaming controller, using the same fence in
its fake backend publisher.

## Owner-only hotkey-to-first-buffer timing

This check needs a physical microphone and a physical hotkey press; automation
must not run it or respond to permission prompts. Use a separate macOS user
account so the run has its own defaults, history and recovery spool. Use Apple
Speech with assets already installed; do not download models for this check.

1. Build a DEBUG app with `make generate build`. Copy the built `EchoNode.app`
   to a location accessible from the separate account. In that account, launch
   the DEBUG copy, choose Apple Speech and configure a hotkey. The owner may
   grant microphone and Accessibility access manually if macOS requests them.
2. Open Instruments, select the **Points of Interest** template, attach it to
   that DEBUG EchoNode process, and start recording. Bring a text field in
   another app to the front.
3. Press the configured hotkey physically, speak, and release it. Repeat at
   least five times; for a first-after-launch series, quit and relaunch the
   DEBUG copy for each repetition. Record `uptime` immediately before and
   after each series, and start only below a 1-minute load of 3.0.
4. Stop the trace. In the `com.jmpijll.EchoNode` / `latency` signposts, read
   **Hotkey to first sample** and report median, minimum, maximum and range.
   It ends at the first nonempty hardware buffer, before resampling. The
   DEBUG-only `LatencySignposts.recordedIntervals(since:)` hook can read
   completed intervals from the current process in a hosted test; Instruments
   is the owner-facing method for a real hotkey and microphone.

The stage intervals measure VAD trim, engine, cleanup, polish and insertion.
**Release to insertion** begins at the hotkey release handler and ends when
successful delivery returns, before history is recorded. Menu and timer stops
begin the same interval when their end-processing starts. A missing interval means no first
buffer was observed, not zero latency. These intervals contain no dictated
text or field contents.
