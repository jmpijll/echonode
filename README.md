# EchoNode

**Fully local AI dictation for macOS — hold a key, speak, and clean, formatted text appears in whatever app you're in.**

EchoNode is a native menu-bar app inspired by [Wispr Flow](https://wisprflow.ai), with one hard rule: **nothing ever leaves your Mac**. Audio capture, speech recognition, and AI text enhancement all run on-device.

## Features

Feature-complete as of `v0.9.0`; since then, real-use fix passes and localization have shipped through `v0.10.1` (see the [roadmap](docs/ROADMAP.md) for milestone history):

- **System-wide hold-to-talk** — hold a key (Fn by default) in any text field, speak, release; also a toggle mode. A floating pill shows live recording state.
- **On-device transcription** — NVIDIA Parakeet TDT 0.6B v3 (default, 25 European languages, runs on the Neural Engine) or Whisper large-v3-turbo (99+ languages) — both downloaded in-app, never bundled.
- **Real-time auto-edits** — filler-word removal, self-correction handling ("no wait, I mean…"), punctuation, list formatting; English and Dutch each have their own verified cue words, not a translation of the other.
- **AI polish, locally** — Apple Foundation Models (the on-device Apple Intelligence model) for cleanup levels and tone per app category, with a deterministic rule pipeline as the always-available fallback.
- **Personal dictionary & snippets** — custom terms and spoken cues that expand into full text.
- **Command Mode** — select text, speak an instruction ("make this more concise"), the selection is rewritten in place.
- **History & scratchpad** — searchable dictation history and a floating note window.
- **Per-app overrides** — disable dictation entirely for a given app, or force a specific transcription engine, language, or cleanup intensity while it's frontmost.
- **Sound feedback & mute-while-dictating** — optional start/stop chimes, and an opt-in system-audio mute so background music doesn't bleed into the recording.
- **English & Dutch interface** — the UI follows the macOS system language (English default, Dutch translation), with no in-app switcher needed.

## Status

| Milestone | Description | Status |
| --- | --- | --- |
| M0 | Repo bootstrap: project generation, CI, docs, ADRs | ✅ Done |
| M1 | App shell: menu bar, settings, onboarding + permissions, launch-at-login | ✅ Done |
| M2 | Hotkeys, audio capture, VAD, recording pill | ✅ Done |
| M3 | Transcription engines (Parakeet v3, Whisper large-v3-turbo), model manager | ✅ Done |
| M4 | Text insertion (AX + paste) and history | ✅ Done |
| M5 | Rule-based cleanup pipeline, dictionary, snippets | ✅ Done |
| M6 | Foundation Models polish: cleanup levels, tone, context | ✅ Done |
| M7 | Command Mode | ✅ Done |
| M8 | Scratchpad and extras | ✅ Done |
| M9 | Release pipeline, app icon, v0.9 | ✅ Done |
| M10 | English/Dutch localization (`v0.10.0`) | ✅ Done |
| M11 | Nothing fails silently — friendly status for every failure path (`v0.11.0`) | ✅ Done |
| M12 | Dutch-first dictation quality — the cleanup pipeline works in Dutch too (`v0.12.0`) | ✅ Done |
| M13 | Native polish — per-tab Settings sizing, an app picker, and other HIG cleanup (`v0.13.0`) | ✅ Done |

Work after M10 is driven by real user feedback and review findings rather than a fixed milestone list — see [docs/REVIEW-2026-07-15.md](docs/REVIEW-2026-07-15.md) for the current findings and the proposed path to `v1.0.0`.

## Requirements

- Apple Silicon Mac (M1 or newer)
- macOS 26 (Tahoe) or newer
- For AI polish: Apple Intelligence enabled in System Settings (optional — the rule pipeline works without it)

## Download

Signed, notarized DMGs are published on the [Releases page](https://github.com/jmpijll/echonode/releases) starting with `v0.9.0` — download, open the DMG, drag EchoNode to Applications. No Gatekeeper warning, since these builds are notarized (see [docs/SIGNING.md](docs/SIGNING.md)).

## Building

```bash
git clone https://github.com/jmpijll/echonode.git
cd echonode
./scripts/bootstrap.sh   # installs xcodegen/swiftlint/swiftformat via Homebrew, generates the Xcode project
make build               # or: open EchoNode.xcodeproj
```

`EchoNode.xcodeproj` is generated from `project.yml` and is not checked in — run `make generate` (or `xcodegen generate`) after adding or removing source files. Other targets: `make test`, `make lint`, `make format`.

Builds are ad-hoc signed (no Apple Developer account needed). One consequence: macOS treats every rebuild as a new app, so Microphone and Accessibility permissions must be re-granted after rebuilding — the onboarding flow detects this and walks you through it. See [docs/SIGNING.md](docs/SIGNING.md).

## Privacy

EchoNode is designed so that **no audio, transcript, or any derived data ever leaves your Mac**:

- Speech recognition runs on-device (CoreML / Neural Engine).
- AI enhancement uses Apple's on-device Foundation Models — no cloud LLM, no API keys.
- The app has no networking except downloading ASR models (in-app, from public model repositories) into `~/Library/Application Support/EchoNode/Models`.
- History is stored locally and can be cleared at any time.

## Documentation

| Document | Contents |
| --- | --- |
| [docs/HANDOFF.md](docs/HANDOFF.md) | Agent handoff: current state, next steps, gotchas |
| [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) | Pipeline layers, module map, directory layout |
| [docs/ROADMAP.md](docs/ROADMAP.md) | Milestones M0–M10 with current status, and the proposed path to v1.0 |
| [docs/REVIEW-2026-07-15.md](docs/REVIEW-2026-07-15.md) | Full code/UX/docs review at v0.10.1: findings by severity, v1.0 roadmap input |
| [docs/DEVELOPMENT.md](docs/DEVELOPMENT.md) | Setup, XcodeGen workflow, commit conventions, tests/lint |
| [docs/SIGNING.md](docs/SIGNING.md) | Ad-hoc signing today, Developer ID + notarization later |
| [docs/RESEARCH.md](docs/RESEARCH.md) | Research log: Wispr Flow feature analysis, ASR landscape, on-device AI |
| [docs/decisions/](docs/decisions/) | Architecture Decision Records |
| [CHANGELOG.md](CHANGELOG.md) | Keep a Changelog format |

## License

[MIT](LICENSE) © 2026 Jamie van der Pijll
