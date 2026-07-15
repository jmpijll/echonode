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

## M14 — v1.0 readiness (`v1.0.0`)

The fourth and last milestone from the review (§4): update-availability and README polish, ahead of the `v1.0.0` tag.

- [x] "Check for Updates…" menu bar item opens the GitHub Releases page in the browser — no automatic in-app check, since the repo must stay private (see [ADR 0007](decisions/0007-manual-update-check-not-automatic.md))
- [x] README Screenshots section (menu bar, Dictation/AI Polish/About settings tabs)
- [x] README FAQ section
- [x] Final pre-1.0 review ([`REVIEW-2026-07-15-FINAL.md`](REVIEW-2026-07-15-FINAL.md)) — verification, Wispr Flow parity check, two small fixes
- [x] `v1.0.0` tagged and released

## Toward v1.0 — done

Feature-complete since `v0.9.0`. M11–M14 (the full 2026-07-15 review's findings) and the same-day [final pre-1.0 review](REVIEW-2026-07-15-FINAL.md) are all complete — `v1.0.0` shipped 2026-07-15. What's next lives in "Post-1.0 roadmap (proposed)" below.

---

## Post-1.0 roadmap (proposed)

From the [final pre-1.0 review](REVIEW-2026-07-15-FINAL.md)'s Wispr Flow parity check (July 2026 feature set) plus carried-over items. **Proposals, not commitments** — real user reports always jump this queue, and each item becomes a normal tagged phase when picked up. Ordered within each tier by expected user value.

### Near term (v1.0.x – v1.1) — small, high-polish wins — done, 2026-07-15

All four items below shipped in one post-1.0.0 phase, same day as the `v1.0.0` tag; each is its own commit with its own CHANGELOG entry. Not yet released under a version tag — see `docs/HANDOFF.md` for the current unreleased state.

- [x] **"Remove download" for models** (carried over from M13) — reclaim ~0.5–1.5 GB of disk. Turned out simpler than M13 anticipated for Parakeet: `FluidAudio.Repo.parakeetV3.folderName` is public API, so the real on-disk directory (`Models/parakeet-tdt-0.6b-v3` — empirically re-confirmed against the owner's actual 461 MB download, exact match) is derivable from a pure formula, no need to split `downloadAndLoad` into separate `download`/`load` calls after all. WhisperKit's real folder name *is* only resolvable by capturing its `download()` return value (M13's original read was right about this one) — `WhisperKitTranscriptionEngine` now persists it via `SettingsStore` after every successful `prepare()`, so `removeDownload` still has it after a relaunch; if it's genuinely never been captured (e.g. downloaded before this feature existed), removal safely no-ops rather than guessing. `TranscriptionEngine` gained `modelDirectory: URL? { get async }` and `removeDownload(knownDirectory:) async throws`; "Remove Download" appears on a ready model's row in Settings → Transcription with a confirmation dialog.
- [x] **Repositionable recording pill** — the HUD panel is now draggable (`isMovableByWindowBackground`) and remembers its position across launches, stored in `SettingsStore` as an offset from the default bottom-center position (not an absolute point, so it re-clamps sanely if the screen it was dragged on is no longer active). Double-click resets to the default position. Wispr Flow shipped the same for its Flow Bar in July 2026.
- [x] **Quick language switch in the menu bar** — a "Language" submenu next to Start Command Mode, mirroring `DictationLanguage.selectable`/`.displayName` exactly as the Dictation settings tab's picker does, with a checkmark on the current selection. Wispr Flow: language picker in the Flow Bar, March 2026.
- [x] **Recording length safety cap** — both coordinators now auto-stop a recording after `SpeechTrimming.maximumRecordingDuration` (20 minutes, matching Wispr Flow's own cap) instead of letting the in-memory sample buffer grow forever. The recording ends exactly like a normal release/toggle-off — no special "still dictating?" status; a 20-minute continuous recording is rare enough that the plain "here's what you said" outcome is the right amount of UI for it.

### Feature parity gaps (v1.1+) — the Wispr Flow satellites

- [ ] **Transforms: saved custom rewrite prompts** — user-named Command Mode presets ("Summarize", "Translate to English", "Make it a bullet list") runnable on a selection without speaking the instruction each time. Natural Foundation Models extension of the existing Command Mode plumbing; the highest-value gap. (Wispr Flow: beta, June 2026.)
- [ ] **Local Insights** — a stats view over the history store that already has the data: words dictated, dictation time, estimated time saved vs. typing, per-app breakdown. All local, no telemetry — a privacy-respecting answer to Wispr Flow's cloud dashboard (April 2026).
- [ ] **Whisper mode** — reliable recognition of whispered/quiet speech for shared spaces. Needs a real investigation first: how Parakeet/Whisper accuracy degrades on low-energy input, whether an input-gain boost or a VAD sensitivity profile is enough, or whether this needs a dedicated toggle.
- [ ] **Mouse button push-to-talk** — bind spare mouse buttons (Wispr Flow "Mouse Flow", March 2026). Needs an `otherMouseDown/Up` event-tap path alongside the existing Fn/keyboard ones.
- [ ] **Mid-dictation crash recovery** — spool the recording buffer to a temp file during capture so a crash/force-quit doesn't lose a long dictation; offer to transcribe the recovered audio on next launch.

### Bigger bets (v1.2+)

- [ ] **More cleanup-pipeline languages** — German, French, Spanish cue-word tables at the same verified, conservative bar as Dutch (M12 established the per-language pattern; German "um" is the canonical false-positive to avoid). Best done per-language with a native-speaker check.
- [ ] **Apple SpeechAnalyzer as a third engine** — built into macOS 26, zero download: a "works instantly, no setup" tier below Parakeet, and a fallback while models download. Flagged as a candidate in the original research.
- [ ] **Streaming transcription** — live text in the HUD while speaking, instead of transcribe-on-release. Investigate both SDKs' streaming APIs (WhisperKit has one; check FluidAudio's streaming ASR support) — also the structural fix for long dictations (chunked processing instead of one giant buffer).
- [ ] **Code-aware dictation** — a "Code" app category with casing rules (camelCase/snake_case on request, identifier-friendly formatting) as the local answer to Wispr Flow's Cursor/VS Code integrations. Light version first; deep editor integration only if the user base ever skews technical.
- [ ] **Automatic update check** — becomes viable the moment a public releases-mirror exists (ADR 0007 already sketches the design); revisit alongside any repo-visibility decision.

### Deliberately not pursued (scope guard)

- **Cloud sync, shared/team dictionaries, cross-device scratchpad, remote telemetry** — every one conflicts with the core "nothing ever leaves your Mac" promise. This is the product's moat, not a gap.
- **Windows/iOS/Android ports** — EchoNode is a native macOS app; breadth is Wispr Flow's game.
