# Changelog

All notable changes to EchoNode are documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [0.3.0] - 2026-07-11

### Added

- On-device transcription: dictation is transcribed after capture via a swappable `TranscriptionEngine` (ADR 0002) — Parakeet TDT 0.6B v3 (FluidAudio, default) or Whisper large-v3-turbo (WhisperKit, 99+ languages), selectable in Settings → Models.
- Model download manager: per-engine download with real progress and a "Ready" status in Settings → Models; models land in `~/Library/Application Support/EchoNode/Models`, never bundled or committed.
- Language selection in Settings → Dictation: auto-detect by default, or a manual override across the languages Parakeet v3 supports.
- Menu bar now shows the transcribed text from the last dictation.

## [0.2.0] - 2026-07-11

### Added

- System-wide dictation capture: hold the Fn (Globe) key — or a custom shortcut recorded in Settings → Dictation — to record, in hold-to-talk or toggle mode.
- Microphone capture at 16 kHz mono via AVAudioEngine, with Silero VAD (FluidAudio) trimming leading/trailing silence; silent recordings (accidental taps) are discarded.
- Floating recording pill showing a live level waveform and pipeline state; it never steals focus from the app being dictated into.
- Menu bar Start/Stop Dictation action with last-capture status. Transcription of captured audio arrives in M3.

## [0.1.0] - 2026-07-11

### Added

- Menu bar app shell (`MenuBarExtra`, no Dock icon) with pipeline status line and placeholder Start Dictation / Open History actions.
- Dictation phase state machine (idle → recording → transcribing → inserting) with validated transitions.
- Settings window with General, Dictation, Models, Dictionary, History, and About tabs; About includes version, links, and the privacy statement.
- First-launch onboarding walking through Microphone and Accessibility permissions with live status, System Settings deep links, and re-run support from the menu bar ("Setup & Permissions…") — needed because ad-hoc builds lose permission grants on rebuild.
- Launch at login toggle (SMAppService) in General settings.
- Unified `os.Logger` categories: app, audio, asr, insertion, ai.
- Repository bootstrap: XcodeGen project definition, SwiftLint/SwiftFormat configuration, lean macOS CI workflow, documentation set (architecture, roadmap, development, signing, research log) and ADRs 0001–0005.
