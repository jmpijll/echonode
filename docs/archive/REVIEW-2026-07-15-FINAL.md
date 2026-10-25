# Final pre-1.0 review — state, Wispr Flow parity, post-1.0 direction (2026-07-15)

The owner-requested final review before `v1.0.0`: a second pass over the app after M11–M14 closed out the same day's [full review](REVIEW-2026-07-15.md), plus a fresh check of the Wispr Flow feature set (which moved since the [initial 2026-07-11 research](RESEARCH.md)) and a proposed post-1.0 roadmap (now in [`HISTORY.md`](HISTORY.md#post-10-roadmap-v200-shipped)).

**Verdict: ready for `v1.0.0`, pending the owner's own hands-on test.** The codebase is clean (zero TODOs, 194 tests across 27 suites, all green on a Dutch-locale machine and on English CI), every finding from the morning's full review is closed, and the two small gaps this pass found are fixed below. Nothing code-shaped stands between here and tagging.

---

## 1. Verification

- `make generate build test lint` — all pass locally (Dutch system locale)
- CI green on `main` (M14 commit), repo private, linear history, tags through `v0.13.1`
- No TODO/FIXME/HACK markers anywhere in `EchoNode/`
- All 30 source files that changed since the last full review (M11–M14) re-read in this pass; the untouched rest was covered by the morning review

## 2. Findings — two small gaps, both fixed in this pass

1. **App picker missed apps one folder deep.** `InstalledApplicationDirectory` only read the top level of `/Applications`, `/System/Applications`, and `~/Applications` — so Terminal, Disk Utility, and everything else in `/System/Applications/Utilities` (plus vendor-grouped apps like `/Applications/Adobe …/`) never appeared in the M13.1 picker, despite that picker existing precisely so users don't have to know technical workarounds. Fixed: the scan now also descends exactly one subdirectory level (not a full recursive walk — anything deeper stays reachable via "Browse for App…").
2. **History search ignored the original text.** The search field only matched the final (cleaned/polished) text, so searching for a word you actually *said* — which cleanup or AI polish rewrote — found nothing, even though `rawText` is stored and displayed. Fixed: search now matches both.

**Efficiency/fluidity assessment:** no issues found. The pipeline reads state once per dictation (v0.8.1 discipline intact in both coordinators), the installed-app scan is cached per launch, SwiftData stores are fine at realistic scale (per the morning review), animations (Settings resize, menu bar pulse, HUD) are deliberate and cheap, and there are no polling loops or busy work anywhere.

## 3. Known accepted limitations (unchanged, deliberate — not v1.0 blockers)

| Limitation | Status |
| --- | --- |
| Shortcut-recorder placeholder truncates in Dutch | Upstream hardcoded width in the `KeyboardShortcuts` package; no public override (confirmed against source) |
| No "Remove download" for models | Deferred — needs FluidAudio's real on-disk path captured at prepare-time first (exact approach documented in `HANDOFF.md`) |
| System-audio mute doesn't recover after a crash | Accepted narrow edge case; normal quit path is covered (M11) |
| Rich (non-text) clipboard content lost across a paste-fallback dictation | Documented since M4 |
| Parakeet + Auto-detect gives AI polish no language signal | Prompt-level mitigation shipped in v0.9.1; improve only if reports recur |
| No automatic update check | ADR 0007 — private repo makes anonymous checks impossible; manual "Check for Updates…" shipped in M14 |

## 4. Wispr Flow feature parity (July 2026 check)

Wispr Flow moved since the 2026-07-11 research: Scratchpad (June 2026, beta) and Transforms (custom AI rewrite prompts, beta), an Insights dashboard, Auto Cleanup levels (April 2026), Mouse Flow (bind mouse buttons), a repositionable Flow Bar, 20-minute dictations, and platform expansion (Windows/iOS/Android). Updated sources in [`RESEARCH.md`](RESEARCH.md).

### At parity (or ahead)

| Capability | Wispr Flow | EchoNode |
| --- | --- | --- |
| System-wide hold-to-talk dictation | ✅ | ✅ (+ toggle mode) |
| Auto-edits: fillers, self-corrections, punctuation, lists | ✅ | ✅ (English + Dutch cue tables; other languages pass through safely) |
| Auto Cleanup intensity levels | 4 (None/Light/Medium/High) | 4 (Off/Light/Standard/Aggressive) |
| Personal dictionary + auto-learning | ✅ | ✅ (learned entries audited with a badge) |
| Voice snippets | ✅ | ✅ |
| Tone/styles per app category | Formal/Casual/Very Casual/Excited | Same four, per Personal/Work/Email/Other |
| Command Mode (rewrite selection / generate inline) | ✅ | ✅ |
| "Press enter" spoken command | ✅ | ✅ (English + Dutch, incl. bare-"Enter" pattern) |
| Scratchpad | ✅ (beta, cloud-synced) | ✅ (local) |
| Context-aware dictation (reads surrounding text) | ✅ | ✅ |
| Searchable history | ✅ (local-storage *option*) | ✅ (always local; raw + final text, app/duration/engine metadata) |
| Custom keyboard shortcuts | ✅ | ✅ |
| Languages | 100+ (cloud ASR) | 25 (Parakeet, on-device) / 99+ (Whisper, on-device) |
| Per-app settings | Limited | ✅ **Ahead**: per-app disable, engine, language, cleanup intensity |
| Privacy | Cloud processing, privacy mode optional | **Ahead by design**: nothing ever leaves the Mac |

### Gaps → post-1.0 candidates (full list in `ROADMAP.md`)

| Wispr Flow capability | Assessment for EchoNode |
| --- | --- |
| Transforms (saved custom AI rewrite prompts) | Natural Foundation Models extension of Command Mode — highest-value parity gap |
| Whisper mode (quiet/whispered speech) | Needs accuracy investigation on Parakeet/Whisper with low-energy input; possibly a gain/VAD profile |
| Insights dashboard (usage stats) | Very fittable as a **fully local** stats view — words dictated, time saved, per-app usage |
| Mouse Flow (bind extra mouse buttons) | Feasible via an additional event-tap path; niche but loved |
| Repositionable recording pill | Small win; HUD position is currently fixed |
| 20-minute dictations / recovery mid-dictation | EchoNode has no length cap but buffers unbounded in memory with no crash recovery — cap + chunking is the honest fix |
| Developer integrations (Cursor/VS Code file tagging, code-aware casing) | Out-of-band for the current non-technical target user; a "code" app category with casing rules is the light version |
| Cloud sync, team dictionaries, cross-device | **Deliberately never** — conflicts with the "nothing leaves your Mac" core promise |
| Windows/iOS/Android | Out of scope — native macOS app |

**Bottom line:** for a single-user macOS dictation tool, EchoNode is at practical feature parity with Wispr Flow's desktop core, behind on satellites (Transforms, Insights, whisper mode, input flexibility), and ahead on privacy, per-app control, and history transparency. The remaining gaps are all post-1.0 material, none undermine the v1.0 story.

## 5. What happens next

1. **Owner hands-on review** of the running app (menu bar → Check for Updates, the M13.1 picker including one-level-deep apps, history search on original text, plus the M14 README render).
2. On explicit owner approval: bump `MARKETING_VERSION` to `1.0.0`, roll `[Unreleased]` into `[1.0.0]`, tag, release, rebuild + relaunch locally (standing instruction).
3. After 1.0: pick from the [post-1.0 roadmap](HISTORY.md#post-10-roadmap-v200-shipped) — user reports always jump the queue.
