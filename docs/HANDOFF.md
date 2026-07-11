# Agent handoff

Read this first if you are picking up development. It captures the current state, knowledge from previous work phases that is not obvious from the code, and exactly what to do next.

**Last updated:** 2026-07-12, end of M4 (insertion + history milestone complete, tag `v0.4.0`). Phase 2 (the core dictation loop) is done. Working one milestone per review round at the owner's request.
**Keep it current:** update this file (state, gotchas, "next up") as part of the final commit of every work phase.

## Where things stand

- **Done:** M0 (bootstrap), M1 (app shell), M2 (capture), M3 (transcription), M4 (insertion + history) — **the core dictation loop is complete.** Hold Fn (or a custom shortcut) → speak → release → audio is captured, VAD-trimmed, transcribed, inserted into the frontmost app's focused field (AX, falling back to clipboard paste), and recorded to a searchable history in Settings. M5 onward is polish/extension work, not core-loop plumbing.
- **Signing:** Developer ID + notarization secrets (`MACOS_CERTIFICATE`, `MACOS_CERTIFICATE_PASSWORD`, `APPLE_TEAM_ID`, `NOTARY_KEY_ID`, `NOTARY_ISSUER_ID`, `NOTARY_KEY`) are set on the GitHub repo as of 2026-07-11 (owner did this himself per `docs/SIGNING.md` — an agent never saw the values). The M9 release workflow that consumes them doesn't exist yet; `gh secret list` confirms names only.
- **Repo:** `jmpijll/echonode` (must stay **private**), branch `main`, linear history of conventional commits, tags through `v0.4.0`, CI green on `macos-26`.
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

## Next up: M5 Cleanup pipeline v1 (dictionary, snippets, deterministic rules)

The core dictation loop (M2–M4) is done — this is where EchoNode starts differentiating on output quality rather than plumbing. Tag `v0.5.0` when M5 completes.

**M5 Cleanup pipeline v1** (`EchoNode/Core/Enhancement/`)

- Deterministic rule pipeline: filler-word removal ("um", "uh", "like"), self-correction handling ("no wait, I mean…" → keeps only the correction), punctuation insertion, list formatting. Keep this pure and heavily unit-tested per `AGENTS.md`/`docs/RESEARCH.md` — it's the always-available fallback the AI polish (M6) degrades to when Apple Intelligence is unavailable, so it must work standalone and be trustworthy on its own.
- Personal dictionary: manual entries (Settings → Dictionary, currently a placeholder tab) plus auto-learning from corrected spellings — needs a decision on what "correction" means without Command Mode (M7) yet; may need to defer auto-learning to M7 and ship manual-only dictionary now.
- Voice snippets: a spoken cue expands into full formatted text (e.g. saying "my email" outputs a stored email address).
- "Press enter" spoken command: stripped from the transcript, sends an Enter keystroke instead (reuse `InsertionService`'s ⌘V-style CGEvent posting pattern for the Enter key synthesis).
- Wire the pipeline into `DictationCoordinator`: it slots between transcription and insertion — `CapturedDictation.transcript` becomes the pipeline's input, its output is what `InsertionService.insert` and `HistoryStore.record` receive. Consider whether history should store both raw and cleaned text (useful for debugging false-positive filler removal) or just the final text — the schema currently only has one `text` field, so this needs a decision, not just an assumption.

Constraints unchanged: unit tests must not require Microphone/Accessibility grants (CI has none); keep the rule pipeline itself dependency-free and pure so it's exhaustively testable.

## Implementation facts you would otherwise rediscover slowly

- **Project generation:** scheme `EchoNode`, targets `EchoNode` + `EchoNodeTests`. Source dirs are globbed — after adding files run `make generate`; `project.yml` only changes for new SPM packages, entitlements, or build settings. `Support/Info.plist` and `Support/EchoNode.entitlements` are generated and gitignored.
- **DI:** `AppDependencies` (`@Observable`, MainActor) is the composition root, created once as `@State` in `EchoNodeApp`, passed via `.environment(dependencies)`; views read `@Environment(AppDependencies.self)`. Add new services as `let` properties there so tests can build their own graph.
- **State machine:** `AppState.transition(to:)` validates against `AppPhase.canTransition(to:)` (idle → recording → transcribing → inserting → idle, plus aborts back to idle). It returns `Bool` and logs rejections. Drive all phase changes through it; never set the phase directly.
- **Settings:** `SettingsStore` wraps an injectable `UserDefaults` with write-through observable properties; keys are centralized in `SettingsStore.Keys`. Launch-at-login is read live from `SMAppService.mainApp.status`, deliberately not persisted.
- **Windows:** onboarding is a `Window` scene (`WindowID.onboarding`) auto-presented at first launch via `defaultLaunchBehavior`; reopen with `openWindow(id:)` (menu item "Setup & Permissions…"). Permission state re-checks go through `PermissionsService.refresh()` polling. Settings tabs are programmatically selectable via `AppDependencies.selectedSettingsTab` (`SettingsTab` enum, not persisted) bound into `TabView(selection:)` — the menu bar's "Open History" sets it before calling `openSettings()`; follow the same pattern for any future "jump to a specific tab" action.
- **Concurrency:** Swift 6 language mode with `SWIFT_DEFAULT_ACTOR_ISOLATION: MainActor` (Xcode 26 defaults). Mark pure value types `nonisolated`. Non-main-actor types need deliberate annotation — `AudioTapProcessor` (M2) is `nonisolated` + `@unchecked Sendable`, converter confined to the serial tap callback, cross-thread state behind a `Mutex`; both transcription engines (M3) are plain `actor`s wrapping their non-Sendable backend types (FluidAudio's `AsrManager` is already an actor; WhisperKit's `WhisperKit` class is confined inside our own actor).
- **Capture stack (M2):** `DictationCoordinator` (in `App/`) is the loop conductor — hotkey edges → `HotkeyIntentMapper` (pure, tested) → `AppState` transitions → `AudioCaptureService` → `SpeechClipper`/VAD → transcription. The Fn tap auto-follows the Accessibility grant and the `fnKeyEnabled` setting via `withObservationTracking` re-arming in the coordinator; nothing else needs to call refresh. The HUD is a `.nonactivatingPanel` that must never gain key focus — don't add controls to it without revisiting that.
- **VAD:** `SileroVoiceActivityDetector` lazily creates FluidAudio's `VadManager` on first dictation; the model downloads to `ModelStorage.appSupportDirectory` (FluidAudio appends `Models` to the directory you pass). VAD failure fails open to untrimmed audio; pure silence, or trimmed speech under 300ms (`DictationCoordinator.minimumTranscribableSamples` — Parakeet's floor), maps to `CaptureOutcome.silence`. Tests use fakes behind `VoiceActivityDetecting` — never construct `VadManager` in tests.
- **Transcription (M3):** `TranscriptionEngine` protocol (`Core/Transcription/`) — `prepare(progress:)` downloads+loads, `transcribe(_:language:)` runs inference. `ModelManager` (MainActor) owns both engine instances and is the single place that tracks `.notDownloaded/.downloading/.ready/.failed` per engine; it caches "ready" in `SettingsStore` so a restart doesn't show "not downloaded" while the files are actually still on disk (a stale `true` self-heals — `prepare()` just re-downloads if they're gone). `AsrModels.downloadAndLoad(to:)`'s `directory` param is unintuitive: it discards the URL's last path component and substitutes FluidAudio's own repo folder name, so `ParakeetTranscriptionEngine.modelDirectory` appends a throwaway last segment on purpose — read that comment before changing it. `DictationLanguage` is an app-level ISO-code wrapper (not either engine's own language type) currently scoped to Parakeet v3's 25 languages; growing it for Whisper's fuller list is a clean follow-up, not a redesign.
- **Insertion (M4):** `InsertionService` (`Core/Insertion/`) tries `kAXSelectedTextAttribute` on the system-wide focused element first (replaces the selection / inserts at the caret — simpler and more broadly supported than manipulating the full field value + a range), then falls back to a save/paste/restore clipboard cycle with a synthesized ⌘V (`CGEvent`, physical keycode 9, posted at `.cghidEventTap`). Which strategies to try for a given frontmost bundle ID is decided by the pure, tested `InsertionStrategySelector` — its `pasteOnlyBundleIDs` table is empty in v1; add entries there (not inside `InsertionService`) as quirky apps are found manually. Only the pasteboard's *string* type is saved/restored — rich clipboard content (image, file) is lost across a dictation; a known, documented limitation, not a bug if it comes up.
- **History (M4):** `DictationHistoryEntry` (`Core/History/`, `@Model`) + `HistoryStore` (thin `ModelContext` wrapper). `AppDependencies` builds one `ModelContainer` for the whole app and attaches it to the Settings scene via `.modelContainer(dependencies.modelContainer)` so the History tab's `@Query` and `HistoryStore`'s direct `ModelContext` access stay in sync — don't build a second container anywhere. Container creation falls back to an in-memory store (logged, not fatal) rather than crashing the app if the on-disk store is unavailable. Only non-empty transcripts get inserted + recorded; insertion failure is logged but never blocks the history write, so a dictation is never silently lost even if it couldn't land in the target app.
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
- **`swiftlint:disable` inline comments break if you add explanatory text after the rule name on the same line** — `// swiftlint:disable:this force_cast — because X` fails with "Superfluous Disable Command" (SwiftLint tries to parse every word after `force_cast` as another rule name). Put the explanation on the line *above* the disable comment instead; the disable comment itself should contain only rule names. Bit twice in M4 (`InsertionService.swift`, `AppDependencies.swift`) before landing on this.
- **CI economies:** one `build-for-testing` + `test-without-building`; SPM cache keyed on `project.yml` (no `Package.resolved` in git because the `.xcodeproj` is generated). Keep CI network-free beyond Homebrew/SPM.

## Environment (owner's machine)

Apple M4, 16 GB RAM, macOS 26.5.1 (Tahoe), Xcode 26.6, `gh` authenticated as `jmpijll`. Homebrew has `xcodegen`, `swiftlint`, `swiftformat`, `create-dmg`.

## Manual verification checklist for M4 (owner)

Rebuilds drop TCC grants, so after building: menu bar → "Setup & Permissions…" → re-grant Microphone and Accessibility. Then:

1. Open TextEdit (or any native app), click into a document, hold Fn and dictate a sentence, release — the transcribed text should appear right at the cursor, and the pill/menu-bar flow you already know from M2/M3 still applies (recording → processing → done).
2. Try the same in a few different app types if you have them handy — a web browser text field (e.g. a Gmail compose box), a chat app, a terminal — to see AX succeed or fall back to paste. It's fine if some apps need the paste fallback; that's the designed behavior, not a bug. Note any app where insertion fails outright (neither AX nor paste lands text) — that's a candidate for `InsertionStrategySelector.pasteOnlyBundleIDs`.
3. Check the clipboard after a paste-fallback dictation: whatever you had copied before should be restored (not left as the dictated text).
4. Menu bar → "Open History" → Settings opens directly on the History tab, showing the dictation(s) you just made, newest first.
5. Settings → History: type in the search field to filter by text; click the copy icon on a row and paste elsewhere to confirm it copies that entry's text; delete a single row (swipe or the list's delete affordance); "Clear All" empties the list back to the "No Dictations Yet" empty state.
6. Quit and relaunch the app — history should still be there (it's persisted to disk, not in-memory) unless you saw an "in-memory history store" warning in Console.app (would indicate the on-disk SwiftData store failed to open — worth investigating if seen).
7. Dictate something very short/silent — confirm no insertion happens and no history entry is created (only non-empty transcripts should reach either).

## After Phase 2 (M5 onward)

M5 (rule cleanup pipeline, dictionary, snippets) → M6 (Foundation Models polish) → M7 (Command Mode) → M8 (scratchpad + extras) → M9 (release pipeline — signing secrets are already in place, see "Where things stand" — icon, `v0.9`). Details in `docs/ROADMAP.md`; parity targets in `docs/RESEARCH.md`.
