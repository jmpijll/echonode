# Roadmap

Milestones are completed in order; each ends with a tag. Status is kept current here and in [`MILESTONES.md`](MILESTONES.md).

**Shipped milestone history (M0–M61) lives in [`archive/HISTORY.md`](archive/HISTORY.md)** — one section per milestone, frozen as written. This file is forward-looking only: what is open, what is parked, and what is deliberately out of scope.

The v4.0.0 cleanup release (the `release:next` issues #1–#14: five-pane Settings, first-run, Esc-cancel, Parakeet Ultra as the default, the fail-closed gate, memory and insertion fixes) shipped as `v4.0.0` (2026-10-27); its record is the [CHANGELOG](../CHANGELOG.md).

## 4.1 feature plan complete (#49)

`v4.1.0` shipped on 2026-10-28 and `v4.2.0` on 2026-11-05 (see the [CHANGELOG](../CHANGELOG.md)). The 4.1
plan below is fully integrated, including PR #78. The owner checks listed further down remain.

- [x] #41 Silent-microphone warning
- [x] #42 Ranked microphones and fallback
- [x] #43 Language-switch suggestions
- [x] #44 Undo cleanup
- [x] #45 Opt-in correction learning
- [x] #46 Opt-in seven-day recordings, replay and re-transcription
- [x] #59 / #71 Protected-field and AI-polish context safeguards
- [x] #51 / #62–#67 HUD, menu, onboarding and six-pane Settings improvements
- [x] #68 File-based Meeting Notes with speakers and optional draft notes
- [x] #79 Whisper tokenizer storage in Application Support
- [x] #48 Local meeting-notes research; live capture remains gated below
- [x] #47 Live-text startup/cancellation fixes and [latency measurements](research/2026-10-speed-pass.md), integrated from PR #78

Owner-run microphone/insertion timing, real meeting processing, HUD VoiceOver and ⓘ keyboard/VoiceOver
checks remain in [`HANDOFF.md`](HANDOFF.md). Tagging and publishing require explicit owner approval.

## Open — trigger-based, not scheduled

### M43 — Per-term vocabulary-matching sensitivity (version TBD — new capability, minor bump) — not started

A real, unused knob found in the full-surface audit: `CustomVocabularyTerm.minSimilarity` lets FluidAudio's existing CTC rescoring (Parakeet/Nemotron, M22) be tuned *per term*, not just per vocabulary (today's `ContextBiasingConstants.rescorerConfig(forVocabSize:)` is the only lever, shared by every term). A separate `weight` field exists on the same type but was checked against the real rescoring code and doesn't appear to be consumed yet — not a usable lever today, don't build against it. Real but not urgent: worth building once a user actually reports a specific term causing false positives or being missed, rather than speculatively.

- [ ] Expose a per-term sensitivity control in Settings → Words → Vocabulary, wired to `CustomVocabularyTerm.minSimilarity`, for terms the default vocabulary-size-aware threshold handles poorly.

### M59 — Upstream-watch milestone: FluidAudio bump + Whisper vocabulary re-enable (partly done, 2026-10-29)

Both triggers fired. The first half is done; the second is blocked on a verification that does not yet pass.

- [x] **FluidAudio bump, 2026-10-25.** Pinned exactly at 0.17.7 (with argmax-oss-swift 1.1.1 and KeyboardShortcuts 3.1.0), the harness on the same versions, `make validate` re-run. #800, #761 and #869 moved the Parakeet Dutch clean cell from 28.2% to 24.7% on the synthetic gate; the other gate cells that changed (Apple Speech, whose SDK did not change, among them) moved within the run-to-run noise of identical audio. #811 (`DownloadConfig`) is still unadopted. **#805 does not reopen M52 on its own.** 0.17.7 exposes `VocabularyRescorer.CandidateEvidence`, a non-mutating per-candidate record (similarity, raw CTC score of the term and of the original phrase, word and token ranges, whether the comparison passed and what the rescorer did), which is the data the report's reopening condition #1 (a safety check on multi-word candidates before they reach boosting) needs. The report's other conditions (German excluded by design, a real-speech and larger Dutch sample, the AX read from a signed app) are untouched, so M52 stays deferred; if it is picked up, start by building condition #1 on that API.
- [x] **FluidAudio 0.18.0 follow-up, 2026-10-29.** Both exact pins and the lockfile are updated, enabling only `Diarizer`. Includes CTC scoring/padding (#1034/#1003), settled Nemotron partials (#994/#1005), and Parakeet seam timings (#975). All local gates pass: 1,296 tests, 30 regression cells / 58 items, and a full 448-item benchmark with zero errors. FluidAudio WER is unchanged, so the baseline is retained. [Audit and before/after table](research/2026-10-fluidaudio-0.18.0.md). #83 remains separate.
- [ ] **Whisper vocabulary hints.** WhisperKit #514 shipped in argmax-oss-swift 1.1.0. `ValidationHarness whisper-prompt-matrix` confirms the original bug is fixed for the app's default decode (the M44 list now returns a correct, better-spelled transcript where 1.0.0 returned nothing) but not the two cases that follow, so Whisper still gets no `promptTokens` and `supports(.vocabulary)` stays `false` for it. With word timestamps on (confidence highlighting), short utterances come back empty again for most term lists, and a 44-term list empties a German sentence. With word timestamps off, a single term or off-language terms leave Dutch and German text corrupted (`weekdinsdagmiddagmiddag`). Re-enable only when the matrix is clean on both settings, preferably also on real speech (the matrix is synthetic), then restore the `promptTokens` call in `WhisperKitTranscriptionEngine.transcribe`, flip `supports(.vocabulary)` for `.whisper`, and update Settings → Vocabulary and the engine badges (en + nl). A guard that falls back to a decode without the prompt when the prompted one is empty would remove the silent-loss risk but not the corruption, so it is not enough alone.
- [ ] Standing re-audition triggers carried forward unchanged from M47: a deterministic-language-locking ARK release; a working Qwen3-streaming retry.

### Model watch — standing (since 2026-10-29)

The [December comparison](research/2026-12-model-watch.md) measures the current engines and candidates on the same recordings. Parakeet Ultra remains the default.

The owner's direction: keep auditioning promising speech models and replace an engine EchoNode still ships when a candidate beats it. Candidates are measured in an isolated package such as `Tools/ModelWatch` (FluidAudio-backed; the removed speech-swift sandbox `Tools/Qwen3Bench` is at tag `v4.2.0`), on the harness's exported FLEURS manifest, next to a same-session `ValidationHarness bench` run of the shipped engines. A replacement needs: lower FLEURS WER than the engine it replaces on en and nl, the same live/offline role and latency, a download that fits a 16 GB Mac alongside the app, and an exact SDK pin the harness can share.

- [x] **#83 — replace the experimental Nemotron engine with Nemotron Unified 0.6B (streaming, 1.12 s).** Shipped in 4.2.0. Explicit-language FLEURS mean WER is 6.86% vs 10.15% before. Real confidences are enabled; explicit prompts drop the primer, Auto retains it, and the generic tag filter is removed. [Integration measurements](research/2026-10-nemotron-unified-integration.md). Owner-run microphone/AX smoke remains.
- [x] **#87 — improve Nemotron Auto without rewriting live text.** Auto live text plus an explicit final replay after confident early English, French or Spanish evidence scores 7.11% vs 8.00%, with no language worse on 300 FLEURS clips, zero live rewrites and unchanged paired release latency. It uses more decode work; short/uncertain cases and vocabulary sessions retain Auto. The empty French case is explained, not guessed from an unreliable history prior. [Policy comparisons and limits](research/2026-10-nemotron-auto-lock.md).
- Rejected 2026-10-29: Nemotron 3.5 Transcribe (34B; the smallest Mac build is 19 GB, and it was no more accurate than Whisper or Parakeet Ultra on our clips). Also rejected: its "Lite" encoder-only port (18.7% WER). Reopen trigger: a Mac build under about 6 GB that beats Whisper on Dutch FLEURS.
- Worth a column when FluidAudio or a sibling SDK ships one: offline Unified 0.6B as a Parakeet alternative (6.1% vs Parakeet's 6.6%, behind Parakeet Ultra's 5.6%; not a clear win today), and any new multilingual streaming model.

## Beyond v3.0 (parked by the owner, 2026-07-23)

- **MCP server** — EchoNode as a voice peripheral for the agent ecosystem (`transcribe_file`/`start_dictation` as MCP tools, mostly plumbing over M30's App Intents). Explicitly moved past v3.0.
- **Voice-driven actions / dictated computer use** — deferred; future research only. The owner's own framing: viable only with a dedicated second button or wake word (M56 is the enabler), and the far-out version is a small built-in LLM agent doing dictated computer use — "something for later for sure." Voice *editing* (cursor control, "delete last sentence") stays un-pursued per the scope guard: that's Talon's territory.

## Not scheduled (blocked on a precondition)

- [ ] **Public launch, with Sparkle updates (issue #16)** — a history/secrets scan before the repo goes public, then Sparkle with an EdDSA-signed appcast on GitHub and the menu's "Check for Updates…" restored (`AppInfo.offersUpdateCheck`). This supersedes the earlier automatic-update-check idea (ADR 0007 sketches the old design) and is the owner's decision to start; it also revisits the "must stay private" rule in AGENTS.md.

## Deliberately not pursued (scope guard)

- **Cloud sync, shared/team dictionaries, cross-device scratchpad, remote telemetry** — every one conflicts with the core "nothing ever leaves your Mac" promise. This is the product's moat, not a gap — reinforced by the 2026-07-15 field research: the market leader's biggest documented controversy is transmitting active-window screenshots to its cloud, and its worst organic reviews are cloud-reliability failures.
- **Live meeting capture** — step 1 processes existing recordings (#68); live system-audio and microphone capture remains gated on the owner’s real-call test and decisions on microphone ownership, retention and consent. No live captions, calendar access or cloud service is included. Research report: [`docs/research/2026-10-local-meeting-notes.md`](research/2026-10-local-meeting-notes.md).
- **Style memory (learning tone from the user's edits over time)** *(considered and rejected, 2026-07-15)* — Willow Voice's differentiator. Our explicit per-category tone settings are the honest version of the same idea. *Narrowed 2026-10-27, built in 4.1 (#45):* learning **words** (names) from the user's own corrections is an opt-in (off by default), fully local feature that re-reads only the one field EchoNode just inserted into, for about a minute, never in secure fields or where dictation is off, and stores only the words it adds. Learning tone or style, or reading anything beyond that field, stays rejected.
- **Windows/iOS/Android ports** — EchoNode is a native macOS app; breadth is Wispr Flow's game.
- **Deep IDE editor integration (Wispr Flow's "Variable Recognition")** *(considered and deferred, 2026-07-17 — M25 parity re-check, `docs/archive/RESEARCH.md`)* — reading a specific IDE's live editor buffer (Cursor/Windsurf/VS Code) to bias transcription toward the open file's actual symbol names. Materially deeper than M24's "Code" category + Casing menu, which the roadmap always scoped as the light version for exactly this reason. Revisit only if there's real signal the user base skews toward professional developers using those specific IDEs — the same trigger M24's own original roadmap entry already named.
