# Roadmap

Milestones are completed in order; each ends with a tag. Status is kept current here and in the README table.

## M0 — Bootstrap

- [x] Private repo `jmpijll/echonode` on `main`
- [x] XcodeGen project definition (`project.yml`), bootstrap script, Makefile
- [x] SwiftLint + SwiftFormat configuration
- [x] Lean CI on `macos-26` (build, test, lint)
- [x] Docs skeleton: README, CHANGELOG, ARCHITECTURE, ROADMAP, DEVELOPMENT, SIGNING, RESEARCH
- [x] ADRs 0001–0005 and AGENTS.md

## M1 — App shell (`v0.1.0`)

- [x] Menu-bar app (`MenuBarExtra`, LSUIElement) with status and placeholder actions
- [x] `AppState` dictation phase state machine (idle/recording/transcribing/inserting)
- [x] Settings window: General, Dictation, Models, Dictionary, History, About tabs
- [x] Onboarding: welcome → microphone permission → accessibility permission → done
- [x] `PermissionsService` with re-check support (ad-hoc builds lose TCC grants on rebuild)
- [x] Launch at login via `SMAppService`
- [x] Unit tests: state machine, settings store, permission state mapping

## M2 — Capture (`v0.2.0`)

- [x] Fn hold detection (CGEventTap) + configurable hotkeys (KeyboardShortcuts)
- [x] AVAudioEngine 16 kHz capture
- [x] Silero VAD via FluidAudio
- [x] Floating recording pill with live waveform/state

## M3 — Transcription (`v0.3.0`)

- [x] `TranscriptionEngine` protocol
- [x] Parakeet TDT 0.6B v3 via FluidAudio (default engine)
- [x] Whisper large-v3-turbo via WhisperKit (multilingual option)
- [x] Model download manager with progress UI (models to `~/Library/Application Support/EchoNode/Models`)
- [x] Language selection

## M4 — Insertion + history (`v0.4.0`)

- [x] AX direct insertion into focused element
- [x] Clipboard-paste fallback with clipboard restore
- [x] Per-app quirk handling
- [x] Searchable dictation history (SwiftData)

## M5 — Cleanup pipeline v1 (`v0.5.0`)

- [x] Deterministic rules: fillers, self-corrections, punctuation, list formatting
- [x] Personal dictionary (manual entries; auto-learning from Command Mode corrections was added later, in the `v0.7.1` fix pass)
- [x] Voice snippets
- [x] "Press enter" spoken command
- [x] Heavy unit tests (pure logic core) — 40 tests across the enhancement pipeline alone

## M6 — AI polish (`v0.6.0`)

- [x] Foundation Models integration (availability-gated)
- [x] Auto Cleanup intensity levels
- [x] Tone per app category (Personal/Work/Email/Other)
- [x] Context-aware output (surrounding text)
- [x] Graceful fallback to rule pipeline

## M7 — Command Mode (`v0.7.0`)

- [x] Selection capture via AX
- [x] Spoken instruction → rewrite/replace selection
- [x] Inline generation when nothing is selected

## M8 — Scratchpad + extras (`v0.8.0`)

- [x] Floating scratchpad window
- [x] Per-app overrides (disable, engine, language, cleanup intensity)
- [x] Sound feedback
- [x] Mute system audio while dictating

## M9 — Release pipeline + polish (`v0.9.0`)

- [x] Release workflow: DMG on tag, env-gated Developer ID signing/notarization
- [x] App icon
- [x] Docs final pass
- [x] `v0.9` release

## M10 — Localization (`v0.10.0`)

Added after the roadmap above was declared feature-complete, as the first feedback-driven milestone:

- [x] English/Dutch String Catalog (`EchoNode/Resources/Localizable.xcstrings`), following the macOS system language automatically
- [x] Locale-invariant `DictationLanguage.englishName` so the AI polish language hint never gets translated

## Post-M9 fix passes (no milestone)

`v0.9.1` (launch crash, AI polish translating/answering, text pass, model download UX), `v0.9.2` (model-readiness bug breaking dictation after relaunch), and `v0.10.1` (Settings window overflow/clipping/borderless-fields) — each documented in `CHANGELOG.md` and `docs/HANDOFF.md`.

## M11 — Nothing fails silently (`v0.11.0`)

The first milestone from the 2026-07-15 full review ([`docs/REVIEW-2026-07-15.md`](REVIEW-2026-07-15.md)): every way the app could decline or fail without saying anything now gets a visible, friendly, localized status.

- [x] Fixed the Dutch-localization key mismatch on the "Setting up speech recognition" status
- [x] Stripped leading stray ASR punctuation surviving the cleanup pipeline
- [x] Friendly status for missing microphone permission and capture-start failure, in both coordinators
- [x] `LocalizedError` conformance on `TranscriptionError`/`AudioCaptureError` so a raw error type can never reach the user again
- [x] Quitting mid-recording now stops capture and unmutes system audio first
- [x] Long transcript previews and error messages truncate in the menu bar status line
- [x] Stale menu bar status (from an earlier session) is hidden after 10 minutes
- [x] Clear All history now asks for confirmation

## M12 — Dutch-first dictation quality (`v0.12.0`)

The second milestone from the review (§3): the deterministic cleanup pipeline only ever recognized English cue words. Real Dutch dictation history showed every one of these gaps directly.

- [x] Dutch filler words (eh, ehm, uhm, euh)
- [x] Dutch self-correction cues (nee wacht, ik bedoel, beter gezegd, and others)
- [x] Dutch "press enter" phrases, plus a live-observed bare "Enter" spoken as its own sentence
- [x] Dutch list ordinals, plus a live-observed "Op N staat/is …" positional pattern
- [x] No-signal (Parakeet + Auto-detect, the default) now checks both English and Dutch cues instead of English only
- [x] An explicitly selected third language skips these rule stages entirely rather than risking real words being stripped by the wrong-language table
- [x] A dictation that's entirely a dictionary/snippet cue no longer gets its expansion corrupted with forced casing/punctuation

## M13 — Native polish (`v0.13.0`)

The third milestone from the review (§4): closing the gap between "works" and "feels finished."

- [x] Per-tab Settings window sizing, measured against each tab's real content, replacing one fixed height for all eight
- [x] App picker (icon + name suggestions) for bundle-ID fields in AI Polish and Per-App Settings, plus a duplicate-assignment guard
- [x] Dynamic, pulsing menu bar icon while recording/processing
- [x] Real app icon in the About tab
- [x] History rows show app/duration/engine metadata, plus a copy-original-text button when it differs from the final text
- [x] Scratchpad empty-state placeholder
- [x] HUD flicker fix (idle content no longer flashes for one frame as a dictation ends)
- [x] Model download shows "Finishing setup…" instead of a stuck-looking progress bar during the post-download load
- [ ] Shortcut recorder Dutch-placeholder truncation — investigated, confirmed to be a hardcoded limit in the third-party `KeyboardShortcuts` package with no public override; not fixed, documented in `docs/HANDOFF.md`
- [ ] "Remove download" for a downloaded model — deferred; the real on-disk model directory name doesn't match what this app's code computes, and the actual path resolution goes through the FluidAudio SDK's internal `ModelHub` in a way not safely predictable from outside without risking a wrong deletion; needs its own careful pass

## M14 — v1.0 readiness (`Unreleased`)

The fourth and last milestone from the review (§4): update-availability and README polish, ahead of an owner-led full review before `v1.0.0` is tagged.

- [x] "Check for Updates…" menu bar item opens the GitHub Releases page in the browser — no automatic in-app check, since the repo must stay private (see [ADR 0007](decisions/0007-manual-update-check-not-automatic.md))
- [x] README Screenshots section (menu bar, Dictation/AI Polish/About settings tabs)
- [x] README FAQ section
- [ ] Owner's own full hands-on review — **`v1.0.0` is deliberately not tagged yet**; the owner asked to review M14 in full first

## Toward v1.0

Feature-complete since `v0.9.0`. M11–M14 (the full 2026-07-15 review's findings) are done; `v1.0.0` itself is held pending the owner's own review of M14 — see `docs/HANDOFF.md`'s "Where things stand" for the current state.
