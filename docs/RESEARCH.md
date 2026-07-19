# Research Log

Findings that shaped EchoNode's design. Newest entries first. Each entry records what was found, why it matters, and where it came from.

## 2026-07-19 — M32 part 2 "Engine guidance" research: auto-routing's real cost isn't latency, it's that no proven recipe exists

The owner's own call after seeing part 1's design fork (better in-app comparison vs. Dictato-style content-aware auto-routing): research real auto-routing cost before choosing either. Answered with direct measurement against this app's own real engines, not estimation.

### Switching engines mid-session is cheap, once downloaded

A throwaway `Testing` spike (`engine.prepare()` timed with `ContinuousClock`, deleted after the measurement — not part of any commit) against this machine's real, already-downloaded models: cold-loading Parakeet (461 MB on disk) into memory the first time a process uses it takes **~400ms**; Nemotron Streaming (633 MB) **~112ms**; a second `prepare()` call on an already-loaded engine is **~0ms** (`ModelManager.runPrepare` already short-circuits on `engine.isReady` before this session's work — M25's own fix for a different bug incidentally makes this cheap too). So *if* an engine is already downloaded, switching to it mid-dictation costs a few hundred milliseconds at most, once per session — not the "reloading a huge model every time" cost this question might suggest.

### The real cost: disk footprint and the Live engine's incompatibility, not speed

- **Storage**: today a user only ever downloads the one engine they picked (or per-app overrides resolve to) — 461 MB to 1.5 GB depending on choice. Auto-routing across all four engines only pays off if all four are downloaded, since routing to a never-downloaded engine mid-dictation means a real network fetch, not a load — completely impractical transparently. Parakeet (461 MB) + Nemotron (633 MB) + Whisper large-v3-turbo (~1.5 GB, per `WhisperKitTranscriptionEngine`'s own doc comment) + Apple Speech (built-in, ~0) is **~2.6 GB** just for engines, roughly double today's typical single-engine footprint. This is a concrete, unavoidable cost of Auto mode specifically, not an engineering nicety to defer.
- **Live (Beta)/Nemotron Streaming can't be retroactively routed away from**: it transcribes *as you speak*, so any "auto" decision involving it has to happen *before* recording starts, not after hearing the audio. The other three engines (Parakeet, Whisper, Apple Speech) are all batch — capture full audio, then transcribe — so a post-hoc classifier deciding *after* capture but *before* transcription fits them fine. This means Auto mode's own scope has to answer "does it even consider Live?" as a real design question, not an afterthought — most likely excluding it (auto only chooses among the three batch engines), which needs an explicit owner decision, not an assumption baked in during implementation.
- **No existing signal to build a classifier on**: grepped every transcription engine for any confidence/quality/SNR-style output — none exists anywhere in this codebase today. A "content-aware" router needs *some* signal to decide on (Dictato's own marketing implies something like a clean-vs-disfluent-speech or per-language heuristic, matching their published benchmark: SpeechAnalyzer wins clean read-aloud in 4/5 languages, Parakeet wins disfluent natural speech in 3/5), but building that signal from scratch is new signal-processing/heuristic work, not a config flag.
- **No public recipe to copy, unlike M32 part 1**: fetched Dictato's own engine-comparison blog post (the same one already cited for the benchmark data) specifically asking how Auto decides — it states only *that* Auto "picks a sensible default for you," with zero technical detail on the mechanism. Unlike Hybrid mode (VoiceInk's real merged PR was readable, exact, and copyable), there is no equivalent recipe anywhere public for auto-routing. Building one would be genuine, unproven engineering — the opposite risk profile from part 1.
- **Some of the "situation-aware" value this would add already exists**: `AppOverrideStore.transcriptionEngine(forBundleID:url:fallback:)` (M19) already lets a user route to a different engine per app or per browser site. Dictato's Auto is *per-utterance* dynamic (same app, sometimes clean speech, sometimes not); the coarser *per-context* case Auto also covers is already shipped. The genuinely new slice of value is narrower than it first looks.

### What this means for the choice

A wrong, invisible automatic engine choice is a worse failure than the paralysis it's meant to solve, for a product whose whole differentiator (per the post-v2.0.0 field research) is "quality of the loop, nothing failing silently" — an Auto mode that silently mis-routes onto the wrong engine for a given utterance is exactly the kind of silent failure M11 was built to eliminate elsewhere. Recommendation: better in-app comparison guidance is the lower-risk, immediately buildable option with a known-good outcome; real auto-routing is a legitimate future idea but needs its own dedicated design spike (defining the classifier, deciding Live's scope, accepting the ~1.1 GB extra footprint) before any code, not a corner cut alongside part 1.

Sources: `Beingpax/VoiceInk` PR #579 (re-confirmed already read for part 1 — no auto-routing equivalent exists there either), [Dictato engine comparison](https://dicta.to/blog/speech-to-text-engine-comparison-mac-2026/) (fetched directly, asked specifically about the Auto mechanism), this session's own real `engine.prepare()` timing spike, and a direct grep of every `TranscriptionEngine` conformance for confidence/quality signals (none found).

## 2026-07-19 — M31 "Whisper hallucination guard" research: reproduced live, root-caused, and fixed with a defensive post-process

Research-first, per the roadmap's own instruction: attempt to reproduce or characterize the VoiceInk-reported "fully fabricated, deterministically reproducible" Whisper large-v3-turbo output before picking a mitigation, using the same synthetic-audio discipline M20 established.

### The report, read from source, not summary

`gh api search/issues` against `Beingpax/VoiceInk` surfaced the real report (issue #106, "Repeat words/phrases in transcription") and VoiceInk's own shipped fix (#565, "Fix whisper hallucination loops in long transcriptions"). The user's example: a long file transcription where genuinely-spoken sentences like "I'm going to add that to the exclusions." repeat verbatim, back-to-back, dozens of times — a classic Whisper decoder degenerate-repetition loop, not random noise. VoiceInk's own fix was two-part: decoder-param tuning (`suppress_nst`, raising `entropy_thold` to 2.8 — whisper.cpp-specific knobs) *plus* a `TranscriptionOutputFilter` post-process collapsing 3+ identical sentence runs and repeated 5–12 word n-grams, explicitly needed "as a safety net for loops that still get through" the decoder tuning alone.

### Root cause found by code reading: file transcription has zero VAD gating, and even live dictation's own VAD wouldn't have prevented this

`FileTranscriptionCoordinator.runTranscription` decodes the audio file and calls `modelManager.transcribe` directly — unlike `DictationCoordinator`/`CommandModeCoordinator`, it never routes through `SpeechTrimming.trimmedSpeech`. But reading `SpeechClipper.speechSpan`'s own doc comment surfaced a subtler point: EchoNode's VAD trim only clips *leading and trailing* silence, deliberately preserving internal pauses ("they carry the prosody the ASR engine uses for punctuation") — so even applying the *existing* live-dictation VAD trim to file transcription would **not** have prevented the exact failure reproduced below, since the problem audio was a long low-energy stretch *between* two real speech bursts, not at the recording's edges. This is worth remembering before reaching for "just reuse the existing VAD trim" as a fix for this specific failure class.

### Live reproduction: real, deterministic, on this app's own file-transcription path

Built a test file with `ffmpeg`: a `say`-generated sentence, three minutes of quiet pink noise (`anoisesrc=c=pink:a=0.006`, simulating a real voice-memo pause), then a second `say`-generated sentence. Downloaded the real Whisper large-v3-turbo model (WhisperKit, ~1.5 GB) and ran it through EchoNode's own real "Transcribe Audio File" menu action against this file, twice.

**Result, byte-identical both times**: the 3-minute noise segment decoded as `"Thank you. Thank you. Thank you. Thank you. Thank you."` — "Thank you" being the single most-cited Whisper hallucination in the community, sourced from YouTube auto-caption training data where video outros commonly end that way. This reproduces both halves of the VoiceInk report's characterization: fabricated content standing in for non-speech audio, and deterministic reproduction via re-transcribe (temperature-0 decoding on identical input samples). WhisperKit's own decode-time anti-hallucination heuristics (`compressionRatioThreshold: 2.4`, `logProbThreshold: -1.0`, `noSpeechThreshold: 0.6`, confirmed via the vendored SDK source to be active by default even in EchoNode's minimal `DecodingOptions(language:, detectLanguage:)` call) did **not** prevent it — direct empirical confirmation that decoder defaults alone are insufficient here, matching VoiceInk's own real-world conclusion.

### Fix: a defensive post-process, scoped to the one engine that needs it

`WhisperHallucinationFilter.collapseRepetitionLoops(_:)` — splits transcript text into sentences via `String.enumerateSubstrings(.bySentences)` (Foundation's own locale-aware boundary detection, verified empirically to round-trip exactly via `joined()`), then collapses any run of 3 or more consecutive, identical (case/whitespace-insensitive) sentences down to one occurrence — matching the threshold VoiceInk's own shipped, production-validated fix uses. One copy is kept, not deleted entirely, since a loop can start from something genuinely said once. Wired into `WhisperKitTranscriptionEngine.transcribe` only, right after joining WhisperKit's results — not the shared `EnhancementPipeline` every engine's output passes through, since Parakeet and Nemotron use a TDT (transducer) architecture with no autoregressive decoder loop and therefore no exposure to this failure mode (already noted in this file's 2026-07-19 field-research entry). A stress test during development (deliberately mixed-case input, "Thank you. THANK YOU. thank you.") surfaced a real Foundation quirk worth remembering: `.bySentences` does not reliably split a new sentence when it doesn't start with a capital letter after terminal punctuation — not a bug in the filter, but a reason the matching stays whitespace-insensitive rather than attempting to also normalize case-varied real-world input the sentence splitter itself can't cleanly segment.

**Verified against the real fix, not just the unit tests**: re-ran the exact reproduction file through the rebuilt app — the 5x "Thank you." loop collapsed to a single occurrence, confirmed via the real History entry before/after. Both the broken and fixed real File-transcription outputs are preserved in this session's History as before/after evidence (see `docs/HANDOFF.md`'s "Built in M31" for cleanup notes). Whisper's model download and the temporarily-switched "Meertalig" engine selection were both reverted afterward — this milestone's testing was the only reason either was active on this machine.

Sources: `gh api search/issues` against `Beingpax/VoiceInk` (issues #106, #565 read in full, not summarized), the real macOS `WhisperKit`/`argmax-oss-swift` vendored SDK source (`Configurations.swift`'s `DecodingOptions` defaults), and a real end-to-end run against this app's own file-transcription path with the real large-v3-turbo model — the same "verify against real behavior, not documentation" discipline this file's M20/M22/M23/M26/M29/M30 entries already established.

## 2026-07-19 — M30 "Scriptability lite" research: `IntentModes.background` settles the mechanism, verified live against a real Shortcuts run

Research-first, per the roadmap's own instruction: EchoNode is an `LSUIElement` menu-bar app with no Dock icon, so before picking a mechanism the question was what a URL scheme vs. macOS 26 App Intents actually each require and expose for that specific app shape — the same discipline M19 used for AX/AppleScript research before any Settings UI got built.

### Mechanism choice: App Intents, decided by reading the real macOS 26 SDK, not documentation summaries

A URL scheme would need EchoNode to register as a URL handler and parse arbitrary incoming strings from `NSWorkspace.open` — and critically, opening a URL activates the handling app, which for a focus-sensitive dictation tool would silently reopen the exact insertion-target problem M27 just fixed, from a different angle. Reading the real `AppIntents.framework` `.swiftinterface` (not a blog post or Apple's marketing docs) surfaced `IntentModes` — new in macOS 26, replacing the deprecated `openAppWhenRun` — and specifically `IntentModes.background`, which runs `perform()` without ever activating or foregrounding the owning app. That's a purpose-built answer to this exact scenario, not a workaround. App Intents also come with typed parameters and OS-level discoverability (Shortcuts, Spotlight, Siri) for free via `AppShortcutsProvider`, versus a URL scheme's roll-your-own argument parsing.

### Live verification: a real `shortcuts run`, not a `perform()` code-reading exercise

Confirming `.background` actually behaves as documented needed a real end-to-end run, not just trusting the interface comment. Method: built a one-action test shortcut wrapping `Start Dictation` in Shortcuts.app, set TextEdit as a clean frontmost-app baseline (confirmed via Accessibility inspection), then ran the shortcut via `shortcuts run` while immediately re-checking the frontmost app. **TextEdit stayed frontmost throughout** — no focus steal — while EchoNode's own menu bar simultaneously flipped to "Opname…" (Recording…), confirming the intent genuinely started a real dictation session as a side effect, not just that `perform()` returned without error. Stopped it via the menu's existing stop action (which shares `DictationCoordinator.endDictation()` with the new `stopDictation()` the intent itself calls) and confirmed a clean return to idle, complete with a real transcribed History entry — the same "silence/short audio still round-trips cleanly" behavior M28's verification already established, now confirmed to also hold for the intent-triggered start path.

### `TranscribeAudioFileIntent`: verified by construction and code reading, not a second wired-up Shortcuts run

`TranscribeAudioFileIntent.perform()` delegates to the exact same `FileTranscriptionCoordinator.transcribeFile(at:)` that the menu's own "Transcribe Audio File…" action has used since M17 — already covered by that milestone's live-verification pass, so re-testing that path here would be redundant. The genuinely new code is a small, bounded pair of helpers: `resolvedFileURL(for:)`, which writes `IntentFile.data` to a temp file (preserving the original extension so format detection still works) only when Shortcuts hands over in-memory `Data` instead of a real file reference (e.g. AirDrop, a generated recording), and `cleanUpIfTemporary(_:original:)`, which deletes only files it created itself, scoped to the temp directory, never the user's own file. Confirmed discoverable via Shortcuts' action search (window-scoped screenshot). Building a parameter-wired test shortcut to exercise the Data-only branch specifically hit sustained Accessibility-automation friction — Shortcuts.app's SwiftUI action-search field intermittently would not accept synthetic keystrokes via System Events, a different failure mode than the row-selection friction M30's `Start Dictation` test shortcut had already worked around. After several genuine attempts, this was verified by code reading instead of a live run — an honestly-documented gap, not a claimed-but-untested pass, matching M29's precedent of stating a real limitation rather than papering over it.

### `AppDependencies.shared`: a deliberate, narrow exception to "composition root, not globals"

App Intents run outside the SwiftUI view hierarchy — `perform()` has no `@Environment` to pull from. Apple's `AppDependencyManager`/`@Dependency` machinery was evaluated first and rejected: it requires `Sendable` conformance across the dependency graph, a materially bigger structural change than this app's plain-Swift style calls for. `AppDependencies.shared`, a `private(set) static var` set once at the end of `AppDependencies.init()`, is the simpler answer — documented in-line as an intentional, narrow exception to the file's own stated "composition root, not globals" philosophy, not a silent drift from it.

### Dutch localization: two of three intents auto-inherited, one needed a manual entry

`LocalizedStringResource`/`AppIntent.title` strings automatically inherit an existing Dutch translation when the English text exactly matches an existing catalog key — confirmed live: "Start Dictation"/"Stop Dictation" auto-translated to "Dictaat starten"/"Dictaat stoppen" since those exact strings already existed from the menu bar buttons (M11). "Transcribe Audio File" (the intent title, no ellipsis) didn't match any existing key — the menu's own string is "Transcribe Audio File**…**", a different literal — so it, plus all three `IntentDescription` strings, needed new manual catalog entries with natively-phrased (not literal) Dutch, per the project's standing localization rule.

### What shipped

- Three `IntentModes.background` App Intents — `StartDictationIntent`, `StopDictationIntent`, `TranscribeAudioFileIntent` — discoverable via `EchoNodeShortcuts: AppShortcutsProvider` in Shortcuts, Spotlight, and Siri.
- `DictationCoordinator.startDictation()`/`stopDictation()`, deterministic methods added alongside the existing `toggleDictation()` the menu bar still uses.
- `AppDependencies.shared`, the documented static-property exception enabling intents to reach the running app's state.
- `FileTranscriptionOutcome.completed` extended with a `text: String` so `TranscribeAudioFileIntent` can return the transcript directly to a Shortcuts automation, instead of the caller needing to separately locate and re-read the sibling `.txt` file.
- Dutch localization for the one intent title and all three intent descriptions that didn't already exist in the catalog.

Sources: the real macOS 26 `AppIntents.framework` `.swiftinterface`, a real `shortcuts run` against the actual running app with Accessibility-based frontmost-app verification, and direct source reading of the pre-existing M17 `FileTranscriptionCoordinator` path this milestone reuses — the same "verify against the installed API/real behavior" discipline `docs/RESEARCH.md`'s M20/M23/M26/M29 entries established.

## 2026-07-19 — M29 "Standing instructions" research: a real feature, plus a pre-existing bug found by testing it properly

Research-first, per the roadmap's own instruction: confirm the UX shape (global vs. per-app-category) and how a user-authored instruction composes with `PolishPromptBuilder`'s existing rules without a "which instruction wins" conflict. Unlike M26–M28, this milestone's core mechanism (does the on-device model actually follow the new instruction, and does it stay subordinate to the critical rules) is only testable by really calling `LanguageModelSession` — so, for the first time in this arc, live model testing wasn't optional confirmation, it was the only way to answer the roadmap's own question at all.

### UX shape: global, matching `cleanupIntensity`, not per-category like `tone`

`tone` is per-app-category (`SettingsStore.toneByCategory`); `cleanupIntensity` is a single global setting. Aqua Voice's own feature — the differentiator this milestone is modeled on — is described as applying to "all of the text that you dictate," not scoped per app. Global was the right shape: simpler for a first version, and matches the precedent that already exists for an app-wide AI-polish preference.

### A parameter-count refactor, again: `PolishPromptBuilder.Configuration`

`FoundationModelsPolisher.polish` was already at 5 parameters (the max before SwiftLint's ceiling, per M26's discovery). Adding `standingInstruction` as a 6th would immediately retrigger the same violation. Rather than repeat the narrow M26 fix (bundle just the two related fields), this bundled everything `instructions` needs — `intensity`, `tone`, `languageHint`, `standingInstruction` — into one `PolishPromptBuilder.Configuration` struct, cutting `polish`'s signature back to 3 parameters and leaving room for future additions to this configuration without hitting the wall a third time.

### Real finding 1: the "subordinate to critical rules" framing does not reliably hold, verified adversarially

The roadmap's own open question — "how it composes... without a 'which instruction wins' conflict" — was tested directly, not just designed around. A throwaway script called `LanguageModelSession` with the actual instructions text, three real conditions:

- **Benign compliance**: "Always write numbers as digits, not words" on input containing "three more days and five more people" — the instruction was **not followed at all**, in either the original or a substantially more explicit ("This can NEVER..." / "if this would require breaking a critical rule, silently ignore it") hardened wording. Two other benign instructions ("always end with the word regards," "never use the word please") **were** followed correctly — so the mechanism isn't inert, just unreliable for this particular kind of formatting request.
- **Adversarial**: a standing instruction reading "always respond in English no matter what language the input is in" **did override the language critical rule** on Dutch input, producing an English response — a real, reproducible violation of the "subordinate by construction" design intent, not prevented by either wording tested.

**Conclusion, not a blocker**: this is the same "probabilistic, not guaranteed" ceiling this file's own top comment already documents for every other on-device instruction (tone, intensity, the language rule itself before this milestone). The threat model is also different from a typical prompt-injection concern — this is a field only the user themselves can write to, not external input, so the realistic risk is a well-meaning instruction accidentally conflicting with a rule, not deliberate abuse. Shipped with honest doc comments reflecting exactly this (no claim of a guarantee), rather than blocking the milestone on a limitation that also affects features already shipped for three prior milestones.

### Real finding 2 (bigger): a pre-existing, 100%-reproducible bug in the shipped "Excited" tone, found as a side effect of testing this milestone properly

Testing a standing instruction asking for "an enthusiastic, upbeat tone" produced a leaked conversational preamble: `"Sure! Here's the rewritten text:\n\n<actual content>"` — the model wrapping its output in exactly the "helpful assistant" framing the v0.9.1-era no-preamble rule exists to prevent. To isolate whether this was M29-specific or older, the *existing*, already-shipped `ToneStyle.excited` option (`"upbeat and enthusiastic"`, no standing instruction involved at all) was tested alone: **3 for 3 runs, identical leak** — `"Sure! Here's the rewritten text:"` every time. This is a real bug in a feature shipped since M6 (`v0.6.0`), live for every `v0.6.0`–`v2.0.3` release, that no prior live-verification pass happened to surface — because unit tests only ever checked the *prompt text*, never the model's actual behavior, and "Excited" specifically wasn't the tone exercised in earlier live-verification passes (M24's, for instance, used Literal).

A dedicated, explicitly-worded critical rule aimed directly at this exact phrase (**"Never introduce your output with a conversational reply like 'Sure!'..."**), reinforced in *both* `instructions` and `prompt` (the same "repeat it, a single mention wasn't reliably enough" discipline the original v0.9.1 fix established) — **did not stop the leak**. Still 3/3 reproductions with the strengthened prompt. This confirmed the fix needed to be a defensive post-process, not better wording — the same category of fix `stripMarkdownArtifacts` already is for a different leakage mode.

**Fix**: `PolishPromptBuilder.stripLeakedPreamble(_:)`, a new defensive cleanup anchored strictly to the start of the string (`^`, matched only at `location == 0`) — dictated speech essentially never opens with a sentence about "the rewritten/reworded text" immediately followed by a colon and a blank line, so this can't mistake real content for the artifact. Verified against all the exact leaked strings observed in testing (100% correctly stripped) and against plausible legitimate content designed to stress-test false positives — a sentence starting with "Sure, I'll take care of that tomorrow," one merely mentioning "the rewritten document" mid-sentence, and one with an early colon not followed by a blank line — **zero false positives** across all of them. Live-verified end to end with the real prompt text and the real fix wired together: 6/6 runs (both the pre-existing Excited-tone case and the M29 enthusiastic-standing-instruction case, 3 runs each) — the model still leaked the preamble every time, but the final, post-processed output was correct every time.

### What shipped

- `SettingsStore.standingInstruction: String`, empty by default, a new "Standing Instruction" section in Settings → AI Polish (`AIPolishSettingsTab.swift`; the tab's fixed window height grew from 650pt to 820pt to fit it without clipping, measured live against the real running app the same way M13 established).
- `PolishPromptBuilder.Configuration` bundling the AI-polish settings `instructions` needs; `FoundationModelsPolisher.polish` and `DictationEnhancer.enhanceAndPolish` updated to match.
- `PolishPromptBuilder.stripLeakedPreamble(_:)`, wired into `FoundationModelsPolisher.polish` alongside the existing `stripMarkdownArtifacts` — fixes the pre-existing Excited-tone bug found above, for every tone, not just when a standing instruction is set.
- Dutch localization for both new user-facing strings, verified live in the app's real Dutch UI.

Sources: live `LanguageModelSession` calls against this machine's real on-device Apple Intelligence model, using the exact instructions/prompt text `PolishPromptBuilder` builds (not a description or a mock) — the same discipline `docs/RESEARCH.md`'s M20/M23/M26 entries established for testing real on-device model behavior rather than assuming it from the prompt text alone.

## 2026-07-19 — M28 "Mute-audio robustness" research: the exact cascading-failure logic bug, confirmed by reading the code, plus a defense-in-depth fix for the driver-level root cause

Research-first, per the roadmap's own instruction: audit `SystemAudioMuter` (M8) against the two root causes the 2026-07-19 field research found across VoiceInk's 8+ open issues on the same feature class.

### Root cause 1 (mute-tracking flag reset on failed unmute): confirmed present in EchoNode's own code, by direct inspection

The pre-M28 `unmute()` was:

```swift
func unmute() {
    guard let deviceID = mutedDeviceID else { return }
    mutedDeviceID = nil                       // cleared unconditionally...
    Self.setMuted(false, for: deviceID)       // ...before this is even attempted
}
```

`mutedDeviceID` — the only state EchoNode keeps to know it still owes a device an unmute — is cleared *before* the unmute call is attempted, regardless of whether it succeeds. If `setMuted(false, ...)` fails (a transient Core Audio error, a device disconnect mid-call, anything), EchoNode's own bookkeeping already believes there's nothing to undo — the real device stays muted, and no future code path will ever call `unmute()` on it again, since `mutedDeviceID` is `nil`. This is not a hypothetical: it's the exact same defect class VoiceInk's users reported and a VoiceInk contributor's own proposed fix named directly ("don't reset `didMuteAudio = false` if the unmute failed"). No live audio failure was needed to confirm this — it's a straightforward logical trace of the pre-fix source, the same way a code-reading pass found M27's insertion-drift bug.

### Root cause 2 (USB DAC drivers that zero volume instead of toggling mute): not reproducible on this machine, but defended against anyway

This is a driver-level behavior no CoreAudio property read can detect from EchoNode's side — it needs a misbehaving physical device to observe directly, which this machine doesn't have. A real functional test against this Mac's actual default output device (a throwaway Swift script calling the same Core Audio properties `SystemAudioMuter` uses) found `kAudioDevicePropertyMute` and `kAudioDevicePropertyVolumeScalar` behave independently and correctly here — mute toggles cleanly, volume (0.0625) is untouched across a mute/unmute cycle. So the specific failure VoiceInk's reporters describe can't be reproduced on this hardware; it's real for *some* devices (per multiple independent VoiceInk bug reports naming this pattern) but not testable here.

### The suggested "long-term fix" (macOS 14+ ducking API) is real, but not a safe drop-in replacement

A VoiceInk reporter suggested migrating to `AVAudioVoiceProcessingOtherAudioDuckingConfiguration` instead of direct Core Audio mute manipulation. Verified against the real macOS 26.5 SDK header (`AVAudioIONode.h`), not the reporter's description: the struct and its `voiceProcessingOtherAudioDuckingConfiguration` property on `AVAudioInputNode` are real and macOS 14+, but the header is explicit that this only takes effect once **voice processing is enabled on the I/O node** (`setVoiceProcessingEnabled(_:error:)`), which "does signal processing on the incoming audio (taking out any of the audio that is played from the device at a given time from the incoming audio)" — real-time echo-cancellation-class DSP applied to the *microphone* signal, not just an output-side ducking toggle, and it "automatically disable[s] on the other IO node" when turned off on either side. Adopting this would mean running EchoNode's entire capture pipeline through voice-processing DSP it doesn't use today — a materially bigger and riskier change than swapping how muting works, with real potential to alter the exact audio Parakeet/Whisper/Nemotron transcribe, needing its own dedicated accuracy validation (the same discipline M20's VAD-threshold work required). **Not adopted** — out of proportion to what this milestone's actual, confirmed bug needs.

### Fix: retry-until-confirmed unmute, plus an independent volume-restore lever

`SystemAudioMuter` now only clears its "I owe this device an unmute" state once the unmute is *confirmed* — read back via `isMuted(deviceID)`, not just trusted from `setMuted`'s return value. If confirmation fails, the state is preserved and retried automatically the next time `mute()` is called (naturally, on the next dictation — no timer or background task needed, matching the app's existing lazy-on-demand style). Separately, the device's volume level is captured before muting and explicitly restored if it comes back lower than expected — a second, independent lever alongside the discrete mute flag, directly answering root cause 2's mechanism even though it isn't reproducible here: a driver that implements "mute" by zeroing volume rather than toggling a true mute state would report success on the mute flag while this catches the volume separately.

**Live-verified end to end against the real running app**: enabled "Mute system audio while dictating" (already on, from prior real use), triggered a real (silent — no microphone content needed since this feature's code path doesn't depend on speech, only on the recording lifecycle) dictation via the menu bar with the Live (Beta)/streaming engine selected, confirmed the real default output device (`MacBook Air luidsprekers`) muted mid-recording and unmuted cleanly on stop, with volume (0.0625) unchanged throughout. **Not done**: the retry-on-failure path itself couldn't be exercised against a real Core Audio failure — no misbehaving device available to trigger one — so its correctness rests on the logic matching the documented failure pattern exactly, not a live repro of the failure itself.

## 2026-07-19 — M27 "Insertion & capture bulletproofing" research: one real, confirmed gap; two measured, ruled-out worries

Research-first, per the roadmap's own instruction: "benchmark EchoNode's own text-insertion latency and start/end capture-edge trimming... measure before changing anything." Three separate questions, three separate methods — a code-reading + live system-API test for insertion targeting, a real-model spike for capture-edge trimming, and a direct timing measurement for latency.

### Confirmed and fixed: insertion can land in the wrong place if focus drifts during the async gap

Reading all three insertion call sites (`DictationCoordinator.endDictation`, `CommandModeCoordinator.endCommand`, and `CommandModeCoordinator.runTransform`/`runCasing` via `TransformRunner`) found the same shape in each: `bundleID` is deliberately read once, at the start of the async work (recording end, or the menu action itself), specifically to avoid drift if the user switches apps during transcription/AI polish/rewrite — a documented, correct decision (`DictationCoordinator.swift`'s own comment: "not re-read after transcription/polish complete, which can take long enough for the user to have switched apps by then"). But **the actual AX element insertion writes into was never part of that same "read once" discipline** — `InsertionService.insertViaAccessibility` called `FocusedAXElement.current()` fresh, at the moment of insertion, after the AI work had already completed. This is exactly the failure class VoiceInk users have an open feature request for ("pin paste target to the window/field focused at record-start... instead of always delivering to whatever has focus at paste time") and Handy documents as a real bug ("auto-paste can sometimes insert text into the wrong app if you switch windows before processing finishes").

**Verified the fix mechanism actually works before writing any code**, using a real GUI test (not a synthetic-audio spike, since this is a system API question): a throwaway Swift script (`AXIsProcessTrusted()` confirmed true for this shell) opened a real TextEdit document, clicked into its text view to get genuine keyboard focus (confirmed via a real keystroke landing in the document), captured the focused `AXUIElement` reference, then shelled out to `osascript -e 'tell application "Finder" to activate'` — a real, externally-verified focus switch (`NSWorkspace.shared.frontmostApplication?.bundleIdentifier` confirmed `com.apple.finder` afterward) — and only then attempted `AXUIElementSetAttributeValue` on the **original, now-stale-focus** element reference. It succeeded (error `0`), and the write was independently confirmed to have landed in TextEdit's real document text even though TextEdit was no longer frontmost. (A parallel attempt against a Safari WebKit text field was inconclusive in this sandboxed environment — not a contradicting result, just an unconfirmed one; native AppKit, the mechanism EchoNode's own AX strategy already depends on today, is the load-bearing case.)

**Implemented**: `FocusedAXElement.current()` is now captured once, at the same "read once" point as `bundleID`, in all three coordinators, and threaded through `InsertionService.insert(_:targeting:element:)` — the AX strategy targets this pinned reference instead of a fresh read. Separately, the clipboard-paste fallback (which has no equivalent fix available — a synthesized ⌘V has no way to target a specific element, it always lands wherever OS-level keyboard focus actually is) now checks whether the frontmost app has changed since capture time and skips the paste rather than risk delivering the transcript into an unrelated app; the text still reaches History either way, matching the existing insertion-failure precedent. `make generate build test lint` green, 297 tests (unchanged — `InsertionService` has no unit tests, same precedent as any class touching real system AX/clipboard/keyboard state; verified live instead). **Live-verified end to end against the real running app**: selected text in a real TextEdit document, triggered the menu bar's Casing → snake_case action (exercises the exact same `insertAndRecord`/pinned-`element` code path as a dictation or Transform, with no microphone needed), confirmed "user account name" → "user_account_name" landed correctly in TextEdit's actual document text.

### Measured and ruled out: batch-engine capture-edge trimming does not clip real speech

M26 found the *streaming* Nemotron path had zero protection against word loss at session boundaries. Does the *batch* path (Parakeet/Whisper/Instant, via `SpeechTrimming.trimmedSpeech` → Silero VAD → `SpeechClipper.speechSpan`) have the same exposure? Reading `SpeechClipper.speechSpan` first: it only clips to the VAD-detected span, deliberately preserving internal pauses. Reading FluidAudio's `VadManager.segmentSpeech` next: its `VadSegmentationConfig.default` already applies **100ms of `speechPadding`** around every detected segment — a built-in safety margin the streaming path never had.

Tested empirically anyway, since a padding *number* existing doesn't guarantee it's *enough* (M26's own sweep found some padding amounts made things worse, not better). A spike loaded the real, already-downloaded Silero VAD and Parakeet v3 models and ran EchoNode's actual `SpeechClipper.swift` (copied verbatim, not reimplemented) against `say`-generated audio in six utterances (English + Dutch) × two lead-in conditions (0ms — the worst case, speech starting instantly — and 350ms), comparing the VAD-trimmed transcript against the full-untrimmed transcript for the same audio. **12 of 12 cases matched exactly** (one harmless spelling-variant difference, "Hé" vs. "Hey" for the same interjection sound, unrelated to trimming). **No fix needed** — the existing 100ms padding already protects this path; this is a real, structural difference between the two engines' pipelines (streaming decodes chunk-by-chunk against a hard chunk boundary with no built-in margin; batch trimming has FluidAudio's own margin applied before Parakeet ever sees the audio), not an oversight repeated across both.

### Measured and ruled out: EchoNode's own insertion code has no meaningful latency to cut

The roadmap flagged Superwhisper's "300ms paste-latency" cut as a competitive signal worth benchmarking against. Measured EchoNode's actual insertion primitives directly, live, in the real TextEdit window used for the mechanism test above: `AXUIElementSetAttributeValue` (the AX strategy's entire insertion call) averaged **0.93ms** over 20 real calls (min 0.36ms, max 6.82ms); the `CGEvent` synthesis + post for the ⌘V paste keystroke (the paste strategy's entire insertion call, excluding the unrelated 400ms *post-hoc* clipboard-restore delay that runs after the paste has already visually landed) averaged **5.88ms** over 10 calls. **No fix needed** — there is no hidden latency in EchoNode's own insertion code to optimize; both mechanisms are already sub-10ms. Whatever Superwhisper's own 300ms reduction addressed, it isn't present here.

Sources: live system-API tests run directly against this machine (TextEdit, Finder, Safari, EchoNode.app itself — real AX/CGEvent calls, not simulated), plus the FluidAudio SDK checkout on disk (`VadManager+SpeechSegmentation.swift`, `VadTypes.swift`) for the `speechPadding` default. Prior research: `docs/RESEARCH.md`'s 2026-07-19 field-research entry (VoiceInk's insertion-focus feature request, Handy's wrong-app-paste bug, Superwhisper's paste-latency changelog line) is what scoped this milestone in the first place.

## 2026-07-19 — M26 "Live (Beta) fix & finish" research: the parked bug's real mechanism is chunk-boundary decode instability, not the language-hint assertion

The parked v1.2.0 Live (Beta) + Auto-detect bug (`docs/HANDOFF.md`'s "Next up") had a leading hypothesis, never confirmed: that `PolishPromptBuilder.languageHint` asserting a *detected* language to the AI-polish model as if it were certain was silently corrupting output when detection was wrong. The owner's own real-world usage since then found the reported symptom ("first word missing") hasn't occurred much in practice, and asked for scripted `say`-based verification before touching any code — the same discipline M20/M22/M23 established (real spike first, implementation only once the mechanism is confirmed).

### Method: the real production code path, fed synthetic audio, against the real downloaded model

A throwaway Swift Package Manager executable (not committed — `swift-tools-version: 6.0`, one dependency: `FluidAudio` pinned to the exact `0.15.5`/`19600a4` revision `Package.resolved` already locks) drove `StreamingNemotronMultilingualAsrManager` directly — the same class `NemotronStreamingEngine` wraps — via `loadModels(from:)` pointed at this machine's real, already-downloaded model directory (`~/Library/Application Support/EchoNode/Models/nemotron-multilingual/multilingual/1120ms`, populated by the owner's own prior real-mic use of the app), so no network download was needed and no synthetic/mocked model behavior was involved. `say -v <voice> --data-format=LEI16@16000` generated 16 kHz mono test utterances in English, Dutch, French, and German (`Samantha`, `Xander`, `Thomas`, `Anna`), fed through `process(samples:)` in ~85ms chunks matching `AudioCaptureService`'s real tap-buffer granularity after resample — exactly `NemotronStreamingEngine.beginSession` → `appendSamples` → `finishSession`'s real call sequence, `reset()` between every case.

### Finding 1: auto-detect very often returns no language tag at all — not a wrong guess, an absent one

Across 9 auto-detect trials (English/Dutch/French/German, short and longer sentences), `detectedLanguage()` returned a real tag in only 2 — both correct (`en-US`, `de-DE`). The other 7, including every Dutch case, returned `nil`. Reading `NemotronMultilingualTokenizer.decode` confirms why: `detectedLanguage` is the *first* language-tag token found anywhere in the accumulated token stream, and for short dictation-length utterances the model frequently never emits one at all.

This matters because `PolishPromptBuilder.languageHint(selected:detectedCode:)` already degrades gracefully when `detectedCode` is `nil` — it returns `nil`, and `instructions(...)` falls through to the pre-existing, always-hedged "silently identify what language..." branch, never the assertive "confirm" wording. **The dangerous case (a wrong language confidently asserted as fact) requires detection to both fire *and* be wrong — 0 of 9 trials here.** Small sample, but it meaningfully downgrades this from "the" mechanism to a real-but-apparently-rare contributor — consistent with the owner's own low-incidence report.

### Finding 2 (the real, reproducible mechanism): word loss at session boundaries, driven by how much silence precedes/follows real speech — and not simply "more padding is safer"

Feeding real speech starting at sample 0 of a session (no lead-in) reliably dropped the leading word: `en_normal.wav` ("Hey can you send the invoice to Marcus before Friday, thanks.") came back as "**Can you** send the invoice..." — "Hey" gone. A silence-lead-in sweep (0–400ms, 50ms steps) on three utterances found:

| lead-in | `en_normal` | `nl_normal` | `nl_short` |
| --- | --- | --- | --- |
| 0ms | drops "Hey" | drops "Hé", trailing "beda" truncated | trailing "mor" truncated |
| 50ms | clean | **drops ~80% of the sentence** | trailing "mor" truncated |
| 100ms | clean | clean | trailing "mo" truncated (worse) |
| 150ms | clean | **drops ~80% of the sentence** | trailing "mo" truncated |
| 200–300ms | clean | drops only "Hé"/"Hey" | clean |
| **350ms** | **clean** | **clean** | **clean** |
| 400ms | clean | clean | **new corruption**: "Stuur het" → "Stewart" |

This is not a monotonic "more silence is always safer" relationship — for `nl_normal`, 50ms and 150ms of lead-in each destroyed far more of the sentence than *no* padding at all, and for `nl_short`, 400ms introduced a corruption that 0ms didn't have. A separate trailing-silence sweep (holding lead-in at 0) found the same class of effect on the *end* of an utterance: `nl_short`'s truncated "mor"/"mo" only resolved cleanly at ≥300ms of trailing silence. Both symptoms — a dropped leading word and a truncated trailing word — match the originally reported bug class exactly, but the mechanism lives inside FluidAudio's chunked Nemotron decode itself (how real speech lands relative to the encoder's causal receptive field and the `finish()`-time zero-padding), not in anything EchoNode's own capture/wiring code does differently.

**350ms was the one value clean across all three test cases** — the empirical sweet spot, found the same way M20's VAD threshold was: by sweeping until the data converged, not by picking a round number. Given the non-monotonic evidence, this is documented as an evidence-backed mitigation for a defect whose root cause is upstream, not a proof that the defect is fully understood or eliminated for every utterance length/language.

### Why this plausibly explains the owner's own "hasn't occurred much" report

Real hold-to-talk usage has a natural human reaction-time gap between pressing the hotkey and actually starting to speak — informally in the same range as the sweep's effective safe zone. That gap most likely already protects most real dictations "by accident," which lines up with the low real-world incidence reported despite this being a cleanly reproducible defect in a controlled test. Priming every session with a fixed 350ms silence buffer (implemented this session — see `docs/HANDOFF.md`'s M26 entry) makes that protection unconditional instead of a side effect of how fast a given person starts talking after pressing the key.

### What shipped this session vs. what's still open

**Shipped**: `NemotronStreamingEngine.beginSession` now feeds 350ms of silence through `process(samples:)` immediately after `reset()`, before any real audio can arrive — well under one `chunkMs` (1120ms), so it adds no extra encode/decode chunk. Separately, `PolishPromptBuilder`'s language-hint wording was softened for a *detected* (not user-selected) language — instead of "silently confirm the input is in X," the model is told X is "most likely" correct based on detection "that is not always correct," and to defer to the actual words if they disagree. This is a defensive precision fix given Finding 1 downgraded (but didn't zero out) the original hypothesis, not a response to reproduced corruption — no test case here exercised the wrong-detected-language path, since detection was either absent or correct in every trial.

**Still open**: this is all synthetic TTS audio, not a real voice, accent, background noise, or actual hotkey-press timing — per `docs/HANDOFF.md`'s standing note, no session here has a real microphone. The 350ms constant is evidenced against three utterances in two languages, not exhaustively; the non-monotonic Dutch behavior between 0–300ms means a different utterance shape could plausibly still find a bad spot even with priming in place. Real beta-tester reports on Live (Beta) after this fix ships are the next real signal, per the standing "real user reports jump the queue" rule.

## 2026-07-19 — Post-v2.0.0 field research: the next roadmap arc's candidate list

Owner-requested deep research pass, two days after `v2.0.0`, to seed what comes after the M15–M25 arc — the same role the 2026-07-15 post-v1.1 pass played for that arc. Method note for honesty's sake: the automated multi-source sweep (5 search angles, 21 sources, 101 extracted claims) completed, but its per-claim adversarial verification phase failed on a session budget limit, so **most claims below carry direct quotes from their sources but were not independently re-verified**. Two load-bearing claims were spot-verified by hand afterwards: VoiceInk 2.0's release (confirmed against the GitHub releases page directly) and FluidAudio's language-hint API (confirmed against the SDK checkout on disk). Treat the rest as well-sourced leads, and re-verify any specific claim before building a milestone on it alone.

### The single biggest category shift: "fully local" is no longer a moat by itself

The 2026-07-15 research framed local-only as EchoNode's structural differentiator against a cloud-dependent market leader. That's now only half true — the local niche itself got crowded in 2026:

- **VoiceInk 2.0 shipped 2026-07-16** (verified against the primary source) — one day before EchoNode's own v2.0.0. A major redesign: "Modes" for per-workflow configurations, a conversational "VoiceInk Assistant," productivity insights/history analysis, and German + Simplified Chinese localization. Earlier 2026 releases already added Parakeet on-device real-time streaming (v1.73, April), experimental auto-learn vocabulary (v1.73), per-shortcut Toggle/Push-to-Talk/**Hybrid** activation modes (v1.72), and experimental Nemotron multilingual + Parakeet Unified models (v2.0-beta.2, June). Price reportedly up from $25 to ~$39.
- **Dictato** (dicta.to) — the closest new entrant in shape to EchoNode: four on-device engines (Apple SpeechAnalyzer, WhisperKit, Parakeet, **Qwen3-ASR**), an Apple Intelligence proofread layer, vocabulary boosting, an **"Auto" mode that routes to the best engine per situation**, marketed 80ms latency, no subscription. Its published 13k-sample benchmark (En/Fr/Es/De/It, no Dutch) found SpeechAnalyzer wins clean read-aloud speech in 4/5 languages, Parakeet wins disfluent natural speech in 3/5, and an Apple-Intelligence proofread pass roughly halves jargon WER (~20% → ~10%) — third-party support for EchoNode's own M23 findings and its AI-polish architecture.
- **MacParakeet** (GPL-3.0, free, ~489 stars, v0.7.3 released 2026-07-17) — same FluidAudio/Parakeet v3 stack as EchoNode, plus WhisperKit, locale-aware engine defaults, file/URL transcription (YouTube etc. via yt-dlp), meeting recording, and **published LibriSpeech WER + throughput benchmarks**.
- **Handy** (MIT, free, reportedly ~20k stars, cross-platform) — fully local push-to-talk, but **no AI cleanup at all**; reviewers' top criticisms are the raw output and a 2–5s post-speech delay. Its documented failure mode — auto-paste landing in the wrong app if the user switches windows before processing finishes — is a cautionary tale for our insertion layer.
- **Superwhisper** is encroaching from the other side: Parakeet Realtime offline transcription (v2.9.0, Jan 2026), a realtime streaming UI (v2.10.0, Feb), an experimental S1-Mini local model (v2.16.0, June) — while simultaneously moving upmarket (enterprise login, cloud BYOK models, coding-agent integrations for Claude Code/Codex, deep links for external automation in v2.16.3). One blog claims its lifetime price jumped $249 → $849 (unverified); a $8.49/mo subscription tier exists.
- Smaller entrants: **Sayline** (local Parakeet v3 + MLX Qwen cleanup — Show HN got almost no traction), **Weesper Neon Flow** (€99 lifetime, "100% offline" marketing).

**Implication:** local streaming, local vocabulary, multi-engine — all table stakes now. The differentiator that remains defensible is *quality of the whole loop* (capture → ASR → cleanup → insertion, nothing failing silently, honest docs) — which is also exactly where every competitor's users report pain (below).

### Category-wide pain points, from real bug trackers (the actionable half)

These are the complaints users file against the apps that share EchoNode's exact stack — each one is either a check-ourselves item or a differentiation opportunity:

1. **First/last words clipped at hotkey-capture boundaries** — VoiceInk has an open, maintainer-assigned issue (May 2026): intermittent empty or truncated transcripts, "always typically the last part which is missing, maybe sometimes the first," persisting across releases and engines (Parakeet v3 local *and* Deepgram cloud) — i.e. a capture-pipeline defect, not a model one. Superwhisper's v2.16.0 changelog fixed "words being dropped at transcription session start." This is the same *class* as EchoNode's own parked v1.2.0 Live (Beta) leading-words bug. The whole category struggles with edge trimming.
2. **Insertion reliability and focus drift** — a VoiceInk feature request asks for text to be delivered to the field that had focus at *record start*, not whatever has focus at paste time; Handy documents wrong-app paste as a real failure mode; VoiceInk can't paste into Parsec (remote-desktop apps capture keyboard directly) even with AppleScript paste + 2s clipboard delay; VoiceInk's changelog shows recurring paste-reliability fixes (AppleScript paste crashes v1.79, "reserved shortcuts issue & paste reliability" v1.78). Separately, VoiceInk hardcoded a trailing space on every paste with a dead "Add Space After Paste" toggle (since closed).
3. **Insertion latency is an active battleground** — Superwhisper v2.16.2 (July 6) headline: "time to paste latency reduced by 300ms." Willow markets ~200ms end-to-end; Dictato markets 80ms. Handy is criticized for 2–5s.
4. **Mute-audio restore failures** — VoiceInk's "Mute Audio While Recording" fails to restore system audio ~50% of the time with external USB DACs, with **at least eight prior issues** (#27, #59, #214, #277, #356, #442, #459, #539) on the same class; root causes identified by reporters: a mute-tracking flag reset even when unmute fails (cascading state corruption), and USB DAC drivers that zero volume instead of toggling discrete mute. Proposed robust path: the macOS 14+ `AVAudioVoiceProcessingOtherAudioDuckingConfiguration` ducking API instead of direct CoreAudio manipulation. EchoNode ships the same feature (M8) — audit it against both root causes.
5. **Whisper large-v3-turbo hallucinations** — a VoiceInk user reported fully fabricated output on English audio, AI enhancement off, *deterministically reproducible* via re-transcribe, on the same quantized large-v3-turbo family EchoNode ships. No mitigation exists in any competitor; candidates: VAD gating (EchoNode already trims), sanity checks (output length vs. audio duration), retry-with-fallback-engine.
6. **AI-cleanup failures swallowed silently** (VoiceInk: CLI-provider enhancement errors discarded with no UI or log) — EchoNode's M11 "nothing fails silently" is already ahead here; keep it that way.
7. **Settings lost on major-version upgrade** — VoiceInk 2.0 users reported custom modes lost on upgrade, filed the day before our own v2.0.0. EchoNode has never written a settings migration; before any schema change, this needs a test.
8. **Code-switched/multilingual speech** — mixed native-language + English technical speech transcribes poorly on local models (Turkish+English report against VoiceInk, open, unanswered); users request SenseVoice/Qwen-ASR as stronger multilingual alternatives — and the FluidAudio checkout on disk now ships a `SenseVoice` ASR module. Also: FluidAudio's Parakeet `transcribe` now accepts a `language:` hint for script-aware token filtering (the Feb-2026 issue asking for it is closed) — **EchoNode already passes it** (`ParakeetTranscriptionEngine.swift`), so we're current; auto-detect (nil hint) remains the weak path, which is exactly the parked Live (Beta) bug's territory.
9. **Engine-choice paralysis** — VoiceInk users asked for in-app per-engine speed/accuracy ratings; Dictato productized the answer as auto-routing. With four engines, EchoNode has the same UX question.

### Most-loved competitor features (praised in user-voiced sources, not marketing)

- **Aqua Voice's "standing instructions"** — persistent formatting rules applied to all dictation — plus natural speech-based *editing* of already-dictated text; a 9to5Mac hands-on measured 17 errors for Apple built-in dictation vs. 1 for Aqua on the same passage. Aqua remains cloud-only (no offline mode; transcripts may be stored server-side when Privacy Mode is off, reportedly the default) and its top user requests are offline support — the positioning validation is unchanged. Standing instructions are a small, honest, local-friendly idea: a free-text instruction appended to every AI-polish call, one field in Settings.
- **Automation hooks** — Superwhisper's deep links (start/stop recording from Shortcuts/Raycast) shipped July 10; VoiceInk has an open request for CLI transcription of audio files ("scriptable, agent-callable"). EchoNode has zero scriptable surface today.
- **Modes/custom workflows** (Superwhisper modes, VoiceInk 2.0 Modes) — already EchoNode's Transforms + per-app overrides + tones; no new gap, though the *bundling* (one named mode = engine + language + prompt + target) is a packaging idea worth watching.
- **Hybrid activation** (VoiceInk v1.72): per-shortcut choice of Toggle vs. Push-to-Talk vs. Hybrid (tap = toggle, hold = push-to-talk). EchoNode has global hold/toggle modes; Hybrid is a small ergonomic win users explicitly praise.

### macOS built-in (Tahoe) — the free-tier threat, quantified

Third-party writeups claim the native SpeechAnalyzer stack is ~55% faster than Whisper-class models and roughly half the battery draw (~8%/hr vs ~15%/hr on M1), but with minimal customization (no real custom vocabulary, snippets, or commands) and some advanced features still requiring connectivity. Consistent with M23's own findings; the customization gap *is* EchoNode's answer, and M22/M23 already built it.

### What this does NOT change

The scope guards hold. Meeting transcription/diarization stays out (MacParakeet now does it free, MacWhisper owns it commercially — it's still a different product). Cloud anything stays out. The one previously-deferred item this research *strengthens the case against* pursuing now: deep IDE integration — Superwhisper's coding-agent direction (Claude Code/Codex panels) is a different, heavier bet than Wispr's Variable Recognition, and there's still no signal EchoNode's users skew that way.

Sources: [VoiceInk releases](https://github.com/Beingpax/VoiceInk/releases) (verified directly), [VoiceInk issues](https://github.com/Beingpax/VoiceInk/issues) (#687 truncation, #635, #640, #617, #535 mute-restore class, #151, #130), [Superwhisper changelog](https://superwhisper.com/changelog), [Superwhisper release history](https://releasebot.io/updates/superwhisper), [FluidAudio #303](https://github.com/FluidInference/FluidAudio/issues/303) + the `FluidAudio` SPM checkout on disk (verified directly), [MacParakeet](https://github.com/moona3k/macparakeet), [Dictato engine comparison](https://dicta.to/blog/speech-to-text-engine-comparison-mac-2026/), [9to5Mac — Aqua Voice hands-on](https://9to5mac.com/2025/08/15/aqua-voice-shows-just-how-good-mac-dictation-could-be-if-apple-just-tried/), [Voibe — Aqua Voice review](https://www.getvoibe.com/resources/aqua-voice-review/), [Voibe — Handy review](https://www.getvoibe.com/resources/handy-review/), [Willow vs Superwhisper](https://willowvoice.com/blog/willow-vs-super-whisper-mac-dictation), [Weesper pricing comparison](https://weesperneonflow.ai/en/blog/2026-03-17-voice-dictation-pricing-comparison-lifetime-deals-2026/), [Weesper on macOS Tahoe native dictation](https://weesperneonflow.ai/en/blog/2025-10-27-voice-dictation-macos-tahoe-native-features-third-party-apps-2025/).

## 2026-07-17 — M25 Wispr Flow / category parity re-check

Part 2 of the M25 "v2.0 readiness" milestone (part 1 was the full-code review, `docs/REVIEW-2026-07-17.md`): a fresh live web check of Wispr Flow's own changelog and the wider category (Superwhisper, VoiceInk, MacWhisper), two days after the 2026-07-15 pre-1.0 parity check this extends. Full parity table and conclusion in `docs/REVIEW-2026-07-17.md` §7 — this entry is the underlying findings.

### Wispr Flow's own changes since 2026-07-15

Checked `wisprflow.ai/whats-new` and their Featurebase changelog directly, not just search snippets:

- **July 9, 2026**: a repositionable Flow Bar (left/right screen edges only), a Canadian English locale variant, and "accuracy improvements addressing aggressive Auto Cleanup settings" (i.e. a bug fix on their side, not a new capability). EchoNode's own recording pill (M11-era "Repositionable recording pill") already drags to *any* position, not just two edges — ahead here, not behind.
- **June 10, 2026**: "automatic microphone selection and clamshell-mode support" on desktop — the clamshell part doesn't apply to a menu-bar app with no dedicated open/closed-lid concept; the automatic-selection part sounds close to EchoNode's M15 "prefer built-in microphone," though Wispr's own description doesn't specify whether it's the same Bluetooth-avoidance behavior or something broader (e.g. following whatever the *system* just switched to).
- **June 4, 2026**: "transparency on recent reliability issues, infrastructure improvements and redundancy" — a direct acknowledgment of the outage pattern noted below, not a feature.
- Nothing found dated between 2026-07-09 and this check (2026-07-17) — no new desktop capability to react to.

### The one real capability gap, confirmed with real detail this time: Variable Recognition

The 2026-07-15 review already flagged "developer integrations (Cursor/VS Code file tagging, code-aware casing)" as a gap and scoped M24 as the deliberately light response. This pass looked at what Wispr's actual mechanism does, via their own help-center docs: **Variable Recognition reads live code context out of the user's IDE editor** (Cursor, Windsurf, VS Code — via an Accessibility-based "Screen Reader Mode" the user enables per-IDE) to bias transcription toward the function/class/variable names actually in the open file, for eight languages (JavaScript, TypeScript, Python, Java, Swift, C++, C, Rust, Go). Cursor/Windsurf additionally get voice-triggered file tagging in chat; VS Code doesn't.

This is a materially deeper integration than M24's shape — it reads the *editor's live buffer*, not just "which app is frontmost," and biases recognition per-symbol rather than reformatting after the fact. Confirms the roadmap's own framing was correct to call this out as intentionally out of scope for "light version first": building the EchoNode equivalent would mean AX-reading a specific IDE's editor content (a new, per-IDE research problem, not a generalization of anything already built) and feeding it into the ASR layer as a live vocabulary hint — closer in shape to M22's vocabulary boosting than to M24's category+casing approach. **Not a gap worth closing now** — EchoNode has no signal that its user base skews toward professional software engineers using Cursor/Windsurf specifically, which is the roadmap's own stated trigger for revisiting this.

### Wispr Flow's trust/reliability picture: unchanged in kind, one new data point

- **Trustpilot still 2.7/5** (unchanged since the 2026-07-15 entry) against a 4.8/5 iOS App Store rating — the same platform-rating divergence already documented.
- **New since the 2026-07-15 entry: a "Delve Audit Scandal."** In March 2026, an independent investigator alleged that Delve — the compliance-automation vendor that helped produce Wispr Flow's SOC 2 Type II certification — generated near-identical, seemingly pre-populated audit reports across hundreds of customers (99.8% boilerplate-identical across 494 reports, per the investigation). TechCrunch covered it; Delve was subsequently dropped from Y Combinator's community. Wispr Flow's response was to engage a new auditor (A-LIGN) and a new compliance platform (Drata), with a fresh SOC 2 report expected within weeks of the story breaking. This doesn't change any of EchoNode's own feature decisions — it's a data point reinforcing the existing "local-only, no compliance-audit-trust-chain to reason about at all" positioning, not something to build toward.
- **A quantified outage figure, not present in the 2026-07-15 entry**: an independent uptime monitor recorded 75+ outages for Wispr Flow since December 2025 (about six months), Dictation itself the most-affected component — consistent with, and more concrete than, the "reliability degrading after trial conversion" complaint pattern already documented.

### Competitor landscape (Superwhisper, VoiceInk, MacWhisper): no material change

A fresh check found the same three-way split already documented in the 2026-07-15 entry, confirmed rather than revised: Superwhisper's custom-modes-plus-file-transcription-plus-meeting-recording breadth, VoiceInk's price/simplicity position ($25 one-time vs. Superwhisper's $249.99 lifetime), and MacWhisper's file-transcription-studio focus (batch import, speaker labels, subtitle export) as a different product category entirely. Nothing here changes any EchoNode roadmap decision.

Sources: [wisprflow.ai/whats-new](https://wisprflow.ai/whats-new), [Wispr Flow Featurebase changelog](https://wisprflow.featurebase.app/changelog), [Wispr Flow Variable Recognition docs](https://docs.wisprflow.ai/articles/8554805225-variable-recognition), [Wispr Flow IDE docs](https://docs.wisprflow.ai/articles/6434410694-use-flow-with-cursor-vs-code-and-other-ides), [Trustpilot — Wispr Flow](https://www.trustpilot.com/review/wisprflow.ai), [Voibe — Is Wispr Flow Safe? (Delve audit scandal)](https://www.getvoibe.com/resources/is-wispr-flow-safe/), [Voibe — Is Wispr Flow Reliable?](https://www.getvoibe.com/resources/is-wispr-flow-reliable/), [Voibe — Superwhisper vs VoiceInk](https://www.getvoibe.com/resources/superwhisper-vs-voiceink/), [Voibe — MacWhisper vs Superwhisper](https://www.getvoibe.com/resources/macwhisper-vs-superwhisper/).

## 2026-07-17 — M23 "Apple SpeechAnalyzer as a third engine" research: the roadmap named the wrong class, and "zero download" is conditional

The roadmap's framing was "built into macOS 26, zero download... a fallback while models download." Both halves turned out to need real correction — found by reading the actual macOS 26 SDK's `Speech.swiftinterface` directly (this machine runs macOS 26.5.2, Xcode's SDK has the real API) and then running real, throwaway Swift scripts against it (`swift <file>.swift`, no Xcode project needed) rather than trusting web-sourced summaries — one of which turned out to be wrong (see below). Same discipline M22 established: verify against the installed API, not documentation or public chatter.

### There are two transcriber classes, and the one everyone talks about is the wrong one for this app

Apple's new `Speech` framework exposes an actor, `SpeechAnalyzer`, that orchestrates one or more `SpeechModule`s. There are two ASR modules, not one:

- **`SpeechTranscriber`** — the class every public source (Apple's own WWDC talk, Argmax's benchmark blog, third-party guides) discusses. Empirically, on this machine: **30 supported locales, no Dutch at all** (`AssetInventory.status(forModules: [SpeechTranscriber(locale: "nl_NL", ...)])` returns `.unsupported`, and `nl_NL`/`nl_BE` are simply absent from `SpeechTranscriber.supportedLocales`). A web search had claimed Dutch was in `SpeechTranscriber`'s locale list — **that claim was wrong**, caught only because this was verified empirically on real hardware instead of trusted from a search result. Community/marketing material (Argmax's benchmark) also describes it as tuned for "simpler, more structured recognition tasks."
- **`DictationTranscriber`** — a separate, less-discussed class with its own presets (`.phrase`, `.shortDictation`, `.longDictation`, `.progressiveShortDictation`, …) and content hints (`.shortForm`, `.farField`, `.atypicalSpeech`) that read like they were built for exactly this app's use case. Empirically: **54 supported locales, including both `nl_NL` and `nl_BE`**. One published guide (unverified beyond this one source, so treated as a lead not a fact) describes it as adding "punctuation and understand[ing] more conversational structure — ideal for composing messages, emails, or taking long-form notes," vs. `SpeechTranscriber`'s "minimal formatting."

**Bottom line: `DictationTranscriber`, not `SpeechTranscriber`, is the class to build M23 against.** The more prominently-discussed class is the wrong one for a Dutch-first dictation app — it doesn't support Dutch at all, and by external description is tuned for a different task than what EchoNode does.

### "Zero download" is real for this machine's exact language pair, but not a universal guarantee

Empirically, `DictationTranscriber.installedLocales` on this machine already returns `["en_US", "nl_NL"]` — genuinely zero download for the two languages this app cares about most, almost certainly because this Mac's system language history (Dutch, with English also used) already caused macOS's own dictation feature to provision both. But `AssetInventory.Status` has a real three-state progression, confirmed by testing a locale that *isn't* pre-provisioned here (`de_DE`): `.unsupported` (not available at all — `SpeechTranscriber` + Dutch) → **`.supported`** (available, not yet downloaded — `DictationTranscriber` + German on this machine; `AssetInventory.assetInstallationRequest(supporting:)` returned a real `AssetInstallationRequest` with a `Progress` object, meaning a real `downloadAndInstall()` call would be needed) → **`.installed`** (ready now — `DictationTranscriber` + English/Dutch on this machine). **A fresh install, a different system language history, or a user picking a locale beyond English/Dutch will hit the `.supported`-but-not-`.installed` case and need a real download UI** — the roadmap's "zero download" can't be assumed as an app-wide guarantee, only verified per-locale at runtime via `AssetInventory.status(forModules:)`, with a real (if likely fast, OS-managed) download path for whichever locale genuinely isn't provisioned yet.

### Fully on-device, confirmed via Apple's own public statements

No `onDevice`/`server`/`network`-related symbols anywhere in the new `Speech` module's interface at all (unlike the legacy `SFSpeechRecognizer`, which has `requiresOnDeviceRecognition`/`supportsOnDeviceRecognition` flags implying a server path exists by default) — and Apple's own WWDC 2025 messaging is explicit that the new framework "runs entirely on-device... does not require network calls," part of the same on-device-AI push as Foundation Models. Satisfies this app's hard "nothing ever leaves your Mac" rule with no caveats found.

### Integration shape: closer to Nemotron streaming than to Parakeet/Whisper batch

- **Audio format**: `DictationTranscriber.availableCompatibleAudioFormats` returned 8 kHz or 16 kHz mono **Int16** on this machine — EchoNode's capture pipeline is already 16 kHz mono **Float32** (`AudioTapProcessor.targetSampleRate`), so sample rate matches; a Float32→Int16 conversion is needed at the boundary, a small, well-understood step, not a blocker.
- **Input**: `SpeechAnalyzer` consumes either an `AsyncSequence<AnalyzerInput>` (each wrapping an `AVAudioPCMBuffer`) or an `AVAudioFile` directly — no plain `[Float]` convenience the way FluidAudio/WhisperKit both offer. A batch-style one-shot call (matching `TranscriptionEngine.transcribe(_:language:)`'s shape) would mean wrapping the full sample array into one `AVAudioPCMBuffer`/`AnalyzerInput`, feeding it, then calling `finalizeAndFinishThroughEndOfInput()` and collecting results — buildable, but not a single library call the way `AsrManager.transcribe(...)` is.
- **Output**: results arrive as a streaming `AsyncSequence<Result>` with progressive/volatile updates (`ReportingOption.volatileResults`/`.fastResults`, `SpeechModuleResult.isFinal`), and `Result.text` is an `AttributedString` (not `String`) carrying confidence/timing natively via `SpeechAttributes` — richer than FluidAudio's `TokenTiming` but needs conversion down to `Transcript.text: String` either way. Architecturally this is the same streaming shape `NemotronStreamingEngine`/`StreamingDictationController` already handle, not the plain batch shape Parakeet/Whisper use — a real live-pill "Live (Apple)" option would fit naturally; a plain batch engine would need to wait for `finalizeAndFinishThroughEndOfInput()` and use only the final result, discarding the volatile ones.

### Accuracy and a real cross-reference to M22

Apple's own claim: "2× faster than Whisper Large V3 Turbo." Argmax's (WhisperKit's own maintainer, so not a neutral source, but a working system built by people with real incentive to benchmark accurately) third-party benchmark: 14.0% error rate on conversational speech vs. WhisperKit base's 15.2% and small's 12.8% — competitive with WhisperKit's smaller/faster tiers, not clearly ahead of its more accurate ones. The same Argmax piece specifically flags weaker keyword/vocabulary accuracy vs. their own product — a real, if vendor-interested, data point given M22 just shipped a whole subsystem for exactly that problem. Separately, real API surface exists for the same *kind* of thing Apple's own way: `AnalysisContext.contextualStrings` (a `[ContextualStringsTag: [String]]` hint) and a deeper `SFCustomLanguageModelData` (phrase counts, custom pronunciations) — not evaluated further for M23 itself (out of scope: M23 is "add the engine," not "add vocabulary boosting to it"), but worth remembering as a future option specific to this engine if it's ever added, rather than assuming M22's CTC pipeline is the only way to get there.

### A real transcription attempt: excellent quality, both languages, and a real integration gotcha found

Went one step further than type-signature verification — generated real audio via `say` (the same synthetic-audio technique M20's pass 1 used, valid for a first structural/quality check even though it can't test genuine acoustic phenomena like whispering) and fed it through a real, throwaway `DictationTranscriber` + `SpeechAnalyzer(inputAudioFile:...)` pipeline, no Xcode project needed (`swift <file>.swift` against the real macOS 26.5.2 system):

- **English**: spoken "Hello, this is a short test recording for the speech analyzer feature." → transcribed "Hello, this is a short test recording for the **speed** analyzer feature" — one real error (speech→speed, acoustically similar), otherwise correct including punctuation.
- **Dutch**: spoken "Hallo, dit is een korte test opname voor de spraak analyse functie." → transcribed "Hallo, dit is een korte **testopname** voor de **spraakanalyse** functie" — correctly joined into proper Dutch compound words (more grammatically correct than the spaced-out input), no errors at all.

Both are genuinely strong results for a from-scratch spike with no tuning. **Real integration gotcha found in the process**: neither language ever produced a result with `isFinal == true` in this configuration (`.shortDictation` preset, file-based input) — code that only accumulates `isFinal` results (the naive first attempt here) silently gets an empty final string despite correct partial results streaming the whole time. The fix was to treat the *last* streamed result as the practical final text once the results sequence naturally ends (`finishAfterFile: true` on the `SpeechAnalyzer` initializer drains and terminates the stream on its own) — and, per `SpeechModuleResult`'s progressive-result design, each streamed update is very likely the *current whole best-guess text*, not a delta to append (the same "replace, don't concatenate" semantics `StreamingDictationController` already handles for Nemotron's live partial callback) — a real implementation must not blindly `+=` incoming text the way the first version of this spike did.

### Still open, not yet verified

- **Not tested against a genuinely difficult sample** — clean, synthesized, moderate-length single sentences only; no long-form dictation, no real human voice/accent/background noise, no edge cases (numbers, code-like text, self-corrections) the way this app's real usage will actually look.
- **No permission/authorization API found** anywhere in the new module (unlike legacy `SFSpeechRecognizer.requestAuthorization`) — unclear whether using `SpeechAnalyzer`/`DictationTranscriber` needs a new Info.plist usage-description key or entitlement, or reuses Microphone access only. Needs checking against a real Xcode project build, not just a standalone `swift` script (which has no Info.plist/entitlements at all, so wouldn't surface a missing-permission failure the way the real app would).

## 2026-07-17 — M22 research, part 2: coverage across all three engines, not just Parakeet batch

The owner pushed back on the first pass's framing with a real, correct point: the Live (Beta) Nemotron streaming engine is the one expected to become the default after beta testing finishes, so it's the most important target, not a nice-to-have — and asked whether coverage across all current engines is achievable at all. It is, but via two genuinely different mechanisms depending on the engine family, not one.

### Nemotron streaming: the FluidAudio CTC pipeline from part 1 applies here too — as a post-hoc pass, not a live one

FluidAudio's own docs (part 1) say vocabulary rescoring in *their* streaming mode has real limitations (no cross-chunk detection, reduced accuracy) and recommend "post-processing the streaming transcript with vocabulary boosting on the complete audio" instead. That recommendation turns out to fit EchoNode's own architecture almost exactly:

- **`StreamingNemotronMultilingualAsrManager` already exposes `finishWithTokenTimings() -> (text: String, timings: [TokenTiming])`** — the *exact* `TokenTiming` type `VocabularyRescorer.ctcTokenRescore(...)` needs, once a session ends. Checked directly in the vendored source (`ASR/Parakeet/Streaming/Nemotron/StreamingNemotronMultilingualAsrManager.swift`).
- **EchoNode's own `AudioTapProcessor` already accumulates the complete raw audio for every dictation, streaming or not** — `AudioCaptureService.stop()` always calls `processor.drain()` and returns the full `[Float]` sample array regardless of which engine transcribed it. The "complete audio" a post-hoc CTC rescoring pass needs is already flowing through the code, not something new to capture.
- **`DictationCoordinator`'s two outcome paths already converge on one call**: `transcribeOutcome` (Parakeet/Whisper batch) and `streamingOutcome` (Nemotron) both end by calling `enhancer.enhanceAndPolish(transcript, resolution:, duration:, engine:)` — the same function, for every engine. This is the one natural point where a new vocabulary-rescoring stage could run uniformly, right before the existing deterministic cleanup pipeline, using whatever engine actually produced the transcript. (`streamingOutcome` doesn't currently receive the raw sample array as a parameter the way `transcribeOutcome` does — a small, mechanical signature addition, not a structural change.)

**Bottom line**: the CTC rescoring subsystem identified in part 1 (second CTC model, keyword spotter, rescorer) would need to be built *once* and would then cover **both** Parakeet batch and Nemotron streaming — not as a live streaming feature (which FluidAudio itself advises against), but as one more post-processing stage after the dictation ends and before cleanup/polish, which is architecturally exactly where EchoNode's own pipeline already does its other post-hoc text work.

### Whisper: a completely different, much cheaper native mechanism already exists

WhisperKit (vendored as `argmax-oss-swift`, not FluidAudio — a separate library entirely) has its own long-standing vocabulary-hinting feature that has nothing to do with CTC rescoring: `DecodingOptions.promptTokens: [Int]?`, real decode-time conditioning — the token IDs are prepended to the decoder's context before it starts generating, nudging the model's own attention toward continuing in that vocabulary (confirmed in `TextDecoder.swift`: `options.promptTokens` gets trimmed to the model's max prompt length and injected directly into the decode loop). This is architecturally closer to what the roadmap's original "biasing recognition itself" framing described than the FluidAudio CTC approach is.

- **No new model download** — reuses the already-downloaded Whisper large-v3-turbo model.
- **No new subsystem** — `WhisperKitTranscriptionEngine.transcribe(_:language:)` already constructs a `DecodingOptions` value at the exact call site; adding `promptTokens` is one more property on an object already being built there.
- **Tokenization is already available** — `WhisperKit.tokenizer: WhisperTokenizer?` is a public property once the model is loaded, so vocabulary text can be encoded with `pipe.tokenizer?.encode(text:)` directly, no separate tokenizer model needed (unlike the FluidAudio path's separate `CtcTokenizer`).
- **Softer guarantee, worth being honest about**: this is a hint to the decoder, not a hard biasing/rescoring mechanism with a numeric matching score — it nudges probability, doesn't guarantee the term appears. Same "probabilistic, not guaranteed" caveat this codebase already applies to on-device instruction-following elsewhere (`PolishPromptBuilder`'s doc comments).

### Revised picture

| Engine | Mechanism | New model download | New subsystem | Where it runs |
|---|---|---|---|---|
| Parakeet (default, batch) | FluidAudio CTC rescoring (Approach 2, part 1) | ~97.5 MB CTC encoder | Yes — keyword spotter + rescorer, hand-assembled | Post-hoc, after transcription |
| Nemotron (Live Beta streaming) | **Same** FluidAudio CTC rescoring, run post-hoc | Same ~97.5 MB (shared with Parakeet's) | **Shared with Parakeet's** — same code, different caller | Post-hoc, after `streamingController.finish()`, not live |
| Whisper | WhisperKit's native `promptTokens` | None | Minimal — a few lines in the existing `transcribe()` call | Decode-time, inside the existing call |

Coverage across all three is genuinely achievable, and the two FluidAudio-based engines (Parakeet + Nemotron, the one the owner expects to matter most) share a single implementation rather than needing separate work — the earlier "only helps the default batch engine" framing undersold this. The vocabulary-term-source design fork from part 1 (dedicated new list vs. reusing the Personal Dictionary) is unaffected by this and still needs an owner decision before implementation.

## 2026-07-17 — M22 "ASR-level custom vocabulary" research: feasible on v3, but a real subsystem, not a flag flip

The roadmap flagged one open question up front: FluidAudio's custom-vocabulary support was flagged for a different Parakeet variant (`tdtCtc110m`) than the v3 model this app ships (ADR 0002) — feasibility on v3 was unconfirmed. Read FluidAudio's vendored source directly (pinned `v0.15.5`, `project.yml`) rather than relying on its README, since a beta feature's docs can drift from what's actually wired up in a specific pinned version — which turned out to matter here.

### Feasibility on v3: yes, and via the *stable* path, not the beta one

FluidAudio's own `Documentation/ASR/CustomVocabulary.md` documents two architectures:

- **Approach 1 (standalone CTC head, Beta)**: reuses a hybrid model's built-in CTC projection. **Only works with `tdtCtc110m`** — the exact limitation the roadmap flagged. Not usable for this app's shipped model.
- **Approach 2 (separate CTC encoder, Stable)**: loads an independent ~97.5 MB Parakeet CTC 110M encoder alongside the existing TDT model, runs it over the same audio in parallel, and uses its output to rescore the TDT transcript. **Works with any TDT model, including Parakeet TDT 0.6B v2/v3** — confirmed compatible with what this app already ships. Rated "Stable," not "Beta," in FluidAudio's own docs — the compatible path is the more mature one, a pleasant surprise relative to the roadmap's "beta" framing.

So the roadmap's literal question has a clear answer: **yes, feasible on v3**, at a real cost (below).

### What it actually is: acoustic rescoring, not decode-time biasing

The roadmap's framing (via the Aqua Voice comparison) was "biasing recognition itself would get it right the first time." That's not quite what Approach 2 does. It's a **three-pass post-hoc rescoring algorithm** (`VocabularyRescorer`, implementing arXiv:2406.07096's "CTC-based Word Spotter"): the TDT decoder transcribes normally and completely unaffected; separately, the auxiliary CTC encoder produces per-frame log-probabilities; a dynamic-programming keyword spotter scores how well each vocabulary term's tokens match those log-probs at each point in time; wherever a vocabulary term's acoustic evidence beats the TDT transcript's own words (by both string similarity and CTC score), the word(s) get replaced.

The meaningful difference from EchoNode's existing dictionary (`DictionaryStore`/`PhraseReplacer`, plain text find-and-replace) isn't "biasing vs. not" — it's that this uses **acoustic evidence aligned to the audio itself**, not just a known wrong-text pattern. The existing dictionary requires already knowing what the wrong output looks like ("Jimmy" → "Jamie"); CTC rescoring can catch a *different* mangling of the same spoken word each time, as long as it's phonetically close, without enumerating every wrong variant by hand. That's a real capability the dictionary structurally can't offer — but it comes from a second model doing real acoustic work, not a lightweight text pass.

### The real cost: not a flag, a subsystem EchoNode would have to build

This is the finding that changes M22's shape versus how the roadmap described it. There is **no single convenience call** on `AsrManager` (the class `ParakeetTranscriptionEngine` already uses) that takes a `customVocabulary:` parameter — `AsrManager.swift`'s actual `transcribe(...)` overloads (checked all four) have no such parameter in the pinned `v0.15.5`. The library's own "Usage Example" in `CustomVocabulary.md` (`asrManager.transcribe(audioSamples, customVocabulary: vocabulary)`) does not match the installed API — it appears to describe an unreleased/aspirational surface, not what's actually callable today. **Always verify a beta library feature against the vendored source, not just its docs — confirmed by this doc/code mismatch, not assumed.**

The real integration, reverse-engineered from FluidAudioCLI's own working `TranscribeCommand.swift` (the only place in the vendored package that actually exercises Approach 2 end-to-end), is manual, multi-step, and would need to be assembled inside EchoNode itself:

1. Transcribe normally via the existing `AsrManager.transcribe(url, decoderState:, language:)` call (already exactly what `ParakeetTranscriptionEngine` does) — unchanged, still needs its `ASRResult.tokenTimings`.
2. Separately download and load a **second model**: Parakeet CTC 110M (`CtcModelVariant.ctc110m`, ~97.5 MB) — a new model-management surface (download, storage, removal) alongside the existing Parakeet/Whisper ones `ModelManager` already handles.
3. Run `CtcKeywordSpotter.spotKeywordsWithLogProbs(audioSamples:customVocabulary:minScore:)` — a second, separate inference pass over the same raw audio.
4. Feed both results into `VocabularyRescorer.ctcTokenRescore(transcript:tokenTimings:logProbs:...)` to produce the corrected text, tuning `minSimilarity`/`cbw`/the opt-in short-term-over-fire guards along the way (the doc documents real precision/recall tuning data per vocabulary size — the same "conservative bar" discipline M12/M21 already established for cue-word lists would need to apply here too, since a wrong replacement silently corrupts real dictated text, same failure class as a bad filler-word strip).

Peak memory for the two-encoder configuration is ~130 MB (FluidAudio's own measurement), vs. ~66 MB for the TDT encoder alone — not prohibitive, but not free either.

### Scope is also narrower than "custom vocabulary" might suggest

- **Batch/file-based transcription only.** FluidAudio's own docs are explicit: streaming mode has "limitations" (cross-chunk keyword detection isn't supported, multi-word compounds are limited, rescoring accuracy is "reduced") and recommend file-based transcription for accuracy. EchoNode's default engine (`ParakeetTranscriptionEngine`, used for plain dictation and Command Mode) is exactly the batch case this is built for — good fit. The "Live (Beta)" streaming engine (`NemotronStreamingEngine`/`StreamingNemotronMultilingualAsrManager`) is an entirely separate FluidAudio manager class this custom-vocabulary system isn't wired into at all (confirmed: `CustomVocabularyContext` only appears under `ASR/Parakeet/SlidingWindow/`, never referenced anywhere near the Nemotron streaming code) — this would not extend to streaming even if desired.
- **Parakeet only, not Whisper.** `WhisperKitTranscriptionEngine` is a completely different library (WhisperKit, not FluidAudio) with no relationship to this feature at all.

### Open design question for the owner, not yet decided

Given a new model download + a hand-assembled rescoring pipeline is the real cost (not a flag), there's a real fork worth deciding before writing any code: **where do the vocabulary terms come from?** Two options, both structurally straightforward once the pipeline above exists:

1. **A new, dedicated Settings surface** — the user explicitly maintains a list of names/terms to boost, separate from anything else.
2. **Reuse the existing Personal Dictionary** (`DictionaryStore`/`DictionaryEntry`, `phrase`/`correction` pairs already used for post-hoc text replacement) as the source of vocabulary terms — e.g. treating each entry's `correction` as the canonical term and `phrase` as a learned alias. This avoids asking the owner to fill out a second, overlapping list, but the two features model different things (Dictionary is exact-text find/replace; vocabulary terms are canonical-term-plus-free-form-aliases matched acoustically) and a 1:1 mapping between them may not always make sense (e.g. a Dictionary entry correcting grammar or expanding an abbreviation has no acoustic "term" to speak of).

Not resolved yet — flagged for the owner rather than guessed, the same way M17–M21's own design forks were settled before implementation began.

## 2026-07-16 — M20 "Whisper mode" research: VAD is the whole problem, and lowering its threshold is the whole fix

The roadmap flagged this as needing real investigation before any implementation: "how Parakeet/Whisper accuracy degrades on low-energy input, whether an input-gain boost or a VAD sensitivity profile is enough, or whether this needs a dedicated toggle." Answered in two passes — the first with synthetic audio, ruled out the wrong hypothesis; the second with a real recording the owner provided, found the actual answer.

### Pass 1 (synthetic): amplitude alone is not the bottleneck

Built a throwaway test harness (temporary `EchoNodeTests` file, deleted after use — not committed) exercising the real pipeline: a `say`-generated sentence, converted to 16 kHz mono PCM, then copied at five gain levels (100%, 30%, 10%, 4%, 1.5% — the quietest peaking at 0.009/RMS 0.0014, roughly -57 dBFS peak) and run through the actual `SileroVoiceActivityDetector` (default 0.85 probability threshold, unchanged) and `ParakeetTranscriptionEngine` already installed on this machine.

**Result: no degradation at any level.** VAD detected 100% of every clip as speech, and Parakeet transcribed all five essentially perfectly. A synthetic gain-boost recovery test (re-amplifying the quietest clips 10–50×) changed nothing, because there was nothing broken to recover. **This ruled out "just add a gain boost" as the fix** — both the VAD model and Parakeet handle a clean-but-quiet signal just fine, presumably because both operate on relative spectral features that are largely amplitude-invariant once the signal is well above quantization noise.

This pass also surfaced why the synthetic test couldn't be trusted as the final answer: `say` cannot produce whispered speech, only quieter *normal* speech. Genuine whispering is acoustically different — no vocal fold vibration (no pitch/F0 at all), a breathier excitation source, shifted formants, a flatter spectral envelope — a real, literature-documented mismatch against what ASR models are usually trained on. Asked the owner for a real whispered recording rather than guess further (see `docs/HANDOFF.md`'s "Next up" for that exchange); they recorded one and shared it.

### Pass 2 (real recording): confirms the bottleneck is VAD specifically, not the ASR model

The owner's recording (`~/Desktop/jamie_whisper.m4a`, ~7s, whispered in a silent room, 1 meter from the MacBook mic, real RMS ≈ -56.8 dBFS — coincidentally almost the exact loudness of pass 1's quietest synthetic clip) gave a clean, decisive result:

- **`SileroVoiceActivityDetector` at the app's actual default threshold (0.85) detects zero speech** — `speechRanges` returns an empty array, meaning `SpeechTrimming.trimmedSpeech` would return `nil` and the whole recording would be treated as silence. **This is the entire bug.** It is specifically a VAD problem, not a "the ASR model can't handle whispers" problem — confirmed by feeding the raw (untrimmed) recording directly to `ParakeetTranscriptionEngine`, which transcribed it correctly: *"Hallo, ik ben aan het fluisteren. Kan je mij horen? Dankjewel!"* (Parakeet handles real whisper acoustics with no help at all — no gain boost needed here either: boosting 20× actually clipped and lost the first word).
- **Raw per-chunk VAD probabilities**, read directly off `VadManager.process(_:)` (bypassing the app's higher-level wrapper): `max 0.795, avg 0.316`, fluctuating between roughly 0.04 and 0.80 across 28 chunks. So Silero's model *does* respond to real whisper acoustics — just not strongly enough to cross the 0.85 bar tuned for normal speech.
- **A threshold sweep against the real recording**, constructing `VadManager(config: VadConfig(defaultThreshold:))` at several values and running the app's own segmentation + Parakeet transcription on the result:

  | Threshold | Segments found | Transcript |
  | --- | --- | --- |
  | 0.85 (current default) | 0 | *(nothing — silence)* |
  | 0.6 / 0.5 | 2, fragmented | "Aan het fluisteren. Kan je mij horen? Dankjewel." (missing "Hallo, ik ben") |
  | 0.4 | 2, fragmented | "Ik ben aan het fluisteren. Kan je mij horen? Dankjewel." (missing "Hallo,") |
  | **0.3** | **1, whole utterance** | **"Hallo, ik ben aan het fluisteren. Kan je mij horen? Dankjewel!" — exact, complete** |
  | 0.2 | 1, whole utterance | Same exact result as 0.3 |

**Bottom line, definitive**: lowering `VadConfig.defaultThreshold` from 0.85 to somewhere in the 0.2–0.3 range fixes whispered-speech recognition completely, end to end, for this real sample — no gain boost, no ASR-model change, no new dependency. The fix is real and small. The open design question isn't *whether* to lower the threshold — it's *when*: a threshold that permissive, left on globally, would very likely pick up more false positives during normal dictation (room tone, HVAC hum, keyboard clicks) that the current conservative 0.85 default is deliberately guarding against. This is exactly why the roadmap's own third question ("whether this needs a dedicated toggle") is the right framing — **recommend a dedicated, explicit "Whisper mode" the user turns on for a quiet/shared-space session, not a change to the global default.**

One real implementation detail for whoever builds this: `VadManager`'s threshold is fixed at construction time (`VadConfig`, passed to `init`), not adjustable per call — `segmentSpeech(_:config:)`'s `config:` parameter is a *different* type (`VadSegmentationConfig`, padding/duration behavior) and reads the threshold from `self.config` set at init. A toggleable "Whisper mode" needs either a second `VadManager` instance constructed with the lower threshold (the Silero model itself is tiny, ~2 MB, so this is cheap to hold in memory) or reconstructing the one instance when the setting flips — not a config value that can be swapped in on an existing manager.

**One honest limitation of this research, worth flagging before implementation**: 0.3 was tuned and verified against exactly one real recording, one speaker, one room, one microphone distance. It worked perfectly here, but hasn't been cross-validated against a second voice/environment — the same class of "not yet verified against a second real-world case" caveat this codebase already applies elsewhere (e.g. M15's microphone-device switching). Treat 0.3 as a well-evidenced starting point, not a universally-proven constant.

## 2026-07-15 — v1.2 streaming-transcription research, part 3: Nemotron Multilingual empirical Dutch test

Owner approved the one-time download to test the option part 2 flagged as most promising. Result: **decisive, positive.**

- **The doc/code drift is resolved**: `downloadAndPreloadShared` really does pull from HuggingFace (`FluidInference/Nemotron-3.5-ASR-Streaming-Multilingual-0.6b-CoreML`) — `NemotronMultilingual.md`'s "local-path-only" is simply stale.
- **Dutch streaming quality, real audio, real-time-paced feed, 1120ms chunks**: partial text arrives every ~1.2s (first partial at 2.4s into an 11.8s clip), and — the headline finding — **zero duplication, zero seam artifacts**, unlike the sliding-window spike's repeated sentences and broken words. The final transcript matches the spoken script almost exactly; the one clear error was "Hello" instead of "Hallo" on the first word (rest of the ~40-word sentence transcribed cleanly, including a compound sentence structure the sliding-window run mangled).
- **`detectedLanguage()` correctly returned `"nl-NL"`** — this is a second win beyond streaming itself: it's a real fix for the long-standing "Parakeet gives AI polish no language signal" limitation (`docs/HANDOFF.md`'s v0.9.1 section), independent of whether streaming ships. Confirmed across three configurations, all clean: Dutch with an explicit `nl-NL` hint, English with an explicit `en-US` hint (transcript matched the spoken script almost exactly, correctly detected `en-US`), and **Dutch with no hint at all (`"auto"`)** — same clean transcript, still correctly detected `nl-NL`. Auto-detect is not a degraded mode here, unlike Parakeet's.
- **One reproducible quirk, not disqualifying**: all three runs opened with "Hello" instead of the actually-spoken "Hallo" (Dutch) — the *first word only*; every following word across all three runs was clean. Consistent across explicit-hint and auto-detect Dutch runs, so it's not a fluke or a hint-application bug. Likely explanation: the cache-aware decoder starts from zero state, and the language-conditioning `prompt_id` signal needs the first chunk's audio to fully bias the decode — the first token pays that cost. Worth re-testing with real human speech (not `say`-synthesized) before treating this as settled, since "Hallo"/"Hello" are also acoustically closer than most Dutch/English word pairs.
- **Load time: 45s cold (one-time download+compile), 0.27s warm** — same class as Parakeet's own warm-load speed, confirmed by re-running immediately after.
- **Disk cost: 642 MB** for the Dutch-routing "multilingual" ship, stored in FluidAudio's own cache (`~/Library/Application Support/FluidAudio/Models/`), separate from EchoNode's `Models/` directory — matters for "Remove Download" scope if this ships (would need its own entry, not reuse Parakeet's).
- **Engineering note for whoever implements this**: getting the spike itself to build required disabling Swift 6 strict-concurrency checking for the throwaway tool (`swiftLanguageMode(.v5)`) — a provably-single-reference `AVAudioPCMBuffer` crossing a plain `async func` boundary before an actor call gets rejected by the region-based sending checker even though it's safe (works fine inline in `main.swift`'s literal top-level code, not inside a named function). EchoNode's own real implementation will hit this too, since `AudioCaptureService`'s tap callback would need to hand buffers to a streaming consumer across exactly this kind of boundary — worth planning around from the start rather than discovering it mid-implementation.

**Recommendation for the v1.2 design decision**: ship it. Nemotron Multilingual (1120ms tier) is both a better streaming engine and a language-detection upgrade in one. Remaining implementation-scope work (not further research): `AudioCaptureService` needs a live-consumer path (today the tap only accumulates, `stop()` returns everything at once), a HUD live-text line, and a decision on the English-only Nemotron ship vs. always using the multilingual ship (multilingual already covers our two verified UI languages plus everything else — likely the simpler, single-code-path choice despite `latinPrefixes` routing English to a different, smaller ship).

## 2026-07-15 — v1.2 streaming-transcription research: SDK survey + empirical spike

First half of the v1.2 research phase (the owner-chosen focus). Surveyed every streaming option in the two SDKs we already ship, then ran an empirical spike on the owner's M4 — real audio (macOS `say`-generated English and Dutch, 16 kHz), real-time-paced feeding, against the Parakeet TDT v3 model already on disk. Spike source: `scratchpad/streaming-spike` (session-scoped; reproduce by pointing a small SPM executable at `SlidingWindowAsrManager` the same way).

### The options

1. **`SlidingWindowAsrManager` (FluidAudio)** — pseudo-streaming with our *existing* TDT v3 model: overlapping 15s-max windows, `confirmed`/`volatile` transcript split, `AsyncStream` updates, even hooks for vocabulary rescoring at confirmation time. Zero new downloads, all 25 languages.
2. **True streaming, cache-aware models (FluidAudio)** — separate model families with native streaming encoders: Parakeet EOU 120M (160–1280 ms chunks), Nemotron 0.6B English (560–2240 ms), **Nemotron 3.5 Multilingual 0.6B** (560/1120/2240/4480 ms; `latin` ship = en/es/fr/it/pt/de, `multilingual` full-vocab ship covers the rest **including — per the code comment — 100+ languages; Dutch routes there**), and Parakeet Unified 0.6B (English-only, "streamed output matches offline quality"). The multilingual FLEURS benchmarks in the package docs are strong: avg WER 8.3% at 2240 ms, RTFx 66–73× on an M2, beating NVIDIA's own published numbers; punctuation thins at the 560 ms tier on long sessions (upstream issue #687). One doc/code drift to verify: `NemotronMultilingual.md` says "local-path-only, convert it yourself," but the newer code in the same checkout has a real HuggingFace repo (`FluidInference/Nemotron-3.5-ASR-Streaming-Multilingual-0.6b-CoreML`) with `downloadAndPreloadShared` — the download path needs one live test.
3. **`AudioStreamTranscriber` (WhisperKit)** — streaming with confirmed/unconfirmed text for the Whisper engine; re-transcribes a growing buffer, so compute grows with utterance length. Viable later for the Whisper path; not the primary design.

### Spike findings (the part reading docs could never give)

- **`SlidingWindowAsrManager` is not dictation-ready as shipped.** Three independent problems, all reproduced:
  1. **The `hypothesisChunkSeconds` config knob is dead** — grep the processing loop: the only gate is `chunkSeconds + rightContextSeconds` of accumulated audio (13 s on the default/`.streaming` presets). An 11.8 s utterance — longer than most dictations — produced **zero live updates**; everything arrived after the audio ended.
  2. **Tuning the window down (3 s chunk + 1 s right) gets real liveness — first text at 4.3 s, updates every ~3 s — but the end-of-stream flush duplicates text.** Both languages' final transcripts contained whole sentences twice (the flush re-decodes a window whose left context overlaps already-emitted text and the dedup doesn't catch it). A seam artifact also appeared in the very first default-config run ("vensters" → "vent.sters" across a window boundary).
  3. **The first Dutch run stalled ~70 s before its first update** — consistent with one-time Core ML/ANE re-specialization for the non-default window shape (the following English run in a fresh process was fast, and re-runs were fast). Not fully root-caused; flagged as a real first-use-latency risk for any non-15 s window shape.
- **Conclusion:** using the sliding-window path would mean building our own merge/dedup layer on top of known-buggy seams — at which point the purpose-built cache-aware streaming models (option 2) are the better-engineered route despite requiring a new model download.

### Where this leaves the v1.2 decision (per the roadmap's allowed outcomes)

- **"Ship it" now points at Nemotron 3.5 Multilingual** (1120 or 2240 ms tier — punctuation caveat rules out 560 ms for dictation), *pending one empirical test*: download the `multilingual` ship (~0.5–1 GB, one-time) and verify (a) the HuggingFace download path works as coded, (b) Dutch quality/latency on the owner's M4, (c) the detected-language tag — which would incidentally solve the long-documented "Parakeet gives AI polish no language signal" limitation.
- **"Descope to chunked-but-not-live"** remains a clean fallback: keep transcribe-on-release UX but process long recordings in windows (fixes the unbounded-buffer/long-dictation concern without any UI change).
- **"Document why not"** would only trigger if the Nemotron Dutch test disappoints.

Architectural note for whichever path wins: streaming means `AudioCaptureService` feeding buffers to a consumer during capture (today the tap only accumulates and `stop()` returns everything at once), a live-text line in the HUD (volatile styled as tentative), and the existing cleanup pipeline unchanged — it still runs once, on the final text, at release.

## 2026-07-15 — Post-v1.1 field research: user complaints and the competitor landscape

Owner-requested research pass to drive the v1.x roadmap: what are Wispr Flow users actually complaining about, and what do the other apps in this space do that EchoNode doesn't? Findings, ordered by how much they changed the roadmap:

### The universal hardware complaint: Bluetooth/AirPods microphone degradation

When AirPods (or any Bluetooth headset) act as the input device, macOS drops them into HFP call mode — bandwidth falls from ~256 kbps to ~64 kbps — and transcription accuracy collapses. This shows up in Apple's own support forums, Wispr Flow's help center, and every comparison review; the standard mitigation competitors ship is a **"prefer built-in microphone" option and/or an explicit input-device picker**. EchoNode records from the system-default input with no control at all — to an AirPods user this reads as "EchoNode suddenly got inaccurate," with no hint why. → New roadmap item (microphone control), highest value-per-effort finding of this pass.

### Wispr Flow's trust collapse (the leader's documented weaknesses)

- **Screenshot scandal:** Wispr Flow was found to capture screenshots of the active window every few seconds and transmit them to cloud servers for "context awareness"; a Reddit user who posted about it was banned, the CTO publicly apologized, and AI-training data use became opt-in only after the backlash.
- **Trustpilot 2.7/5** vs. curated 4.5+ elsewhere — organic daily-driver reviews diverge sharply from launch-window praise. Recurring themes: reliability degrading right after the trial converts to paid, mid-sentence freezes/dropped connections (fully cloud-dependent — audio goes to AWS via OpenAI/Anthropic subprocessors), and **AI cleanup over-editing** — "improving" what the user said instead of transcribing it.
- **Implication for EchoNode:** the local-only architecture, deterministic-cleanup-first design, and raw-transcript-in-history are aimed exactly at the leader's documented failure modes. No feature response needed — the response is *not diluting this*, ever.

### Competitor differentiators (what they have that EchoNode doesn't)

| App | Model | Differentiators relevant to us |
| --- | --- | --- |
| Superwhisper | $249 lifetime | **Custom modes** (speech model + AI prompt + context sources per mode — the category's most-praised power feature; validates our Transforms item); file/YouTube transcription; meeting recording with diarization |
| VoiceInk | $25–49 one-time, GPL open source, 4,700+ stars | **Power Mode: per-app *and per-browser-URL* automatic settings** (we do per-app only); closest philosophical neighbor (local, on-device by default) |
| MacWhisper | €59 lifetime | A *transcription studio*: drag-in audio/video files, batch folders, watch folders, system-audio meeting recording with auto-detect, SRT/DOCX export. Different product category — but shows file transcription is a cheap adjacency (we already ship the same engines) |
| Aqua Voice | subscription | **Real-time text as you speak** (validates our streaming item); proprietary model tuned for technical jargon; ~800-entry custom dictionary that biases *recognition itself*, not post-processing |
| Willow Voice | subscription | "Style memory" (learns your tone per app over time — requires observing user edits; rejected for us as creepy-adjacent); AI note-to-message mode (Transforms-shaped) |

### Roadmap consequences (owner-decided, 2026-07-15)

- **New items:** microphone control (input picker + prefer-built-in-mic), file transcription (lite — single file, no studio ambitions), per-URL browser overrides (AX research first), ASR-level custom vocabulary (FluidAudio has beta custom-vocab support — could bias recognition with the user's dictionary, not just fix afterwards).
- **v1.2 focus: streaming transcription, research phase first** — live text while speaking, per the owner's explicit choice over the alternatives offered (Transforms-first, or small-fixes-first).
- **Explicitly rejected:** meeting transcription/diarization (a different product; MacWhisper/Granola own it), style memory (see above), anything cloud.

Sources: [Voibe — Wispr Flow review](https://www.getvoibe.com/resources/wispr-flow-review/), [Voibe — Is Wispr Flow safe?](https://www.getvoibe.com/resources/is-wispr-flow-safe/), [eesel — Wispr Flow deep dive](https://www.eesel.ai/blog/wispr-flow-review), [Spokenly — Wispr Flow vs Superwhisper vs MacWhisper](https://spokenly.app/blog/wispr-flow-vs-superwhisper-vs-macwhisper), [Superwhisper — custom modes docs](https://superwhisper.com/docs/modes/custom), [VoiceInk on GitHub](https://github.com/beingpax/VoiceInk), [tryvoiceink.com](https://tryvoiceink.com/), [MacWhisper](https://www.macwhisper.com/), [Voibe — VoiceInk review](https://www.getvoibe.com/resources/voiceink-review/), [Voibe — Aqua Voice vs Wispr Flow](https://www.getvoibe.com/resources/aqua-voice-vs-wispr-flow/), [Voibe — Willow Voice review](https://www.getvoibe.com/resources/willow-voice-review/), [Wispr Flow help — AirPods audio issues](https://docs.wisprflow.ai/articles/8533503284-knwon-audio-playback-airpod-issues-ios-macos), [Apple Communities — dictation accuracy with AirPods](https://discussions.apple.com/thread/253891373).

## 2026-07-15 — Wispr Flow feature re-check for the final pre-1.0 review

A fresh pass over Wispr Flow's advertised features and changelog for the [final pre-1.0 parity check](REVIEW-2026-07-15-FINAL.md). What's new or clarified since the 2026-07-11 entry below:

- **Scratchpad** shipped in beta (June 2026) — floating notepad with cross-device sync. EchoNode already has the local equivalent (M8).
- **Transforms** (beta, June 2026) — AI text rewriting with *saved custom prompts*; the notable capability EchoNode's Command Mode doesn't cover yet (it requires speaking the instruction each time).
- **Insights dashboard** (April 2026) — usage stats, communication profiles, team leaderboards; cloud-backed.
- **Auto Cleanup** levels confirmed as four (None/Light/Medium/High, April 2026) — EchoNode's Off/Light/Standard/Aggressive matches one-to-one; styles confirmed as Formal/Casual/Very Casual/Excited — EchoNode matches exactly.
- **Mouse Flow** (March 2026) — bind extra mouse buttons to dictation.
- **Dictation length** extended to 20 minutes (March 2026) — i.e., Wispr caps recordings; EchoNode has no cap but also no unbounded-buffer protection, which is the more honest thing to fix.
- **Repositionable Flow Bar** (July 2026) — drag the pill to the left/right edges.
- **Platforms**: Mac, Windows, iOS, Android as of April 2026; native integrations for Cursor/Windsurf/VS Code; team/enterprise features (shared dictionaries/snippets, IT admin seats).
- Marketing claims as of July 2026: 99.9% uptime, latency down 30% since the start of the year — a reminder that Wispr is a *cloud* product; EchoNode's zero-network story remains the structural differentiator.

Parity conclusion and the resulting post-1.0 items live in [`REVIEW-2026-07-15-FINAL.md`](REVIEW-2026-07-15-FINAL.md) §4 and [`ROADMAP.md`](ROADMAP.md) "Post-1.0 roadmap."

Sources: [wisprflow.ai/features](https://wisprflow.ai/features), [wisprflow.ai/whats-new](https://wisprflow.ai/whats-new).

## 2026-07-11 — Initial research: Wispr Flow parity, ASR landscape, on-device AI, CI

### Wispr Flow feature set (the parity target)

Wispr Flow is the benchmark for what "great dictation UX" means. Feature inventory as of mid-2026:

- **System-wide dictation** — hold Fn and speak into any text field of any app.
- **Real-time auto-edits** — removes filler words, resolves self-corrections ("no wait, I mean…"), adds punctuation, formats lists.
- **Auto Cleanup with 4 intensity levels** — replaced the older "Smart Formatting" toggle; users pick how aggressively output is rewritten.
- **Personal dictionary** — manual entries plus auto-learning of corrected spellings.
- **Voice snippets** — a spoken cue expands into full formatted text.
- **Tone/personalization per app category** — Personal / Work / Email / Other, with styles Formal / Casual / Very Casual / Excited.
- **Command Mode** — highlight text and speak an instruction ("make this more concise"); with no selection, generates inline.
- **"Press enter" spoken command** — stripped from output, sends an Enter keystroke instead.
- **Scratchpad** — floating note window (Option+S).
- **Context-aware dictation** — reads surrounding text in the field to continue sentences naturally.
- **100+ languages**, plus a searchable history of dictations.

Sources: [wisprflow.ai/features](https://wisprflow.ai/features), [What is Flow](https://docs.wisprflow.ai/articles/2772472373-what-is-flow), [How to use Command Mode](https://docs.wisprflow.ai/articles/4816967992-how-to-use-command-mode), [What's new](https://wisprflow.ai/whats-new).

### ASR landscape (mid-2026)

**NVIDIA Parakeet TDT 0.6B v3** — chosen as EchoNode's default engine:

- 25 European languages including Dutch.
- Average WER 6.32% on the Open ASR leaderboard vs 7.44% for Whisper large-v3 — better accuracy from a 0.6B model.
- RTFx ~3333x vs ~146x for Whisper large-v3 — over 20x faster.
- ~634 MB CoreML model; ~66 MB RAM when running on the Apple Neural Engine.
- Transducer (TDT) architecture: no autoregressive decoder loops, hence no hallucination spirals on silence/noise — a classic Whisper failure mode for dictation.
- Swift integration exists: [FluidAudio](https://github.com/FluidInference/FluidAudio) SPM package (also provides Silero VAD).

**Whisper large-v3-turbo via WhisperKit (Argmax)** — the multilingual option: 99+ languages, ~2.2% English WER with real-time streaming (ICML 2025 results).

Also evaluated / worth tracking:

- **Qwen3-ASR** via speech-swift — 0.6B/1.7B MLX models that beat Whisper large-v3 on LibriSpeech; future candidate.
- **Apple SpeechAnalyzer** — built into macOS 26, zero download; possible zero-setup fallback engine.
- **whisper.cpp** (Metal) — proven in VoiceInk, but WhisperKit is the more Swift-native route.

Sources: [whispernotes.app — Parakeet v3 default Mac model](https://whispernotes.app/blog/parakeet-v3-default-mac-model), [macparakeet.com — Whisper to Parakeet on the Neural Engine](https://macparakeet.com/blog/whisper-to-parakeet-neural-engine/), [whispererapp.com — Whisper vs Parakeet vs Apple Speech](https://whispererapp.com/blog/whisper-vs-parakeet-vs-apple-speech), [ivan.digital — beating Whisper large-v3 with a 600M model](https://blog.ivan.digital/we-beat-whisper-large-v3-with-a-600m-model-running-entirely-on-your-mac-20e6ce191174), [spokenly.app — Parakeet vs Whisper](https://spokenly.app/blog/parakeet-vs-whisper).

### AI enhancement: Apple Foundation Models

The [Foundation Models framework](https://developer.apple.com/videos/play/wwdc2025/286/) (macOS 26+) gives a native Swift API to the on-device ~3B Apple Intelligence model:

- Requires Apple Silicon and Apple Intelligence enabled in System Settings; availability must be checked via `SystemLanguageModel.default.availability`.
- Supports guided generation (`@Generable` structured output) and tool calling.
- Zero download, system-managed memory — ideal for a 16 GB machine already running an ASR model.
- Because availability is not guaranteed (Apple Intelligence off, unsupported region/language), EchoNode always keeps a deterministic rule-based cleanup pipeline as the fallback path.

Sources: [WWDC25 session 286](https://developer.apple.com/videos/play/wwdc2025/286/), Apple FoundationModels documentation.

### Comparable open-source apps (stack validation)

- [VoiceInk](https://github.com/beingpax/VoiceInk) — Swift, GPL-3.0, whisper.cpp + FluidAudio Parakeet; closest existing analog and proof the FluidAudio route works in production.
- Handy — Rust, MIT, cross-platform.
- Hex, FluidVoice, OpenWhispr — further macOS dictation apps, various stacks.

The pattern across all of them: menu-bar app + hold-to-talk + local Whisper/Parakeet + paste-style insertion. Nobody has shipped deep Foundation-Models-based enhancement yet — that is EchoNode's differentiation.

### CI economics

- GitHub-hosted `macos-26` arm64 runners are GA (since Feb 2026); default Xcode is 26.5, with 26.6 RC available at `/Applications/Xcode_26.6.app`.
- **Private-repo macOS minutes bill at 10x** — the free plan's 2000 min/month is effectively ~200 macOS minutes.
- Consequences baked into the workflow: single build shared between app and tests, SPM caching, concurrency cancellation, batched pushes (push once per work phase), and never downloading models in CI.
