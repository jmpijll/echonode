# Agent handoff

Read this first if you are picking up development. It captures the current state, knowledge from previous work phases that is not obvious from the code, and exactly what to do next.

**Last updated:** 2026-07-11, end of M3 (transcription milestone complete, tag `v0.3.0`). Working one milestone per review round at the owner's request.
**Keep it current:** update this file (state, gotchas, "next up") as part of the final commit of every work phase.

## Where things stand

- **Done:** M0 (bootstrap), M1 (app shell), M2 (capture), M3 (transcription). Hold Fn (or a custom shortcut) → the floating pill appears with a live waveform → release → audio is captured at 16 kHz mono, VAD-trimmed, transcribed by the selected engine (Parakeet v3 default or Whisper large-v3-turbo), and the transcript is surfaced in the menu bar. There is **no text insertion or history yet** — that's M4, which consumes `DictationCoordinator.lastOutcome`'s transcript.
- **Repo:** `jmpijll/echonode` (must stay **private**), branch `main`, linear history of conventional commits, tags through `v0.3.0`, CI green on `macos-26`.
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

## Next up: M4 Insertion + history (closes out the core dictation loop)

Phase 2's deliverable: hold Fn in any app → speak → release → transcribed text appears at the cursor, with a history entry. M2 (capture) and M3 (transcription) are done; tag `v0.4.0` when M4 completes.

**M4 Insertion + history** (`EchoNode/Core/Insertion/`, SwiftData)

- Insertion strategy per ADR 0004: try AX direct insertion into the focused `AXUIElement`; fall back to clipboard paste (save pasteboard → synthesize ⌘V via `CGEvent` → restore pasteboard after a delay). Structure it as a per-app strategy table so quirky apps can be special-cased later.
- Wire it into `DictationCoordinator.endDictation()`: `CaptureOutcome.transcribed(CapturedDictation)` already carries the final transcript text — insertion is the next step after that case, likely transitioning `AppState` through `.inserting` before `.idle` (currently it goes `.transcribing → .idle` directly since insertion doesn't exist yet).
- SwiftData model for history (text, timestamp, target app bundle id, duration, engine used) + searchable history UI reachable from the menu bar; "copy" and "clear all" actions.

Constraints: unit tests must not require Microphone/Accessibility grants (CI has none). Test the pure logic (insertion strategy selection, history queries) behind protocols; AX integration is verified manually.

## Implementation facts you would otherwise rediscover slowly

- **Project generation:** scheme `EchoNode`, targets `EchoNode` + `EchoNodeTests`. Source dirs are globbed — after adding files run `make generate`; `project.yml` only changes for new SPM packages, entitlements, or build settings. `Support/Info.plist` and `Support/EchoNode.entitlements` are generated and gitignored.
- **DI:** `AppDependencies` (`@Observable`, MainActor) is the composition root, created once as `@State` in `EchoNodeApp`, passed via `.environment(dependencies)`; views read `@Environment(AppDependencies.self)`. Add new services as `let` properties there so tests can build their own graph.
- **State machine:** `AppState.transition(to:)` validates against `AppPhase.canTransition(to:)` (idle → recording → transcribing → inserting → idle, plus aborts back to idle). It returns `Bool` and logs rejections. Drive all phase changes through it; never set the phase directly.
- **Settings:** `SettingsStore` wraps an injectable `UserDefaults` with write-through observable properties; keys are centralized in `SettingsStore.Keys`. Launch-at-login is read live from `SMAppService.mainApp.status`, deliberately not persisted.
- **Windows:** onboarding is a `Window` scene (`WindowID.onboarding`) auto-presented at first launch via `defaultLaunchBehavior`; reopen with `openWindow(id:)` (menu item "Setup & Permissions…"). Permission state re-checks go through `PermissionsService.refresh()` polling.
- **Concurrency:** Swift 6 language mode with `SWIFT_DEFAULT_ACTOR_ISOLATION: MainActor` (Xcode 26 defaults). Mark pure value types `nonisolated`. Non-main-actor types need deliberate annotation — `AudioTapProcessor` (M2) is `nonisolated` + `@unchecked Sendable`, converter confined to the serial tap callback, cross-thread state behind a `Mutex`; both transcription engines (M3) are plain `actor`s wrapping their non-Sendable backend types (FluidAudio's `AsrManager` is already an actor; WhisperKit's `WhisperKit` class is confined inside our own actor).
- **Capture stack (M2):** `DictationCoordinator` (in `App/`) is the loop conductor — hotkey edges → `HotkeyIntentMapper` (pure, tested) → `AppState` transitions → `AudioCaptureService` → `SpeechClipper`/VAD → transcription. The Fn tap auto-follows the Accessibility grant and the `fnKeyEnabled` setting via `withObservationTracking` re-arming in the coordinator; nothing else needs to call refresh. The HUD is a `.nonactivatingPanel` that must never gain key focus — don't add controls to it without revisiting that.
- **VAD:** `SileroVoiceActivityDetector` lazily creates FluidAudio's `VadManager` on first dictation; the model downloads to `ModelStorage.appSupportDirectory` (FluidAudio appends `Models` to the directory you pass). VAD failure fails open to untrimmed audio; pure silence, or trimmed speech under 300ms (`DictationCoordinator.minimumTranscribableSamples` — Parakeet's floor), maps to `CaptureOutcome.silence`. Tests use fakes behind `VoiceActivityDetecting` — never construct `VadManager` in tests.
- **Transcription (M3):** `TranscriptionEngine` protocol (`Core/Transcription/`) — `prepare(progress:)` downloads+loads, `transcribe(_:language:)` runs inference. `ModelManager` (MainActor) owns both engine instances and is the single place that tracks `.notDownloaded/.downloading/.ready/.failed` per engine; it caches "ready" in `SettingsStore` so a restart doesn't show "not downloaded" while the files are actually still on disk (a stale `true` self-heals — `prepare()` just re-downloads if they're gone). `AsrModels.downloadAndLoad(to:)`'s `directory` param is unintuitive: it discards the URL's last path component and substitutes FluidAudio's own repo folder name, so `ParakeetTranscriptionEngine.modelDirectory` appends a throwaway last segment on purpose — read that comment before changing it. `DictationLanguage` is an app-level ISO-code wrapper (not either engine's own language type) currently scoped to Parakeet v3's 25 languages; growing it for Whisper's fuller list is a clean follow-up, not a redesign.
- **Logging:** only via `Log.app/audio/asr/insertion/ai` (`Core/Logging`); no `print`.

## Known gotchas (each cost time in Phase 1)

- **SwiftFormat version drift:** the `macos-26` runner's preinstalled SwiftFormat is newer than Homebrew's and has rules the local one lacks (a `redundantSendable` rule already caused one CI failure). If CI lint fails on a rule you cannot reproduce locally, fix the source, don't pin versions.
- **`os.Logger` + SwiftFormat:** the compiler requires explicit `self.` inside `Logger` autoclosure interpolations; `.swiftformat` marks logging methods `--selfrequired`. Don't remove.
- **Hardened runtime is Release-only:** under hardened runtime, library validation rejects ad-hoc test bundles, so Debug builds disable it; Release enables it with the audio-input entitlement (see `project.yml` + `docs/SIGNING.md`).
- **`kAXTrustedCheckOptionPrompt`** (C global) is rejected by Swift 6 as shared mutable state — the literal string `"AXTrustedCheckOptionPrompt"` is used instead in `PermissionsService`.
- **Ad-hoc signing drops TCC grants on every rebuild** — Microphone and Accessibility must be re-granted after rebuilds; onboarding handles re-runs. Never automate permission grants; never make tests depend on them.
- **Fn key detection needs Accessibility, not Input Monitoring:** a listen-only `CGEventTap` on `flagsChanged` is authorized by the Accessibility grant (which implies Input Monitoring); `CGEvent.tapCreate` returns `nil` without it, and `FnKeyMonitor` treats that as "degrade to the KeyboardShortcuts combo". The system also disables slow taps at runtime — the callback re-enables on `tapDisabledByTimeout`.
- **macOS's own Globe-key action fires alongside ours** — users should set System Settings › Keyboard › "Press 🌐 key to" to "Do Nothing" (the Dictation settings tab says so). Don't try to swallow the event: the tap is deliberately listen-only.
- **WhisperKit's package name isn't "WhisperKit"** — Argmax merged it into a monorepo (`argmaxinc/argmax-oss-swift`); `project.yml` depends on the repo by that URL and pulls the `WhisperKit` product from it (aliased `ArgmaxOSS` in `packages:` for clarity). If a future WhisperKit doc references the old standalone repo, it's stale.
- **CI economies:** one `build-for-testing` + `test-without-building`; SPM cache keyed on `project.yml` (no `Package.resolved` in git because the `.xcodeproj` is generated). Keep CI network-free beyond Homebrew/SPM.

## Environment (owner's machine)

Apple M4, 16 GB RAM, macOS 26.5.1 (Tahoe), Xcode 26.6, `gh` authenticated as `jmpijll`. Homebrew has `xcodegen`, `swiftlint`, `swiftformat`, `create-dmg`.

## Manual verification checklist for M3 (owner)

Rebuilds drop TCC grants, so after building: menu bar → "Setup & Permissions…" → re-grant Microphone and Accessibility. Then:

1. Settings → Models: click "Download" on Parakeet v3 (default) — progress bar moves, ends at "Ready". Same for Whisper large-v3-turbo if you want to test it (larger download, ~1.5 GB).
2. Hold Fn, say a full sentence, release → menu bar eventually shows `Last dictation: "…"` with the recognized text. First transcription after a fresh model download is slower (CoreML specialization); subsequent ones are fast.
3. Settings → Dictation → Language: pick a specific language instead of Auto-detect, dictate again, confirm it still transcribes correctly.
4. Settings → Models: switch the Engine radio to Whisper, dictate again — same flow, different engine, and (if you speak a non-Parakeet language) broader coverage.
5. Say something very short/quiet or just tap Fn without speaking → "Last capture: no speech detected" (not a raw error).
6. Quit and relaunch the app after a model finished downloading — Settings → Models should show "Ready" immediately, not "Not downloaded" (this is the cached-ready-flag behavior in `SettingsStore`).
7. Check `~/Library/Application Support/EchoNode/Models` — Parakeet/Whisper model folders should be there and were not committed to git.

## After Phase 2 (M4)

M5 (rule cleanup pipeline, dictionary, snippets) → M6 (Foundation Models polish) → M7 (Command Mode) → M8 (scratchpad + extras) → M9 (release pipeline, icon, `v0.9`). Details in `docs/ROADMAP.md`; parity targets in `docs/RESEARCH.md`.
