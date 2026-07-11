# Agent handoff

Read this first if you are picking up development. It captures the current state, knowledge from previous work phases that is not obvious from the code, and exactly what to do next.

**Last updated:** 2026-07-11, end of M2 (capture milestone complete, tag `v0.2.0`). Working one milestone per review round at the owner's request.
**Keep it current:** update this file (state, gotchas, "next up") as part of the final commit of every work phase.

## Where things stand

- **Done:** M0 (bootstrap), M1 (app shell), M2 (capture). Hold Fn (or a custom shortcut) → the floating pill appears with a live waveform → release → audio is captured at 16 kHz mono, VAD-trimmed, and surfaced as "last capture" in the menu bar. There is **no transcription or text insertion yet** — those are M3–M4, which consume `DictationCoordinator.lastOutcome`'s samples.
- **Repo:** `jmpijll/echonode` (must stay **private**), branch `main`, linear history of conventional commits, tags through `v0.2.0`, CI green on `macos-26`.
- **Working style:** the owner (Jamie) reviews between phases. Complete a phase, push, ensure CI is green, tag the milestone, update this file — then stop for review rather than rolling into the next phase uninvited.

Verify the state yourself before starting:

```bash
git log --oneline -15                            # linear conventional-commit history
gh run list --limit 3                            # CI must be green
gh repo view jmpijll/echonode --json isPrivate   # must be true
make generate build test lint                    # must all pass locally
```

## Read in this order

1. [`AGENTS.md`](../AGENTS.md) — hard rules: commit style, push-once-per-phase (CI minutes bill 10x), never-commit list, TCC constraints on tests.
2. [`docs/ARCHITECTURE.md`](ARCHITECTURE.md) — pipeline layers, module map, reserved directory paths for M2–M6.
3. [`docs/ROADMAP.md`](ROADMAP.md) — milestone checklists; keep it and the README status table current.
4. [`docs/decisions/`](decisions/) — ADRs; 0002 (ASR engines) and 0003 (enhancement strategy) matter most for upcoming work.
5. [`docs/RESEARCH.md`](RESEARCH.md) — Wispr Flow feature-parity targets and the 2026 local-ASR landscape, with sources.
6. [`docs/ORIGINAL_PLAN.md`](ORIGINAL_PLAN.md) — the kickoff plan, frozen for historical rationale; not kept current.

## Next up: M3 Transcription, then M4 (finishing the core dictation loop)

Phase 2's deliverable: hold Fn in any app → speak → release → transcribed text appears at the cursor, with a history entry. M2 (capture) is done; tag `v0.3.0` and `v0.4.0` as M3/M4 complete (tag number tracks the milestone number). Stop after each milestone for owner review.

**M3 Transcription** (`EchoNode/Core/Transcription/`)

- `TranscriptionEngine` protocol (async, cancellable; keep backends behind it for testability).
- Default backend: Parakeet TDT 0.6B v3 via the `FluidAudio` SPM package (already a dependency since M2, where it provides Silero VAD). Optional backend: Whisper large-v3-turbo via `WhisperKit` — add that package in `project.yml` (`packages:` section), then `make generate`.
- Wire it into `DictationCoordinator.endDictation()`: the VAD-trimmed samples in `CaptureOutcome.speech` are exactly the 16 kHz mono Float32 input the engines expect; the `transcribing` phase transition already exists around the trim step.
- `ModelManager`: download models in-app to `~/Library/Application Support/EchoNode/Models` with progress UI in the Models settings tab; models must never be committed or fetched in CI.
- Language: auto-detect default + manual override in Dictation settings.

**M4 Insertion + history** (`EchoNode/Core/Insertion/`, SwiftData)

- Insertion strategy per ADR 0004: try AX direct insertion into the focused `AXUIElement`; fall back to clipboard paste (save pasteboard → synthesize ⌘V via `CGEvent` → restore pasteboard after a delay). Structure it as a per-app strategy table so quirky apps can be special-cased later.
- SwiftData model for history (text, timestamp, target app bundle id, duration, engine used) + searchable history UI reachable from the menu bar; "copy" and "clear all" actions. Wire the full loop through `AppState.transition(to:)`.

Constraints: unit tests must not require Microphone/Accessibility grants (CI has none). Test the pure logic (VAD chunking decisions, model manifest parsing, insertion strategy selection, history queries) behind protocols; audio/AX integration is verified manually.

## Implementation facts you would otherwise rediscover slowly

- **Project generation:** scheme `EchoNode`, targets `EchoNode` + `EchoNodeTests`. Source dirs are globbed — after adding files run `make generate`; `project.yml` only changes for new SPM packages, entitlements, or build settings. `Support/Info.plist` and `Support/EchoNode.entitlements` are generated and gitignored.
- **DI:** `AppDependencies` (`@Observable`, MainActor) is the composition root, created once as `@State` in `EchoNodeApp`, passed via `.environment(dependencies)`; views read `@Environment(AppDependencies.self)`. Add new services as `let` properties there so tests can build their own graph.
- **State machine:** `AppState.transition(to:)` validates against `AppPhase.canTransition(to:)` (idle → recording → transcribing → inserting → idle, plus aborts back to idle). It returns `Bool` and logs rejections. Drive all phase changes through it; never set the phase directly.
- **Settings:** `SettingsStore` wraps an injectable `UserDefaults` with write-through observable properties; keys are centralized in `SettingsStore.Keys`. Launch-at-login is read live from `SMAppService.mainApp.status`, deliberately not persisted.
- **Windows:** onboarding is a `Window` scene (`WindowID.onboarding`) auto-presented at first launch via `defaultLaunchBehavior`; reopen with `openWindow(id:)` (menu item "Setup & Permissions…"). Permission state re-checks go through `PermissionsService.refresh()` polling.
- **Concurrency:** Swift 6 language mode with `SWIFT_DEFAULT_ACTOR_ISOLATION: MainActor` (Xcode 26 defaults). Mark pure value types `nonisolated`. ASR work in M3 will need explicitly non-main-actor types — annotate deliberately rather than fighting the default. `AudioTapProcessor` is the M2 example: `nonisolated` + `@unchecked Sendable`, with the converter confined to the serial tap callback and cross-thread state behind a `Mutex` (Synchronization framework).
- **Capture stack (M2):** `DictationCoordinator` (in `App/`) is the loop conductor — hotkey edges → `HotkeyIntentMapper` (pure, tested) → `AppState` transitions → `AudioCaptureService` → `SpeechClipper`/VAD. The Fn tap auto-follows the Accessibility grant and the `fnKeyEnabled` setting via `withObservationTracking` re-arming in the coordinator; nothing else needs to call refresh. The HUD is a `.nonactivatingPanel` that must never gain key focus — don't add controls to it without revisiting that.
- **VAD:** `SileroVoiceActivityDetector` lazily creates FluidAudio's `VadManager` on first dictation; the model downloads to `~/Library/Application Support/EchoNode/Models` (FluidAudio appends `Models` to the directory you pass). VAD failure fails open to untrimmed audio; pure silence maps to `CaptureOutcome.silence` so accidental taps produce nothing. Tests use fakes behind `VoiceActivityDetecting` — never construct `VadManager` in tests.
- **Logging:** only via `Log.app/audio/asr/insertion/ai` (`Core/Logging`); no `print`.

## Known gotchas (each cost time in Phase 1)

- **SwiftFormat version drift:** the `macos-26` runner's preinstalled SwiftFormat is newer than Homebrew's and has rules the local one lacks (a `redundantSendable` rule already caused one CI failure). If CI lint fails on a rule you cannot reproduce locally, fix the source, don't pin versions.
- **`os.Logger` + SwiftFormat:** the compiler requires explicit `self.` inside `Logger` autoclosure interpolations; `.swiftformat` marks logging methods `--selfrequired`. Don't remove.
- **Hardened runtime is Release-only:** under hardened runtime, library validation rejects ad-hoc test bundles, so Debug builds disable it; Release enables it with the audio-input entitlement (see `project.yml` + `docs/SIGNING.md`).
- **`kAXTrustedCheckOptionPrompt`** (C global) is rejected by Swift 6 as shared mutable state — the literal string `"AXTrustedCheckOptionPrompt"` is used instead in `PermissionsService`.
- **Ad-hoc signing drops TCC grants on every rebuild** — Microphone and Accessibility must be re-granted after rebuilds; onboarding handles re-runs. Never automate permission grants; never make tests depend on them.
- **Fn key detection needs Accessibility, not Input Monitoring:** a listen-only `CGEventTap` on `flagsChanged` is authorized by the Accessibility grant (which implies Input Monitoring); `CGEvent.tapCreate` returns `nil` without it, and `FnKeyMonitor` treats that as "degrade to the KeyboardShortcuts combo". The system also disables slow taps at runtime — the callback re-enables on `tapDisabledByTimeout`.
- **macOS's own Globe-key action fires alongside ours** — users should set System Settings › Keyboard › "Press 🌐 key to" to "Do Nothing" (the Dictation settings tab says so). Don't try to swallow the event: the tap is deliberately listen-only.
- **CI economies:** one `build-for-testing` + `test-without-building`; SPM cache keyed on `project.yml` (no `Package.resolved` in git because the `.xcodeproj` is generated). Keep CI network-free beyond Homebrew/SPM.

## Environment (owner's machine)

Apple M4, 16 GB RAM, macOS 26.5.1 (Tahoe), Xcode 26.6, `gh` authenticated as `jmpijll`. Homebrew has `xcodegen`, `swiftlint`, `swiftformat`, `create-dmg`.

## Manual verification checklist for M2 (owner)

Rebuilds drop TCC grants, so after building: menu bar → "Setup & Permissions…" → re-grant Microphone and Accessibility. Then:

1. Hold Fn anywhere → pill appears bottom-center with a moving waveform; release → pill briefly shows processing, menu bar shows "Last capture: X s of speech".
2. Tap Fn for well under a second without speaking → "Last capture: no speech detected".
3. Settings → Dictation: switch to Toggle mode and verify press-once/press-again; record a custom shortcut and verify it works without the Fn key.
4. Verify the pill never steals focus (keep typing in another app while it shows) and that it appears over full-screen apps.
5. First dictation after install downloads the VAD model (~2 MB) to `~/Library/Application Support/EchoNode/Models` — check it exists and was not committed.

## After Phase 2

M5 (rule cleanup pipeline, dictionary, snippets) → M6 (Foundation Models polish) → M7 (Command Mode) → M8 (scratchpad + extras) → M9 (release pipeline, icon, `v0.9`). Details in `docs/ROADMAP.md`; parity targets in `docs/RESEARCH.md`.
