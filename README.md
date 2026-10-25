# EchoNode

![Platform](https://img.shields.io/badge/platform-macOS%2026%2B-blue)
![Swift](https://img.shields.io/badge/Swift-6-orange)
![License](https://img.shields.io/badge/license-MIT-green)

**Fully local AI dictation for macOS — hold a key, speak, and clean, formatted text appears in whatever app you're in.**

EchoNode is a native menu-bar app inspired by [Wispr Flow](https://wisprflow.ai), with one hard rule: **nothing ever leaves your Mac**. Audio capture, speech recognition, and AI text enhancement all run on-device.

## Features

Current as of `v3.1.0` (the latest downloadable release, 2026-07-30 — see the [roadmap](docs/ROADMAP.md) for milestone history and what's planned next):

- **System-wide hold-to-talk** — hold a key (Fn by default), or an extra mouse button, in any text field, speak, release; also a toggle mode and a **Hybrid** mode (tap to toggle, hold to push-to-talk), each set independently per source (Fn key, custom shortcut, mouse button), with a safety cap so a stuck key or a forgotten toggle can't record forever. A floating, draggable pill shows live recording state, plus a quick language switch right in the menu bar.
- **Whisper mode (opt-in)** — Settings → Dictation → "Recognize whispered speech" turns on a far more permissive voice-detection threshold, so genuinely quiet or whispered speech is captured at all instead of being silently treated as no speech. For shared spaces where you'd rather not dictate at normal volume.
- **Microphone control** — pick a specific input device, or turn on "prefer built-in microphone" to automatically avoid a Bluetooth headset's lower audio quality.
- **Mid-dictation crash recovery** — if EchoNode crashes or is force-quit mid-recording, the next launch recovers and transcribes that audio automatically, filed straight to History.
- **Four on-device transcription engines** — Parakeet (NVIDIA Parakeet TDT 0.6B v3, the default; 25 European languages, runs on the Neural Engine), Whisper (large-v3-turbo, 99+ languages), Apple Speech (Apple's own on-device engine, macOS 26 — no EchoNode-managed download, streams your words live as you speak), and Nemotron (3.5 Multilingual, streams live across 100+ languages; experimental — hidden from the picker by default, reveal it via Settings → Transcription). Grouped into "Live text" and "Best quality" in every picker; each engine's Settings row shows badges for what it supports — live text, custom vocabulary, a confidence signal, no download — so it's clear at a glance what separates them, not just a name.
- **Live streaming transcription** — Apple Speech and Nemotron show your words appearing in the recording pill as you speak, instead of only after you release the key. Parakeet and Whisper stay available as "best quality" alternatives; see the [CHANGELOG](CHANGELOG.md)'s known limitations for Auto-detect's current rough edges.
- **Real-time auto-edits** — filler-word removal, self-correction handling ("no wait, I mean…"), punctuation, list formatting; English, Dutch, German, French, and Spanish each have their own cue words, not a translation of the others (German/French/Spanish added in M21, built conservative and not yet native-speaker verified — see the [CHANGELOG](CHANGELOG.md)).
- **AI polish, locally** — Apple Foundation Models (the on-device Apple Intelligence model) for cleanup levels and tone per app category, with a deterministic rule pipeline as the always-available fallback. A Settings → AI Polish "Standing Instruction" field applies one always-on style preference to every polish call, on top of tone and intensity — e.g. "never use em dashes" or "always write numbers as digits."
- **Personal dictionary & snippets** — custom terms and spoken cues that expand into full text.
- **Vocabulary boosting (opt-in)** — Settings → Vocabulary: save names or jargon the transcript often gets wrong. Corrected using real acoustic evidence for Parakeet and Nemotron (a one-time ~97.5 MB download), or a decode-time hint for Apple Speech (no extra download) — a step beyond the Dictionary's after-the-fact text find/replace, since it catches a misheard name however it got mangled, not just one specific wrong spelling. Whisper's own hint is temporarily disabled pending an upstream fix — see the [CHANGELOG](CHANGELOG.md).
- **Insertion-time confidence (Experimental, opt-in)** — Settings → Experimental: flag words the engine wasn't confident about right after inserting, or pause insertion entirely for an explicit Insert Anyway/Discard choice — a safety net for the dictations most likely to have a real mistake in them.
- **Voice lock (Experimental, opt-in)** — Settings → Experimental: enroll your voice, and a dictation that doesn't sound like you — a TV, a colleague, someone else in the room — pauses before inserting instead of silently typing someone else's words.
- **Cross-language dictation (Experimental, opt-in)** — Settings → Experimental: speak in whatever language comes naturally, and EchoNode inserts it translated into a language you pick, fully on-device via Apple's Translation framework — no cloud round-trip.
- **Command Mode** — select text, speak an instruction ("make this more concise"), the selection is rewritten in place.
- **Transforms** — save a named rewrite instruction once (Settings → Transforms), then apply it to any selection from the menu bar's Transforms submenu — no need to speak it every time.
- **File transcription** — "Transcribe Audio File…" in the menu bar transcribes an existing audio file with your default engine, writing a sibling `.txt` file and copying the result to the clipboard.
- **Local Insights, with a Coach** — a Settings tab showing words dictated, dictation time, estimated time saved vs. typing, and a per-app breakdown, plus a "Coach" section: your filler-word rate, self-correction rate, and pace over the last 30 days compared to the 30 days before that, and the words you correct yourself on most often. Computed entirely from your on-device history — no telemetry, nothing ever sent anywhere.
- **History & scratchpad** — searchable dictation history and a floating note window.
- **Per-app overrides** — disable dictation entirely for a given app, or force a specific transcription engine, language, or cleanup intensity while it's frontmost. For Safari and Chromium-based browsers, these overrides can also be scoped to a specific site (e.g. always disable dictation on a banking site), with a "Detect Current URL" button so you never have to type the pattern by hand.
- **Sound feedback & mute-while-dictating** — optional start/stop chimes, and an opt-in system-audio mute so background music doesn't bleed into the recording.
- **English & Dutch interface** — the UI follows the macOS system language (English default, Dutch translation), with no in-app switcher needed.
- **Code-aware dictation** — assign an editor/terminal to the new "Code" app category so dictated identifiers arrive without an unwanted capital letter or trailing period; the menu bar's "Casing" submenu deterministically converts any selection to camelCase, snake_case, PascalCase, or kebab-case.
- **Shortcuts, Spotlight & Siri actions** — Start Dictation, Stop Dictation, and Transcribe Audio File, all runnable from outside the app (a keyboard shortcut, an Automation, a script) without switching away from whatever app you're using; Transcribe Audio File returns the transcript text directly for chaining into further Shortcuts steps.

## Screenshots

<table>
<tr>
<td width="50%">

**Menu bar**
Start dictation, open Command Mode, run a Transform or the deterministic Casing menu, jump to History or the scratchpad — everything is one click from the menu bar icon.

<img src="docs/images/menu-bar.png" alt="EchoNode menu bar dropdown showing Start Dictation, Start Command Mode, Language, Transforms, Casing, Transcribe Audio File, Open History, Show Scratchpad, Settings, Setup & Permissions, Check for Updates, and About" width="100%">

</td>
<td width="50%">

**Dictation settings**
Hotkey behavior, the Fn key or a spare mouse button, a custom shortcut, language, and "Recognize whispered speech" — all in one tab, alongside Command Mode and Scratchpad shortcuts.

<img src="docs/images/settings-dictation.png" alt="EchoNode Dictation settings tab, showing hotkey behavior, Fn key, mouse button, custom shortcut, language, and whisper mode options" width="100%">

</td>
</tr>
<tr>
<td width="50%">

**AI Polish settings**
Cleanup level and tone per app category — including "Code," which defaults to a Literal tone — with a native app picker: search by name, or browse via Finder for anything not auto-detected.

<img src="docs/images/settings-ai-polish.png" alt="EchoNode AI Polish settings tab, showing cleanup intensity, tone by app category including the Code category set to Literal, and the app picker" width="100%">

</td>
<td width="50%">

**About**
Version, privacy statement, and links back to this repository.

<img src="docs/images/settings-about.png" alt="EchoNode About settings tab" width="100%">

</td>
</tr>
</table>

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
| M14 | v1.0 readiness — manual update check, README screenshots/FAQ | ✅ Done |
| **v1.0.0** | **First stable release** | ✅ **Released** |
| v1.1.0 | Recording length cap, repositionable pill, quick language switch, remove-download | ✅ Done |
| v1.2.0 | Live (Beta) streaming transcription (opt-in) | ✅ Done — known Auto-detect rough edges, see CHANGELOG |
| M15 / v1.3.0 | Capture control & reliability — microphone control, mouse button push-to-talk, crash recovery | ✅ Done |
| M16 / v1.4.0 | Transforms — saved custom rewrite prompts, run from the menu bar | ✅ Done |
| M17 / v1.5.0 | File transcription, lite — transcribe an existing audio file from the menu bar | ✅ Done |
| v1.5.1 | Dutch translation quality pass (not a milestone) | ✅ Done |
| M18 / v1.6.0 | Local Insights — words dictated, dictation time, time saved, per-app breakdown | ✅ Done |
| M19 / v1.7.0 | Per-URL browser overrides — site-specific rules for Safari and Chromium-based browsers | ✅ Done |
| M20 / v1.8.0 | Whisper mode — recognize quiet/whispered speech the default detection misses | ✅ Done |
| M21 / v1.9.0 | More cleanup-pipeline languages — German, French, Spanish cue-word tables | ✅ Done — conservative, not yet native-speaker verified, see CHANGELOG |
| M22 / v1.10.0 | ASR-level custom vocabulary — acoustic rescoring (Parakeet/Live Beta) + a decode-time hint (Whisper) | ✅ Done |
| M23 / v1.11.0 | Apple SpeechAnalyzer as a third engine — an "Instant" mode with no EchoNode-managed download | ✅ Done |
| M24 / v1.12.0 | Code-aware dictation — a "Code" app category plus a deterministic camelCase/snake_case/PascalCase/kebab-case Casing menu | ✅ Done |
| M25 | v2.0 readiness — full code review (5 bugs fixed), Wispr Flow parity re-check, docs pass | ✅ Done |
| **v2.0.0** | **Second stable release** | ✅ **Released** |
| M26 / v2.0.1 | Live (Beta) fix & finish — a silence-priming fix for chunk-boundary word loss, plus a softened AI-polish language hint | ✅ **Released** — real-mic verification still pending, see CHANGELOG |
| M27 / v2.0.2 | Insertion & capture bulletproofing — insertion now targets the element focused at record-start | ✅ **Released** — capture-edge trimming and insertion latency measured, no defect found |
| M28 / v2.0.3 | Mute-audio robustness — retry-until-confirmed unmute, plus a volume-restore safety net | ✅ **Released** |
| M29 / v2.1.0 | Standing instructions — a persistent user-authored rule applied to every AI polish call, plus a fix for a pre-existing "Excited" tone bug | ✅ **Released** |
| M30 / v2.2.0 | Scriptability lite — Start Dictation, Stop Dictation, and Transcribe Audio File as background Shortcuts/Spotlight/Siri actions | ✅ **Released** |
| M31 / v2.2.1 | Whisper hallucination guard — a defensive fix for large-v3-turbo's fabricated-repetition failure mode, reproduced live | ✅ **Released** |
| M32 / v2.3.0 | Hotkey ergonomics & engine guidance — per-source Hybrid activation, plus a side-by-side engine comparison in Settings and onboarding | ✅ **Released** |
| M33 | Auto-routing & engine feature-parity research — four research passes across all four engines, producing ten follow-up milestones (M34, M36–M44) | ✅ Done — research-only, see `docs/archive/RESEARCH.md`/`docs/ROADMAP.md` |
| M34 / v2.4.0 | Universal per-word confidence signal — word-level confidence for all four engines, plus a new Settings → Experimental tab gating unvalidated features | ✅ **Released** |
| M35 / v2.5.0 | Settings window redesign — a native macOS-style sidebar instead of the top toolbar, which keeps widening every time a tab is added | ✅ **Released** |
| M36 / v2.6.0 | Universal language auto-detect via `NLLanguageRecognizer` — closes the gap for Parakeet/Apple Speech and cross-checks Whisper/Nemotron's own signal | ✅ **Released** |
| M37 / v2.6.1 | Fix Nemotron's leaked `<unk>` token — a stray special token from the model's own vocabulary could leak into the transcript | ✅ **Released** |
| M38 / v2.7.0 | Apple Speech vocabulary boosting via `AnalysisContext.contextualStrings` — Instant now uses your saved terms too | ✅ **Released** |
| M38.1 / v2.7.1 | Two real bugs found while verifying M38 — Instant failed with any explicit language selected; file transcription never used saved vocabulary terms for any engine | ✅ **Released** |
| M39 / v2.8.0 | Apple Speech real streaming — a fifth engine, "Apple Speech (Streaming)"; also redesigned how every engine is named and its capabilities shown (model-based names, per-feature badges) app-wide | ✅ **Released** |
| M40 | Mistral Voxtral spike — measured the community MLX port on real hardware | ✅ Done — research-only, not adopting: streaming took 22.8s to a first partial and then hung; see `docs/archive/RESEARCH.md` |
| M41 | Parakeet Unified spike — measured a real English-only streaming candidate | ✅ Done — research-only, not building: streaming works (2.1s to first partial, no hangs), but loses to the current default on jargon-heavy WER and adds no language coverage; see `docs/archive/RESEARCH.md` |
| M42 | Confidence-gated universal vocabulary matching — a phonetic-matcher prototype tested against real mangled-term audio | ✅ Done — research-only, not building: the mechanism is sound, but the prototyped algorithm had a real false-positive flaw on short word+initialism terms; see `docs/archive/RESEARCH.md` |
| M43 | Per-term vocabulary-matching sensitivity | ⏳ Deferred at the owner's request — not urgent, build once a user reports the specific problem it solves |
| M44 / v2.8.1 | 100+-sample synthetic validation gate across all 5 engines — found and fixed two real bugs (vocabulary boosting had never actually worked), tuned a real over-correction problem, added a Nemotron diagnostic safety net | ✅ **Released** |
| M45 | Docs restructure & agent ergonomics — lean handoff + archive + codebase notes split, beta-testing guide retired, pre-approved agent tooling (first milestone of the M45–M57 arc toward `v3.0.0`) | ✅ Done — docs/process only, no release |
| M46 | Validation Harness 2.0 — 448-item WER benchmark (multi-voice, degraded, FLEURS real speech in 5 languages), checked-in baseline + `make validate` regression gate, SenseVoice/Qwen3-ASR candidate columns; findings in `docs/archive/reports/M46-BENCH-REPORT.md` | ✅ Done — QA infrastructure, no release |
| M47 | Engine consolidation — merged the two Apple Speech engines into one (streams live, batch for files), demoted Nemotron to Experimental, switched Whisper to a smaller quant, reframed streaming as a soft picker grouping; Cohere spiked twice and parked both times | ✅ Done — built, **released** in `v3.0.0` |
| M48 | Language parity: prove or prune — validated German/French/Spanish cleanup cue tables against 148k real Common Voice sentences (one real bug found and fixed), checked every feature × language combination | ✅ Done — built, **released** in `v3.0.0` |
| M49 | Insertion-time confidence — two Settings → Experimental toggles to flag or pause on uncertain words before they're inserted | ✅ Done — built, **released** in `v3.0.0` |
| M50 | Second-opinion ensemble spike — re-running low-confidence segments through a second engine and reconciling | ✅ Done — research-only, not adopted: real but small WER gain that hurt the two most-used languages, see `docs/archive/reports/M50-ENSEMBLE-REPORT.md` |
| M51 | Voice lock — a Settings → Experimental toggle that pauses insertion when a dictation doesn't sound like your enrolled voice | ✅ Done — built, **released** in `v3.0.0` |
| M52 | Ambient vocabulary research — found and fixed a severe, pre-existing bug that silently emptied every Whisper dictation with a saved vocabulary term; the ambient-vocabulary feature itself deferred (a real content-corruption risk found for automatically-derived terms) | ✅ Done — the Whisper fix **released** in `v3.0.0`; see `docs/archive/reports/M52-AMBIENT-VOCAB-REPORT.md` |
| M53 | Live insertion research — proved the insert-and-replace-in-place mechanism against a real document, but found Chrome/Safari's web content unreachable via Accessibility by default | ✅ Done — deferred, not built, see `docs/archive/reports/M53-LIVE-INSERTION-REPORT.md` |
| M54 | Cross-language dictation — a Settings → Experimental toggle to translate a dictation into another language, fully on-device via Apple's Translation framework | ✅ Done — built, **released** in `v3.0.0` |
| M55 | Dictation Coach — a "Coach" section in Settings → Insights showing filler-word/self-correction/pace trends over the last 30 days | ✅ Done — built, **released** in `v3.0.0` |
| M56 | Wake word research — three real keyword-spotting candidates found, each with a real cost; two platform-level costs found that apply regardless (a permanent privacy indicator, no idle sleep while listening) | ✅ Done — deferred, not built, see `docs/archive/reports/M56-WAKEWORD-REPORT.md` |
| M57 | v3.0 readiness — full code review across everything shipped in M45–M56 (two real bugs found and fixed), the Harness 2.0 regression gate's first outing as a hard release gate, this README/CHANGELOG pass | ✅ Done — see `docs/archive/REVIEW-2026-07-29.md` |
| **v3.0.0** | **Third stable release** | ✅ **Released** (2026-07-29) |
| Audit | Full post-v3.0.0 codebase audit — every source file read, dependencies checked, findings scheduled as M58–M61 | ✅ Done — see `docs/archive/AUDIT-2026-07-30.md` |
| M58 | Audit small-fixes batch — Settings search index refresh, a shared `ReviewDecisionAwaiter` for the two review gates, `vDSP` conversion fix, `TransformStore`/`RecordingRecovery` test coverage, release DMGs moved to `dist/` | ✅ Done — built, **released** in `v3.1.0` |
| M59 | Upstream watch: FluidAudio next release + WhisperKit vocabulary fix | ⏳ Trigger-based, not scheduled — neither has shipped yet, see `docs/ROADMAP.md` |
| M60 | Voice lock performance + robustness — moved speaker-embedding extraction off the main actor; a harness spike found and fixed a real false-reject risk from verifying against untrimmed audio | ✅ Done — built, **released** in `v3.1.0`; real-mic verification still blocked (no mic this session) |
| M61 | Insights memoization — the stats pass over your dictation history no longer re-runs on every render, only when history actually changes | ✅ Done — built, **released** in `v3.1.0` |
| **v3.1.0** | **Fourth stable release — the M58–M61 audit-seeded backlog** | ✅ **Released** (2026-07-30) |

Work after M10 was driven by real user feedback and review findings rather than a fixed milestone list, until the [roadmap](docs/ROADMAP.md) was restructured back into numbered milestones (M15 onward, building toward `v2.0.0`) once the post-1.0 backlog was clear enough to sequence. M11–M14 closed out the [2026-07-15 full review](docs/archive/REVIEW-2026-07-15.md), and a same-day [final pre-1.0 review](docs/archive/REVIEW-2026-07-15-FINAL.md) confirmed practical feature parity with Wispr Flow's desktop core before `v1.0.0` was tagged. `v1.1.0` shipped the near-term tier of the post-1.0 roadmap the same day, `v1.2.0` shipped the roadmap's streaming-transcription "bigger bet" the day after, and `v1.3.0` through `v1.12.0` shipped the ten numbered post-restructure milestones (M15–M24) over the following days. M25 closed out that arc with a full code review across every file touched since M15 ([`docs/archive/REVIEW-2026-07-17.md`](docs/archive/REVIEW-2026-07-17.md) — five confirmed bugs fixed) and a fresh Wispr Flow parity re-check before `v2.0.0` was tagged. A 2026-07-19 field-research pass (mirroring the one that seeded M15–M25) produced M26–M32, the next numbered arc — each starts with its own dedicated research step before implementation choices are locked in, and real user reports still jump the queue ahead of any numbered milestone. Unlike the M15–M25 arc (all genuinely new capabilities, each its own minor version), M26–M28 are fixes to existing `v2.0.0` functionality and version as patches (`v2.0.1`, `v2.0.2`, ...) — later milestones get a minor bump only if their research leads to an actual new feature; see `docs/ROADMAP.md`'s versioning note. A 2026-07-23 retrospective/brainstorm session then seeded the current arc — M45–M57, the road to `v3.0.0` — see `docs/ROADMAP.md`'s "Post-v2.8.1 roadmap" section. M57 closed that arc the same way M25 closed the one before it: a full code review across every file touched since `v2.8.1` ([`docs/archive/REVIEW-2026-07-29.md`](docs/archive/REVIEW-2026-07-29.md) — two confirmed bugs fixed), the Harness 2.0 regression gate's first outing as a hard release gate (green), and this README/CHANGELOG pass — `v3.0.0` was tagged and released on the owner's go-ahead the same day. A full codebase audit the day after (`docs/archive/AUDIT-2026-07-30.md`) seeded the next backlog, M58–M61 — all four done the same day (M59 stays trigger-based, not scheduled), tagged and released as `v3.1.0` on the owner's go-ahead.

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

On the maintainer's machine, local builds sign with the same Developer ID certificate as releases, so permissions persist across rebuilds. Building without that certificate works too — pass `CODE_SIGNING_ALLOWED=NO` to `xcodebuild` (see the Makefile) for an ad-hoc build; macOS then treats every rebuild as a new app, so Microphone and Accessibility permissions must be re-granted after rebuilding — the onboarding flow detects this and walks you through it. See [docs/SIGNING.md](docs/SIGNING.md).

## Privacy

EchoNode is designed so that **no audio, transcript, or any derived data ever leaves your Mac**:

- Speech recognition runs on-device (CoreML / Neural Engine).
- AI enhancement uses Apple's on-device Foundation Models — no cloud LLM, no API keys.
- The app has no networking except downloading ASR models (in-app, from public model repositories) into `~/Library/Application Support/EchoNode/Models`.
- History is stored locally and can be cleared at any time.

## FAQ

**Does EchoNode need an internet connection?**
No, except once per transcription engine to download its model the first time you select it (a few hundred MB–GB, shown as a progress status in the menu bar). After that, dictation, AI polish, and everything else run fully offline.

**Where does my audio and transcript data go?**
Nowhere. Speech recognition and AI enhancement both run on-device — see [Privacy](#privacy). History is stored locally in SwiftData and can be cleared at any time from the History window.

**Why do I have to grant Microphone/Accessibility access again after rebuilding from source?**
This only happens for ad-hoc builds — building without a Developer ID certificate (`CODE_SIGNING_ALLOWED=NO`) gives the app a new signature on every rebuild, and macOS ties TCC permissions to the exact signature, so each rebuild looks like a new app to the system. The onboarding flow (Setup & Permissions…) detects this and walks you through re-granting. Builds signed with a stable Developer ID certificate — including the notarized DMG releases from the [Releases page](https://github.com/jmpijll/echonode/releases) — keep the same signature across rebuilds and updates, so permissions persist. See [docs/SIGNING.md](docs/SIGNING.md).

**Does dictation work in every app?**
In most native and web-based text fields, yes — EchoNode inserts directly via the Accessibility API, and falls back to a clipboard paste for apps that don't expose an editable field to Accessibility. A handful of apps that block both (custom-drawn editors, some sandboxed or DRM'd apps) may not accept inserted text; use a per-app override to disable dictation there if needed.

**What happens if Apple Intelligence isn't available or enabled on my Mac?**
AI polish falls back to a deterministic rule-based cleanup pipeline (filler-word removal, self-corrections, punctuation, list formatting) that works without it — Apple Intelligence just adds tone/style-aware rewriting on top.

**Which languages are supported?**
The UI is English and Dutch, following your system language automatically. For transcription, Parakeet (the default engine) covers 25 European languages, Whisper covers 99+, and Nemotron streams in ~40 languages; the real-time cleanup pipeline (filler words, self-corrections, etc.) has hand-tuned cue words for English, Dutch, German, French, and Spanish (the latter three conservative and not yet native-speaker verified), with other transcription languages passing through unedited.

**Is the Nemotron (streaming) transcription engine reliable?**
It's opt-in, and still being tested against real speech. With Auto-detect selected specifically, the detected language can come out wrong, and the very first word(s) of a dictation can occasionally be missing from the final text (though not from what you saw live in the pill while speaking) — see the [CHANGELOG](CHANGELOG.md) for the current known-limitations detail. Parakeet, the default engine, is unaffected. If you hit this, noting whether Auto-detect or an explicit language was selected is the most useful detail to report.

**What audio formats does "Transcribe Audio File…" support?**
Anything AVFoundation can read — mp3, wav, m4a, aac, and most other common formats. It's a single-file, plain-text tool by design (see the [roadmap](docs/ROADMAP.md)): no batch folders, subtitle export, or speaker diarization. The transcript is written next to the source file (`recording.mp3` → `recording.txt`) and copied to the clipboard.

**What counts toward the Insights tab's stats?**
Only entries with a real recorded audio duration — live dictation and file transcription. Command Mode instructions and Transforms don't currently track a duration (there's no audio session to measure the same way), so they're left out rather than counted as free words. "Time saved vs. typing" assumes a fixed average typing speed of 40 words per minute; it's an estimate, not a measurement of your own typing speed.

**How do I know if a new version is out?**
"Check for Updates…" in the menu bar opens the [Releases page](https://github.com/jmpijll/echonode/releases) in your browser — there's no automatic background check (see [ADR 0007](docs/decisions/0007-manual-update-check-not-automatic.md) for why).

**Which browsers support per-site rules, and why does macOS ask for another permission?**
Safari and Chromium-based browsers (Chrome, Brave, Edge, Vivaldi, Opera, Arc) — they each let other apps ask for their current tab's address. Firefox doesn't support this and isn't offered. The first time you use "Detect Current URL" (or dictate on a site with a rule set up) for a given browser, macOS shows a one-time "EchoNode wants to control [Browser]" prompt — that's the system's Automation permission, separate from Microphone/Accessibility, and only that one address is ever read; nothing is sent anywhere.

**Why is "Recognize whispered speech" off by default instead of always on?**
It works by making voice detection much more permissive, which also makes it more likely to pick up background noise (room tone, HVAC hum, a nearby conversation) as if it were speech. That trade-off is worth it when you actually need to dictate quietly, but not as a default for everyday use at a normal speaking volume.

**An app isn't in the app picker's list — what do I do?**
Click "Browse for App…" at the bottom of the picker to select it directly via a Finder-style dialog; it's remembered afterward like any other app.

## Documentation

| Document | Contents |
| --- | --- |
| [docs/HANDOFF.md](docs/HANDOFF.md) | Agent handoff: current state, standing rules, next steps — lean, one-pass read |
| [docs/CODEBASE-NOTES.md](docs/CODEBASE-NOTES.md) | Implementation facts, known gotchas, and latent items — read before writing code |
| [docs/archive/HISTORY.md](docs/archive/HISTORY.md) | Full milestone-by-milestone handoff history ("Built in Mxx" sections) |
| [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) | Pipeline layers, module map, directory layout |
| [docs/ROADMAP.md](docs/ROADMAP.md) | Milestone history M0–M57 (the roads to `v2.0.0` and `v3.0.0`), and the audit-seeded M58–M61 backlog toward `v3.1.0` |
| [docs/archive/BETA-TESTING.md](docs/archive/BETA-TESTING.md) | Retired tester's guide (M45) — kept for the day real beta testers exist |
| [docs/archive/REVIEW-2026-07-15.md](docs/archive/REVIEW-2026-07-15.md) | Full code/UX/docs review at v0.10.1: findings by severity, v1.0 roadmap input |
| [docs/archive/REVIEW-2026-07-15-FINAL.md](docs/archive/REVIEW-2026-07-15-FINAL.md) | Final pre-1.0 review: verification, Wispr Flow parity matrix, post-1.0 direction |
| [docs/archive/REVIEW-2026-07-17.md](docs/archive/REVIEW-2026-07-17.md) | M25 full-code review at v1.12.0: five confirmed bugs across M15–M24, plus a fresh Wispr Flow parity check |
| [docs/archive/REVIEW-2026-07-29.md](docs/archive/REVIEW-2026-07-29.md) | M57 full-code review across the M45–M56 arc: two confirmed bugs fixed, the Harness 2.0 regression gate's first hard-gate outing |
| [docs/DEVELOPMENT.md](docs/DEVELOPMENT.md) | Setup, XcodeGen workflow, commit conventions, tests/lint |
| [docs/SIGNING.md](docs/SIGNING.md) | Developer ID signing for local builds (ADR 0008) and releases, notarization setup |
| [docs/archive/RESEARCH.md](docs/archive/RESEARCH.md) | Research log: Wispr Flow feature analysis, ASR landscape, on-device AI |
| [docs/decisions/](docs/decisions/) | Architecture Decision Records |
| [CHANGELOG.md](CHANGELOG.md) | Keep a Changelog format |

## License

[MIT](LICENSE) © 2026 Jamie van der Pijll
