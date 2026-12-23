# Release history

What each milestone and release added, oldest first. The [CHANGELOG](../CHANGELOG.md) is the authoritative per-release record; the full story is in the [archive](archive/HISTORY.md).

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
| M33 | Auto-routing & engine feature-parity research — four research passes across all four engines, producing ten follow-up milestones (M34, M36–M44) | ✅ Done — research-only, see `archive/RESEARCH.md`/`archive/HISTORY.md` |
| M34 / v2.4.0 | Universal per-word confidence signal — word-level confidence for all four engines, plus a new Settings → Experimental tab gating unvalidated features | ✅ **Released** |
| M35 / v2.5.0 | Settings window redesign — a native macOS-style sidebar instead of the top toolbar, which keeps widening every time a tab is added | ✅ **Released** |
| M36 / v2.6.0 | Universal language auto-detect via `NLLanguageRecognizer` — closes the gap for Parakeet/Apple Speech and cross-checks Whisper/Nemotron's own signal | ✅ **Released** |
| M37 / v2.6.1 | Fix Nemotron's leaked `<unk>` token — a stray special token from the model's own vocabulary could leak into the transcript | ✅ **Released** |
| M38 / v2.7.0 | Apple Speech vocabulary boosting via `AnalysisContext.contextualStrings` — Instant now uses your saved terms too | ✅ **Released** |
| M38.1 / v2.7.1 | Two real bugs found while verifying M38 — Instant failed with any explicit language selected; file transcription never used saved vocabulary terms for any engine | ✅ **Released** |
| M39 / v2.8.0 | Apple Speech real streaming — a fifth engine, "Apple Speech (Streaming)"; also redesigned how every engine is named and its capabilities shown (model-based names, per-feature badges) app-wide | ✅ **Released** |
| M40 | Mistral Voxtral spike — measured the community MLX port on real hardware | ✅ Done — research-only, not adopting: streaming took 22.8s to a first partial and then hung; see `archive/RESEARCH.md` |
| M41 | Parakeet Unified spike — measured a real English-only streaming candidate | ✅ Done — research-only, not building: streaming works (2.1s to first partial, no hangs), but loses to the current default on jargon-heavy WER and adds no language coverage; see `archive/RESEARCH.md` |
| M42 | Confidence-gated universal vocabulary matching — a phonetic-matcher prototype tested against real mangled-term audio | ✅ Done — research-only, not building: the mechanism is sound, but the prototyped algorithm had a real false-positive flaw on short word+initialism terms; see `archive/RESEARCH.md` |
| M43 | Per-term vocabulary-matching sensitivity | ⏳ Deferred at the owner's request — not urgent, build once a user reports the specific problem it solves |
| M44 / v2.8.1 | 100+-sample synthetic validation gate across all 5 engines — found and fixed two real bugs (vocabulary boosting had never actually worked), tuned a real over-correction problem, added a Nemotron diagnostic safety net | ✅ **Released** |
| M45 | Docs restructure & agent ergonomics — lean handoff + archive + codebase notes split, beta-testing guide retired, pre-approved agent tooling (first milestone of the M45–M57 arc toward `v3.0.0`) | ✅ Done — docs/process only, no release |
| M46 | Validation Harness 2.0 — 448-item WER benchmark (multi-voice, degraded, FLEURS real speech in 5 languages), checked-in baseline + `make validate` regression gate, SenseVoice/Qwen3-ASR candidate columns; findings in `archive/reports/M46-BENCH-REPORT.md` | ✅ Done — QA infrastructure, no release |
| M47 | Engine consolidation — merged the two Apple Speech engines into one (streams live, batch for files), demoted Nemotron to Experimental, switched Whisper to a smaller quant, reframed streaming as a soft picker grouping; Cohere spiked twice and parked both times | ✅ Done — built, **released** in `v3.0.0` |
| M48 | Language parity: prove or prune — validated German/French/Spanish cleanup cue tables against 148k real Common Voice sentences (one real bug found and fixed), checked every feature × language combination | ✅ Done — built, **released** in `v3.0.0` |
| M49 | Insertion-time confidence — two Settings → Experimental toggles to flag or pause on uncertain words before they're inserted | ✅ Done — built, **released** in `v3.0.0` |
| M50 | Second-opinion ensemble spike — re-running low-confidence segments through a second engine and reconciling | ✅ Done — research-only, not adopted: real but small WER gain that hurt the two most-used languages, see `archive/reports/M50-ENSEMBLE-REPORT.md` |
| M51 | Voice lock — a Settings → Experimental toggle that pauses insertion when a dictation doesn't sound like your enrolled voice | ✅ Done — built, **released** in `v3.0.0` |
| M52 | Ambient vocabulary research — found and fixed a severe, pre-existing bug that silently emptied every Whisper dictation with a saved vocabulary term; the ambient-vocabulary feature itself deferred (a real content-corruption risk found for automatically-derived terms) | ✅ Done — the Whisper fix **released** in `v3.0.0`; see `archive/reports/M52-AMBIENT-VOCAB-REPORT.md` |
| M53 | Live insertion research — proved the insert-and-replace-in-place mechanism against a real document, but found Chrome/Safari's web content unreachable via Accessibility by default | ✅ Done — deferred, not built, see `archive/reports/M53-LIVE-INSERTION-REPORT.md` |
| M54 | Cross-language dictation — a Settings → Experimental toggle to translate a dictation into another language, fully on-device via Apple's Translation framework | ✅ Done — built, **released** in `v3.0.0` |
| M55 | Dictation Coach — a "Coach" section in Settings → Insights showing filler-word/self-correction/pace trends over the last 30 days | ✅ Done — built, **released** in `v3.0.0` |
| M56 | Wake word research — three real keyword-spotting candidates found, each with a real cost; two platform-level costs found that apply regardless (a permanent privacy indicator, no idle sleep while listening) | ✅ Done — deferred, not built, see `archive/reports/M56-WAKEWORD-REPORT.md` |
| M57 | v3.0 readiness — full code review across everything shipped in M45–M56 (two real bugs found and fixed), the Harness 2.0 regression gate's first outing as a hard release gate, this README/CHANGELOG pass | ✅ Done — see [the review at `v4.2.0`](https://github.com/jmpijll/echonode/blob/v4.2.0/docs/archive/REVIEW-2026-07-29.md) |
| **v3.0.0** | **Third stable release** | ✅ **Released** (2026-07-29) |
| Audit | Full post-v3.0.0 codebase audit — every source file read, dependencies checked, findings scheduled as M58–M61 | ✅ Done — see [the audit at `v4.2.0`](https://github.com/jmpijll/echonode/blob/v4.2.0/docs/archive/AUDIT-2026-07-30.md) |
| M58 | Audit small-fixes batch — Settings search index refresh, a shared `ReviewDecisionAwaiter` for the two review gates, `vDSP` conversion fix, `TransformStore`/`RecordingRecovery` test coverage, release DMGs moved to `dist/` | ✅ Done — built, **released** in `v3.1.0` |
| M59 | Upstream watch: FluidAudio next release + WhisperKit vocabulary fix | 🔶 Both shipped. FluidAudio 0.18.7 and argmax 1.1.1 are pinned; Whisper vocabulary hints stay off — the fix works for plain decoding but not yet for confidence highlighting or short term lists in Dutch/German, see [ROADMAP.md](ROADMAP.md) |
| Model watch / #83 | Experimental Nemotron moves to Unified 0.6B streaming, with real confidence and explicit language advice | ✅ Released in v4.2.0; [measurements and Auto limits](research/2026-10-nemotron-auto-lock.md) |
| M60 | Voice lock performance + robustness — moved speaker-embedding extraction off the main actor; a harness spike found and fixed a real false-reject risk from verifying against untrimmed audio | ✅ Done — built, **released** in `v3.1.0`; real-mic verification still blocked (no mic this session) |
| M61 | Insights memoization — the stats pass over your dictation history no longer re-runs on every render, only when history actually changes | ✅ Done — built, **released** in `v3.1.0` |
| **v3.1.0** | **Fourth stable release — the M58–M61 audit-seeded backlog** | ✅ **Released** (2026-07-30) |
| Cleanup | Planned as GitHub issues #1–#14 rather than milestones: five-pane Settings and a short menu, a guided first run, Esc to cancel, a Liquid Glass HUD, Parakeet Ultra as the default for new installs, safer text insertion, idle-engine unloading, exclusive microphone ownership for enrollment and recovery, offline Whisper start, a fail-closed release gate, and the SDK bumps | ✅ Done — see the CHANGELOG |
| **v4.0.0** | **Fifth stable release — the cleanup release** | ✅ **Released** (2026-10-27) |
| **4.1.0** | Meeting Notes from recordings, opt-in audio retention and word learning, undo cleanup, language suggestions, microphone fallback and warnings, six-pane Settings and HUD/menu/onboarding improvements | ✅ Released (2026-10-28) |
| **4.2.0** | Preserve long dictation through self-corrections and AI polish, Keep my words by default with a safety check, polish and Command Mode warm-up, Nemotron Unified 0.6B and Auto final replay, FluidAudio 0.18.0 | ✅ Released (2026-11-05) |
| **4.3.0** | Recording-time AI polish for much faster text after long dictations, bounded Accessibility waits with a clipboard fallback, FluidAudio 0.18.3 (vocabulary boosting fix on macOS 27.0.1) | ✅ Released (2026-11-09) |
| **4.3.1** | FluidAudio 0.18.7, short Unified reply recovery, custom vocabulary cache repair and model-specific language suggestions | ✅ Released (2026-12-14) |
| **4.4.0** | Spoken languages in Settings → Dictation, crash-safe two-phase off-main recovery with 3-attempt quarantine, durable History with surfaced failure alerts, truthful Command Mode & Meeting Notes outcomes, HUD/event-tap/audio-decoder hardening, async icon & insights caches, and localization/anchor/coverage gates | ✅ Released (2026-12-14) |
| **4.5.0** | In-app updates through Sparkle with a signed feed, FluidAudio 0.18.8 and argmax-oss-swift 1.2.0 | ✅ Released (2026-12-23) |

The rows above name Settings as it was when each shipped. Since v4.0.0 Insights is part of Library; since the 4.1 Settings restructure the Experimental tab's features live in Dictation (next to the Speech Engines, uncertain words, translation and voice lock), and Models and the other former tabs live in Dictation, Cleanup and Words.

Work after M10 was driven by real user feedback and review findings rather than a fixed milestone list, until the roadmap was restructured into numbered milestones (M15 onward) and every release through `v3.1.0` became one of them (`v4.0.0` followed an issue-based cleanup plan instead). The full history, including the reviews that seeded each arc, is in the [docs archive](archive/HISTORY.md).
