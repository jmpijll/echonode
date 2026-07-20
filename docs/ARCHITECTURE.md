# Architecture

EchoNode is a native Swift 6 / SwiftUI menu-bar app for macOS 26+. Everything runs on-device; there is no server component and no cloud AI.

Two independent hotkey-driven loops share one phase machine (`AppState`) so only one can run at a time: plain **dictation** (below) and **Command Mode** (ADR 0006) — select text and speak an instruction to rewrite it, or speak with nothing selected to generate inline. Command Mode reuses dictation's capture/VAD/transcription stack but replaces enhancement with a Foundation-Models-only instruction-following step (`CommandModelSession`, `Core/Command/`) that has no rule-based fallback, and reuses `InsertionService` unchanged for output — setting `kAXSelectedTextAttribute` already means "replace the selection or insert at the caret," which is exactly rewrite-vs-generate.

## Pipeline (plain dictation)

The core of the app is a dictation pipeline with four processing layers, driven end-to-end by `DictationCoordinator` (begin/end lifecycle) and `DictationOutcomeBuilder` (`App/`, M25 — everything from captured samples to a finished `CaptureOutcome`):

1. **Capture** — hotkey detection (Fn hold via CGEventTap, an extra mouse button, or a configurable combo, M15) starts an `AVAudioEngine` capture session at 16 kHz, optionally pinned to a specific input device or the built-in mic (M15); Silero VAD (via FluidAudio) trims silence, with an opt-in far-more-permissive threshold for whispered speech ("Whisper mode," M20). Every chunk is also spooled to disk for crash recovery (M15). `AudioTapProcessor` also supports an optional live-sample callback (v1.2) that tees each converted chunk to a streaming consumer as it arrives, alongside the normal accumulate-and-return-on-`stop()` behavior — purely additive, so a non-streaming dictation's capture path is unchanged.
2. **Transcription** — a `TranscriptionEngine` protocol abstracts the ASR backend, now four: Parakeet TDT 0.6B v3 via FluidAudio (default), Whisper large-v3-turbo via WhisperKit (multilingual), Nemotron 3.5 Multilingual streaming via FluidAudio ("Live (Beta)," v1.2, opt-in — see below), or Apple's own on-device `DictationTranscriber` ("Instant," M23 — no EchoNode-managed download; `AppleSpeechTranscriptionEngine` resolves `DictationLanguage.isoCode`'s bare language codes to a real region-qualified locale via `DictationTranscriber.supportedLocale(equivalentTo:)`, M38.1 — a raw `Locale(identifier: "nl")` reproducibly fails). Models are downloaded in-app to `~/Library/Application Support/EchoNode/Models`. An opt-in vocabulary-boosting pass (M22, `Core/Transcription/VocabularyBoosting/`) runs after transcription: acoustic CTC rescoring against saved terms for Parakeet/Nemotron (a second auxiliary model), a decode-time prompt hint for Whisper, or (M38) `AnalysisContext.contextualStrings` for Apple Speech (no download, applied at the same `SpeechAnalyzer` call site) — all no-ops when the feature is off or no terms are saved. Both `DictationOutcomeBuilder` (live dictation) and `FileTranscriptionCoordinator` (file transcription, fixed M38.1 — previously always passed `terms: []`) resolve and pass vocabulary terms the same way. `WhisperHallucinationFilter` (M31) runs on Whisper's raw output only, collapsing the repetition loops this model family's autoregressive decoder can fall into on long or ambiguous audio — a failure mode Parakeet/Nemotron's TDT (transducer) architecture doesn't share, so the filter stays local to `WhisperKitTranscriptionEngine` rather than joining the shared enhancement pipeline below. `NemotronArtifactFilter` (M37) is the equivalent for Nemotron streaming: FluidAudio's own tokenizer strips its `<xx-XX>` language-tag tokens before returning text, but leaves any other bracketed special token (in practice, just `<unk>`, confirmed by auditing the real downloaded vocabulary) to leak through — `NemotronStreamingEngine.finishSession()` strips it defensively on the way out.
3. **Enhancement** — `EnhancementPipeline` runs every transcript through: self-correction resolution, filler-word removal, the "press enter" command, personal dictionary and voice snippet replacement, then normalization and spoken-list formatting. It's pure and fully unit-tested (`Core/Enhancement/`) and is the always-available fallback. Four of those stages are language-aware (`EnhancementLanguage`, M12, extended M21) — English, Dutch, German, French, and Spanish each have their own cue-word tables (filler words, self-correction cues, the enter command, list ordinals; German/French/Spanish are conservative and not yet native-speaker verified); any other explicitly selected language skips these stages entirely rather than guessing with the wrong-language table. The `detectedCode` `EnhancementLanguage.resolve`/`PolishPromptBuilder.languageHint` both take as a fallback behind an explicit language selection comes from `TranscriptLanguageDetector` (M36) — a single, engine-agnostic `NLLanguageRecognizer`-based signal computed from the finished transcript's own text in the shared post-transcription path (`DictationOutcomeBuilder`, `CommandModeCoordinator`), replacing reliance on whichever ASR engine happened to report its own detected language (previously only Whisper and Nemotron did, and unevenly). Normalization's sentence-casing (auto-capitalize, auto-terminal-punctuation) is skipped for apps assigned the "Code" category (M24, `isCodeContext`), since both corrupt a dictated identifier. On top of it, `FoundationModelsPolisher` optionally rewrites the result using Apple's on-device Foundation Models (macOS 26+) — cleanup intensity, tone per app category (five tones since M24: Formal/Casual/Very Casual/Excited/Literal), a global user-authored "standing instruction" applied to every call (M29, Settings → AI Polish — instructed to stay subordinate to the critical rules below, though live testing found that's not fully enforceable, see `docs/RESEARCH.md`'s M29 entry), and context from text already in the field — availability-gated on every call and never load-bearing: any unavailability or failure falls back to the rule pipeline's output silently (ADR 0003). Two defensive cleanups run on the model's raw output afterward: stripped markdown emphasis the model occasionally adds despite being told not to (v0.9.1), and a stripped leaked conversational preamble ("Sure! Here's the rewritten text:") the "Excited" tone reliably produces despite an explicit rule against it (M29) — both live-observed leakage modes prompt wording alone couldn't close.
4. **Insertion** — Accessibility (AXUIElement) direct insertion into the element that was focused when capture ended (pinned then, M27 — not re-read after transcription/AI-polish/rewrite, which could otherwise land text wherever focus has since drifted to) where possible; clipboard paste (save → ⌘V → restore) as fallback, with per-app quirk handling, skipped if the frontmost app has changed since capture (M27 — a synthesized paste keystroke can't target a specific element the way AX insertion can, so it isn't attempted against a context that's no longer trustworthy). Every dictation with recognized text is also recorded to a searchable SwiftData history, independent of whether insertion itself succeeded.

```mermaid
flowchart LR
    hotkey[Fn hold, mouse button, or toggle] --> audio[AVAudioEngine 16kHz]
    audio --> vad[Silero VAD]
    vad --> asr[TranscriptionEngine: Parakeet, Whisper, Nemotron, or Apple]
    asr --> boost[Vocabulary boosting, opt-in]
    boost --> rules[EnhancementPipeline: corrections, fillers, press-enter]
    rules --> dict[Dictionary and snippet replacement]
    dict --> polish[FoundationModelsPolisher: intensity, tone, context]
    polish --> insert[AX insert or paste into focused app]
    insert --> history[(SwiftData history)]
```

Two more entry points reuse this same engine/enhancement machinery without a live recording: **file transcription** (M17, `FileTranscriptionCoordinator`) transcribes an existing audio file — normalization only, no cleanup pipeline/AI polish/vocabulary boosting — to a sibling `.txt` and the clipboard; **Transforms and Casing** (M16/M24, `CommandModeCoordinator` + `TransformRunner`) rewrite or re-case the current selection with no capture step at all.

## Streaming transcription (v1.2, opt-in)

Selecting the "Live (Beta)" engine changes *how* transcription happens, not what happens after it. `StreamingDictationController` (`App/`) owns a live session's lifecycle — `begin(language:)` starts it and returns the tap callback `AudioCaptureService.start(onSamples:)` needs, `finish()` closes it into a `Transcript` (including the language Nemotron itself detected) — deliberately separate from `DictationCoordinator`, which still owns everything downstream. Audio chunks flow through an `AsyncStream` to guarantee arrival order, and `finish()` drains it fully before closing the session (M25 review fix). `DictationCoordinator` locks in the engine/language decision once, in `beginDictation()` (not re-derived at end time, since a session's language can't change once audio is flowing into it), awaits the streaming begin work before any end-path teardown can race it (M25 review fix — see `docs/REVIEW-2026-07-17.md`), and branches at exactly two points: how the `Transcript` is obtained (`streamingController.finish()` vs. `ModelManager.transcribe(...)` + VAD trim, both inside `DictationOutcomeBuilder`), and whether the HUD shows live text. Both paths converge on the same `DictationEnhancer.enhanceAndPolish` — the cleanup pipeline and AI polish are identical either way, run once on the final text.

Audio reaches `NemotronStreamingEngine` (`Core/Transcription/`) as `[Float]` sample arrays, never `AVAudioPCMBuffer` — deliberately, since a class-typed buffer crossing a plain `async func` boundary before an actor call trips Swift 6's region-based sending checker even when the crossing is provably safe (found during the research spike; see `docs/RESEARCH.md`'s v1.2 entry). `NemotronStreamingEngine` also conforms to the plain `TranscriptionEngine` protocol (a `beginSession`/`appendSamples`/`finishSession` round trip in one call), purely so `ModelManager`'s existing prepare/download/status/removeDownload machinery works uniformly across all four engines — `DictationCoordinator` never calls that conformance method directly for live dictation.

## UI surfaces

- **MenuBar** — `MenuBarExtra` scene; status, start dictation, and entry points to every other surface. The app is `LSUIElement` (no Dock icon).
- **HUD** — floating recording pill (non-activating `NSPanel`) with live level waveform and pipeline state; it never takes focus from the target app. Draggable (`isMovableByWindowBackground`) and remembers its position across launches; double-click resets it. While a streaming (v1.2) dictation is active, it expands to show growing live text (`AppState.liveTranscript`, head-truncated) instead of the waveform — sized once at the start of the dictation, not continuously as the text grows.
- **Scratchpad** (M8) — a real, key-able floating `NSPanel` (`ScratchpadWindowController`) toggled by a global shortcut (Option+S by default); the opposite of the HUD's non-activating panel, since the user types directly into it and dictation must be able to insert into it via Accessibility like any other app.
- **Settings** — a native sidebar-navigated settings window (M35; a classic top icon toolbar through M34), 12 tabs as of M34: General, Dictation, Transcription, AI Polish, Dictionary, Transforms (M16), Vocabulary (M22), Per-App Settings, History, Insights (M18), About, Experimental (M34). Each tab is its own file (`UI/Settings/`); `SettingsView.swift` holds a `NavigationSplitView` with a `List` sidebar (colored icon tiles, System Settings-style, locked open via `columnVisibility: .constant(.all)` plus `.toolbar(removing: .sidebarToggle)`) and a `switch`-dispatched detail pane — a hand-built `NavigationSplitView` rather than `TabView`'s `.tabViewStyle(.sidebarAdaptable)` because that style's sidebar column width can't be widened, truncating longer Dutch labels. Tabs are programmatically selectable via `AppDependencies.selectedSettingsTab`. The window is one fixed `800×640` size regardless of tab (not resized per tab — that could visibly glitch); the three most content-heavy tabs (Dictation, Transcription, AI Polish) scroll internally past that height, same as System Settings itself does for its longer panes. The sidebar has an inline `.searchable` field (`SettingsView.searchIndex`, ~33 real control labels mapped to their owning tab) that narrows the list to matching tabs with the specific matched label(s) shown beneath each.
- **Onboarding** — first-launch flow that requests Microphone and Accessibility permissions and (for ad-hoc local builds only, detected at runtime via `AppInfo.isAdHocSigned`) explains the re-grant caveat.

Settings and onboarding windows get help becoming key via `WindowActivation` (`App/`) — an `LSUIElement` app's plain `NSWindow`s are unreliable at taking keyboard focus, so the app briefly promotes itself to a regular activation policy while one is open.

## Localization

The UI ships in English (source language) and Dutch via a single hand-authored String Catalog, `EchoNode/Resources/Localizable.xcstrings` (v0.10.0). macOS picks the language automatically from System Settings → General → Language & Region; there is no in-app switcher. Every new user-facing string needs matching `en`/`nl` entries in the catalog in the same commit (see `AGENTS.md`). Text embedded in Foundation Models prompts (`PolishPromptBuilder`/`CommandPromptBuilder` internals, `DictationLanguage.englishName`) deliberately stays English regardless of UI language.

## Storage

- **SwiftData** for dictation history (`DictationHistoryEntry`), personal dictionary corrections (`DictionaryEntry`), voice snippets (`VoiceSnippet`), app-category assignments (`AppCategoryAssignment`), per-app overrides plus their nested site rules (`AppOverride`/`URLOverride`, M8/M19), saved Transform presets (`TransformPreset`, M16), and saved vocabulary terms (`VocabularyTerm`, M22) — eight model types as of M24. One `ModelContainer` is built in `AppDependencies` and shared by the non-view stores (`HistoryStore`, `DictionaryStore`, `SnippetStore`, `AppCategoryStore`, `AppOverrideStore`, `TransformStore`, `VocabularyStore` — used from the coordinators) and the Settings scene's `@Query`-based tabs.
- **UserDefaults** (wrapped by the observable `SettingsStore`, keys centralized in `SettingsStore.Keys`) for simple preferences — including the scratchpad's own text content (M8): a single blob, so a SwiftData model would be overkill.
- **os.Logger** unified logging with fixed categories: `app`, `audio`, `asr`, `insertion`, `ai`.

## App state

`AppState` (`@Observable`, main-actor) owns the dictation phase state machine:

```text
idle → recording → transcribing → inserting → idle
```

Transitions are validated (`AppPhase.canTransition(to:)`) so illegal jumps (e.g. `idle → inserting`) are rejected and logged. `DictationCoordinator` drives the full dictation loop: hotkey edges (mapped through the pure `HotkeyIntentMapper`) start and stop capture, VAD trimming + transcription + the enhancement pipeline run under `transcribing`, and a non-empty result (or a standalone "press enter") moves through `inserting` (insertion + history recording) before settling back to `idle`. A silent, empty, or failed transcription skips straight from `transcribing` to `idle`. `CommandModeCoordinator` (M7) drives an equivalent loop over the same `AppState` — since both check `phase == .idle` before starting, they're mutually exclusive by construction, not by an explicit lock. Each coordinator tracks its own `isDictating`/`isRunning` flag locally (not derived from the now-shared phase) so the UI can tell which one actually started a given recording. The state machine itself stays pure and unit-tested.

Dependencies are constructed in one place (`AppDependencies`) and handed to views via the environment — no globals, so tests can build their own graph. One deliberate, narrow exception since M30: `AppDependencies.shared`, a `private(set) static var` set once at the end of `init()`, exists solely so App Intents (below) — which run outside the SwiftUI view hierarchy and have no `@Environment` — can reach the running app's state.

## App Intents (M30)

`App/Intents/` exposes three `AppIntent`s — `StartDictationIntent`, `StopDictationIntent`, `TranscribeAudioFileIntent` — discoverable in Shortcuts/Spotlight/Siri via `EchoNodeShortcuts: AppShortcutsProvider`. All three declare `supportedModes: .background` (macOS 26), so `perform()` runs without activating or foregrounding EchoNode — the load-bearing property for a menu-bar (`LSUIElement`) app, verified live: the frontmost app stays frontmost across a real `shortcuts run`. `StartDictationIntent`/`StopDictationIntent` call `DictationCoordinator`'s deterministic `startDictation()`/`stopDictation()` (added alongside the existing hotkey-driven `toggleDictation()`); `TranscribeAudioFileIntent` reuses `FileTranscriptionCoordinator.transcribeFile(at:)` (M17) unchanged and returns the transcript text via `ReturnsValue<String>`.

## Per-app overrides (M8)

`AppOverrideStore` resolution happens at two different points in each coordinator's loop, deliberately not one: the "disabled for this app" check runs in `beginDictation`/`beginCommand`, against the frontmost app read right then — there's no point starting capture at all for an app the user has silenced. Engine/language/cleanup-intensity overrides resolve later, right before transcription starts (the same point `DictationCoordinator` already read the frontmost bundle ID for M6's per-category tone) — reusing that read rather than re-querying `NSWorkspace` a second time. Every resolution method takes the global `SettingsStore` value as an explicit `fallback:` parameter, so a call site never needs to know whether an override exists.

## Directory layout

```text
EchoNode/                  App source (directory glob in project.yml — new files are picked up by `xcodegen generate`)
├── App/                   @main entry, AppState (phase machine, incl. liveTranscript v1.2), AppDependencies (DI), both coordinators, StreamingDictationController (v1.2), DictationEnhancer (M19), DictationOutcomeBuilder (M25), CaptureOutcome, CommandOutcome (M24), TransformRunner (M24), WindowActivation, AppInfo, StatusMessageFormatting
│   └── Intents/           StartDictationIntent, StopDictationIntent, TranscribeAudioFileIntent, EchoNodeShortcuts, EchoNodeIntentError (M30)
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
│   ├── Transcription/     TranscriptionEngine protocol, Parakeet v3 + WhisperKit + Nemotron streaming (v1.2) + Apple Speech (M23) backends, ModelManager, VocabularyBoosting/ (CTC rescoring, M22)
│   ├── Insertion/         AX direct insertion + clipboard-paste fallback, per-app strategy selection, FocusedAXElement
│   ├── History/           SwiftData DictationHistoryEntry model + HistoryStore, HistoryInsights (M18)
│   ├── Enhancement/       EnhancementPipeline + rule stages, CasingConverter (M24), FoundationModelsPolisher, Dictionary/Snippet/AppCategory models + stores
│   ├── Command/           CommandPromptBuilder + CommandModelSession (Command Mode's instruction-following step, M7), TransformPreset + TransformStore (saved rewrite presets, M16)
│   ├── AppOverrides/      SwiftData AppOverride + URLOverride models + AppOverrideStore — per-app disable/engine/language/intensity (M8), nested per-site rules (M19)
│   └── Apps/              InstalledApplicationDirectory — scans /Applications for the bundle-ID picker + history app names (M13)
EchoNodeTests/             Unit tests (Swift Testing)
Support/                   Generated Info.plist + entitlements (gitignored; source of truth is project.yml)
scripts/                   bootstrap.sh and future automation
.github/workflows/         ci.yml (every push/PR) and release.yml (version tags, M9) — see docs/SIGNING.md
docs/                      This documentation and ADRs in docs/decisions/
```
