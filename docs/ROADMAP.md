# Roadmap

Milestones are completed in order; each ends with a tag. Status is kept current here and in the README table.

**Shipped milestone history (M0–M61) lives in [`archive/HISTORY.md`](archive/HISTORY.md)** — one section per milestone, frozen as written. This file is forward-looking only: what is open, what is parked, and what is deliberately out of scope.

## Open — trigger-based, not scheduled

### M43 — Per-term vocabulary-matching sensitivity (version TBD — new capability, minor bump) — not started

A real, unused knob found in the full-surface audit: `CustomVocabularyTerm.minSimilarity` lets FluidAudio's existing CTC rescoring (Parakeet/Nemotron, M22) be tuned *per term*, not just per vocabulary (today's `ContextBiasingConstants.rescorerConfig(forVocabSize:)` is the only lever, shared by every term). A separate `weight` field exists on the same type but was checked against the real rescoring code and doesn't appear to be consumed yet — not a usable lever today, don't build against it. Real but not urgent: worth building once a user actually reports a specific term causing false positives or being missed, rather than speculatively.

- [ ] Expose a per-term sensitivity control in Settings → Vocabulary, wired to `CustomVocabularyTerm.minSimilarity`, for terms the default vocabulary-size-aware threshold handles poorly.

### M59 — Upstream-watch milestone: FluidAudio bump + Whisper vocabulary re-enable (trigger-based, not scheduled)

Two standing triggers with concrete, checked evidence behind them (audit §5) — this milestone activates when either upstream event happens, not on a date. Whoever picks it up: re-verify the upstream state first (both were checked live 2026-07-30, re-checked 2026-07-30 after M58, and *will* go stale again).

- [ ] **When FluidAudio tags its next release (> v0.15.5): bump the pin and run `make validate`.** Not fired as of 2026-07-30 (re-checked): still 28 commits ahead of the `v0.15.5` tag on `main`, no new tag. Three of those unreleased commits matter to this app, verified by reading the actual commit log (all confirmed **merged to `main`**, just not yet in a tagged release): **#805** ("expose non-mutating vocabulary candidate evidence", merged 2026-07-20) is exactly the safety-check API `docs/archive/reports/M52-AMBIENT-VOCAB-REPORT.md`'s deferral named as reopening condition #1 — evaluate whether M52 (ambient vocabulary) reopens on it; **#800** (end-align final window at last speech-bearing frame, fixes #747's silently-dropped trailing words on quiet audio, merged 2026-07-16) may improve Parakeet long-dictation quality — the 175-cell regression gate is the tool to confirm no regressions and `docs/archive/reports/M46-BENCH-REPORT.md`'s methodology the way to measure any gain; **#811** (download stall watchdog + `DownloadConfig`, fixes #810, merged 2026-07-21) addresses the model-download-stall failure class M47's Qwen3 spike hit — check whether EchoNode's `prepare()` paths can adopt it.
- [ ] **When `argmaxinc/argmax-oss-swift` PR #497 (or its successor, see below) merges *and ships in a tagged release*: re-enable Whisper vocabulary hints.** Not fired as of 2026-07-30 (re-checked): still no new tagged release past `v1.0.0`. **The fix effort has moved**: a maintainer commented on #497 (2026-07-29) that it's being superseded by a new consolidated PR, **#514** ("Fix empty transcription when `promptTokens` are set"), which fixes #372 *and* three more related issues (#489, #501, #392) found since — #514 is also still open/unmerged as of this check. Track #514 going forward, not #497. Revert the M52 mitigation: restore the `promptTokens` call in `WhisperKitTranscriptionEngine.transcribe` and flip `TranscriptionEngineKind.supports(.vocabulary)` back to `true` for `.whisper`. **Verification is mandatory, not optional**: reproduce the original bug first on the old pin if practical, then confirm on the new pin (via `Tools/ValidationHarness`) that a Whisper transcription with the M44 vocabulary list returns a non-empty transcript. Read `docs/archive/reports/M52-AMBIENT-VOCAB-REPORT.md` and `WhisperKitTranscriptionEngine.transcribe`'s long doc comment first — check #514's live state yourself, it will have moved again.
- [ ] Standing re-audition triggers carried forward unchanged from M47: a deterministic-language-locking ARK release; a working Qwen3-streaming retry.

## Beyond v3.0 (parked by the owner, 2026-07-23)

- **MCP server** — EchoNode as a voice peripheral for the agent ecosystem (`transcribe_file`/`start_dictation` as MCP tools, mostly plumbing over M30's App Intents). Explicitly moved past v3.0.
- **Voice-driven actions / dictated computer use** — deferred; future research only. The owner's own framing: viable only with a dedicated second button or wake word (M56 is the enabler), and the far-out version is a small built-in LLM agent doing dictated computer use — "something for later for sure." Voice *editing* (cursor control, "delete last sentence") stays un-pursued per the scope guard: that's Talon's territory.

## Not scheduled (blocked on a precondition)

- [ ] **Automatic update check** — becomes viable the moment a public releases-mirror exists (ADR 0007 already sketches the design); not part of the M15–M25 sequence since that precondition doesn't exist yet. Revisit alongside any repo-visibility decision.

## Deliberately not pursued (scope guard)

- **Cloud sync, shared/team dictionaries, cross-device scratchpad, remote telemetry** — every one conflicts with the core "nothing ever leaves your Mac" promise. This is the product's moat, not a gap — reinforced by the 2026-07-15 field research: the market leader's biggest documented controversy is transmitting active-window screenshots to its cloud, and its worst organic reviews are cloud-reliability failures.
- **Meeting transcription / speaker diarization** *(considered and rejected, 2026-07-15)* — system-audio capture, diarization, and meeting exports are a different product with a big surface area; MacWhisper and the note-taker category own it. Revisit only if real users repeatedly ask EchoNode specifically for it.
- **Style memory (learning tone from the user's edits over time)** *(considered and rejected, 2026-07-15)* — Willow Voice's differentiator. Requires observing what the user does with text after insertion, which crosses the same "watching your screen" line the market leader got burned for. Our explicit per-category tone settings are the honest version of the same idea.
- **Windows/iOS/Android ports** — EchoNode is a native macOS app; breadth is Wispr Flow's game.
- **Deep IDE editor integration (Wispr Flow's "Variable Recognition")** *(considered and deferred, 2026-07-17 — M25 parity re-check, `docs/archive/RESEARCH.md`)* — reading a specific IDE's live editor buffer (Cursor/Windsurf/VS Code) to bias transcription toward the open file's actual symbol names. Materially deeper than M24's "Code" category + Casing menu, which the roadmap always scoped as the light version for exactly this reason. Revisit only if there's real signal the user base skews toward professional developers using those specific IDEs — the same trigger M24's own original roadmap entry already named.
