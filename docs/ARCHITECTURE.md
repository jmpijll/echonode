# Architecture

EchoNode is a native Swift 6 / SwiftUI menu-bar app for macOS 26+. Everything runs on-device; there is no server component and no cloud AI.

## Pipeline

The core of the app is a dictation pipeline with four processing layers:

1. **Capture** — hotkey detection (Fn hold via CGEventTap, configurable combos) starts an `AVAudioEngine` capture session at 16 kHz; Silero VAD (via FluidAudio) trims silence.
2. **Transcription** — a `TranscriptionEngine` protocol abstracts the ASR backend: Parakeet TDT 0.6B v3 via FluidAudio (default) or Whisper large-v3-turbo via WhisperKit (multilingual). Models are downloaded in-app to `~/Library/Application Support/EchoNode/Models`.
3. **Enhancement** — a deterministic rule pipeline (fillers, self-corrections, punctuation, lists) plus personal dictionary and snippets, optionally followed by Apple Foundation Models polish (cleanup levels, tone per app category, context awareness). The rule pipeline is the always-available fallback when Apple Intelligence is unavailable.
4. **Insertion** — Accessibility (AXUIElement) direct insertion into the focused element where possible; clipboard paste (save → ⌘V → restore) as fallback, with per-app quirk handling. Every dictation with recognized text is also recorded to a searchable SwiftData history, independent of whether insertion itself succeeded.

```mermaid
flowchart LR
    hotkey[Fn hold or toggle] --> audio[AVAudioEngine 16kHz]
    audio --> vad[Silero VAD]
    vad --> asr[TranscriptionEngine: Parakeet v3 or WhisperKit]
    context[Frontmost app plus AX context] --> polish
    asr --> rules[Rule pipeline: fillers, corrections, punctuation]
    rules --> dict[Dictionary and snippets]
    dict --> polish[Foundation Models polish and tone]
    polish --> insert[AX insert or paste into focused app]
    insert --> history[(SwiftData history)]
```

## UI surfaces

- **MenuBar** — `MenuBarExtra` scene; status, start dictation, and entry points to every other surface. The app is `LSUIElement` (no Dock icon).
- **HUD** — floating recording pill (non-activating `NSPanel`) with live level waveform and pipeline state; it never takes focus from the target app.
- **Settings** — tabbed settings window: General, Dictation, Models, Dictionary, History, About.
- **Onboarding** — first-launch flow that requests Microphone and Accessibility permissions and explains the ad-hoc-signing re-grant caveat.

## Storage

- **SwiftData** for dictation history (`DictationHistoryEntry`, since M4); personal dictionary and snippets arrive in M5. One `ModelContainer` is built in `AppDependencies` and shared by `HistoryStore` (non-view access, e.g. from `DictationCoordinator`) and the Settings scene's `@Query`-based History tab.
- **UserDefaults** (via `@AppStorage` keys centralized in `SettingsStore`) for simple preferences.
- **os.Logger** unified logging with fixed categories: `app`, `audio`, `asr`, `insertion`, `ai`.

## App state

`AppState` (`@Observable`, main-actor) owns the dictation phase state machine:

```text
idle → recording → transcribing → inserting → idle
```

Transitions are validated (`AppPhase.canTransition(to:)`) so illegal jumps (e.g. `idle → inserting`) are rejected and logged. `DictationCoordinator` drives the full loop: hotkey edges (mapped through the pure `HotkeyIntentMapper`) start and stop capture, VAD trimming + transcription run under `transcribing`, and non-empty transcripts move through `inserting` (insertion + history recording) before settling back to `idle`. A silent, empty, or failed transcription skips straight from `transcribing` to `idle`. The state machine itself stays pure and unit-tested.

Dependencies are constructed in one place (`AppDependencies`) and handed to views via the environment — no globals, so tests can build their own graph.

## Directory layout

```text
EchoNode/                  App source (directory glob in project.yml — new files are picked up by `xcodegen generate`)
├── App/                   @main entry, AppState (phase state machine), AppDependencies (DI), DictationCoordinator
├── UI/
│   ├── MenuBar/           MenuBarExtra content
│   ├── Settings/          Settings window and tabs, SettingsStore
│   ├── Onboarding/        First-launch permission flow
│   └── HUD/               Floating recording pill (non-activating NSPanel + SwiftUI view)
├── Core/
│   ├── Logging/           os.Logger wrapper with fixed categories
│   ├── Permissions/       PermissionsService (microphone + accessibility)
│   ├── Capture/           Fn event tap, hotkey mapping, AVAudioEngine capture, Silero VAD
│   ├── Transcription/     TranscriptionEngine protocol, Parakeet v3 + WhisperKit backends, ModelManager
│   ├── Insertion/         AX direct insertion + clipboard-paste fallback, per-app strategy selection
│   ├── History/           SwiftData DictationHistoryEntry model + HistoryStore
│   └── Enhancement/       Rule pipeline + Foundation Models polish (M5/M6)
EchoNodeTests/             Unit tests (Swift Testing)
Support/                   Generated Info.plist + entitlements (gitignored; source of truth is project.yml)
scripts/                   bootstrap.sh and future automation
docs/                      This documentation and ADRs in docs/decisions/
```

Directories marked with a milestone (M5–M6) do not exist yet; the paths are reserved so later phases slot in without moving code.
