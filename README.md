# EchoNode

![Platform](https://img.shields.io/badge/platform-macOS%2026%2B-blue)
![Swift](https://img.shields.io/badge/Swift-6-orange)
![License](https://img.shields.io/badge/license-MIT-green)

**Fully local AI dictation for macOS — hold a key, speak, and clean, formatted text appears in whatever app you're in.**

EchoNode is a native menu-bar app inspired by [Wispr Flow](https://wisprflow.ai), with one hard rule: **nothing ever leaves your Mac**. Audio capture, speech recognition, and AI text enhancement all run on-device.

## Features

Latest published release: **v4.2.0**, dated 2026-11-05. See the [release notes](CHANGELOG.md), [roadmap](docs/ROADMAP.md) and [history](docs/archive/HISTORY.md).

- **System-wide hold-to-talk** — hold a key (Fn by default), or an extra mouse button, in any text field, speak, release; also a toggle mode and a **Hybrid** mode (tap to toggle, hold to push-to-talk), each set independently per source (Fn key, custom shortcut, mouse button), with a safety cap so a stuck key or a forgotten toggle can't record forever. A floating, draggable pill shows live recording state, plus a quick language switch right in the menu bar. Settings → Dictation shows one shortcut with the others behind "Add another shortcut…", and warns when two of your shortcuts are the same key combination.
- **A first run that ends in a working dictation** — onboarding starts your Speech Engine's download as soon as you pick it, skips the permissions you have already granted, sets up a shortcut (the Fn key, or a recorded one), asks which languages you speak, and ends with a "Try it" step where you dictate into a text field and see it work. A pointer then shows the menu-bar icon and reminds you of your shortcut.
- **Cancel with Esc** — Esc (or the ✕ on the pill) drops a recording in progress: a short one at once, a longer one after a second Esc. A cancelled recording is never transcribed, inserted or saved.
- **Learn words from your corrections (opt-in)** — EchoNode can add eligible names and uncommon capitalized words you correct in the dictated field to Vocabulary (marked ✨), for use when vocabulary boosting is on. Not every correction qualifies. It re-reads only that one field, for about a minute after the dictation, never in password fields or in apps where dictation is off, and stores nothing but the word; see [Privacy](#privacy).
- **Undo cleanup** — when cleanup or polish changed your words, the pill offers "Undo cleanup" for eight seconds after insertion. An optional shortcut lives in Settings → Cleanup. It restores the original wording only if the same field, app, text and caret still match the insertion; otherwise it copies the original to the clipboard and says so.
- **Language suggestion** — after a dictation clearly spoken in another supported language, the pill offers to switch future dictations to it. It respects your setup language choices and app/site overrides, and you can turn suggestions off in Settings → Dictation. Auto-detect does not prompt.
- **Whisper mode (opt-in)** — Settings → Dictation → "Recognize whispered speech" turns on a far more permissive voice-detection threshold, so genuinely quiet or whispered speech is captured at all instead of being silently treated as no speech. For shared spaces where you'd rather not dictate at normal volume.
- **Microphone control** — rank your microphones: EchoNode records from the first one that is connected and moves to the next if it disappears mid-recording, keeping the audio already captured. System Default follows macOS's choice; other virtual devices must be added to the ranking. Ranking the built-in microphone first avoids a Bluetooth headset's lower audio quality.
- **Silent-microphone warning** — if the microphone receives digital silence for the first second, the pill names it and offers Microphone settings. Recording continues and the warning clears when sound arrives.
- **Mid-dictation crash recovery** — if EchoNode crashes or is force-quit mid-recording, the next launch recovers and transcribes that audio automatically, filed straight to History.
- **Five on-device Speech Engines** — Parakeet Ultra (a post-training of NVIDIA's Parakeet TDT 0.6B v3 by moondream, the default for new installs; the same 25 European languages on the Neural Engine, fewer word errors in our tests, about 150 MB more to download), Parakeet (NVIDIA Parakeet TDT 0.6B v3, the default before; kept for installs that already use it), Whisper (large-v3-turbo, 99+ languages), Apple Speech (Apple's own on-device speech recognition, macOS 26 — no EchoNode-managed download, streams your words live as you speak), and Nemotron (Unified 0.6B, streams live across 25 European languages at 1.12 s; experimental — hidden from the picker by default, reveal it with "Show experimental Speech Engines" in Settings → Dictation). Grouped into "Live text" and "Best quality" in every picker; each Speech Engine's Settings row shows text chips for what it supports — live text, custom vocabulary, a confidence signal, no download — so it's clear at a glance what separates them, not just a name.
- **Live streaming transcription** — Apple Speech and Nemotron show your words appearing in the recording pill as you speak, instead of only after you release the key. Parakeet and Whisper stay available as "best quality" alternatives. Nemotron Auto can improve the final transcript from a confident English, French or Spanish opening while keeping live text stable. Selecting a language remains recommended for short or uncertain openings; see the [Auto measurements](docs/research/2026-10-nemotron-auto-lock.md).
- **Real-time auto-edits** — filler-word removal, self-correction handling ("no wait, I mean…") that preserves earlier sentences and long run-on openings, punctuation, list formatting; English, Dutch, German, French, and Spanish each have their own cue words, not a translation of the others (German/French/Spanish added in M21, built conservative and not yet native-speaker verified — see the [CHANGELOG](CHANGELOG.md)).
- **AI polish, locally** — Apple Foundation Models (the on-device Apple Intelligence model) for cleanup levels and tone per app category, with a deterministic rule pipeline as the always-available fallback. **Keep my words** is the default and copy-edits without stylistic rewording. Writing tones still rephrase when you pick one, and a tone you already picked is kept. Code defaults to Literal. A safety check rejects suspected answers, followed instructions, translations and missing sentence content, with rule cleanup as the fallback for unsafe results. The check is a heuristic and can also reject legitimate edits. Long dictations can retry in separate groups, keeping safe edits. Polish warms while you speak when cleanup is on and memory pressure is normal. The [paired follow-up](docs/research/2026-10-keep-my-words.md) measured a 24.1% lower median polish latency in a paired shared-machine run. A Settings → Cleanup "Standing Instruction" field applies one always-on style preference to every polish call, on top of tone and intensity — e.g. "never use em dashes" or "always write numbers as digits."
- **Personal dictionary & snippets** — custom terms and spoken cues that expand into full text.
- **Vocabulary boosting (opt-in)** — Settings → Words → Vocabulary: save names or jargon the transcript often gets wrong. Corrected using real acoustic evidence for Parakeet and Nemotron (a one-time ~97.5 MB download), or a decode-time hint for Apple Speech (no extra download) — a step beyond the Dictionary's after-the-fact text find/replace, since it catches a misheard name however it got mangled, not just one specific wrong spelling. Whisper's own hint is temporarily disabled pending an upstream fix — see the [CHANGELOG](CHANGELOG.md).
- **Uncertain words (opt-in)** — Settings → Dictation: one picker — Off, Highlight in History, Flag after inserting, or Review before inserting (pause for an explicit Insert Anyway/Discard choice) — a safety net for the dictations most likely to have a real mistake in them.
- **Voice lock (opt-in)** — Settings → Dictation: enroll your voice, and a dictation that doesn't sound like you — a TV, a colleague, someone else in the room — pauses before inserting instead of silently typing someone else's words.
- **Cross-language dictation (opt-in)** — Settings → Dictation: speak in whatever language comes naturally, and EchoNode inserts it translated into a language you pick, fully on-device via Apple's Translation framework — no cloud round-trip.
- **Command Mode** — select text, speak an instruction ("make this more concise"), the selection is rewritten in place. After an idle break, the model warms while you speak, skipping warm-up under memory pressure or after a recent response. Each command uses an independent session.
- **Transforms** — save a named rewrite instruction once (Settings → Cleanup), then apply it to any selection from the menu bar's More › Transforms menu — no need to speak it every time.
- **File transcription** — "Transcribe Audio File…" in the menu bar transcribes an existing audio file with your default Speech Engine, writing a sibling `.txt` file and copying the result to the clipboard.
- **Meeting Notes, step 1** — process an existing audio or video recording on this Mac with anonymous, renameable speaker labels and optional draft notes. A Markdown file is saved beside the recording and the text goes to Library. Speaker counts can be wrong and notes need checking against the recording. The transcript is saved even if draft notes are unavailable. Live meeting capture is not included.
- **Local Insights, with a Coach** — the Library header (Settings → Library) shows words dictated, dictation time, estimated time saved vs. typing, and a per-app breakdown, plus a collapsed "Coach" once there's enough recent history: your filler-word rate, self-correction rate, and pace over the last 30 days compared to the 30 days before that, and the words you correct yourself on most often. Computed entirely from your on-device history — no telemetry, nothing ever sent anywhere.
- **Keep recordings for 7 days (opt-in)** — Settings → Library keeps compressed dictation audio on this Mac for replay or comparison with another downloaded Speech Engine. You choose whether to replace the History text. Expired audio is removed at launch and during periodic checks; deleting an entry or turning retention off also deletes its audio.
- **Copy last dictation** — choose the dictation preview in the menu while idle to copy its latest History text.
- **Six Settings panes** — General, Dictation, Cleanup, Words, Apps and Library, with search that jumps to the matching control and ⓘ buttons for longer explanations.
- **History & scratchpad** — a searchable Library of your dictations and a floating note window.
- **Per-app overrides** — Settings → Apps: an alphabetical icon list with one detail panel for the selected app and its category (and so its AI-polish tone). Disable dictation entirely for a given app, or force a specific Speech Engine, language, or cleanup intensity while it's frontmost. For Safari and Chromium-based browsers, these overrides can also be scoped to a specific site (e.g. always disable dictation on a banking site), with a "Detect Current URL" button so you never have to type the pattern by hand.
- **Sound feedback & mute-while-dictating** — optional start/stop chimes, and an opt-in system-audio mute so background music doesn't bleed into the recording.
- **English & Dutch interface** — the UI follows the macOS system language (English default, Dutch translation), with no in-app switcher needed.
- **Code-aware dictation** — assign an editor/terminal to the new "Code" app category so dictated identifiers arrive without an unwanted capital letter or trailing period; the menu bar's More › Casing submenu deterministically converts any selection to camelCase, snake_case, PascalCase, or kebab-case.
- **Shortcuts, Spotlight & Siri actions** — Start Dictation, Stop Dictation, and Transcribe Audio File, all runnable from outside the app (a keyboard shortcut, an Automation, a script) without switching away from whatever app you're using; Transcribe Audio File returns the transcript text directly for chaining into further Shortcuts steps.

## Screenshots

<table>
<tr>
<td width="50%">

**Menu bar**
Start dictation, switch language or Speech Engine, transcribe a file, jump to History or Settings. Command Mode, Transforms, Casing and the scratchpad sit one level down in More.

<img src="docs/images/menu-bar.png" alt="EchoNode menu bar menu: status, Start Dictation, Language, Speech Engine, Transcribe Audio File, History, Settings, More and Quit" width="60%">

</td>
<td width="50%">

**General**
Startup, sound, the ranked microphone list and About.

<img src="docs/images/settings-general.png" alt="EchoNode General settings pane: launch at login, sound feedback, mute system audio, ranked microphone list, and the About section" width="100%">

</td>
</tr>
<tr>
<td width="50%">

**Dictation**
One shortcut up front (the Fn key, a custom shortcut or a spare mouse button), hotkey behavior, language, whispered speech, uncertain words, translation and voice lock, then the Speech Engine cards showing what each engine supports. Longer explanations sit behind an ⓘ button. The screenshot is scrolled to translation, voice lock and the engines.

<img src="docs/images/settings-dictation.png" alt="EchoNode Dictation settings pane scrolled to the Speech Engine cards: Parakeet Ultra selected and ready, Parakeet ready, Whisper not downloaded" width="100%">

</td>
<td width="50%">

**Cleanup**
Cleanup intensity and AI polish, the undo shortcut, a standing instruction, Command Mode, the scratchpad shortcut and Transforms.

<img src="docs/images/settings-cleanup.png" alt="EchoNode Cleanup settings pane showing cleanup intensity, the Apple Intelligence status, a standing instruction, Command Mode and the scratchpad shortcut" width="100%">

</td>
</tr>
<tr>
<td width="50%">

**Words**
Vocabulary boosting and learned words, saved terms, the personal dictionary and voice snippets.

<img src="docs/images/settings-words.png" alt="EchoNode Words settings pane showing vocabulary boosting, learned words, and the saved terms list" width="100%">

</td>
<td width="50%">

**Apps**
Tone per app category, plus per-app overrides for cleanup, Speech Engine and language, with site rules for browsers.

<img src="docs/images/settings-apps.png" alt="EchoNode Apps settings pane: a list of apps with their icons on the left, and the selected app's category, cleanup, Speech Engine and language on the right" width="100%">

</td>
</tr>
<tr>
<td width="50%">

**Library**
Your searchable dictation history, with words dictated, dictation time and time saved on top.

<img src="docs/images/settings-library.png" alt="EchoNode Library pane showing dictation insights and a list of recent dictations with their original transcripts" width="100%">

</td>
<td width="50%"></td>
</tr>
</table>

These are generated from the Debug build with sample data by `scripts/retake-screenshots.sh` (see [DEVELOPMENT.md](docs/DEVELOPMENT.md)).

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
| M33 | Auto-routing & engine feature-parity research — four research passes across all four engines, producing ten follow-up milestones (M34, M36–M44) | ✅ Done — research-only, see `docs/archive/RESEARCH.md`/`docs/archive/HISTORY.md` |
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
| M59 | Upstream watch: FluidAudio next release + WhisperKit vocabulary fix | 🔶 Both shipped. FluidAudio 0.17.7 and argmax 1.1.1 are pinned; Whisper vocabulary hints stay off — the fix works for plain decoding but not yet for confidence highlighting or short term lists in Dutch/German, see `docs/ROADMAP.md` |
| Model watch / #83 | Experimental Nemotron moves to Unified 0.6B streaming, with real confidence and explicit language advice | ✅ Released in v4.2.0; [measurements and Auto limits](docs/research/2026-10-nemotron-auto-lock.md) |
| M60 | Voice lock performance + robustness — moved speaker-embedding extraction off the main actor; a harness spike found and fixed a real false-reject risk from verifying against untrimmed audio | ✅ Done — built, **released** in `v3.1.0`; real-mic verification still blocked (no mic this session) |
| M61 | Insights memoization — the stats pass over your dictation history no longer re-runs on every render, only when history actually changes | ✅ Done — built, **released** in `v3.1.0` |
| **v3.1.0** | **Fourth stable release — the M58–M61 audit-seeded backlog** | ✅ **Released** (2026-07-30) |
| Cleanup | Planned as GitHub issues #1–#14 rather than milestones: five-pane Settings and a short menu, a guided first run, Esc to cancel, a Liquid Glass HUD, Parakeet Ultra as the default for new installs, safer text insertion, idle-engine unloading, exclusive microphone ownership for enrollment and recovery, offline Whisper start, a fail-closed release gate, and the SDK bumps | ✅ Done — see the CHANGELOG |
| **v4.0.0** | **Fifth stable release — the cleanup release** | ✅ **Released** (2026-10-27) |
| **4.1.0** | Meeting Notes from recordings, opt-in audio retention and word learning, undo cleanup, language suggestions, microphone fallback and warnings, six-pane Settings and HUD/menu/onboarding improvements | ✅ Released (2026-10-28) |
| **4.2.0** | Preserve long dictation through self-corrections and AI polish, Keep my words by default with a safety check, polish and Command Mode warm-up, Nemotron Unified 0.6B and Auto final replay, FluidAudio 0.18.0 | ✅ Released (2026-11-05) |

The rows above name Settings as it was when each shipped. Since v4.0.0 Insights is part of Library; since the 4.1 Settings restructure the Experimental tab's features live in Dictation (next to the Speech Engines, uncertain words, translation and voice lock), and Models and the other former tabs live in Dictation, Cleanup and Words.

Work after M10 was driven by real user feedback and review findings rather than a fixed milestone list, until the roadmap was restructured into numbered milestones (M15 onward) and every release through `v3.1.0` became one of them (`v4.0.0` followed an issue-based cleanup plan instead). The full history, including the reviews that seeded each arc, is in the [docs archive](docs/archive/HISTORY.md).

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
./scripts/bootstrap.sh   # installs xcodegen/swiftlint/swiftformat/create-dmg via Homebrew, generates the Xcode project
make build               # or: open EchoNode.xcodeproj
```

`EchoNode.xcodeproj` is generated from `project.yml` and is not checked in — run `make generate` (or `xcodegen generate`) after adding or removing source files. Other targets: `make test`, `make lint`, `make format`.

On the maintainer's machine, local builds sign with the same Developer ID certificate as releases, so permissions persist across rebuilds. Building without that certificate works too — pass `CODE_SIGNING_ALLOWED=NO` to `xcodebuild` (see the Makefile) for an ad-hoc build; macOS then treats every rebuild as a new app, so Microphone and Accessibility permissions must be re-granted after rebuilding — the onboarding flow detects this and walks you through it. See [docs/SIGNING.md](docs/SIGNING.md).

## Privacy

EchoNode is designed so that **no audio, transcript, or any derived data ever leaves your Mac**:

- Speech recognition runs on-device (CoreML / Neural Engine).
- AI enhancement uses Apple's on-device Foundation Models — no cloud LLM, no API keys.
- Networking is limited to downloading speech and supporting models from public repositories. Speech models and Whisper's tokenizer live in `~/Library/Application Support/EchoNode/Models`; meeting speaker models use a separate `~/Library/Application Support/EchoNode/MeetingDiarization` cache. Existing fully local Whisper tokenizer files can be copied from Documents; that old folder is left untouched.
- History is stored locally and can be cleared at any time.
- EchoNode reads text from the app you are working in in four places. Each is scoped as follows. Field context stays in memory; rewritten text can enter History, and correction learning saves only accepted words. Nothing leaves your Mac:
  - **Dictation with AI polish** reads the text of the field you dictated into once, just before AI polish, and uses up to its last 2,000 characters as on-device model context. It happens only when polish will actually run on your text (Apple Intelligence available, Cleanup intensity above Off for that app or site), and only if that is still the same field in the same app; if you have moved on, nothing is read. It never reads a password field or other field that marks its content as protected (or any field whose type it cannot determine), or one of EchoNode's own windows, uses the text only in that prompt, and does not store it. With polish off, no context is read for polish.
  - **Command Mode, Transforms and Casing** read the text you have selected in the focused field when you start one, because that is the text they rewrite. Command Mode and Transforms send it only to the on-device model; Casing changes it with local text rules. A password or other protected field (or one whose type can't be determined) is never read, and nothing is generated into it.
  - **Undo cleanup** reads the one field the dictation went into, just before and just after inserting, only when cleanup or polish changed what you said, and once more if you click Undo. It uses the text only to check that the field still holds what EchoNode inserted, then forgets it.
  - **Learn words from my corrections** is off by default (Settings → Words → Vocabulary). When on, for about a minute after each dictation, every few seconds, it re-reads that same field and nothing else, only while its app is in front and the field is selected. It never reads password fields, EchoNode's own windows, or apps and sites where dictation is turned off, and any other work starting (a new recording, Command Mode, file transcription) ends it. It compares the text with what EchoNode inserted, looking only at words you replaced inside the inserted text. A replacement that looks like a name or an uncommon term (checked with macOS's own spell checker and name tagger, on this Mac) is added to your Vocabulary, marked ✨. The text is held in memory for that minute only; the only thing saved is the added word, no replacement rule is created, and "Remove all learned words" clears them.
- Meeting Notes saves the speaker transcript, speaker names you supply and optional draft notes in a Markdown file beside the source recording and in Library. The source recording is an existing file you choose; the seven-day dictation retention setting does not delete it or these exports.
- Dictation audio is not kept by default: while you record it sits in a temporary recovery file that is deleted when the dictation ends. If you turn on **Keep recordings for 7 days** (Settings → Library), each dictation's audio is also saved, compressed, in `~/Library/Application Support/EchoNode/Recordings`; expired audio is removed at launch and during checks every six hours. Deleting its History entry deletes the audio, and turning the setting off asks to delete all kept audio.

## FAQ

**Does EchoNode need an internet connection?**
An internet connection is needed for initial model downloads, including Whisper's tokenizer and the separate speaker models for Meeting Notes. Once the required models are available, processing runs locally without a network connection.

**Where does my audio and transcript data go?**
Nowhere. Speech recognition and AI enhancement both run on-device — see [Privacy](#privacy). History is stored locally in SwiftData and can be cleared at any time from the History window. Audio is only kept if you opt in to "Keep recordings for 7 days", and then only on this Mac.

**Why do I have to grant Microphone/Accessibility access again after rebuilding from source?**
This only happens for ad-hoc builds — building without a Developer ID certificate (`CODE_SIGNING_ALLOWED=NO`) gives the app a new signature on every rebuild, and macOS ties TCC permissions to the exact signature, so each rebuild looks like a new app to the system. The onboarding flow (Setup & Permissions…) detects this and walks you through re-granting. Builds signed with a stable Developer ID certificate — including the notarized DMG releases from the [Releases page](https://github.com/jmpijll/echonode/releases) — keep the same signature across rebuilds and updates, so permissions persist. See [docs/SIGNING.md](docs/SIGNING.md).

**Does dictation work in every app?**
In most native and web-based text fields, yes — EchoNode inserts directly via the Accessibility API, and falls back to a clipboard paste for apps that don't expose an editable field to Accessibility. A handful of apps that block both (custom-drawn editors, some sandboxed or DRM'd apps) may not accept inserted text; use a per-app override to disable dictation there if needed.

**What happens if Apple Intelligence isn't available or enabled on my Mac?**
AI polish falls back to a deterministic rule-based cleanup pipeline (filler-word removal, self-corrections, punctuation, list formatting) that works without it — Apple Intelligence adds optional copy-editing or tone/style-aware rewriting on top. The default Keep my words keeps phrasing; selected writing tones reword. In Keep my words, a standing instruction applies only where it preserves your wording.

**Which languages are supported?**
The UI is English and Dutch, following your system language automatically. For transcription, Parakeet and Parakeet Ultra (the default Speech Engine for new installs) cover the same 25 European languages, Whisper covers 99+, and Nemotron streams in 25 European languages; the real-time cleanup pipeline (filler words, self-corrections, etc.) has hand-tuned cue words for English, Dutch, German, French, and Spanish (the latter three conservative and not yet native-speaker verified), with other transcription languages passing through unedited.

**Is the Nemotron (streaming) Speech Engine reliable?**
It remains experimental. Unified 0.6B reduced mean word error from 10.15% to 6.86% on our 300 real-speech FLEURS clips. Auto final replay reduced mean word error from 8.00% to 7.11% on those clips, with no language worse in the sample and no live-text rewrites. It uses extra decoding work and still leaves one empty French transcript, so choose an explicit language for short or uncertain openings. Belarusian, Bosnian and Serbian use Auto; choose another Speech Engine for an explicit prompt in those languages. Explicit language prompts need no silence primer; Auto retains 350 ms after a separate accuracy check. Real-microphone and external-app delivery checks are still owner-run. See the [Auto measurements and limits](docs/research/2026-10-nemotron-auto-lock.md).

**What audio formats does "Transcribe Audio File…" support?**
Anything AVFoundation can read — mp3, wav, m4a, aac, and most other common formats. It's a single-file, plain-text tool by design (see the [archive](docs/archive/HISTORY.md)'s M17 entry): no batch folders, subtitle export, or speaker diarization. The transcript is written next to the source file (`recording.mp3` → `recording.txt`) and copied to the clipboard.

**What counts toward the Library's Insights stats?**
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
| [docs/HANDOFF.md](docs/HANDOFF.md) | Current state, standing rules, open work — the one-pass entry point |
| [docs/CODEBASE-NOTES.md](docs/CODEBASE-NOTES.md) | Implementation facts, known gotchas, and latent items — read before writing code |
| [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) | Pipeline layers, module map, directory layout |
| [docs/ROADMAP.md](docs/ROADMAP.md) | What is open, parked, or deliberately out of scope |
| [docs/DEVELOPMENT.md](docs/DEVELOPMENT.md) | Setup, XcodeGen workflow, commit conventions, tests/lint |
| [docs/SIGNING.md](docs/SIGNING.md) | Developer ID signing for local builds (ADR 0008) and releases, notarization setup |
| [docs/decisions/](docs/decisions/) | Architecture Decision Records |
| [docs/archive/](docs/archive/) | Frozen history: the full milestone record, research log, code reviews, and per-milestone reports |
| [CHANGELOG.md](CHANGELOG.md) | Keep a Changelog format |

## License

[MIT](LICENSE) © 2026 Jamie van der Pijll

### Model credits

The models EchoNode downloads at runtime are not part of this repository. All of them are Core ML conversions for Apple silicon, made by [FluidInference](https://huggingface.co/FluidInference) or [Argmax](https://huggingface.co/argmaxinc); the licenses below were read from the model cards.

| Model | Used for | Made by | License |
| --- | --- | --- | --- |
| Parakeet TDT 0.6B v3 | Parakeet Speech Engine | NVIDIA | [CC-BY-4.0](https://creativecommons.org/licenses/by/4.0/) |
| Parakeet Ultra | Parakeet Ultra Speech Engine (default for new installs) | moondream, a post-training of the NVIDIA model | CC-BY-4.0 |
| Whisper large-v3-turbo | Whisper Speech Engine | OpenAI (Core ML conversion by Argmax, also MIT) | MIT |
| [Nemotron Unified 0.6B](https://huggingface.co/nvidia/nemotron-labs-unified-asr-0.6b) | Nemotron Speech Engine (experimental) | NVIDIA | [OpenMDW-1.1](https://openmdw.ai/license/1-1/) (keep the NVIDIA attribution and notice) |
| Parakeet TDT-CTC 110M | Vocabulary boosting | NVIDIA | CC-BY-4.0 |
| Silero VAD | Trimming silence | Silero Team | MIT |
| pyannote segmentation 3.0 | Voice lock: who is speaking | pyannote (CNRS) | MIT |
| WeSpeaker ResNet34-LM | Voice lock: voice embedding | WeSpeaker, via pyannote | CC-BY-4.0 |

The speaker-model repository (`FluidInference/speaker-diarization-coreml`) also carries pyannote Community-1 and BUT Speech@FIT PLDA artifacts, likewise CC-BY-4.0. Meeting Notes uses the offline speaker models in a cache separate from voice lock. Apple Speech and Apple Foundation Models are part of macOS and download nothing.

