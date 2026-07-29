# M53 — Live insertion: research (round 1)

**Date:** 2026-07-29 · **Method:** real API verification (`.swiftinterface`, FluidAudio vendored source) for the finalized/volatile signal question; real standalone AX read/write probes against a live TextEdit document and a live Chrome window for the insertion-mechanism question.

The idea, per `ROADMAP.md`'s M53 entry: words appear *in the document* as you speak — insert *finalized* streaming text incrementally via the existing AX path while volatile (still-being-revised) text stays in the pill, using "the volatile/finalized distinction both streaming engines already expose." Only Apple's built-in dictation behaves this way today; flagged as the riskiest gem in the M45–M57 arc, Experimental gate mandatory if built.

**Verdict so far: the core AX mechanism genuinely works — proven, not assumed — but the roadmap's own premise about the streaming engines is half wrong, and a real, externally-documented Chrome/Chromium behavior puts the single largest class of realistic dictation targets (any web app: Gmail, Slack, Notion, Google Docs, ChatGPT web, CMS admin panels) in serious doubt. Not yet at a prototype-in-app stage — see Recommendation.**

## 1. The roadmap's premise, checked against real APIs

"The volatile/finalized distinction both streaming engines already expose" — checked directly against the real macOS 26.5 SDK and the exact FluidAudio version (`0.15.5`) this app pins, not assumed from either engine's marketing:

- **Apple Speech (Streaming): true, and better than expected.** `Speech.swiftinterface` confirms `DictationTranscriber.Result` conforms to `SpeechModuleResult`, which carries a real `var isFinal: Swift.Bool` and `resultsFinalizationTime: CMTime` per result — a genuine, word-level (well, run-level, via each `AttributedString` run's `audioTimeRange`) finalized/volatile signal already shipping in the OS. **Not currently reaching the app**, though: `AppleSpeechStreamingTranscriptionEngine.beginSession` reads `String(result.text.characters)` and throws the rest away (`StreamingTranscriptionEngine.setPartialCallback` is typed `(String) -> Void`) — the signal exists in the framework, but the app's own shared protocol flattens it before anything downstream could use it.
- **Nemotron (FluidAudio): false as shipped.** `StreamingNemotronMultilingualAsrManager`'s `partialCallback` is `public typealias NemotronMultilingualPartialCallback = @Sendable (String) -> Void` — a plain, undifferentiated growing string, confirmed by reading the real vendored source. No per-word or per-run finalization signal reaches `NemotronStreamingEngine.setPartialCallback` at all. FluidAudio *does* ship a real, unused utility that's clearly built for exactly this gap — `ASR/Shared/PunctuationCommitLayer.swift`, an actor that wraps any engine's plain partial-text callback and splits it into `committedText` (finalized at punctuation boundaries, a debounce timeout, or an explicit commit) and `ghostText` (everything since) — but it isn't wired into `StreamingNemotronMultilingualAsrManager` anywhere in the package; adopting it would be new integration work on this app's side, and it's a coarser, sentence/clause-boundary signal, not Apple's word-level one.

**Net: the two engines would need genuinely different finalization granularity** — Apple Speech real and word-level, Nemotron approximate and clause-level via an unused third-party utility this app would have to wire in itself — not the uniform mechanism the roadmap entry implies.

## 2. The AX insertion mechanism — proven, not assumed

The real open question underneath "insert finalized text incrementally... while volatile text stays in the pill" is whether the exact AX primitive `InsertionService` already uses (`kAXSelectedTextAttribute`) can be called *repeatedly* during one dictation — insert a chunk, later re-select and *replace* an already-inserted volatile chunk in place when the engine revises its guess — without corrupting the field. This had never been tested against a real text field. It now has been.

Built a standalone reproduction of the exact mechanism (`AXUIElementCreateApplication` → walk to the real text element → `kAXValueAttribute` read, `kAXSelectedTextAttribute` write, `kAXSelectedTextRangeAttribute` read/write) and ran it against a real, live TextEdit document:

1. Insert "Hello " (simulating finalized text) → field reads `Hello `.
2. Insert "wor" (simulating a first, still-volatile guess) → field reads `Hello wor`; read back the caret position via `kAXSelectedTextRangeAttribute` before and after to compute the exact range `wor` occupies (`CFRange(location: 6, length: 3)`).
3. Re-select exactly that range, then overwrite it with the corrected "world" → field reads `Hello world`, **no corruption, no duplication**.
4. Append more finalized text after → `Hello world times`, correct.

**This is the real, load-bearing result of round 1: the core replace-in-place mechanism works correctly.** Confirmed against TextEdit; also confirmed the same calls succeed against a native Chrome UI text field (its address bar) — so the underlying OS API isn't broken in Chrome's process generally.

## 3. The real risk: web-content AX reachability

Repeated the same probe against an actual `<textarea>` inside a real web page, loaded in the owner's real Chrome (a fresh local-file tab, not touching any of their existing tabs/windows). Walking the app's AX tree from `AXUIElementCreateApplication(pid)` found Chrome's native UI (toolbar, address bar, tab strip — dumped down to depth 25) but **never found an `AXWebArea` at all** — the root node web content hangs off — in three attempts, including one after explicitly re-activating Chrome and waiting.

This isn't a one-off harness glitch — it matches Chromium's own documented accessibility architecture, confirmed via a public search: Chrome's renderer accessibility tree is normally **lazily activated**, generally gated behind detecting a real assistive-technology client (VoiceOver, an Accessibility Inspector, or the `chrome://accessibility` page's own manual per-tab toggle) rather than being on by default for any process that asks. A generic automation query — which is exactly what `FocusedAXElement`/`InsertionService` are — may not reliably trigger that activation the way a real screen reader does.

**Why this matters more for M53 than it does for the app today:** the *existing*, already-shipped one-shot AX insertion already has this exact same exposure risk against web content — but it has an unconditional, always-works fallback (clipboard paste) for exactly this case, so a web-content dictation that can't reach AX degrades gracefully to paste-the-whole-thing, invisibly. **Live/incremental insertion has no equivalent fallback**: clipboard paste is a one-shot operation with no way to represent "insert this bit now, revise that bit later." If a live-insertion dictation starts in a web app whose AX tree isn't exposed, there's nothing to build on — the feature would need to detect that up front and silently fall back to today's insert-everything-at-the-end behavior, not attempt anything incremental.

**A second, sharper version of the same risk**: even in an app where AX *is* reachable, what happens if the *first few* incremental writes succeed and a *later* one fails mid-dictation (the user clicks away, the field re-renders, a web framework's own JS overwrites the DOM node AX was pointing at)? The existing architecture's fallback decision happens once, atomically, before any text is written — trying paste after AX has already partially written real text into the field would duplicate or corrupt it. No safe mid-stream recovery path currently exists for that failure shape; this is precisely the "corrections, target-field edge cases" the roadmap entry itself already flagged as the riskiest part, now identified concretely rather than just anticipated in the abstract.

## 4. A standing gap this round couldn't close

The Chrome test above used a *direct* AX query (`AXUIElementCreateApplication(pid)` + tree walk), not the *system-wide focused-element* query (`AXUIElementCreateSystemWide()` + `kAXFocusedUIElementAttribute`) `FocusedAXElement`/`InsertionService` actually use in the shipped app. That distinction matters because — same finding as M52's round 2 — the system-wide query path fails outright from this harness environment (`kAXErrorCannotComplete`, confirmed again this round), for reasons that read as an artifact of this non-signed, ephemeral automation environment rather than of the real app (M6's context-aware polish already uses this exact mechanism in production). **Genuinely unresolved**: whether the real, signed `EchoNode.app`'s actual system-wide query would reach Chrome's web content any more reliably than this session's direct-query workaround did. Only a real dictation from a real signed build, tried against a real web text field, answers that — the same standing class of gap as every mic-dependent verification in this project, now also covering AX-write reachability, not just the read side M52 already flagged.

## What this does and doesn't prove

**Proves:** the specific technical mechanism this feature depends on — insert now, track the exact range, replace in place later without corruption — is real and works, at least against native AppKit text fields. The roadmap's "both engines already expose it" claim is corrected: true for Apple Speech, not true for Nemotron without new integration work against an unused FluidAudio utility.

**Doesn't prove:**
1. Whether web-content AX (Chrome, and by extension any Chromium/Electron app — likely the largest realistic target category) is reachable from the real signed app the way it needs to be for this feature to work there at all.
2. What a safe mid-dictation fallback looks like once incremental AX writes have already begun and then fail.
3. Real-world engine behavior — this round used deliberately clean scripted insert/replace calls, not actual ASR volatile-text revision patterns (which can revise several trailing words repeatedly, not just one), and no real microphone (standing project-wide gap).
4. Nemotron's `PunctuationCommitLayer` integration was read, not built or tested — whether its punctuation/debounce granularity feels responsive enough in practice for a "words appear as you speak" experience is unknown.

## Recommendation

**Not ready for a build decision, and not obviously ready for an in-app prototype either — one open question first.** Before investing in wiring this into `DictationCoordinator`/`AppPhase`, the Chrome/web-content AX-reachability question needs a real answer from a real signed build, since it changes what the feature even is: if web content is unreachable, "live insertion" becomes "live insertion for native apps only, invisible paste-at-the-end everywhere else" — a materially smaller, still real feature, but one worth deciding on knowingly rather than discovering after building the whole thing.
