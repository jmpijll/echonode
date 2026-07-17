# Architecture

EchoNode is a native Swift 6 / SwiftUI menu-bar app for macOS 26+. Everything runs on-device; there is no server component and no cloud AI.

Two independent hotkey-driven loops share one phase machine (`AppState`) so only one can run at a time: plain **dictation** (below) and **Command Mode** (ADR 0006) — select text and speak an instruction to rewrite it, or speak with nothing selected to generate inline. Command Mode reuses dictation's capture/VAD/transcription stack but replaces enhancement with a Foundation-Models-only instruction-following step (`CommandModelSession`, `Core/Command/`) that has no rule-based fallback, and reuses `InsertionService` unchanged for output — setting `kAXSelectedTextAttribute` already means "replace the selection or insert at the caret," which is exactly rewrite-vs-generate.

## Pipeline (plain dictation)

The core of the app is a dictation pipeline with four processing layers:

1. **Capture** — hotkey detection (Fn hold via CGEventTap, configurable combos) starts an `AVAudioEngine` capture session at 16 kHz; Silero VAD (via FluidAudio) trims silence. `AudioTapProcessor` also supports an optional live-sample callback (v1.2) that tees each converted chunk to a streaming consumer as it arrives, alongside the normal accumulate-and-return-on-`stop()` behavior — purely additive, so a non-streaming dictation's capture path is unchanged.
2. **Transcription** — a `TranscriptionEngine` protocol abstracts the ASR backend: Parakeet TDT 0.6B v3 via FluidAudio (default), Whisper large-v3-turbo via WhisperKit (multilingual), or Nemotron 3.5 Multilingual streaming via FluidAudio ("Live (Beta)," v1.2, opt-in — see below). Models are downloaded in-app to `~/Library/Application Support/EchoNode/Models`.
3. **Enhancement** — `EnhancementPipeline` runs every transcript through: self-correction resolution, filler-word removal, the "press enter" command, personal dictionary and voice snippet replacement, then normalization and spoken-list formatting. It's pure and fully unit-tested (`Core/Enhancement/`) and is the always-available fallback. Four of those stages are language-aware (`EnhancementLanguage`, M12) — English and Dutch each have their own verified cue-word tables (filler words, self-correction cues, the enter command, list ordinals); any other explicitly selected language skips these stages entirely rather than guessing with the wrong-language table. On top of it, `FoundationModelsPolisher` optionally rewrites the result using Apple's on-device Foundation Models (macOS 26+) — cleanup intensity, tone per app category, and context from text already in the field — availability-gated on every call and never load-bearing: any unavailability or failure falls back to the rule pipeline's output silently (ADR 0003).
4. **Insertion** — Accessibility (AXUIElement) direct insertion into the focused element where possible; clipboard paste (save → ⌘V → restore) as fallback, with per-app quirk handling. Every dictation with recognized text is also recorded to a searchable SwiftData history, independent of whether insertion itself succeeded.

```mermaid
flowchart LR
    hotkey[Fn hold or toggle] --> audio[AVAudioEngine 16kHz]
    audio --> vad[Silero VAD]
    vad --> asr[TranscriptionEngine: Parakeet v3 or WhisperKit]
    asr --> rules[EnhancementPipeline: corrections, fillers, press-enter]
    rules --> dict[Dictionary and snippet replacement]
    dict --> polish[FoundationModelsPolisher: intensity, tone, context]
    polish --> insert[AX insert or paste into focused app]
    insert --> history[(SwiftData history)]
```

## Streaming transcription (v1.2, opt-in)

Selecting the "Live (Beta)" engine changes *how* transcription happens, not what happens after it. `StreamingDictationController` (`App/`) owns a live session's lifecycle — `begin(language:)` starts it and returns the tap callback `AudioCaptureService.start(onSamples:)` needs, `finish()` closes it into a `Transcript` (including the language Nemotron itself detected) — deliberately separate from `DictationCoordinator`, which still owns everything downstream. `DictationCoordinator` locks in the engine/language decision once, in `beginDictation()` (not re-derived at end time, since a session's language can't change once audio is flowing into it), and branches at exactly two points: how the `Transcript` is obtained (`streamingController.finish()` vs. `ModelManager.transcribe(...)` + VAD trim), and whether the HUD shows live text. Both paths converge on the same `enhanceAndPolish` — the cleanup pipeline and AI polish are identical either way, run once on the final text.

Audio reaches `NemotronStreamingEngine` (`Core/Transcription/`) as `[Float]` sample arrays, never `AVAudioPCMBuffer` — deliberately, since a class-typed buffer crossing a plain `async func` boundary before an actor call trips Swift 6's region-based sending checker even when the crossing is provably safe (found during the research spike; see `docs/RESEARCH.md`'s v1.2 entry). `NemotronStreamingEngine` also conforms to the plain `TranscriptionEngine` protocol (a `beginSession`/`appendSamples`/`finishSession` round trip in one call), purely so `ModelManager`'s existing prepare/download/status/removeDownload machinery works uniformly across all three engines — `DictationCoordinator` never calls that conformance method directly for live dictation.

## UI surfaces

- **MenuBar** — `MenuBarExtra` scene; status, start dictation, and entry points to every other surface. The app is `LSUIElement` (no Dock icon).
- **HUD** — floating recording pill (non-activating `NSPanel`) with live level waveform and pipeline state; it never takes focus from the target app. Draggable (`isMovableByWindowBackground`) and remembers its position across launches; double-click resets it. While a streaming (v1.2) dictation is active, it expands to show growing live text (`AppState.liveTranscript`, head-truncated) instead of the waveform — sized once at the start of the dictation, not continuously as the text grows.
- **Scratchpad** (M8) — a real, key-able floating `NSPanel` (`ScratchpadWindowController`) toggled by a global shortcut (Option+S by default); the opposite of the HUD's non-activating panel, since the user types directly into it and dictation must be able to insert into it via Accessibility like any other app.
- **Settings** — tabbed settings window: General, Dictation, Transcription, AI Polish, Dictionary, Per-App Settings, History, About. Each tab is its own file (`UI/Settings/`) sharing one `TabView` container in `SettingsView.swift`; tabs are programmatically selectable via `AppDependencies.selectedSettingsTab`.
- **Onboarding** — first-launch flow that requests Microphone and Accessibility permissions and (for ad-hoc local builds only, detected at runtime via `AppInfo.isAdHocSigned`) explains the re-grant caveat.

Settings and onboarding windows get help becoming key via `WindowActivation` (`App/`) — an `LSUIElement` app's plain `NSWindow`s are unreliable at taking keyboard focus, so the app briefly promotes itself to a regular activation policy while one is open.

## Localization

The UI ships in English (source language) and Dutch via a single hand-authored String Catalog, `EchoNode/Resources/Localizable.xcstrings` (v0.10.0). macOS picks the language automatically from System Settings → General → Language & Region; there is no in-app switcher. Every new user-facing string needs matching `en`/`nl` entries in the catalog in the same commit (see `AGENTS.md`). Text embedded in Foundation Models prompts (`PolishPromptBuilder`/`CommandPromptBuilder` internals, `DictationLanguage.englishName`) deliberately stays English regardless of UI language.

## Storage

- **SwiftData** for dictation history (`DictationHistoryEntry`), personal dictionary corrections (`DictionaryEntry`), voice snippets (`VoiceSnippet`), app-category assignments (`AppCategoryAssignment`), and per-app overrides (`AppOverride`, M8). One `ModelContainer` (all five model types) is built in `AppDependencies` and shared by the non-view stores (`HistoryStore`, `DictionaryStore`, `SnippetStore`, `AppCategoryStore`, `AppOverrideStore` — used from both coordinators) and the Settings scene's `@Query`-based tabs.
- **UserDefaults** (wrapped by the observable `SettingsStore`, keys centralized in `SettingsStore.Keys`) for simple preferences — including the scratchpad's own text content (M8): a single blob, so a SwiftData model would be overkill.
- **os.Logger** unified logging with fixed categories: `app`, `audio`, `asr`, `insertion`, `ai`.

## App state

`AppState` (`@Observable`, main-actor) owns the dictation phase state machine:

```text
idle → recording → transcribing → inserting → idle
```

Transitions are validated (`AppPhase.canTransition(to:)`) so illegal jumps (e.g. `idle → inserting`) are rejected and logged. `DictationCoordinator` drives the full dictation loop: hotkey edges (mapped through the pure `HotkeyIntentMapper`) start and stop capture, VAD trimming + transcription + the enhancement pipeline run under `transcribing`, and a non-empty result (or a standalone "press enter") moves through `inserting` (insertion + history recording) before settling back to `idle`. A silent, empty, or failed transcription skips straight from `transcribing` to `idle`. `CommandModeCoordinator` (M7) drives an equivalent loop over the same `AppState` — since both check `phase == .idle` before starting, they're mutually exclusive by construction, not by an explicit lock. Each coordinator tracks its own `isDictating`/`isRunning` flag locally (not derived from the now-shared phase) so the UI can tell which one actually started a given recording. The state machine itself stays pure and unit-tested.

Dependencies are constructed in one place (`AppDependencies`) and handed to views via the environment — no globals, so tests can build their own graph.

## Per-app overrides (M8)

`AppOverrideStore` resolution happens at two different points in each coordinator's loop, deliberately not one: the "disabled for this app" check runs in `beginDictation`/`beginCommand`, against the frontmost app read right then — there's no point starting capture at all for an app the user has silenced. Engine/language/cleanup-intensity overrides resolve later, right before transcription starts (the same point `DictationCoordinator` already read the frontmost bundle ID for M6's per-category tone) — reusing that read rather than re-querying `NSWorkspace` a second time. Every resolution method takes the global `SettingsStore` value as an explicit `fallback:` parameter, so a call site never needs to know whether an override exists.

## Directory layout

```text
EchoNode/                  App source (directory glob in project.yml — new files are picked up by `xcodegen generate`)
├── App/                   @main entry, AppState (phase machine, incl. liveTranscript v1.2), AppDependencies (DI), both coordinators, StreamingDictationController (v1.2), DictationEnhancer (M19), DictationOutcomeBuilder (M25), CaptureOutcome, CommandOutcome (M24), TransformRunner (M24), WindowActivation, AppInfo, StatusMessageFormatting
├── Assets.xcassets/       AppIcon only (M9); ASSETCATALOG_COMPILER_APPICON_NAME in project.yml points at it
├── Resources/             Localizable.xcstrings — the English/Dutch String Catalog (v0.10.0)
├── UI/
│   ├── MenuBar/           MenuBarExtra content, MenuBarIcon (state-driven, pulses while non-idle, M13)
│   ├── Settings/          Settings window and tabs, SettingsStore, AppPickerField (app-picker dropdown, M13/M13.1)
│   ├── Onboarding/        First-launch permission flow
│   ├── HUD/               Floating recording pill (non-activating NSPanel + SwiftUI view)
│   └── Scratchpad/        Floating notepad window (key-able NSPanel + SwiftUI view, M8)
├── Core/
│   ├── Logging/           os.Logger wrapper with fixed categories
│   ├── Permissions/       PermissionsService (microphone + accessibility)
│   ├── Capture/           Fn event tap, hotkey mapping, AVAudioEngine capture, Silero VAD, SoundFeedback + SystemAudioMuter (M8)
│   ├── Transcription/     TranscriptionEngine protocol, Parakeet v3 + WhisperKit + Nemotron streaming (v1.2) backends, ModelManager
│   ├── Insertion/         AX direct insertion + clipboard-paste fallback, per-app strategy selection, FocusedAXElement
│   ├── History/           SwiftData DictationHistoryEntry model + HistoryStore
│   ├── Enhancement/       EnhancementPipeline + rule stages, CasingConverter (M24), FoundationModelsPolisher, Dictionary/Snippet/AppCategory models + stores
│   ├── Command/           CommandPromptBuilder + CommandModelSession (Command Mode's instruction-following step, M7)
│   ├── AppOverrides/      SwiftData AppOverride model + AppOverrideStore — per-app disable/engine/language/intensity (M8)
│   └── Apps/              InstalledApplicationDirectory — scans /Applications for the bundle-ID picker + history app names (M13)
EchoNodeTests/             Unit tests (Swift Testing)
Support/                   Generated Info.plist + entitlements (gitignored; source of truth is project.yml)
scripts/                   bootstrap.sh and future automation
.github/workflows/         ci.yml (every push/PR) and release.yml (version tags, M9) — see docs/SIGNING.md
docs/                      This documentation and ADRs in docs/decisions/
```
