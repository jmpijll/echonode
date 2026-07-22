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

Feature-complete since `v0.9.0`. M11–M14 (the full 2026-07-15 review's findings) and the same-day [final pre-1.0 review](REVIEW-2026-07-15-FINAL.md) are all complete — `v1.0.0` shipped 2026-07-15. What's next lives in "Post-1.0 roadmap: working toward v2.0.0" below.

---

## Post-1.0 roadmap: v2.0.0 shipped

From the [final pre-1.0 review](REVIEW-2026-07-15-FINAL.md)'s Wispr Flow parity check plus carried-over items, **updated 2026-07-15 after a post-v1.1 field-research pass** (user complaints across the category, competitor differentiators — see `RESEARCH.md`'s "Post-v1.1 field research" entry for the findings and sources), **restructured 2026-07-16 into numbered milestones** the same way the pre-1.0 roadmap used M0–M14 to build up to `v1.0.0`. `M15` through `M25` built up the same way to a **`v2.0.0`** release, tagged 2026-07-17 — the second major release, closing out this arc the same way M0–M14 closed out the road to `v1.0.0`. **Proposals, not commitments, applied throughout** — real user/beta reports always jumped this queue ahead of whatever was next, and a milestone's scope changed when it was actually picked up more than once (see `docs/HANDOFF.md`'s "Working style" for the specific examples). What's next beyond `v2.0.0` isn't proposed yet — real user/beta reports and the owner's own priorities will drive it, the same way this list itself started.

### Already shipped

**`v1.1.0` (near-term post-1.0 polish, done 2026-07-15)** — all four items below shipped in one post-1.0.0 phase, same day as the `v1.0.0` tag; full detail in `docs/HANDOFF.md`'s "Built in v1.1.0" and `CHANGELOG.md`'s `[1.1.0]` entry.

- [x] "Remove download" for models (carried over from M13)
- [x] Repositionable recording pill
- [x] Quick language switch in the menu bar
- [x] Recording length safety cap

**`v1.2.0` (streaming transcription, done 2026-07-15, tagged 2026-07-16)** — the "Bigger bets" item chosen first, for its wow-factor over a Transforms-first or small-fixes-first v1.2; full detail in `docs/HANDOFF.md`'s "Built in v1.2" and `CHANGELOG.md`'s `[1.2.0]` entry.

- [x] Live (Beta) transcription engine (Nemotron 3.5 Multilingual streaming), opt-in, Parakeet stays default
- [ ] **Open, not a new M** — a fix pass on this already-shipped milestone, not part of the M15+ sequence below: the owner's own first real on-device pass (2026-07-16) found the detected language can be wrong and the first word(s) of a dictation can go missing, both scoped to Live (Beta) + Auto-detect. Diagnosis in progress in `docs/HANDOFF.md`'s "Next up"; picked up whenever the owner's beta-testing report comes back, ahead of M15+ regardless of where that sequence is at.

### M15 — Capture control & reliability (`v1.3.0`) — done, 2026-07-16

Three independent capture-layer improvements, bundled the way M2 originally bundled hotkeys + audio capture + VAD + the recording pill into one milestone. Implemented and verified (`make generate build test lint` green, 200 tests — 5 new `SettingsStoreTests`; both new Settings sections live-verified via screenshot against the real running app, per `docs/HANDOFF.md`'s "Built in M15"). Tagged `v1.3.0` and released the same session.

- [x] **Microphone control** *(field research, 2026-07-15)* — an input-device picker plus a "prefer built-in microphone" option. The single most common hardware complaint across every app in this category: a Bluetooth headset (AirPods especially) as the input device drops macOS into low-bandwidth HFP call mode and transcription accuracy collapses, looking like the app "got dumb" with no hint why. EchoNode currently records from the system-default input with no control at all. Small to build, disproportionate goodwill.
- [x] **Mouse button push-to-talk** — bind spare mouse buttons (Wispr Flow "Mouse Flow", March 2026). Needs an `otherMouseDown/Up` event-tap path alongside the existing Fn/keyboard ones.
- [x] **Mid-dictation crash recovery** — spool the recording buffer to a temp file during capture so a crash/force-quit doesn't lose a long dictation; offer to transcribe the recovered audio on next launch.

### M16 — Transforms: saved custom rewrite prompts (`v1.4.0`) — done, 2026-07-16

Implemented and verified (`make generate build test lint` green, 202 tests; the new Settings tab and menu bar submenu were live-verified against the real running app — add/list/menu-reactivity all confirmed working). Tagged `v1.4.0` and released the same session. One real gap: applying a saved transform to a live text selection (the actual Foundation Models call end-to-end) wasn't exercised — see `docs/HANDOFF.md`'s "Built in M16".

- [x] User-named Command Mode presets ("Summarize", "Translate to English", "Make it a bullet list") runnable on a selection without speaking the instruction each time. Natural Foundation Models extension of the existing Command Mode plumbing; field research confirmed this shape (Superwhisper's custom modes, Willow's AI Mode) is the most-praised power feature in the category, not just a Wispr gap.

### M17 — File transcription, lite (`v1.5.0`) — done, 2026-07-16

Implemented and verified (`make generate build test lint` green, 204 tests — 2 new `AppPhaseTests`). **Menu action, not drag-and-drop** — a real design fork settled with the owner before building: EchoNode has no Dock icon (`LSUIElement`) to drag a file onto, and a dedicated drop-target window was considered and explicitly declined in favor of a plain "Transcribe Audio File…" menu item. Output goes to a sibling `.txt` file plus the clipboard, also settled with the owner over a Scratchpad-insertion alternative. **Live-verified end to end against a real `say`-generated audio file** — transcript exact, sibling `.txt` written, clipboard set, History entry correct (real duration, correct engine) — not just code-reviewed. Tagged `v1.5.0` and released the same session. See `docs/HANDOFF.md`'s "Built in M17".

- [x] *(field research, 2026-07-15)* Drag an audio file onto EchoNode (or a menu action) → transcript, reusing the engines and models already on disk. Deliberately *lite*: single file, plain text out. Batch folders, YouTube URLs, subtitle export, and diarization are MacWhisper's product, not ours — if this item ever wants to grow those, that's the signal it's out of scope.

### M18 — Local Insights (`v1.6.0`) — done, 2026-07-16

Implemented and verified (`make generate build test lint` green, 212 tests — 8 new `HistoryInsightsTests`). Scoped with the owner before building: stats count only entries with a real recorded audio duration (live dictation + file transcription), excluding Command Mode and Transforms, which don't track a duration today — a real fork settled via a clarifying question, not assumed. **Live-verified against the real running app with real history data**: the new Insights Settings tab (a 10th tab, window widened from 720pt to 800pt to fit it with no toolbar overflow) shows correct word counts, formatted dictation time, an estimated time-saved figure, and a per-app breakdown sorted by duration — including the M17 test-transcription entry correctly bucketed under "No app." See `docs/HANDOFF.md`'s "Built in M18".

- [x] A stats view over the history store that already has the data: words dictated, dictation time, estimated time saved vs. typing, per-app breakdown. All local, no telemetry — a privacy-respecting answer to Wispr Flow's cloud dashboard (April 2026).

### M19 — Per-URL browser overrides (`v1.7.0`) — done, 2026-07-16

Research came first, as flagged: reading the frontmost browser's URL turned out to need AppleScript/Apple Events (`tell application id "..." to get URL of current tab of front window`), not the Accessibility API — empirically verified live against real Safari/Chrome/Firefox windows before writing any Settings UI. Safari and the Chromium family (Chrome, Brave, Edge, Vivaldi, Opera, Arc) support it; Firefox genuinely does not (confirmed, not assumed). Implemented and verified (`make generate build test lint` green, 225 tests — 13 new). A real scope fork was settled with the owner before building: site rules nest under a browser's existing per-app override (not a separate global list), matching only entries that already have a tracked audio duration for consistency with M18. **Live-verified end to end against real running app + real browsers**: the macOS Automation permission prompt appeared correctly (showing the custom usage-description text), "Detect Current URL" correctly filled in a real Safari tab's host, the resulting site rule correctly took priority over the app-level override in a live dictation attempt (confirmed via the menu bar's "disabled" status), and deleting the parent app override correctly cascade-deleted the nested site rule. See `docs/HANDOFF.md`'s "Built in M19".

- [x] *(field research, 2026-07-15)* Extend Per-App Settings so a browser can carry site-level rules (Gmail vs. a random tab in the same browser), the way VoiceInk's Power Mode does. Needs AX research first: reading the frontmost browser's URL reliably (and across browsers) is the hard part, not the settings plumbing.

### M20 — Whisper mode (`v1.8.0`) — done, 2026-07-16

Research answered all three of the roadmap's own questions with real evidence, not guesswork: synthetic quiet audio ruled out amplitude/gain as the cause (VAD and Parakeet both handled it fine down to -57 dBFS); a real whispered recording the owner provided then found the actual bug — the app's default VAD threshold (0.85) detected zero speech in it at all, even though Parakeet transcribes the same audio perfectly once given the chance. A threshold sweep against the real recording found 0.3 recovers the whole utterance cleanly. Implemented as a dedicated opt-in Settings → Dictation toggle ("Recognize whispered speech"), not a global default change — a threshold that permissive left on all the time would likely raise false positives during normal dictation. Implemented and verified (`make generate build test lint` green, 227 tests — 2 new `SettingsStoreTests`). **Live-verified against the real recording through the actual shipped code path** (not just the research sweep): `whisperMode: false` reproduces the original bug exactly (silence), `whisperMode: true` recovers the exact correct transcript. See `docs/RESEARCH.md`'s M20 entry for the full investigation and `docs/HANDOFF.md`'s "Built in M20" for the implementation.

- [x] Reliable recognition of whispered/quiet speech for shared spaces. Needs a real investigation first: how Parakeet/Whisper accuracy degrades on low-energy input, whether an input-gain boost or a VAD sensitivity profile is enough, or whether this needs a dedicated toggle.

### M21 — More cleanup-pipeline languages (`v1.9.0`) — done, 2026-07-17

The owner had no native speaker available to check the cue lists before finalizing them (asked directly; a real, useful precedent — see `docs/HANDOFF.md`'s "Working style"), so this shipped as a deliberate departure from M12's "native-speaker check first" bar: conservative, research-backed cue tables for all four cleanup-pipeline stages (filler words, self-correction, "press enter", list ordinals), built to avoid the known false-positive classes on general linguistic knowledge alone (German "um" excluded as a preposition; Spanish "este" excluded as a demonstrative — the same exclusion class, applied proactively rather than found by mistake). **Not yet verified by a native speaker of any of the three** — explicitly flagged for correction from real-world beta-tester reports instead, mirroring the `v1.2.0` precedent of shipping a known-unverified surface for broader signal. Implemented and verified (`make generate build test lint` green, 261 tests — 34 new, including a new `EnhancementLanguageTests.swift` covering `EnhancementLanguage.resolve` directly for the first time). German/French/Spanish were already selectable as transcription languages before this milestone (Parakeet v3, ADR 0002) — no Settings/menu-bar UI changes were needed, since the language picker already iterates every `DictationLanguage.selectable` entry. See `docs/HANDOFF.md`'s "Built in M21" for the exact cue lists and the reasoning behind each exclusion.

- [x] German, French, Spanish cue-word tables at the same verified, conservative bar as Dutch (M12 established the per-language pattern; German "um" is the canonical false-positive to avoid). Best done per-language with a native-speaker check — no native speaker was available this session; shipped conservative instead, flagged for tester verification (see above).

### M22 — ASR-level custom vocabulary (`v1.10.0`) — done, 2026-07-17

Two research passes settled the roadmap's own open question and then went further. Pass 1 confirmed feasibility on the shipped v3 model — via FluidAudio's "Approach 2" (a separate ~97.5 MB CTC encoder), and via the *Stable* path, not the *Beta* one this entry flagged — but found no single convenience API exists for it (the library's own doc example doesn't match the installed `v0.15.5`); the real integration is a 3-pass rescoring pipeline reverse-engineered from FluidAudioCLI's own command. Pass 2, prompted by the owner correctly pushing back that the Live (Beta) streaming engine (the one expected to become the eventual default) mattered more than the batch-only framing pass 1 landed on, found the same pipeline covers Nemotron streaming too — run post-hoc after a session ends (not live, which FluidAudio's own docs advise against for accuracy) using the complete audio `AudioTapProcessor` already retains and the token timings `StreamingNemotronMultilingualAsrManager.finishWithTokenTimings()` already exposes. Separately confirmed WhisperKit has its own unrelated native mechanism (`DecodingOptions.promptTokens`, decode-time conditioning) — no second model, no extra pass, reuses the already-loaded tokenizer. Implemented all three: a new Settings → Vocabulary tab (term list with optional aliases, opt-in toggle, auxiliary-model download/status UI), the shared CTC rescoring subsystem wired into both `DictationCoordinator` outcome paths, and Whisper's prompt-token integration. Implemented and verified (`make generate build test lint` green, 272 tests — 11 new). **Live-verified end to end against the real running app**: the toggle correctly triggered a real ~97.5 MB download against the network, term add/delete persisted and rendered correctly, and the full Dutch localization pass (11 new strings, missed on the first implementation pass and caught before considering this done) was re-verified live in the app's native Dutch UI. See `docs/RESEARCH.md`'s two M22 entries and `docs/HANDOFF.md`'s "Built in M22" for the full architecture.

- [x] *(field research, 2026-07-15)* FluidAudio ships beta custom-vocabulary support (a CTC head biasing recognition); Aqua Voice's recognition-level dictionary shows why this matters: today a misheard name is *corrected afterwards* by our dictionary, but biasing recognition itself would get it right the first time, including inflections the replacement table can't cover. Research-first: the beta is flagged for a different Parakeet variant (`tdtCtc110m`) than the v3 model we ship — feasibility on v3 is the open question. **Answered: yes, feasible, via the Stable (not Beta) path — see above.**

### M23 — Apple SpeechAnalyzer as a third engine (`v1.11.0`) — done, 2026-07-17

Research corrected the roadmap's own framing on two fronts, both found by reading the real macOS 26.5.2 SDK directly rather than trusting docs or web summaries. First: Apple's `Speech` framework ships two ASR modules, and the one every public source discusses (`SpeechTranscriber`) has **no Dutch support at all** — empirically confirmed, contradicting a web search that claimed otherwise. The less-discussed `DictationTranscriber` supports 54 locales including Dutch, and its presets read like they were built for this app's exact use case. Second: "zero download" is conditional, not universal — true for English/Dutch on a Mac that's already used system dictation, but a genuinely new locale still needs a real `AssetInstallationRequest.downloadAndInstall()` call. A real transcription spike (synthetic audio, the same technique M20 used) produced excellent quality in both English and Dutch and surfaced a real integration gotcha (results never report `isFinal`; each update is the whole current text, not a delta). Implemented `AppleSpeechTranscriptionEngine` as a fourth `TranscriptionEngineKind` ("Instant"), batch-style matching Parakeet/Whisper's shape, with no engine-wide download UI (there's nothing EchoNode itself manages to download or remove — a real, documented architectural difference from the other three engines). Implemented and verified (`make generate build test lint` green, 272 tests — unchanged; the other three engines have no unit tests either, since they need real on-device models, so this followed that same live-verification-only precedent). **Live-verified against the real running app**, not just a scratch script: selected "Instant" as the active engine, used the existing "Transcribe Audio File…" menu action (M17) against a real synthesized Dutch audio file, and got a correctly-formatted, grammatically correct Dutch sentence back — with two genuine, honest misrecognitions on the out-of-vocabulary words "Apple" and "EchoNode" (real accuracy data, not a bug), confirmed in History with the correct engine attribution and duration. See `docs/RESEARCH.md`'s M23 entry and `docs/HANDOFF.md`'s "Built in M23" for the full detail.

- [x] Built into macOS 26, zero download: a "works instantly, no setup" tier below Parakeet, and a fallback while models download. Flagged as a candidate in the original research. **"Zero download" confirmed conditional on the locale already being provisioned by the system, not a universal guarantee — see above.**

### M24 — Code-aware dictation (`v1.12.0`) — done, 2026-07-17

Two real design forks settled with the owner before building (see `docs/HANDOFF.md`'s M24 entry): (1) casing conversion is **both** deterministic built-in Transforms **and** already works via free-form Command Mode instructions, rather than picking one; (2) the new Code category **does** change the deterministic pipeline, not just AI-polish tone — auto-capitalize-first-letter and auto-add-trailing-period are skipped for it, since both corrupt a dictated identifier. Implemented and verified (`make generate build test lint` green, 289 tests — 17 new). **Live-verified end to end against the real running app**: the Code category and its default "Literal" tone render correctly in Settings → AI Polish (Dutch UI), and a real selection in TextEdit ("user account name") was converted to `user_account_name` via the menu bar's new Casing → snake_case action — confirmed in TextEdit's actual text, not just the status line. See `docs/HANDOFF.md`'s "Built in M24" for the exact cases handled/not handled.

- [x] A "Code" app category with casing rules (camelCase/snake_case on request, identifier-friendly formatting) as the local answer to Wispr Flow's Cursor/VS Code integrations. Light version first; deep editor integration only if the user base ever skews technical.

### M25 — v2.0 readiness (`v2.0.0`) — done, 2026-07-17

Mirrors M14's role ahead of `v1.0.0`: a review-and-polish milestone, not a new feature, closing out the M15–M24 arc before the major-version tag.

- [x] Full review pass across everything shipped in M15–M24, same discipline as `docs/REVIEW-2026-07-15.md` — **done 2026-07-17** ([`docs/REVIEW-2026-07-17.md`](REVIEW-2026-07-17.md)): every source file read in full; five confirmed bugs fixed (a streaming begin/end race that could leak a running microphone, vocabulary boosting silently dead after every relaunch, a synchronous browser Apple Event on every dictation begin/end, Parakeet decoder state carried across unrelated dictations, unguarded concurrent model downloads), plus latent-ordering hardening, two efficiency fixes, and a documented list of residual risks and declined simplifications. 295 tests green (6 new, including `ModelManager`'s first-ever unit tests).
- [x] A fresh Wispr Flow / category parity check, the same way the pre-1.0 final review did — **done 2026-07-17** (`docs/REVIEW-2026-07-17.md` §7, findings in `docs/RESEARCH.md`): every gap the 2026-07-15 parity table listed as a post-1.0 candidate has since shipped in M15–M24; the one confirmed remaining gap (Wispr's live IDE-editor "Variable Recognition" for Cursor/Windsurf/VS Code) is deeper than M24's deliberately light scope and correctly not being pursued yet, per the roadmap's own stated trigger (real signal the user base skews toward professional developers in those specific IDEs).
- [x] README/docs pass reflecting the full post-1.0 feature set — **done 2026-07-17**: `docs/ARCHITECTURE.md`'s pipeline/UI/storage sections (frozen at their M6-era description) brought current through M24; stale references fixed across `docs/DEVELOPMENT.md`, the README's documentation table, and the beta-feedback issue template (missing every M16–M24 feature from its dropdown). See `docs/HANDOFF.md`'s M25 entry for the full list.
- [x] `v2.0.0` tagged — **done 2026-07-17**, on the owner's explicit go-ahead in this session, after refreshed README screenshots (see below).
- [x] README screenshots refreshed — **done 2026-07-17**: the four existing screenshots (menu bar, Dictation/AI Polish/About settings tabs) were stale from roughly M13, missing everything shipped since (Transforms/Vocabulary/Insights tabs, mouse-button/whisper-mode options, the Code category). Recaptured live against a fresh build, process-scoped to English (`-AppleLanguages "(en)"`, doesn't touch the machine's real Dutch system locale) via `screencapture -l <CGWindowID>` (window-level capture avoids the desktop-bleed-through a plain region capture showed through the menu's vibrancy material) — same technique M14 originally used.

## Post-2.0 roadmap: toward the next major arc (M26+)

Seeded by the 2026-07-19 post-`v2.0.0` field-research pass (`docs/RESEARCH.md`'s newest entry) — the same role the 2026-07-15 field research played in seeding M15–M25, and structured into numbered milestones the same way. **Proposals, not commitments**: the owner approved turning the researched candidate list into these seven milestones on 2026-07-19, but each one starts with its own dedicated research step before any implementation choice is locked in — the same "research came first" precedent M19/M20/M22/M23 established, applied deliberately to every milestone this time rather than case by case. Real user/beta reports still jump this queue ahead of whatever M-number is in progress, per the standing rule in `docs/HANDOFF.md`.

**Versioning correction, 2026-07-19**: this section originally tagged every milestone as its own minor-version bump (`v2.1.0`, `v2.2.0`, ...), matching the M15–M25 arc's own pattern — but M15–M25 were all genuinely new capabilities, where this arc's early milestones are fixes to existing v2.0.0 functionality. Per the owner's clarified rule ("minor version only with new features, and the last number is for fixes or revisions" — already the project's own established convention, e.g. `v0.9.1`/`v0.9.2`/`v0.10.1`/`v1.5.1` as real patch-level fix-pass precedents), M26–M28 are patch bumps off `v2.0.0` since none of them add a new capability; M29 onward are numbered provisionally and get their real version assigned at implementation time, once it's clear whether that milestone's research led to a genuine new feature (minor) or a fix/mitigation (patch).

### M26 — Live (Beta) fix & finish (`v2.0.1`) — done, 2026-07-19

Research corrected the roadmap's own leading hypothesis. A real spike — `say`-generated audio fed through the real `StreamingNemotronMultilingualAsrManager` (the class `NemotronStreamingEngine` wraps) via this machine's already-downloaded model, using EchoNode's exact `beginSession`/`appendSamples`/`finishSession` sequence — found that auto-detected language is very often simply absent (`nil`, not wrong) for real dictation-length utterances, and `PolishPromptBuilder` already degrades gracefully in that case; the language-hint assertion mechanism was never actually reproduced across 9 trials. The real, cleanly reproducible defect was different: speech starting at sample 0 of a session (no lead-in silence) reliably dropped the first word, and a silence-lead-in sweep (0–400ms, three utterances, two languages) found this isn't a simple "more padding helps" relationship — some intermediate durations corrupted far more of a sentence than no padding at all — but 350ms was clean across every case tested. This matches the reported bug class (leading/trailing word loss) and plausibly explains why the owner's own real-world usage found it "hasn't occurred much": ordinary hold-to-talk reaction time already provides a similar gap by accident. See `docs/RESEARCH.md`'s newest entry for the full sweep data and `docs/HANDOFF.md`'s "Built in M26" for the implementation.

- [x] *(field research, 2026-07-19)* Diagnose and fix the parked v1.2.0 Live (Beta) + Auto-detect bug. **Answered**: the dominant mechanism is chunk-boundary word loss in FluidAudio's streaming decode, not the language-hint assertion — `NemotronStreamingEngine.beginSession` now primes every session with 350ms of silence before real audio can arrive. The language-hint wording was also softened for a *detected* (not user-selected) language as a defensive precision fix, since the original mechanism wasn't ruled out entirely, just downgraded from primary to unreproduced-in-testing.
- [ ] Real-microphone verification of the M25 review's streaming begin/end race fix and Parakeet fresh-decoder-state fix, and of this milestone's own silence-priming fix against real speech — shipped without ever being exercised by real dictation, per `docs/HANDOFF.md`'s standing flag. No session has a microphone; carried forward for the owner's own beta-testing pass.

### M27 — Insertion & capture bulletproofing (`v2.0.2`) — done, 2026-07-19

Research found one real, confirmed gap and ruled out two others with direct measurement rather than assumption. Reading all three insertion call sites found `bundleID` was already correctly locked at record-end (a documented, deliberate M19-era decision), but the actual `AXUIElement` insertion wrote into was still re-read fresh at insertion time — after the async AI-polish/rewrite gap the `bundleID` fix was supposed to protect against. A live system-API test (not synthetic audio, since this is an OS mechanism question) confirmed the fix before it was written: a captured `AXUIElement` reference stays writable even after the frontmost app genuinely changes (verified against real TextEdit + Finder + `NSWorkspace`). Separately, a real-model spike found the batch (Parakeet/Whisper/Instant) capture-edge trimming path already has a 100ms safety margin built into FluidAudio's own VAD segmentation (unlike the streaming path M26 had to fix) — 12/12 test cases matched exactly, no defect found. A direct latency measurement found EchoNode's own insertion primitives already sub-10ms, no hidden latency to cut. See `docs/RESEARCH.md`'s newest entry for the full method and data, `docs/HANDOFF.md`'s "Built in M27" for the implementation.

- [x] *(field research, 2026-07-19)* Research-first: benchmark EchoNode's own text-insertion latency and start/end capture-edge trimming against the category-wide pain points found 2026-07-19. **Answered**: insertion-target drift is real and fixed (below); capture-edge trimming and insertion latency were both measured and found not to be problems — no fix applied to either, a genuine negative result, not an oversight.
- [x] Pin the insertion target to the element focused at record/rewrite-start rather than whatever has focus when insertion actually happens — implemented across all three insertion call sites (`DictationCoordinator`, `CommandModeCoordinator`'s spoken Command Mode and menu-triggered Transforms/Casing). The clipboard-paste fallback (which has no equivalent fix — a synthesized ⌘V can't target a specific element) now skips itself if the frontmost app has changed since capture, rather than risk pasting into the wrong app.

### M28 — Mute-audio robustness (`v2.0.3`) — done, 2026-07-19

Research confirmed root cause 1 by direct code reading — no live failure needed: the pre-fix `unmute()` cleared its own "I owe this device an unmute" tracking state *before* attempting the actual unmute, unconditionally, so a failed unmute call was silently forgotten forever, exactly the cascading-failure pattern reported across 8+ VoiceInk issues on the same feature. Root cause 2 (USB DAC drivers that zero volume instead of toggling a discrete mute flag) isn't reproducible on this machine's own well-behaved built-in output, but was defended against anyway. The suggested "long-term fix" (macOS 14+ ducking API) turned out, on reading the real SDK header, to require enabling voice-processing DSP on the capture pipeline itself — echo-cancellation-class signal processing applied to the same raw microphone audio Parakeet/Whisper/Nemotron transcribe — a materially bigger and riskier change than this bug needs, so it wasn't adopted. See `docs/RESEARCH.md`'s newest entry for the full detail, `docs/HANDOFF.md`'s "Built in M28" for the implementation.

- [x] *(field research, 2026-07-19)* Research-first: audit EchoNode's M8 "mute system audio while dictating" feature against the two root causes identified across VoiceInk's 8+ open issues on the same feature class (#27, #59, #214, #277, #356, #442, #459, #539). **Answered**: root cause 1 (mute-tracking flag reset on failed unmute) confirmed present and fixed — `SystemAudioMuter` now only clears its tracking state once the unmute is *confirmed* (read back, not just trusted), retrying automatically on the next `mute()` call if not. Root cause 2 (volume-zeroing drivers) addressed defensively (an independent volume-level capture/restore alongside the discrete mute flag) even though not reproducible here. The suggested ducking-API replacement was evaluated against the real SDK and correctly not adopted — it requires voice-processing DSP on the capture pipeline, out of proportion to the actual bug.

### M29 — Standing instructions (`v2.1.0`) — done, 2026-07-19

A genuine new feature (minor bump, unlike M26–M28's patches). Research settled the UX shape (global, matching `cleanupIntensity`, not per-category like `tone`) and then, uniquely among this arc's milestones, could only answer the roadmap's own "which instruction wins" question by really calling the on-device model — prompt review alone can't test whether an LLM actually obeys an instruction. That live testing found two real things: the "subordinate to critical rules" framing doesn't hold under adversarial testing (an instruction saying "always respond in English" did override the language rule in a real run), and — found as a side effect of testing properly — a **pre-existing, 100%-reproducible bug in the already-shipped "Excited" tone** (unrelated to standing instructions at all): it reliably leaks a "Sure! Here's the rewritten text:" preamble, live since `v0.6.0`, never caught because unit tests only ever checked prompt text, never real model output. A dedicated, strongly-worded rule aimed directly at the leak didn't stop it — confirming it needed a defensive post-process, the same class of fix `stripMarkdownArtifacts` already is for a different leakage mode, not better wording. See `docs/RESEARCH.md`'s newest entry for the full method and data, `docs/HANDOFF.md`'s "Built in M29" for the implementation.

- [x] *(field research, 2026-07-19)* A persistent, user-authored free-text instruction applied to every AI-polish call. **Answered**: global scope (Settings → AI Polish → "Standing Instruction"), bundled into a new `PolishPromptBuilder.Configuration` struct (avoiding a second parameter-count lint wall after M26's). The "which instruction wins" composition question was tested adversarially against the real model, not just designed around — found real, honestly-documented limits (not a blocker, given the same "probabilistic, not guaranteed" ceiling already applies to every other on-device instruction in this file, and this is a user-authored field, not an external threat surface).
- [x] Bonus fix, found via this milestone's own testing discipline: `PolishPromptBuilder.stripLeakedPreamble(_:)` — a new defensive cleanup fixing the pre-existing Excited-tone preamble leak for every tone, not just the standing-instruction case that surfaced it.

### M30 — Scriptability lite (`v2.2.0`) — done, 2026-07-19

A genuine new feature (minor bump). Research-first meant reading macOS 26's real `AppIntents.framework` `.swiftinterface` before picking a mechanism: a URL scheme would need EchoNode to register as a URL handler and parse/validate arbitrary incoming strings, while App Intents (Shortcuts) are typed, permissioned by the OS, and — critically for an `LSUIElement` menu-bar app — `IntentModes.background` (new in macOS 26) runs `perform()` without ever activating or foregrounding the owning app. That last point settled it: a URL scheme's `NSWorkspace.open` would bring EchoNode frontmost every time, silently reopening the exact insertion-target problem M27 just fixed, from a different angle. Verified live, not just read about: ran a real `Start Dictation` shortcut via `shortcuts run` while TextEdit was frontmost, and confirmed via Accessibility inspection that TextEdit *stayed* frontmost throughout, while EchoNode's own menu bar simultaneously showed "Opname…" (Recording…), proving the intent genuinely started dictation without stealing focus. Then stopped it (menu's stop action, which shares `DictationCoordinator.endDictation()` with the new `stopDictation()` the intent calls) and confirmed a clean return to idle with a real transcribed History entry. See `docs/RESEARCH.md`'s newest entry for the full method, `docs/HANDOFF.md`'s "Built in M30" for the implementation.

- [x] *(field research, 2026-07-19)* Some automation surface for starting/stopping dictation or transcribing a file from outside the app — Superwhisper shipped deep links for exactly this on 2026-07-10; VoiceInk has an open "CLI command, scriptable/agent-callable" request. **Answered**: three macOS 26 App Intents (`Start Dictation`, `Stop Dictation`, `Transcribe Audio File`), all `IntentModes.background`, discoverable in Shortcuts/Spotlight/Siri via `AppShortcutsProvider`. `Transcribe Audio File` reuses M17's `FileTranscriptionCoordinator` exactly (same engines, same sibling `.txt`, same History entry) and returns the transcript text directly so a Shortcuts automation can chain it into further steps.
- [x] Reached the already-running app's dependency graph from an App Intent (which runs outside the SwiftUI view hierarchy, so no `@Environment`) via a narrow, deliberately-documented `AppDependencies.shared` static — considered Apple's `@Dependency`/`AppDependencyManager` machinery first, rejected it for `Sendable`-conformance complexity out of proportion to this codebase's plain-Swift style.

### M31 — Whisper hallucination guard (`v2.2.1`) — done, 2026-07-19

A fix/mitigation (patch bump off `v2.2.0`). Reading the real VoiceInk GitHub issues (`gh api search/issues`, not a summary) found both the exact user-reported failure shape and VoiceInk's own shipped fix for it — strong external precedent for the mitigation shape before writing any code. Reproduced live, not assumed: a synthetic test file (real `say` speech, three minutes of quiet pink noise simulating a voice-memo pause, more speech) fed through EchoNode's own real "Transcribe Audio File" action with the real large-v3-turbo model decoded the noise as `"Thank you."` repeated five times — byte-identical across two runs, confirming both the fabrication and the "deterministically reproducible" characterization from the original report. Root cause: `FileTranscriptionCoordinator` has no VAD gating at all (unlike live dictation), and — a subtler finding — even live dictation's *existing* VAD trim wouldn't have prevented this exact case, since it deliberately preserves internal pauses and only clips the recording's outer edges. See `docs/RESEARCH.md`'s newest entry for the full method and data, `docs/HANDOFF.md`'s "Built in M31" for the implementation.

- [x] *(field research, 2026-07-19)* A VoiceInk user reported fully fabricated, deterministically-reproducible output from Whisper large-v3-turbo (the same engine family EchoNode ships) with AI enhancement off — implicating the raw transcription path, not polish. **Answered**: reproduced live via a real synthetic test file against the real model; fixed with `WhisperHallucinationFilter.collapseRepetitionLoops(_:)`, a defensive post-process collapsing 3+ identical consecutive sentences down to one, matching the threshold VoiceInk's own shipped fix for the identical failure class uses — WhisperKit's own decode-time anti-hallucination defaults were confirmed active but insufficient on their own, empirically, not just in theory.
- [x] Scoped to `WhisperKitTranscriptionEngine` only, not the shared `EnhancementPipeline` — Parakeet and Nemotron's TDT (transducer) architecture has no autoregressive decoder loop and isn't exposed to this failure mode, so the fix doesn't touch paths that don't need it.

### M32 — Hotkey ergonomics & engine guidance (`v2.3.0`) — done, 2026-07-19

Research for part 1 read VoiceInk's own merged PR (`Beingpax/VoiceInk#579`, not a summary) before implementing: it confirmed the exact Hybrid mechanism (0.5s hold threshold, matching the maintainer's own closed-as-addressed response to a request to make it configurable — issue #444) and, more consequentially, that VoiceInk itself shipped this as a **per-shortcut** setting after starting from one global behavior with no way to change it, which settled EchoNode's own scope fork (asked via `AskUserQuestion`; the owner picked per-source over a global third option) the same way.

Part 2's research (real `engine.prepare()` timing against this machine's own downloaded models, plus reading Dictato's own blog for their Auto mechanism) found the opposite risk profile from part 1: switching engines mid-session is cheap once downloaded (~0-400ms, measured), but auto-routing's real cost is a ~2.6 GB combined download footprint if all four engines must stay available, the Live (Beta) streaming engine's fundamental incompatibility with post-hoc rerouting, no existing confidence/quality signal anywhere in this codebase to build a classifier on, and — unlike Hybrid mode — no public recipe anywhere to copy (Dictato's own blog states only that Auto "picks a sensible default," no mechanism). Presented to the owner, who chose the lower-risk in-app comparison guidance now (plus folding it into onboarding) and asked for real auto-routing to become its own thorough, dedicated future milestone instead of a corner cut here — see M33 below. See `docs/RESEARCH.md`'s newest entry for the full method and data, `docs/HANDOFF.md`'s "Built in M32" for the implementation.

- [x] *(field research, 2026-07-19)* Hybrid hotkey activation — tap to toggle, hold for push-to-talk, per shortcut — a VoiceInk v1.72 feature users praise for combining both existing EchoNode modes instead of forcing a global choice between them. **Answered**: matches VoiceInk's own shipped design exactly — a new `.hybrid` case (0.5s hold threshold) plus per-source (Fn key / custom shortcut / mouse button) mode settings, replacing the single global setting all three previously shared.
- [x] *(field research, 2026-07-19)* Some answer to engine-choice paralysis across EchoNode's four engines (Parakeet, Whisper, Instant, Live). Research-first: decide between VoiceInk users' request for in-app per-engine speed/accuracy guidance and Dictato's content-aware auto-routing ("Auto" mode picks the engine per situation) before building either — they're different UX bets, not two parts of the same feature. **Answered**: built the in-app comparison — every engine's tradeoff summary is now shown side-by-side in Settings → Transcription (previously only the selected engine's), and the same comparison was added as a new onboarding step so a first-time user picks an informed default instead of silently landing on Parakeet. Real auto-routing was researched (~2.6 GB footprint, unresolved Live-engine scoping, no proven classifier recipe anywhere public) but deliberately not built — the owner asked for it to become its own thorough future milestone (M33) instead.

### M33 — Auto-routing & engine feature-parity research (version TBD, research-only for now) — in progress, four deep passes done

Proposed by the owner directly (2026-07-19) after M32's part 2 research: rather than attempt real content-aware auto-routing as a quick follow-up, dedicate a full, thorough milestone to it — explicitly because a wrong or half-considered decision here is expensive with four engines already in production, each with different language coverage, latency, and feature support (vocabulary boosting, streaming, custom terms). The owner's own framing: "extremely thorough... a major decision... check if we need to up the feature parity between them." Research-only until a real design is presented and approved — no implementation starts under this number without a separate go-ahead, the same discipline M23's two-step "research first, then a separate go-ahead" pattern established.

**Pass 1** (real code audit + real cross-engine audio test) found a genuine feature matrix, but an initial framing ("only Parakeet+Whisper are close enough for auto-routing") turned out to be premature — challenged directly by the owner, and correctly so. **Pass 2** (owner asked "are we sure nothing can close these gaps," plus specifically asked for a Mistral check and a universal-streaming check) found several real, closable gaps, corrected the punctuation finding, and gave a precise per-engine streaming answer. **Pass 3** (owner asked for a full functionality audit of every engine, not just what EchoNode already uses) found the biggest result yet: all four engines can report real per-word confidence once properly requested — a signal M32 part 2 concluded didn't exist anywhere in this codebase. See `docs/RESEARCH.md`'s three newest entries for the full method and data.

- [x] *(field research, 2026-07-19)* A full feature-parity audit across all four engines. **Answered, corrected twice**: real gaps exist, but several are more closable, and less severe, than the first pass concluded — see `docs/RESEARCH.md`.
- [x] *(field research, 2026-07-19)* Check Mistral's current speech models (Voxtral) for on-device viability. **Answered**: genuinely strong, but no official CoreML port — a real candidate for its own dedicated spike (M40 below), not a quick swap.
- [x] *(field research, 2026-07-19)* Check whether live streaming can be made universal across every engine. **Answered per-engine**: Nemotron already streams; Parakeet's underlying model family can (English-only, not shipped); Whisper's only path shares a known correctness risk already rejected once for a different engine; Apple Speech's streaming API looks real, blocked in testing only by a bare-script permission gap.
- [x] *(field research, 2026-07-19)* A full audit of every engine's *complete* SDK surface, not just what EchoNode currently uses, to find missed capabilities. **Answered — the biggest find of the whole arc**: Whisper can get real per-word confidence via `wordTimestamps` (currently off, free to enable); Apple Speech can get real per-word confidence *and* alternative hypotheses via `DictationTranscriber`'s own `ResultAttributeOption`/`ReportingOption` (not just `SpeechTranscriber`, which the previous pass mistakenly treated as the only confidence source); tested live and confirmed low confidence correlates with actual transcription errors. Combined with Parakeet/Nemotron's existing `TokenTiming.confidence`, **all four engines can now report a real quality signal** — see M34 below.
- [ ] *(field research, proposed 2026-07-19)* A real classifier/signal design for content-aware routing, now that a universal confidence signal (M34) and universal language auto-detect (M36) may remove two of the biggest unknowns from the routing question. Not yet answered.
- [x] *(field research, 2026-07-19)* A full audit of the *rest* of the surface — VAD segmentation, the vocabulary-boosting internals, WhisperKit's own VAD, Apple's dedicated `SpeechDetector` module — not just each engine's main transcribe call. **Answered**: mostly confirms prior work (M27's VAD padding check, M22's vocabulary defaults) was already sound; found one real untested edge case (very short utterances vs. VAD's 150ms floor, added to M44's corpus) and one real unused per-term tuning knob (M43).
- [ ] *(field research, proposed 2026-07-19)* A clear final proposal, with tradeoffs and impact on existing engine-selection UX, presented for the owner's decision before any code is written. Waiting on M34, M36–M44 below to land (or be explicitly deferred) before this can be written responsibly.

Follow-up milestones below, proposed 2026-07-19 across three research passes — each is a small, independently-decidable unit rather than one big "fix everything" milestone, so the owner can greenlight them individually:

### M34 — Universal per-word confidence signal (`v2.4.0`) — done, 2026-07-19

The single highest-leverage finding across all three passes: every engine can report real per-word confidence, most for free. Parakeet and Nemotron already return it via `TokenTiming.confidence` (already flowing through today, just not surfaced anywhere). Whisper needs `DecodingOptions.wordTimestamps = true` (tested live: real values, ~0 latency cost). Apple Speech needs `attributeOptions: [.transcriptionConfidence]` on `DictationTranscriber` (tested live: correctly low on the two words it actually got wrong in a real test). This is the real, missing "quality signal" M32 part 2 said didn't exist — it did, just unrequested.

- [x] Wire each engine to request its confidence signal and surface it on `Transcript` uniformly (extending or generalizing `tokenTimings`/`confidence` so it's no longer "Parakeet/Nemotron only" by construction). Threaded a new `includeWordConfidence: Bool` through `TranscriptionEngine.transcribe(...)` and every one of the four engines, `ModelManager`, `DictationOutcomeBuilder`, and `FileTranscriptionCoordinator`; Parakeet/Nemotron ignore the flag (they already always compute it), Whisper/Apple Speech only pay the small extra decode cost when it's on.
- [x] Decide what to *do* with it first for a real, low-risk win — the owner picked **word-level highlighting in History** (over a bare per-entry score or silent data collection) as the first experimental use, since it's the most directly useful for the M44 100-sample validation pass: a human scanning History can immediately see where an engine was unsure, not just that it was somewhere. Built as a new `ConfidenceHighlighter` (pure function, unit-tested — see `ConfidenceHighlighterTests`) that highlights words below a 0.7 confidence threshold (picked from this session's own real test data: wrong words scored 0.61-0.66, correct neighbors 0.87-0.97) in orange with an underline, wherever the raw (pre-cleanup) transcript is shown in Settings → History.
- [x] Per the owner's new standing process rule (2026-07-19): anything not yet validated by M44 lives in a new **Settings → Experimental** tab until it graduates or gets reworked. This is the first feature to use it — a single "Highlight uncertain words in History" toggle, off by default.
- [x] Live-verified against the real running app: rebuilt, relaunched, confirmed the new 12th toolbar tab needed the Settings window widened from 880pt to 960pt to avoid the overflow chevron (880pt only fit 11); toggled the feature on, ran a real file transcription (`say` → `.aiff` → "Transcribe Audio File…"), and confirmed the resulting History entry stores and can decode real per-word `TokenTiming` data end-to-end.

### M35 — Settings window redesign: native sidebar navigation (`v2.5.0` — minor bump, since the sidebar search is a genuine new capability) — done, 2026-07-19

Proposed by the owner directly (2026-07-19), prompted by M34 widening the Settings window to 960pt just to fit a 12th top-toolbar tab without triggering macOS's "more toolbar items" overflow chevron — the same problem M13/M18/M22/M34 each hit in turn as tabs were added (720 → 800 → 880 → 960pt). The owner's observation: at this width, the current top-icon-toolbar layout no longer reads as a small utility window — it should instead look like the native current macOS System Settings app, which uses a left sidebar (icon + label per row, scrollable) rather than a horizontal row of toolbar icons. A sidebar has no analogous width ceiling — it grows *down*, not sideways — which would retire this entire recurring class of "does the Nth tab still fit" bug rather than needing a fix every time a tab is added. Moved to immediately follow M34 (renumbered from its original proposal as M44) and marked next in line, per the owner's explicit request, ahead of the remaining M33 research follow-ups below.

- [x] *(research first)* Compare the real SwiftUI mechanisms for this on macOS 26: `TabView` with `.tabViewStyle(.sidebarAdaptable)` (lets the same `Tab` declarations this codebase already has render as a sidebar with minimal restructuring) vs. a hand-built `NavigationSplitView` + selection list (more control, more code to maintain). Confirm which one actually produces the native System Settings look and feel, not just something sidebar-shaped. **Answered**: spiked `.sidebarAdaptable` live first (it does render a real sidebar) but its column width isn't customizable — `.navigationSplitViewColumnWidth` has no effect on it — so longer Dutch labels ("Per-app-instellingen") truncated with no available fix. A hand-built `NavigationSplitView` + `List` gives real width control (and per-row colored icon tiles, which `Tab`'s default label can't do), so that's what got built.
- [x] Redesign `SettingsView` to use whichever mechanism wins the research step — all 12 existing tabs (`General` through `Experimental`) keep their existing icon/label/content, just presented via the sidebar instead of the top toolbar.
- [x] Re-derive the window's default size now that width is no longer coupled to tab count — likely a narrower fixed width (native System Settings uses a sidebar around 215pt plus content), with each tab's existing per-tab height (`SettingsTab.settingsWindowHeight`) probably still needed since that constraint is unrelated to this change. **First pass landed at 800×(per-tab height)**, but the owner's own follow-up testing correctly rejected the "still needed" assumption: resizing the whole window on every tab switch could visibly glitch. **Superseded by a single static `800×640` size** (see the owner-feedback pass below) — every per-tab height needed live re-measuring regardless, since the narrower content column wraps more text onto more lines than the old 960pt width did (`.dictation` 720→950, `.models` 380→720 both needed real increases), but that whole per-tab table was then replaced outright, not kept.
- [x] Update or retire the width-history comment in `SettingsView.swift` (currently tracks each tab-count-driven width bump from 720pt through 960pt) — a sidebar layout means future tabs shouldn't need this kind of live-reverification against a fixed width ceiling at all. Replaced with a comment explaining the sidebar has no analogous ceiling.
- [x] *(live-verify)* Confirm all 12 tabs, including the new Experimental one, select correctly and render their full existing content in the redesigned window at whatever new default size is chosen. **A real bug found by this check in the first pass**: the sidebar shows all 12 rows regardless of which tab is selected, but a per-tab window height meant `.about`/`.experimental` (320pt pre-M35) made the window shorter than the full sidebar needs, clipping rows off the bottom. Patched at the time by raising both to a ~480pt floor — moot after the static-height follow-up below, since one shared height can't have this class of bug at all. **A second real bug, unrelated to the redesign itself**: M34's "Experimental" tab title and all three of its body strings had no Dutch localization entries at all — confirmed live, the Dutch UI was silently showing raw English. Added the missing `Localizable.xcstrings` entries in the same pass.
- [x] *(owner feedback, same session, not originally scoped)* The first pass's live testing surfaced three real UX problems and one feature request, all addressed before this milestone was considered done: **(1)** the sidebar was collapsible — locked via `NavigationSplitView(columnVisibility: .constant(.all))`; **(2)** the collapse-toggle button was inflating the header — removed via `.toolbar(removing: .sidebarToggle)` (only effective when applied to the sidebar's own `List`, confirmed by live AX inspection of the toolbar button's existence before/after); **(3)** resizing per tab could visibly glitch — replaced with one static `800×640` window size (9 of 12 tabs need no scroll at that height; the 3 heaviest scroll internally in their own `Form`, same tradeoff native System Settings itself makes); **(4)** a real inline sidebar search field, matching System Settings' own look via `.searchable(text:, placement: .sidebar)`, backed by a hand-authored index of ~33 real control labels per tab — typing a query narrows the sidebar to matching tabs with matched labels shown as sub-lines; no match shows Apple's own localized `ContentUnavailableView.search(text:)`. See `docs/HANDOFF.md`'s "Built in M35" for full detail, including a real AX-automation gotcha (`click` didn't focus the search field; `set focused of ... to true` did).

### M36 — Universal language auto-detect via `NLLanguageRecognizer` (`v2.6.0` — new capability, minor bump) — done, 2026-07-19

Real, tested, free: run every engine's finished transcript through Apple's built-in `NaturalLanguage` framework to get a reliable detected-language signal regardless of which engine produced the text — closing the gap for Parakeet and Apple Speech (zero native auto-detect) and cross-checking Nemotron's own unverified signal. Tested live against 5 real transcripts (English/Dutch, including short disfluent ones): 98-100% confidence, correct every time.

- [x] Wire `NLLanguageRecognizer` into the shared post-transcription path (likely alongside AI polish's existing language-hint resolution) so every engine gets a real detected-language signal, not just Whisper. **Built as `TranscriptLanguageDetector` (`Core/Enhancement/`)**, a pure function wrapping `NLLanguageRecognizer` with a 0.5 minimum-confidence floor (picked with headroom under the research's own 98-100% measured range). Wired into both of `DictationOutcomeBuilder`'s outcome-building methods (`transcribeOutcome`/`streamingOutcome`, right after M22's vocabulary boosting) and into `CommandModeCoordinator.runCommand`'s own independent `EnhancementLanguage.resolve` call — the universal signal **replaces** whichever engine-specific value (if any) `transcript.detectedLanguageCode` carried, rather than only filling gaps, since research explicitly called for "cross-checking" Nemotron's own signal too, not just backstopping Parakeet/Apple Speech; falls back to the engine-specific value only if the universal detector itself has nothing confident to say. `FileTranscriptionCoordinator` deliberately left unwired — it never ran AI polish/`EnhancementLanguage` at all pre-M36 (a simpler, separate path since M17), so there's no existing consumer for this signal there yet. Live-verified against **real Parakeet-transcribed text** (the engine with zero native detection) via the established "Transcribe Audio File…" technique on synthetic `say` audio: real English and Dutch ASR output (not hand-typed clean sentences) both correctly detected via a standalone script calling the exact same logic. 4 new tests (`TranscriptLanguageDetectorTests`, calling the real on-device recognizer directly — no mock, no network, CI-safe).

### M37 — Fix Nemotron's leaked `<unk>` token (`v2.6.1` — a fix, patch bump) — done, 2026-07-19

A real, reproducible bug found while testing the punctuation correction: a raw, unfiltered `<unk>` token from Nemotron's own vocabulary can leak into the final transcript between sentences. `NemotronStreamingEngine` already filters language-tag tokens (`<en-US>` etc.) before returning text — `<unk>` needs the same treatment. Same class of fix as prior leaked-artifact bugs (M25, M31).

- [x] Strip/filter `<unk>` (and audit for other unfiltered special tokens) from Nemotron's returned transcript. **Built as `NemotronArtifactFilter`** (`Core/Transcription/`), matching `WhisperHallucinationFilter`'s (M31) defensive-post-process shape. The audit: read FluidAudio's own `NemotronMultilingualTokenizer.decode` (vendored source) to confirm it only filters `langTagTokenIds`, nothing else, then inspected the real downloaded `tokenizer.json` (the "multilingual" ship this app actually uses) directly — of 40 bracketed tokens, 39 match the language-tag shape already handled upstream, and exactly one, `<unk>`, is not. The filter matches the general bracketed-token pattern rather than hardcoding `<unk>` alone, so a future vocab revision adding another special token is covered too. **Live-verified with a genuine fresh reproduction, not just the known example**: fed a real multi-sentence Dutch utterance through the real Live (Beta) engine via "Transcribe Audio File…" — the raw, unfiltered output came back containing a literal `<unk>` at a sentence boundary (`"...winkel<unk> We zijn..."`), confirmed by temporarily bypassing the new filter and rebuilding; re-enabling the filter and re-running produced the clean text. 6 new tests (`NemotronArtifactFilterTests`), including the exact string reproduced during M33 research.

### M38 — Apple Speech vocabulary boosting via `AnalysisContext.contextualStrings` (`v2.7.0` — new capability, minor bump) — done, 2026-07-19

A real API, tested live: passing vocabulary terms as `contextualStrings` fixed 1 of 3 mangled terms in a real test. Partial, not complete — same "probabilistic, not guaranteed" ceiling every other on-device biasing mechanism in this codebase already carries — but a real, low-risk improvement over today's nothing-at-all.

- [x] Wire `AppleSpeechTranscriptionEngine.transcribe`'s existing `SpeechAnalyzer` call to pass an `AnalysisContext` built from the user's vocabulary terms. Only `term.text` is passed, not `aliases` (aliases are known-*wrong* variants, not a hint for what the model should produce); already gated by M22's own `vocabularyBoostingEnabled` toggle since `terms` is only ever non-empty when that's on. **Live-verified with a real reproduction of the exact known-good research case**, since `FileTranscriptionCoordinator` turned out not to pass vocabulary terms to *any* engine at all (see the new M38.1 finding below) — a standalone script calling the identical real `SpeechAnalyzer`/`AnalysisContext` API confirmed `"fluid audio"` → `"FluidAudio"` with the hint, matching `docs/RESEARCH.md`'s own finding exactly. A second live test (a Dutch sentence with the same English loanword) was **not** corrected — expected, matching the documented "partial, not guaranteed" ceiling (1 of 3 terms fixed in the original research), not a sign of broken wiring.

### M38.1 — Two real bugs found while verifying M38 (`v2.7.1` — a fix, patch bump) — done, 2026-07-20

Neither is M38's own fault — both are pre-existing gaps this pass happened to surface while trying to live-verify it. The owner chose to fix both immediately rather than defer.

- [x] **Severe: explicit (non-auto-detect) language selection breaks the Instant (Apple Speech) engine entirely.** Root cause confirmed: `Locale(identifier: "nl")` (bare, no region) produces a `DictationTranscriber` `SpeechAnalyzer` rejects with `"No common audio format among modules"`. **Fixed using a real, better-than-guessed API found by reading `Speech.swiftinterface` directly**: `DictationTranscriber.supportedLocale(equivalentTo:) async -> Locale?` resolves any locale — bare or region-qualified — to a real supported one (confirmed live: `"nl"`→`"nl_NL"`, `"en"`→`"en_US"`, `"de"`→`"de_DE"`, `"fr"`→`"fr_CA"`, `"es"`→`"es_CL"`, an unrecognized code → `nil`). `AppleSpeechTranscriptionEngine.transcribe` now resolves the requested locale through this before constructing `DictationTranscriber`, falling back to the unresolved locale only if resolution itself returns `nil`. Live-verified via a standalone script (bare `"en"` reproducibly threw the exact `SFSpeechErrorDomain` code-5 error; the resolved `"en_US"` locale transcribed correctly) and then via the real app end to end (explicit English, Instant engine, "Transcribe Audio File…" — previously failed outright, now succeeds).
- [x] **`FileTranscriptionCoordinator` never passes vocabulary terms to any engine.** Fixed in two parts, matching `DictationOutcomeBuilder`'s own pattern exactly: (1) `runTranscription` now resolves `terms` the same way (`vocabularyBoostingEnabled ? vocabulary.allTerms() : []`) and passes it into `modelManager.transcribe`, which alone is enough for Whisper's decode-time hint and M38's new Apple Speech `contextualStrings`; (2) a new `boosted(_:terms:audioSamples:)` private method — a duplicate of `DictationOutcomeBuilder.boosted`, not a shared abstraction (ADR 0006's "three similar lines" precedent) — calls `VocabularyBooster.rescore(...)` afterward, which Parakeet/Nemotron's CTC mechanism needs since they ignore `terms` at the initial `transcribe` call entirely. `FileTranscriptionCoordinator` gained two new constructor dependencies (`vocabulary: VocabularyStore`, `vocabularyBoosting: VocabularyBoostingModel`) to support this. **Live-verified end to end for Apple Speech** (the same "FluidAudio" test from M38, now correctly capitalized via the real app's actual file-transcription menu action, not just a standalone script) — **Parakeet's own CTC rescoring path was confirmed reached but not confirmed to fully correct**, since this machine's `~97.5 MB` CTC auxiliary model download failed in this session (a real, pre-existing environment limitation unrelated to this fix, confirmed via `curl` reachability and a real logged error, `"tokenizer.json not found"` — the fix's own log message only appears because `terms` now reaches that code path at all, which is what this fix set out to prove).

### M39 — Apple Speech real streaming (`v2.8.0`, minor bump — new capability) — done, tagged and released

M23 left this as "never verified, risks hanging forever." A same-session re-test found a real, documented termination path (`finalizeAndFinishThroughEndOfInput()`/`cancelAndFinishNow()`) and a crash initially read as `TCC` privacy enforcement specific to an unsigned bare-script test.

- [x] *(field research)* Verify the buffer-sequence `SpeechAnalyzer(inputSequence:...)` path inside a real signed context. **Done, 2026-07-20 — see `docs/RESEARCH.md`'s newest entry for full method/data.** Result: it works. A throwaway spike wired into the real, already-Developer-ID-signed local `EchoNode.app` (triggered by an env var, deleted after this pass) fed real audio in ~500ms real-time-paced chunks through `SpeechAnalyzer(inputSequence:)` and called `finalizeAndFinishThroughEndOfInput()` — **returned normally, no hang, no crash**. The earlier "TCC" reading was wrong: the actual crash (hit once in this pass too, before the fix) was a data-format precondition — the buffer-sequence path requires Int16 PCM, not the Float32 this app's file-based path already uses — a real, previously-undocumented, easily-fixed API asymmetry, not a signing/entitlement gap. Also found: `.shortDictation`'s default reporting produces one whole-transcript result at the very end (functionally batch); requesting `reportingOptions: [.volatileResults, .frequentFinalization]` unlocks genuine incremental partial results tracking the audio in real time, with `Result.resultsFinalizationTime` distinguishing volatile from confirmed text — the same conceptual mechanism `NemotronStreamingEngine`'s Live (Beta) pill already uses.
- [x] *(build)* Wire a real, separate "Apple Speech (Streaming)" engine. **Done, 2026-07-21** — see `docs/HANDOFF.md`'s "Built in M39" entry for full detail: a new `AppleSpeechStreamingTranscriptionEngine` (Int16 `AnalyzerInput` chunks, `reportingOptions: [.volatileResults, .frequentFinalization]`, contextualStrings vocabulary + confidence carried over from M38/M34 unchanged) conforming to a new `StreamingTranscriptionEngine` protocol shared with `NemotronStreamingEngine`. The owner settled the "second Live option vs. replace Instant" fork directly: build it as a separate, fifth engine. The owner also redirected engine *presentation* project-wide in the same instruction: model-based names (Parakeet/Whisper/Nemotron/Apple Speech) instead of vague adjectives, plus a per-engine `EngineFeature` badge row (live text, custom vocabulary, confidence, no download) — lit/dimmed with hover tooltips — replacing prose-only capability descriptions. See `docs/HANDOFF.md` for the full naming/badge rationale and the two real bugs the settings catalog surfaced (stale engine-name mentions in two other Settings tabs' description text).

### M40 — Mistral Voxtral spike (research/prototype, not a commitment) — done, 2026-07-21: not adopting

Voxtral's real numbers (accuracy beating Whisper on two independent benchmarks, native low-latency streaming, Dutch-inclusive multilingual, Apache 2.0) made it worth a dedicated prototype — but the only on-device Apple Silicon paths are an immature community MLX port and an untested ExecuTorch variant, and adopting either means EchoNode's first non-CoreML on-device runtime dependency. This milestone was explicitly a prototype-and-measure spike, not an adoption decision.

- [x] *(field research/prototype)* Get a quantized Voxtral running via the community MLX port on real hardware, measure real latency/WER/memory against this app's own engines, and assess the MLX-as-new-runtime cost before any adoption recommendation. **Done — see `docs/RESEARCH.md`'s newest entry for full method/data. Result: not viable today, not adopting.** Ran `mlx-community/Voxtral-Mini-4B-Realtime-2602-4bit` on this machine's real Apple M4/16GB via `mlx-audio` 0.4.5. Batch mode: correct-enough transcripts (aside from mangling its own name and this app's, the same OOV class every engine here already has) but 2–4x *slower* than real time. The real differentiator — streaming — measured a 22.8s time-to-first-partial (9–11x slower than Nemotron's 2.4s or Apple Speech Streaming's ~2s, both already shipping in this app), then genuinely hung mid-utterance after two bursts of text, no crash or error, left running 5+ minutes with zero progress before being killed manually. Peak memory ~5GB, a third of this machine's total RAM. No existing Swift path either — `mlx-audio`'s Voxtral implementation is Python; adopting would mean a from-scratch Swift port, not a package addition like FluidAudio/WhisperKit were. Revisit only if a future community release specifically claims fixed streaming reliability and real-time-or-better throughput, with a fresh measurement then — not a re-read of these numbers.

### M41 — Parakeet Unified spike: an English-specific fast/streaming tier (research/prototype, not a commitment) — done, 2026-07-21: not building

FluidAudio's already-vendored (`v0.15.5`) "Parakeet Unified" model was assumed (from its own published LibriSpeech numbers) to beat the current default (Parakeet TDT v3) on WER and throughput for English, and can also stream — but is English-only, so it can't replace the Dutch-capable default. Real footprint data point (checked, not just estimated): the default `int8` encoder precision has identical WER and Neural Engine latency to `fp16`, at half the disk size (~565 MB vs. ~1.1 GB per encoder) — likely landing close to today's Parakeet TDT v3 (461 MB), not meaningfully heavier.

- [x] *(field research first)* Prototype `UnifiedAsrManager`/`StreamingUnifiedAsrManager` against real English audio, decide whether a 5th "English (Fast)" tier is worth the added Settings/onboarding complexity. **Done — see `docs/RESEARCH.md`'s newest entry for full method/data.** Real, mixed result: streaming genuinely works — 2.14s to first partial, smooth ~1.05s cadence, ~1.1x real-time total, no hangs or duplication, competitive with (arguably slightly ahead of) Nemotron and Apple Speech Streaming's own measured numbers. But the roadmap's own "beats the current default on WER" premise did **not** hold on this app's actual kind of content: on a jargon/proper-noun-heavy test sentence, Unified scored *worse* than the shipping default (41.4% vs. 31.0% WER); on a natural conversational sentence, both engines produced the identical transcript (3.8% WER) — on par, not better. Real footprint, split correctly by mode: ~594 MB for whichever *one* variant a real integration would use (streaming, almost certainly — the 1.1 GB this spike saw was both variants downloaded together for testing). **Owner's decision, 2026-07-21: leave this research-only, don't build the 6th engine** — it doesn't outperform the existing engines on this app's own content, and doesn't cover more languages than what's already shipped, so the case for the added Settings/onboarding/badge-system complexity isn't there. Not scheduled for revisit unless something material changes (a fixed model release, a real user request specifically for English-only streaming speed).

### M42 — Confidence-gated universal vocabulary matching (version TBD — new capability, minor bump) — research done, closed: research-only, no build

Reframed by M34's discovery: rather than blind text-only phonetic matching everywhere (real false-positive risk), gate a phonetic-similarity (not just edit-distance) vocabulary corrector behind each engine's own per-word confidence — only attempt a correction where the engine itself is already uncertain. Depends on M34 landing first. Applicable to *all four* engines, including the two (Whisper, Apple Speech) that get no benefit from CTC rescoring today.

- [x] *(field research first)* Prototype a confidence-gated phonetic matcher (e.g. Double Metaphone) against the real mangled-term test cases from this session's research, before committing to building it into the pipeline. **Done — see `docs/RESEARCH.md`'s newest entry for full method/data.** Real, mixed result, the same shape as M41's: the core mechanism is sound — real `say` audio through the real `DictationTranscriber` recovered two genuine mangled proper nouns in one sentence with zero false positives on 8 ordinary distractor phrases, and gating on *any* uncertain word in a window (not requiring *every* word to be uncertain) recovered 6/8 known real mangled-term cases vs. 3/8 for the stricter gate. But the exact lightweight phonetic key prototyped (full vowel-stripping) has a real, structural flaw: it collapses short word+initialism terms like `"CoreML"` to the same skeleton as ordinary short words (`"core mail"`/`"core meal"` both matched at 1.00 similarity — *higher* than some genuine recoveries), a 4/4 false-positive rate on adversarially-constructed near-miss phrases. **Not ready to build as-is** — needs a real Double Metaphone port or a hybrid word+initialism matcher, not a threshold tweak, before this is safe to ship. **Owner's decision, 2026-07-21: leave this research-only, don't iterate on the algorithm** — asked directly whether it was worth pursuing given the competitive landscape; the honest answer, grounded in this project's own research (`docs/RESEARCH.md`'s 2026-07-19 parity entries), is that vocabulary boosting itself is already table stakes (VoiceInk's auto-learn vocabulary, Dictato's vocabulary boosting) and EchoNode already matches that baseline via M22's CTC rescoring and M38's `contextualStrings` fix — M42 would only have extended *partial* coverage to Whisper/Apple Speech's remaining blind spots, for the cost of genuine new engineering (a real Double Metaphone port), not a competitive gap being closed. Not scheduled for revisit unless a real beta tester specifically reports a vocabulary miss on Whisper or Apple Speech that M38's existing partial fix doesn't already catch — that report is the trigger, not proactive work.

### M43 — Per-term vocabulary-matching sensitivity (version TBD — new capability, minor bump) — not started

A real, unused knob found in the full-surface audit: `CustomVocabularyTerm.minSimilarity` lets FluidAudio's existing CTC rescoring (Parakeet/Nemotron, M22) be tuned *per term*, not just per vocabulary (today's `ContextBiasingConstants.rescorerConfig(forVocabSize:)` is the only lever, shared by every term). A separate `weight` field exists on the same type but was checked against the real rescoring code and doesn't appear to be consumed yet — not a usable lever today, don't build against it. Real but not urgent: worth building once a user actually reports a specific term causing false positives or being missed, rather than speculatively.

- [ ] Expose a per-term sensitivity control in Settings → Vocabulary, wired to `CustomVocabularyTerm.minSimilarity`, for terms the default vocabulary-size-aware threshold handles poorly.

### M44 — Comprehensive synthetic-sample validation gate before v3.0.0 (`v2.8.1`, tagged and released — QA, not a feature) — done, all six findings acted on

Proposed by the owner directly (2026-07-19): before any public beta or release of this whole M33+ arc (targeted as **v3.0.0**, given the scope of new capability across auto-routing and engine-quality work), build and run a real synthetic test corpus of **at least 100 samples** across all four engines to systematically surface bugs this session's smaller ad-hoc tests (5-7 utterances at a time) could still be missing. Picked up directly (M43 deferred at the owner's request) on "start with M44... every feature of every model and every engine we have tested by this gauntlet trial." **Now covers 5 engines, not 4** — M39 shipped Apple Speech (Streaming) as a genuine fifth engine after this roadmap item was originally written.

- [x] *(design first)* Corpus structure: 59 unique utterances across 5 languages (English 20, Dutch 15, German 8, French 8, Spanish 8) × 6 content categories (clean, disfluent, jargon/proper-nouns, numbers & dates, multi-sentence, very-short/single-word), a shared corpus run through all 5 engines (not per-engine unique samples) — 327 total transcriptions once vocabulary-boost and chunked-streaming re-runs are counted. See `docs/M44-VALIDATION-REPORT.md` for the full corpus rationale.
- [x] *(build)* Built `Tools/ValidationHarness/` — a real, checked-in Swift Package (not a throwaway spike), linking the exact pinned FluidAudio/WhisperKit revisions the app ships, replicating each engine's exact real construction from `EchoNode/Core/Transcription/*.swift`. Reuses this machine's already-downloaded models; regenerate via `swift run`.
- [x] *(run + triage)* Full corpus run three times (iterating as real bugs were found mid-run — see below), final authoritative pass clean. **Six real findings, one of them a two-part bug that likely means Parakeet/Nemotron vocabulary boosting (M22) has never actually worked on any machine** — see `docs/M44-VALIDATION-REPORT.md` for the complete triage (easy fix / needs a decision / needs investigation / not fixable by EchoNode / confirmed working). Headline: two confirmed directory-mismatch bugs in `VocabularyBoostingModel.swift`/`VocabularyBooster.swift` (both verified fixed live, real corrections started flowing once patched); a real over-correction problem once boosting actually runs; Nemotron producing completely empty transcripts on explicit Spanish (severe, root cause not yet isolated); Nemotron's per-token confidence confirmed hardcoded to `1.0` in FluidAudio's own vendored source (upstream limitation, not an EchoNode bug); Parakeet crashing on <300ms audio in file transcription specifically (already guarded in live dictation). Positive: streaming chunked-delivery byte-identical to whole-buffer for both streaming engines; Whisper's hallucination guard held; Apple Speech's confidence signal reconfirmed strongly correlated with real errors across the full corpus.
- [x] *(known limitation, carry forward honestly)* `say`-generated audio has real, established limits (M20's own finding: it "cannot produce genuine whisper acoustics," and by the same logic can't produce real background noise, real speaker variation, or real microphone/room acoustics) — this gate proved out logic/text-handling bugs thoroughly, not real-microphone audio quality, which still needs the owner's own beta-testing pass per the project's standing practice. Documented explicitly in `docs/M44-VALIDATION-REPORT.md` rather than left implicit.

**Follow-up (2026-07-22, same session)**: picked up on "fix the easy issues, come up with at least 3 options to fix the more difficult ones, and suggest an investigation for the ones that need it... the things you think we cannot fix, just to see if there might be way to get them fixed as well." Both easy fixes (the two vocabulary-boosting directory bugs; the Parakeet short-audio file-transcription crash) applied and verified via the harness — see `[Unreleased]` in `CHANGELOG.md`.

**Second follow-up, same session**: the owner then said "Pick them all up right now" — all three harder findings got real code changes, not just options on paper. The over-correction fix (option 1 of 3, the one live-tested against all 3 known cases) is now applied: `VocabularyBooster.rescore` uses `minSimilarity: max(0.70, vocabConfig.minSimilarity)` and `VocabularyRescorer.Config(spotterRescueEnabled: false)`. The Spanish+Nemotron empty-output bug got a diagnostic safety net (`NemotronStreamingEngine` now logs a warning when a session ends empty after enough audio that silence is implausible) rather than an automatic cross-engine fallback — a real design decision to hold off on the bigger, riskier fix (no reliable way to distinguish engine failure from a genuine accidental tap without a real speech-detection signal on the streaming path) until the owner wants that scoped separately. The "not fixable" Nemotron confidence limitation got its safe option applied (`HistoryRow` no longer runs the confidence highlighter against Nemotron's always-1.0 signal) plus a real, concrete upstream FluidAudio patch drafted (not submitted — opening a PR against a third-party repo is a public action needing its own explicit go-ahead). Full detail in `docs/M44-VALIDATION-REPORT.md`'s "Remediation" and "§E — Follow-through" sections.

## Post-v2.8.1 roadmap: toward v3.0.0 (M45–M57)

Seeded by the 2026-07-23 retrospective/brainstorm session — a full soul-searching pass over M0–M44 with the owner, covering what worked (research-first spikes, saying no in M40–M42, the M44 gauntlet), what didn't (a feedback process built around beta-tester reports that never materialized; "live-verified" drifting toward UI-only verification until M44 caught vocabulary boosting broken since `v1.10.0`; the five-engine maintenance tax that consumed most of the M33–M44 arc; `docs/HANDOFF.md` growing write-heavy and read-hostile), and a deliberate hunt for market-empty features buildable from subsystems already paid for. **Proposals, not commitments**, same as every prior arc: each milestone starts with its own research step and go/no-go, real user reports still jump the queue, and versions are assigned at implementation time per the 2026-07-19 versioning correction (feature → minor, fix → patch; some milestones here may produce no release of their own).

**Standing principles for this arc, set by the owner 2026-07-23:**

- **Benchmarks decide, claims follow.** No default-engine change, engine add/drop, or quality claim ships before Harness 2.0 (M46) produces the numbers for it.
- **Prove multilingual or prune.** Every feature works across the supported languages and is gauntlet-proven to — or the language is explicitly excluded from selection. No more half-supported languages (the M21 lesson).
- **The gauntlet is the gate for every new feature.** Hidden-gem features get research + synthetic testing first; the results decide whether each lands as **Experimental** (Settings → Experimental, M34's standing rule — used when real-use feedback should verify before a full commit), goes **straight to production**, or is **deferred** — decided per feature after testing, not up front.
- **Testing stays synthetic for now** (owner's explicit call, 2026-07-23) — grow the scope/suite/corpus (voices, degradation profiles, real-speech corpora, length) rather than waiting on real-microphone passes, which remain the owner's own to run at their convenience.
- **Dutch stays an engineering focus point, quietly.** Always in the proven-parity set, never the loud marketing claim — the Dutch-first market is too narrow to lead with (owner's call, 2026-07-23).

### M45 — Docs restructure & agent ergonomics (no release — process, not product) — done, 2026-07-23

Moved to the front of the arc at the owner's request: this project is built and maintained by agents, so the working environment for agents is infrastructure, not housekeeping. `docs/HANDOFF.md` was ~448KB with multi-thousand-word paragraphs — a real read-cost problem for exactly the audience it exists for.

- [x] Split `docs/HANDOFF.md` three ways: a lean current-state `HANDOFF.md` (state, standing rules distilled to eight numbered points, standing flags, next up — readable in one pass), `HANDOFF-ARCHIVE.md` (the full pre-M45 file, verbatim, append-only — every "Built in Mxx" pointer anywhere in the docs resolves there), and `CODEBASE-NOTES.md` (implementation facts / known gotchas / latent items — living reference, not history, maintained separately). The lean file's own "Keep it current" section makes regrowth a process bug: new history appends to the archive, new code knowledge goes to the notes, the handoff only points.
- [x] `docs/BETA-TESTING.md`: **retired** — the owner's explicit choice (via `AskUserQuestion`, over backfilling the seven-release gap or freezing): no tester report ever arrived. Retirement banner added (honest about the `v2.3.0`–`v2.7.1` gap), the per-milestone update obligation removed from every doc that carried it, content kept for the day real testers exist; the beta-feedback issue template stays functional.
- [x] Agent-ergonomics audit: `make generate build test lint` verified green headless (354 tests); `Tools/ValidationHarness` verified building standalone via `swift build`; new `.claude/settings.json` pre-approving the safe read-only/build commands agents run constantly (make targets, git log/diff/status, `gh` reads, `defaults read`); `AGENTS.md` updated for the new three-file doc structure and now documents the harness as the standing engine-verification tool.
- [x] README pass: documentation table updated for the split and retirement; stale ROADMAP row (still said "M15–M25 toward v2.0.0") corrected; a real staleness bug fixed — the language section still claimed cleanup was "hand-tuned for English and Dutch specifically," contradicting M21's own de/fr/es tables described 160 lines earlier. Dutch positioning checked against the "quiet focus" principle and found already compliant (privacy-led tagline, factual mentions only) — no loud claims needed softening.

### M46 — Validation Harness 2.0 (version TBD — QA infrastructure, the referee for this whole arc)

M44 proved out logic and text handling; its honest, documented gap was acoustics. Most of that gap is closable without a microphone. This harness's per-engine × per-language table is what M47 and M48's decisions read from — it must land before them.

- [ ] Multi-voice corpus: the existing utterances re-synthesized across the multiple `say`/Siri-tier voices macOS ships per language — speaker variation for free.
- [ ] Degradation profiles via ffmpeg: Bluetooth-HFP narrowband (the category's #1 hardware complaint, simulated exactly), background noise beds, reverb, low gain — measuring how each engine degrades, per profile.
- [ ] Real human speech: Mozilla Common Voice slices (CC-0, offline once fetched) in all five languages including Dutch — real voices, accents, and microphones, the thing `say` structurally can't produce. *(Size the download and confirm with the owner before fetching.)*
- [ ] New corpus categories: code-switched speech (Dutch sentences with English technical terms — a documented category-wide weakness M44 never tested), long-form multi-minute audio (where Whisper hallucination and streaming stability actually live), expanded numbers/dates.
- [ ] Per-engine × per-language WER tracking with a persisted baseline, and a standing **pre-tag regression gate** — the gauntlet becomes something every release runs, not a one-time event, so a regression like the M22 vocabulary-boosting bug can't survive four releases again.
- [ ] Benchmark-only columns for candidate models: **SenseVoice** (already in the vendored FluidAudio checkout, never spiked) and **Qwen3-ASR** (Dictato ships it) — measured before any adoption question is even asked.
- [ ] Establish the standing **model-watch practice**: any future candidate model gets an afternoon as a benchmark column; the table decides whether it earns a real spike (replacing the heavyweight one-milestone-per-model pattern of M40/M41).

### M47 — Model & engine landscape: consolidate, default, add/drop (version TBD)

All decisions here read from M46's table and are presented to the owner with the data before anything changes. The owner's framing (2026-07-23): research all models we could or should support — drop engines that don't fit most of our features, add ones that would make the overall matrix stronger.

- [ ] Merge the two Apple Speech engines (`appleSpeech` + `appleSpeechStreaming`) into one — streaming largely supersedes batch, same underlying `DictationTranscriber`.
- [ ] **Default-engine decision, benchmark-gated**: promote Apple Speech to the out-of-box default (zero-download first run) *only if* it lands within a pre-agreed WER margin of Parakeet on clean **and** degraded English + Dutch. The margin is defined during this milestone's research step and presented alongside the data — not hard-coded here. Existing users' selections are never touched; this is a fresh-install default only.
- [ ] Nemotron's status (keep as-is / demote to Experimental) decided on the same data; isolate or language-gate the Spanish empty-output bug (M44 finding 3); retire the "still being refined" summary wording only if the benchmarks justify it.
- [ ] Add/drop pass across the full candidate table (including M46's SenseVoice/Qwen3-ASR columns): every engine earns its place against the feature matrix (vocabulary, confidence, streaming, languages) or is proposed for removal.
- [ ] **Settings-migration test** before any engine enum/default change ships — no existing user selection may be lost (VoiceInk 2.0 lost users' custom modes on upgrade; field-research item 7 has warned about this since 2026-07-19, and no migration test exists yet).
- [ ] Revisit M44's deferred automatic cross-engine fallback (empty Nemotron output) here, where the fallback-target question has fresh data.

### M48 — Language parity: prove or prune (version TBD)

- [ ] A feature × language matrix (cleanup cues, AI polish, vocabulary boosting, confidence, streaming), each cell gauntlet-proven via M46.
- [ ] M21's German/French/Spanish cue tables — unverified by any native speaker since `v1.9.0` — validated against real Common Voice speech (a false-positive hunt: a wrong cue strip is silent text corruption), finally resolving that standing flag without waiting on testers who never came.
- [ ] Any language that fails parity gets *explicitly* reduced (e.g. transcription-only, cues disabled) or removed from selection — per the standing principle, no half-support.

### M49 — Insertion-time confidence (version TBD — USP work)

The M34 confidence signal, made load-bearing: no competitor tells the user *at insertion time* which words the engine wasn't sure about.

- [ ] Research + design: a low-confidence marker at insertion time and/or an optional review-before-insert threshold; ships behind Settings → Experimental first.
- [ ] Excludes Nemotron until its upstream hardcoded-1.0 confidence is fixed — the drafted FluidAudio patch (M44 finding 4, sitting unsubmitted) gets its submit/don't-submit decision here.

### M50 — Second-opinion ensemble (version TBD — research-first, explicit go/no-go)

Local ensemble transcription: where confidence dips on a segment, re-run just that segment through a second engine and reconcile. Nobody in the category does this; cloud apps can't afford to, and the models are already on disk.

- [ ] Spike: measure the real WER delta and latency cost on the M46 corpus. Build only if the data pays — the same discipline that closed M40–M42 honestly.

### M51 — Voice lock (version TBD — research-first)

"Only transcribe *me*": gate capture on speaker similarity so a TV, partner, or colleague doesn't leak into the transcript. FluidAudio already ships speaker-diarization/embedding models; enrollment is a few seconds of local audio. Market-empty, deeply on-brand for privacy.

- [ ] Research + prototype against the multi-voice corpus (different synthesized voices double as different speakers — M46 synergy); gauntlet results decide Experimental / production / deferred.

### M52 — Ambient vocabulary (version TBD — research-first)

Wispr Flow's IDE "Variable Recognition," generalized and privacy-safe: harvest proper nouns/rare words from the focused field's surrounding text (the same AX read M6's context-aware polish already does — not screenshots, nothing stored, transient per dictation) and feed them into the vocabulary-biasing layer M22/M38 already built. The deferred IDE integration becomes a free special case.

- [ ] Research + prototype; gauntlet-test against documents containing known OOV terms; decide Experimental / production / deferred on results.

### M53 — Live insertion (version TBD — research-first, Experimental if built)

Words appear *in the document* as you speak: insert *finalized* streaming text incrementally via the existing AX path while volatile text stays in the pill — the volatile/finalized distinction both streaming engines already expose. Only Apple's built-in dictation behaves this way; no third-party local app does. Flashy, but the riskiest gem (corrections, target-field edge cases) — Experimental gate mandatory.

- [ ] Research + prototype; decide on results.

### M54 — Cross-language dictation (version TBD — research-first)

Speak Dutch, insert English (or any supported pair): ASR → Apple's on-device Translation framework → polish → insert, fully local. Competitors only do this via cloud LLMs. Likely high real-world use for bilingual users writing in a second language all day.

- [ ] Research first: Translation framework availability/quality per language pair, then prototype and gauntlet-test round-trip quality; decide Experimental / production / deferred on results.

### M55 — Dictation coach (version TBD)

Local speaking-trend insights over data already collected: filler-word rate over time, pace, most-corrected words ("your 'uhm' rate dropped 14% this month"). Entirely local, zero competitors, small scope, big personality — a natural extension of M18's Insights.

- [ ] Design + build; gauntlet-irrelevant (pure stats over history), so the usual unit-test + live-verification bar applies instead.

### M56 — Wake word (version TBD — research-first)

Start dictation by voice via a tiny local keyword-spotting model — real accessibility value, and (owner, 2026-07-23) a likely prerequisite for any future voice-driven actions. The always-listening tension with the privacy story needs honest framing in the research step (local-only, opt-in, power cost measured).

- [ ] Research first: KWS model candidates, power draw, false-trigger rate; prototype and decide on results.

### M57 — v3.0 readiness (tag `v3.0.0`)

The M14/M25-pattern closing milestone: review, not features.

- [ ] Full review pass across everything shipped in M45–M56.
- [ ] Harness 2.0 gauntlet green as a hard release gate (its first outing in that standing role).
- [ ] README/screenshots/CHANGELOG pass; `v3.0.0` tagged on the owner's explicit go-ahead.

### Beyond v3.0 (parked by the owner, 2026-07-23)

- **MCP server** — EchoNode as a voice peripheral for the agent ecosystem (`transcribe_file`/`start_dictation` as MCP tools, mostly plumbing over M30's App Intents). Explicitly moved past v3.0.
- **Voice-driven actions / dictated computer use** — deferred; future research only. The owner's own framing: viable only with a dedicated second button or wake word (M56 is the enabler), and the far-out version is a small built-in LLM agent doing dictated computer use — "something for later for sure." Voice *editing* (cursor control, "delete last sentence") stays un-pursued per the scope guard: that's Talon's territory.

### Not scheduled (blocked on a precondition)

- [ ] **Automatic update check** — becomes viable the moment a public releases-mirror exists (ADR 0007 already sketches the design); not part of the M15–M25 sequence since that precondition doesn't exist yet. Revisit alongside any repo-visibility decision.

### Deliberately not pursued (scope guard)

- **Cloud sync, shared/team dictionaries, cross-device scratchpad, remote telemetry** — every one conflicts with the core "nothing ever leaves your Mac" promise. This is the product's moat, not a gap — reinforced by the 2026-07-15 field research: the market leader's biggest documented controversy is transmitting active-window screenshots to its cloud, and its worst organic reviews are cloud-reliability failures.
- **Meeting transcription / speaker diarization** *(considered and rejected, 2026-07-15)* — system-audio capture, diarization, and meeting exports are a different product with a big surface area; MacWhisper and the note-taker category own it. Revisit only if real users repeatedly ask EchoNode specifically for it.
- **Style memory (learning tone from the user's edits over time)** *(considered and rejected, 2026-07-15)* — Willow Voice's differentiator. Requires observing what the user does with text after insertion, which crosses the same "watching your screen" line the market leader got burned for. Our explicit per-category tone settings are the honest version of the same idea.
- **Windows/iOS/Android ports** — EchoNode is a native macOS app; breadth is Wispr Flow's game.
- **Deep IDE editor integration (Wispr Flow's "Variable Recognition")** *(considered and deferred, 2026-07-17 — M25 parity re-check, `docs/RESEARCH.md`)* — reading a specific IDE's live editor buffer (Cursor/Windsurf/VS Code) to bias transcription toward the open file's actual symbol names. Materially deeper than M24's "Code" category + Casing menu, which the roadmap always scoped as the light version for exactly this reason. Revisit only if there's real signal the user base skews toward professional developers using those specific IDEs — the same trigger M24's own original roadmap entry already named.
