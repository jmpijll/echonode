---
name: EchoNode local dictation app
overview: "Build EchoNode: a fully local, native macOS (Swift/SwiftUI) dictation app inspired by Wispr Flow — hold-to-talk anywhere, on-device ASR (Parakeet v3 + Whisper large-v3-turbo), on-device AI cleanup via Apple Foundation Models — developed in a private GitHub repo with CI, docs, ADRs, and one commit per change."
todos:
  - id: m0-bootstrap
    content: "M0: Create private repo jmpijll/echonode, XcodeGen project skeleton, SwiftLint/SwiftFormat, CI workflow, docs skeleton (README, RESEARCH, ARCHITECTURE, CHANGELOG, ADRs)"
    status: completed
  - id: m1-shell
    content: "M1: Menu bar app shell, settings window scaffold, onboarding with Mic + Accessibility permission flow, launch-at-login"
    status: completed
  - id: m2-capture
    content: "M2: Fn hold + configurable hotkeys, AVAudioEngine capture, VAD, floating recording pill with waveform"
    status: pending
  - id: m3-transcription
    content: "M3: TranscriptionEngine protocol, FluidAudio Parakeet v3 default, WhisperKit large-v3-turbo option, model download manager, language selection"
    status: pending
  - id: m4-insertion
    content: "M4: AX + paste text insertion with clipboard restore, searchable dictation history"
    status: pending
  - id: m5-cleanup
    content: "M5: Rule-based cleanup pipeline (fillers, self-corrections, punctuation, lists), personal dictionary, snippets, press-enter command, unit tests"
    status: pending
  - id: m6-ai
    content: "M6: Foundation Models polish — Auto Cleanup levels, tone per app category, context awareness, fallback handling"
    status: pending
  - id: m7-command
    content: "M7: Command Mode — rewrite selected text or generate inline from spoken instructions"
    status: pending
  - id: m8-extras
    content: "M8: Floating scratchpad, per-app overrides, sound feedback, mute-while-dictating"
    status: pending
  - id: m9-release
    content: "M9: Release workflow (DMG on tag, env-gated signing), app icon, docs final pass, tagged v0.9 release"
    status: pending
isProject: false
---

> **Historical reference, frozen at project kickoff (2026-07-11).** This is the original planning
> document (authored in Cursor) that scoped EchoNode before work began. Todo statuses above are
> **not** kept current — [`docs/ROADMAP.md`](ROADMAP.md) is the live milestone tracker and
> [`docs/HANDOFF.md`](HANDOFF.md) is the current state. Keep this file for the original rationale
> and feature-parity targets; don't edit it as work progresses.

# EchoNode — Fully Local Wispr Flow-Inspired Dictation for macOS

## What we're building

A native menu-bar app: hold a key, speak, and clean formatted text appears in whatever app you're in. 100% on-device — audio, transcription, and AI enhancement never leave the Mac.

Feature parity targets (from Wispr Flow research):

- System-wide dictation via hold-to-talk (Fn by default) or toggle mode, with a floating recording pill showing live waveform/state
- Real-time auto-edits: filler-word removal, self-correction handling ("no wait, I mean…"), punctuation, list formatting
- Personal dictionary (manual + learned terms), voice snippets (spoken cue expands to full text)
- Tone/style per app category (Personal/Work/Email/Other) and context-aware output
- Command Mode: select text, speak an instruction ("make this more concise"), text is replaced inline
- "Press enter" voice command, history with search, floating scratchpad
- Onboarding that handles Microphone + Accessibility permissions gracefully

## Key technical decisions (each gets an ADR)

- **App**: Swift 6 / SwiftUI `MenuBarExtra` app, deployment target macOS 26 (your machine), unsandboxed + hardened runtime (Accessibility API requires it). Project generated with **XcodeGen** (`project.yml` in git, `.xcodeproj` ignored).
- **ASR** — engine abstraction (`TranscriptionEngine` protocol) with two backends:
  - Default: **Parakeet TDT 0.6B v3** via [FluidAudio](https://github.com/FluidInference/FluidAudio) (CoreML on Neural Engine; beats Whisper large-v3 on English/EU accuracy incl. Dutch, ~10–20x faster, no hallucinations)
  - Multilingual: **Whisper large-v3-turbo** via WhisperKit (99+ languages)
  - Models downloaded in-app to `~/Library/Application Support/EchoNode/Models` (never in git); Silero VAD via FluidAudio
- **AI enhancement**: macOS 26 **Foundation Models** framework (on-device Apple Intelligence 3B model, zero download) for tone matching, Auto Cleanup levels, and Command Mode — availability-gated with a deterministic rule-based pipeline as the always-available fallback
- **Text insertion**: Accessibility (AXUIElement) direct insertion where possible; clipboard paste (save → Cmd-V → restore) fallback; per-app quirk handling
- **Hotkeys**: CGEventTap for Fn hold detection + `KeyboardShortcuts` package for user-configurable combos
- **Storage**: SwiftData (history, dictionary, snippets); os.Logger unified logging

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

## Repo, process, and CI

- Private repo **`jmpijll/echonode`** created via `gh` from this folder; `main` branch, tags `v0.x.y` per milestone
- **Conventional Commits, one logical change per commit** (feat/fix/docs/ci/refactor/test); `CHANGELOG.md` (Keep a Changelog) updated with every user-facing change
- Docs maintained continuously: `README.md`, `docs/ARCHITECTURE.md`, `docs/RESEARCH.md` (today's findings logged), `docs/ROADMAP.md`, `docs/decisions/NNNN-*.md` (ADRs), `docs/DEVELOPMENT.md`, `docs/SIGNING.md`
- **CI** (`.github/workflows/ci.yml`, `macos-26` arm64 runner): XcodeGen → build → unit tests → SwiftLint/SwiftFormat. Kept lean (SPM caching, concurrency cancellation, no model downloads) because private-repo macOS minutes bill at 10x
- **Release** (`.github/workflows/release.yml`, on tag): Release build → ad-hoc sign → DMG → GitHub Release with changelog notes. Signing step env-gated so Developer ID + notarytool can be added later by just setting secrets (documented in `docs/SIGNING.md`)

## Milestones (each = a series of small commits, tagged on completion)

- **M0 Bootstrap**: private repo, XcodeGen skeleton, lint/format config, CI, docs skeleton + research/ADRs
- **M1 App shell**: menu bar app, settings window scaffold, onboarding + permissions flow, launch-at-login
- **M2 Capture**: Fn hold/toggle hotkeys, audio capture, VAD, floating recording pill with waveform
- **M3 Transcription**: engine protocol, Parakeet v3 default, WhisperKit option, model manager with download UI, language selection
- **M4 Insert + history**: AX/paste insertion, clipboard restore, searchable history UI
- **M5 Cleanup pipeline v1**: deterministic filler/correction/punctuation/list rules, personal dictionary, snippets, "press enter" — heavily unit-tested (pure logic core)
- **M6 AI polish**: Foundation Models integration, Auto Cleanup levels, tone per app category, context awareness, graceful fallback
- **M7 Command Mode**: selection capture via AX, spoken instruction → rewrite/replace, inline generation with no selection
- **M8 Scratchpad + extras**: floating scratchpad, per-app overrides, sound feedback, mute-audio-while-dictating
- **M9 Release pipeline + polish**: DMG releases via Actions, app icon, README/docs final pass, v0.9 release

## Risks / notes

- Accessibility + Input Monitoring permissions must be re-granted when the binary changes (ad-hoc signing); onboarding will detect and guide re-granting — this is the main day-to-day friction of the no-paid-account route
- 16 GB RAM is comfortable: Parakeet uses ~66 MB on the ANE; Foundation Models is system-managed
- Foundation Models requires Apple Intelligence enabled in System Settings; the rule-based pipeline keeps the app fully functional without it