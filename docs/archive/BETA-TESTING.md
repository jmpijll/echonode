# EchoNode beta testing guide — retired

> **Retired 2026-07-23 (M45, owner's decision).** This guide was written for a beta-tester feedback loop that never materialized — no tester report ever arrived. Its sections cover most releases through `v2.8.1` but are missing seven in the middle (`v2.3.0`–`v2.7.1`, M32/M34–M38.1). Rather than backfill it speculatively, it's retired: the per-milestone update obligation is gone, and the content below is kept as-is for the day real testers exist. If that day comes, revive it by backfilling the gap from `CHANGELOG.md` and re-adding the update obligation to `docs/HANDOFF.md`. The bug-report template below and the GitHub "Beta feedback" issue form both still work and still route correctly if anyone does report something.

A guide to features shipped since `v1.0.0`, with step-by-step instructions for trying each one and a template for reporting anything that goes wrong.

**Last updated:** 2026-07-23 (retirement banner only); feature sections cover `v1.1.0`–`v2.8.1` minus the seven-release gap noted above.

## Before you start

1. Get the latest build from the [Releases page](https://github.com/jmpijll/echonode/releases) — download the `.dmg`, open it, drag EchoNode to Applications.
2. Launch it. First launch walks you through granting Microphone and Accessibility access — both are required for dictation to work at all.
3. Check which version you're running: menu bar icon → About EchoNode. If it's older than the version you meant to test, redownload from the Releases page above.
4. Nothing you do while testing ever leaves your Mac — see the [Privacy section](../../README.md#privacy) if you want the details. That also means none of this testing sends us anything automatically; **the only way we find out what happened is if you tell us**, using the report format below.

## How to report something you find

Whenever something breaks, looks wrong, or just seems off — even something small — please report it. Two ways to do that:

- **If you have access to this GitHub repo**: open a [new issue](https://github.com/jmpijll/echonode/issues/new/choose) and pick "Beta feedback" — it walks you through the same fields as the template below.
- **If you don't** (or you'd rather not use GitHub): copy the template below into an email/message to the person who gave you this build, filled in.

```
Feature being tested: (e.g. "Mouse button push-to-talk", "Live (Beta) transcription", "General dictation")
What happened:
Steps to reproduce (as exact as you can manage):
What you expected instead:
Severity: (pick one) Crash or lost work / Doesn't work at all / Works but wrong or confusing / Minor annoyance / Just a suggestion
macOS version and Mac chip: (menu  → About This Mac)
Language in use: (English / Dutch / Auto-detect / other)
Anything else worth knowing:
```

Don't worry about over-reporting — a report that turns out to be "working as intended" costs us a minute to read; a real bug that never gets reported can sit for months. If in doubt, report it.

---

## Since `v1.3.0` (M15) — Capture control & reliability

### Microphone control

**Where:** Settings → General → Microphone

**How to test:**
1. Open the "Input device" picker — it should list "System Default" plus every microphone macOS currently sees (built-in, any connected USB/Bluetooth mic, etc.).
2. Pick a specific device, then dictate something (Fn key, hold, speak, release). Confirm it transcribes normally.
3. Switch back to "System Default."
4. If you have a Bluetooth headset or AirPods: connect them so macOS makes them the default input, then turn on "Prefer built-in microphone." Dictate again — audio should come from your Mac's built-in mic, not the Bluetooth device, even though Bluetooth is technically the system default.

**Expected:** the device you pick is the one that actually captures your voice — a wrong pick should be obviously audible as "it didn't hear me" or a much quieter/distorted transcription than usual.

**Known limitations:** none documented yet — this is a new feature and hasn't had real multi-device testing beyond a single machine. If device switching doesn't seem to take effect, that's exactly the kind of thing to report.

### Mouse button push-to-talk

**Where:** Settings → Dictation → "Use a spare mouse button"

**How to test:**
1. Turn the toggle on. If your mouse has extra buttons (side/back buttons on most multi-button mice), try each button-number option in the "Button" picker until you find the one that matches a real button on your mouse — macOS numbers them starting at 3 (0/1/2 are left/right/middle, which are never eligible here).
2. Hold that button down, speak, release — same hold-to-talk behavior as the Fn key.
3. Confirm left-click, right-click, and middle-click are completely unaffected everywhere else on your Mac.

**Expected:** the chosen button starts/stops dictation exactly like Fn does, and nothing else about your mouse's normal behavior changes.

**Known limitations:** if your mouse only has 2 buttons (no extra side buttons), there's nothing to bind — this feature needs a multi-button mouse.

### Mid-dictation crash recovery

This one is about testing a crash on purpose — safe to do, but read this first: it only affects the one dictation you deliberately interrupt below, nothing else on your Mac.

**How to test:**
1. Start a dictation (hold Fn, or your shortcut) and say a full sentence or two — keep holding/recording.
2. While it's still actively recording, force-quit EchoNode: open Activity Monitor, find EchoNode, click the stop icon → Force Quit (or `killall EchoNode` in Terminal if you're comfortable with that).
3. Relaunch EchoNode normally.
4. Check the menu bar status line shortly after launch — it should show a message that an interrupted dictation was recovered, and the text you said should now be in Settings → History.

**Expected:** what you said before force-quitting shows up in History after relaunching, even though the app never got to finish that dictation normally. It won't be typed into any app automatically — recovered dictations only ever land in History, on purpose.

**Known limitations:** if you force-quit *before* you'd actually started speaking (i.e. total silence recorded), there's nothing to recover — that's expected, not a bug.

---

## Since `v1.4.0` (M16) — Transforms

**Where:** Settings → Transforms (new tab), plus a "Transforms" submenu in the menu bar.

**How to test:**
1. Open Settings → Transforms. Give it a name (e.g. "Summarize") and an instruction (e.g. "Summarize this in one sentence"), then click "Add Transform."
2. Select some text in any app, then open the menu bar → Transforms → click your saved preset.
3. Confirm the selected text gets rewritten in place according to your instruction.
4. Try clicking a Transform with **nothing selected** — it should tell you to select something first, not silently do nothing or generate new text from scratch.
5. Try adding a few different presets (e.g. "Make it a bullet list," "Translate to English") and confirm they all show up in the menu bar submenu, in the order you added them.
6. Delete a preset from the Settings tab and confirm it disappears from the menu bar submenu too.

**Expected:** the rewrite happens quickly (a few seconds), replacing exactly the text you selected, in the same tone/language it was already in unless your instruction says otherwise.

**Known limitations:** like Command Mode, this needs Apple Intelligence to be available on your Mac — if it isn't, you'll get a clear status message instead of a rewrite. Per-app "Command Mode disabled" overrides (Settings → Per-App Settings) also apply here.

---

## Since `v1.5.0` (M17) — File transcription, lite

**Where:** menu bar → "Transcribe Audio File…"

**How to test:**
1. Click it and pick an existing audio file (a voice memo, a recording, anything in mp3/wav/m4a/aac or another common format).
2. Wait for it to finish (the menu bar shows "Transcribing file…" while it works).
3. Check the same folder as the source file — a new `.txt` file with the same name should appear next to it.
4. Paste (Cmd+V) somewhere — the transcript should also be on your clipboard.
5. Check Settings → History — the transcription should show up there too, with the correct duration and engine.
6. Try it again on a file where a `.txt` of the same name already exists — it should create `filename (1).txt` instead of overwriting the existing one.
7. Try it while a dictation or Command Mode session is active — it should tell you EchoNode is busy, not silently fail or run at the same time.

**Expected:** an accurate, plainly-formatted transcript (not a stylistic AI rewrite) using whichever transcription engine and language you currently have set as default in Settings → Transcription/Dictation.

**Known limitations:** this is deliberately "lite" — one file at a time, plain text out. No batch/folder processing, no subtitle export, no speaker separation, and no drag-and-drop (EchoNode has no Dock icon to drag onto) — it's menu-triggered only. Very long audio (think hours, not minutes) isn't the target use case and may be slow or memory-heavy.

---

## `v1.5.1` — Dutch localization quality pass

Not a new feature — if your Mac's system language is Dutch, about 20 strings across Settings, onboarding, and status messages were reworded because they read as stiff, literal translations rather than natural Dutch (e.g. a "Cancel" button that used the wrong verb form, an "Annuleer" instead of "Annuleren").

**How to test:** if you run EchoNode with Dutch as your system language, look through Settings (all tabs), the onboarding flow, and the menu bar status messages, and flag anything that still reads as translated-from-English rather than something a Dutch app would actually say. Feature = "Dutch translation" in your report.

---

## Since `v1.6.0` (M18) — Local Insights

**Where:** Settings → Insights (new tab)

**How to test:**
1. Dictate a few things (or transcribe an audio file) into different apps, then open Settings → Insights.
2. Check "Words dictated" and "Dictation time" look roughly right for what you've actually said.
3. Check "Time saved vs. typing" — this is an estimate (assumes 40 words/minute typing speed), not a measurement of your own typing.
4. Check the "By App" list — each app you've dictated into should show up with a plausible word count and duration, sorted by time spent.
5. If you've only ever used Command Mode or Transforms (no plain dictation or file transcription), the tab should show an empty state rather than a broken/zeroed view.

**Expected:** numbers that plausibly match your real usage; nothing here is sent anywhere — it's computed from the History data already on your Mac.

**Known limitations:** Command Mode instructions and Transforms don't count toward these stats — neither currently records a real audio duration, so including them would either undercount (using 0) or require guessing. If a lot of your usage is Command Mode/Transforms, expect the numbers here to look lower than your actual total usage.

---

## Since `v1.7.0` (M19) — Per-URL browser overrides

**Where:** Settings → Per-App Settings, under Safari or a Chromium-based browser (Chrome, Brave, Edge, Vivaldi, Opera, Arc) — Firefox isn't supported (see Known limitations).

**How to test:**
1. Add an override for your browser (or open an existing one) in Per-App Settings.
2. Navigate the browser to a site you want a rule for, come back to EchoNode's Settings, and click "Detect Current URL" — it should fill in that site automatically instead of you having to type it.
3. Click "Add" to save the rule, then expand it and try each control (disable dictation for that site, or a specific cleanup level/transcription engine/language) — leaving a control on "Inherit" means it follows whatever the browser's own override says.
4. Confirm the rule actually applies: e.g. disable dictation for a specific site, dictate while that site is open (should be blocked), then dictate on a different site in the same browser (should work normally).
5. The first time you use "Detect Current URL" (or dictate with a site rule set up) for a given browser, macOS will show a one-time permission prompt ("EchoNode wants to control [Browser]") — this needs to be allowed for site rules to work at all for that browser.

**Expected:** a site-specific rule wins over that browser's own override, which in turn wins over the global default; a rule for `google.com` also applies to `mail.google.com` and any other subdomain, but not the other way around.

**Known limitations:** only Safari and Chromium-based browsers are supported — Firefox does not let other apps read its current tab this way, and there's no workaround planned. Detecting the current URL/dictating with a site rule adds a small delay (under a quarter second in testing) only while one of these browsers is the active app — everywhere else, nothing changes.

---

## Since `v1.8.0` (M20) — Whisper mode

**Where:** Settings → Dictation → "Recognize whispered speech"

**How to test:**
1. Turn the toggle on.
2. Dictate something at a genuinely whispered/very quiet volume — not just "a bit quieter than usual," an actual whisper with no vocal cord vibration.
3. Turn the toggle back off and try whispering the same thing again — with real whispered speech, this should now capture nothing (silence) rather than a transcript.
4. Turn it back on and dictate normally (regular speaking volume) to confirm normal dictation still works fine with the toggle on.

**Expected:** with the toggle on, a real whisper is detected and transcribed; with it off, a real whisper is very likely to register as silence — that gap between on/off is the entire point of this feature, so it's worth actually confirming it on your own machine and voice, since only one real recording was tested during development.

**Known limitations:** this is deliberately off by default and meant to be turned on only when you actually need it — the underlying change is a much more permissive voice-detection threshold, which is more likely to mistake background noise (talking nearby, HVAC hum, music) for speech. If you notice more false starts (the pill showing text you didn't say) with this on, that's the expected trade-off, not a bug — turn it off when you don't need it. Also: this was tuned against one real whispered recording (one voice, one room, one microphone distance) — if it doesn't work well for your voice/environment, that's genuinely useful to report, since the threshold may need adjusting for a wider range of real-world cases.

---

## Since `v1.9.0` (M21) — German, French, and Spanish dictation cleanup

**Where:** Settings → Dictation → Language (or the menu bar's quick language switch) — select German, French, or Spanish instead of English/Dutch/Auto-detect.

**This is the one that most needs your help**, because it's the first cleanup-pipeline feature shipped without a native speaker checking it first — see the note below.

**How to test:**
1. Set your dictation language to German, French, or Spanish (or leave it on Auto-detect and speak one of the three — auto-detect should pick it up).
2. Dictate a sentence with a natural filler word in it (e.g. German "äh"/"ähm", French "euh"/"hum", Spanish "eh"/"em") and confirm it gets cleanly stripped, the same way "um"/"uh" already get stripped from English.
3. Dictate a self-correction ("no wait, I mean…" in that language — e.g. German "nein warte, ich meine…", French "non, attends, je veux dire…", Spanish "no, espera, quiero decir…") and confirm only the corrected part survives.
4. Dictate a short spoken list using that language's ordinal words (e.g. German "erstens… zweitens… drittens…", French "premièrement… deuxièmement…", Spanish "primero… segundo…") and confirm it reformats into a numbered list.
5. Say "press enter" in that language (German "drücke enter"/"drücke die Eingabetaste", French "appuie sur entrée", Spanish "presiona intro"/"presiona enter") and confirm a line break happens instead of the phrase itself being typed.

**Expected:** each of the four behaviors above should work the same way it already does for English/Dutch — but this is the part we genuinely don't know yet.

**Known limitation, please report on this specifically:** the German/French/Spanish word lists were built without a native speaker checking them (none was available when this shipped) — they're deliberately conservative and based on general language knowledge, not verified real usage the way English and Dutch were. Two failure modes are both worth reporting: **a real filler/correction/list/enter phrase that didn't get caught** (the list is too narrow), or **an ordinary word that got wrongly stripped or misread as a command** (the list is too aggressive — this is the more serious one, since it can silently corrupt real text). If you're a native or fluent speaker of any of these three, this feature would especially benefit from your eyes.

---

## Since `v1.10.0` (M22) — ASR-level custom vocabulary

**Where:** Settings → Vocabulary (new tab, "Abc" icon)

**How to test:**
1. Add a term you know your dictation often gets wrong — a name, a product, a piece of jargon (e.g. "NVIDIA", or your own name if EchoNode tends to mishear it). Optionally add common mishearings as aliases (comma-separated) — e.g. term "NVIDIA", aliases "in video, envidia".
2. Turn on "Enable vocabulary boosting". If you're using Parakeet (the default engine) or Live (Beta), this downloads a one-time ~97.5 MB auxiliary model — watch for "Downloading…" then "Ready" in the tab itself.
3. Dictate a sentence containing the term, in whichever engine you're using. Compare the result with the toggle on vs. off (turn it off, dictate the same sentence again) to see the actual effect.
4. If you use more than one engine (Settings → Transcription), try the same term with each — the mechanism is different per engine (see below), so results may differ.

**Expected:** with the toggle on, the term you saved is more likely to appear correctly in the transcript than with it off — though this is a *correction*, not a guarantee: it needs the audio to be at least acoustically close to the term (for Parakeet/Live Beta) or the model to pick up on the hint (for Whisper), not a 100%-of-the-time fix.

**Known limitation, please report on this specifically:** this is a genuinely new mechanism (not just a bigger dictionary), so both failure directions matter — **a term you saved that still doesn't get corrected** (the acoustic match or prompt hint wasn't strong enough), and, more seriously, **an unrelated word getting wrongly replaced by one of your saved terms** (a false positive — this would silently corrupt real dictated text, the most important thing to catch here). Also worth knowing: for Parakeet and Live (Beta), the correction happens *after* the dictation finishes (not while you're still speaking), so don't expect the live pill during Live (Beta) dictation to reflect it — only the final inserted text will.

---

## Since `v1.11.0` (M23) — Instant transcription (Apple, on-device)

**Where:** Settings → Transcription → "Instant"

**How to test:**
1. Select "Instant" as your transcription mode.
2. Dictate something normally. The first dictation in a language you haven't used with this mode before may take a moment longer (a real download, if that language isn't already provisioned on your Mac) — everything after that should feel immediate.
3. Try it in both English and Dutch if you use both.
4. Compare quality against "Fast (Recommended)" (Parakeet) — dictate the same sentence with each and see how they differ.

**Expected:** transcription quality should feel competitive with the other engines for everyday dictation. Punctuation and capitalization should be correct. Names, brands, and made-up words (like "EchoNode" itself) are the most likely place to see mistakes — that's expected, not a sign of something broken.

**Known limitation, please report on this specifically:** this engine has only been tested with short, clearly-spoken synthetic audio so far — not real voices, accents, background noise, or long-form dictation. If you notice a consistent quality gap vs. the other engines (not just an occasional miss), that's genuinely useful to report. Also worth knowing: unlike the other two downloadable engines, there's no "Remove Download" option for this one — it's a shared, Apple-managed model, not a file EchoNode controls, so there's nothing for EchoNode to delete.

---

## Since `v1.12.0` (M24) — Code-aware dictation

**Where:** Settings → AI Polish → App Categories (new "Code" category); menu bar → Casing.

**How to test the Code category:**
1. Assign a code editor or terminal app (VS Code, Terminal, Xcode, etc.) to the "Code" category in Settings → AI Polish → App Categories.
2. Dictate an identifier into that app, e.g. say "user account name."
3. Compare against dictating the same phrase into an app assigned to any other category (or left unassigned).

**Expected:** in the Code app, the text should arrive exactly as spoken — no forced capital letter at the start, no period added at the end ("user account name", not "User account name."). In every other app, normal sentence formatting still applies. AI polish's default tone for Code is "Literal" — it should preserve your exact wording rather than rephrasing it; you can pick a different tone for Code in the same section if you'd rather.

**How to test Casing:**
1. Select some text in any app — either plain dictated words ("user account name") or an existing identifier in another casing ("userAccountName", "user_account_name").
2. Open the menu bar's "Casing" submenu and pick camelCase, snake_case, PascalCase, or kebab-case.

**Expected:** the selection is replaced with the converted text (`userAccountName`, `user_account_name`, `UserAccountName`, or `user-account-name`). This works even with Apple Intelligence turned off or unavailable — unlike Command Mode and Transforms, it needs no AI model at all. Please report anything that looks wrong, especially around acronyms (e.g. "HTTPServer") or mixed-casing input — the conversion is deterministic but the word-boundary detection is a "light version first" heuristic, not exhaustive.

---

## Since `v1.2.0` — Live (Beta) streaming transcription

**Where:** Settings → Transcription → "Live (Beta)"

**How to test:**
1. Select it (downloads a ~640 MB model the first time — needs internet once).
2. Dictate with **Auto-detect** language selected. Watch the recording pill while you speak — words should appear live, before you release the key.
3. Dictate again with an **explicit language** selected (English or Dutch) instead of Auto-detect.
4. Try a very short dictation (under 2 seconds) as well as a longer one.
5. Switch back to Parakeet (the default engine) afterward and confirm normal dictation still works exactly as before.

**Previously known issue, now mitigated (see `v2.0.1` (M26) below):** with Auto-detect, the first word could go missing, or the detected language come out wrong. A fix shipped in M26 — see below for what to specifically check now.

---

## Since `v2.0.1` (M26) — Live (Beta) fix & finish

**Where:** Settings → Transcription → "Live (Beta)", same feature as the `v1.2.0` entry above.

**What changed:** research (`docs/RESEARCH.md`) found the missing-first-word symptom was caused by speech starting the instant a session begins, with no silence beforehand — every Live (Beta) session now gets a short silence buffer before real audio can arrive, and the AI-polish language hint no longer asserts a detected language as confidently as an explicitly-selected one.

**How to test — this is the one that matters most:**
1. Use Live (Beta) with **Auto-detect** exactly as before, but this time try to start speaking as fast as humanly possible right after pressing/releasing the hotkey (the failure case that was easiest to reproduce) — do this several times, in both English and Dutch if you use both.
2. Confirm the very first word you spoke is always present in the final text.
3. Also do a few completely normal-paced dictations, to confirm nothing about ordinary usage got worse.

**Please report:** any dropped first word, any wrong detected language, or (new possibility, low but non-zero risk per the research) any dictation where noticeably *more* than the first word is missing — the research found silence duration has a non-monotonic effect in at least one tested case, so this fix is evidence-based but not proven exhaustive. Include whether you spoke immediately or with a natural pause, and roughly how fast.

---

## Since `v2.0.2` (M27) — Insertion & capture bulletproofing

**Where:** anywhere text gets inserted — dictation, Command Mode, Transforms, and the Casing menu.

**What changed:** insertion now targets the exact field/app that was focused when you finished speaking or triggered the action, not whatever happens to be focused once EchoNode finishes processing. Previously, if you switched to a different window or app while a dictation was still transcribing/AI-polishing (or a Command Mode/Transform rewrite was still generating), the result could land in the wrong place once it was ready.

**How to test — this is the one that matters most:**
1. Start a dictation (or Command Mode, or a Transform on a selection), and *immediately* switch to a different app or a different text field before EchoNode finishes processing — the window between finishing speaking and the text actually appearing.
2. Confirm the text still lands back in the *original* field you were dictating into, not the one you switched to.
3. Also do a few completely normal dictations (no window-switching) to confirm nothing about ordinary usage changed.

**A related, deliberate change to watch for:** if the AX-direct method can't be used *and* you've switched to a different app since finishing, EchoNode now skips the clipboard-paste fallback entirely (rather than risk pasting into the wrong app) — the text still lands in History, just not auto-inserted. If you hit this, check Settings → History for the text and report which app you'd switched to.

**Please report:** text landing in the wrong app/field despite this fix, or a dictation that silently didn't insert anywhere and isn't in History either.

*(Also researched this milestone, not user-visible: capture-edge audio trimming and insertion latency were both measured and found to already be fine — no change to test there.)*

---

## Since `v2.0.3` (M28) — Mute-audio robustness

**Where:** Settings → Dictation → "Mute system audio while dictating" (an existing option, opt-in and off by default — this milestone only changed its reliability, not its UI).

**What changed:** if EchoNode ever failed to un-mute your system audio after a dictation, it used to lose track of that failure permanently — audio would stay stuck muted until you manually fixed it in macOS Sound settings. It now retries automatically before your next dictation, and separately restores the exact volume level as a second safety net.

**How to test:** this bug required a real Core Audio failure to trigger, which isn't something that can be forced on demand — so there's nothing to specifically break here. If you use this option day to day (especially with a Bluetooth headset, USB audio interface, or DAC rather than the built-in speakers), the useful signal is the *absence* of a problem: normal mute/unmute behavior across many dictations, and — if your system audio ever *does* end up stuck muted after using EchoNode — starting one more dictation should now fix it automatically instead of needing a manual trip to Sound settings.

**Please report:** system audio stuck muted after a dictation, especially with an external audio device, and whether starting another dictation resolved it on its own.

---

## Since `v2.1.0` (M29) — Standing instructions

**Where:** Settings → AI Polish → "Standing Instruction" (a new field, above Tone by App Category).

**What changed:** an always-on style preference applied to every AI polish, on top of your tone and cleanup-intensity choices — e.g. "Never use em dashes" or "Always write numbers as digits." Leave it blank for no preference (the default).

**How to test:**
1. Type a short, clear style preference into the field, e.g. "Always sign off with the word regards" or "Never use the word please."
2. Dictate a few sentences (with Cleanup Intensity above "Off" and Apple Intelligence available) and check whether the preference shows up in the polished text.
3. Try a few different kinds of preferences — some are more reliably followed than others (a phrasing/tone nudge tends to work better than a strict formatting rule like "always write numbers as digits," which real testing found the on-device model sometimes ignores entirely).

**A real limitation, tested and documented, not just assumed:** the on-device model doesn't always follow this instruction, the same "not guaranteed" ceiling that already applies to tone and cleanup intensity — it's a best-effort style nudge, not an ironclad rule. It's also *supposed* to always stay secondary to EchoNode's core behavior (never translating your dictation, never answering a dictated question instead of rewording it) — but real testing found an instruction that directly fights those rules can occasionally win. Since this field is only ever edited by you, that's a "don't write instructions that fight the basics" caveat, not a security concern — but if you notice your dictation getting translated, answered, or otherwise mishandled while a standing instruction is set, that's exactly the failure mode to report.

**Please report:** a standing instruction that never seems to take effect at all, or — more importantly — one that appears to make EchoNode translate your dictation, answer a question instead of rewording it, or otherwise misbehave in a way it wouldn't without the instruction set.

**Also fixed this milestone, worth testing separately:** the "Excited" tone (Settings → AI Polish → Tone by App Category) previously leaked a "Sure! Here's the rewritten text:"-style preamble directly into dictated text — a bug unrelated to Standing Instructions, live since `v0.6.0`. If you use the Excited tone, a few dictations to confirm you no longer see any stray "Sure!"/"Here's the rewritten text" wrapper text would help confirm the fix in the wild.

---

## Since `v2.2.0` (M30) — Scriptability lite

**Where:** the macOS Shortcuts app, Spotlight, or Siri — not a Settings tab. Search for "EchoNode" in Shortcuts' action library, or ask Siri/Spotlight for "Start Dictation," "Stop Dictation," or "Transcribe a file with EchoNode."

**What changed:** three new automation actions — **Start Dictation**, **Stop Dictation**, and **Transcribe Audio File** — that run in the background without switching away from whatever app you're using. This means you can trigger EchoNode from a Shortcuts automation, a keyboard shortcut assigned in Shortcuts, or even ask Siri, and it'll start recording (or stop, or transcribe a file) while you keep typing or working in whatever app was already frontmost. "Transcribe Audio File" hands back the transcribed text directly, so it can feed into further steps in a Shortcuts automation instead of you needing to go find the sibling `.txt` file it also writes.

**How to test:**
1. Open Shortcuts, create a new shortcut, search for "Start Dictation" and add it. Run the shortcut while some other app (a text editor, a browser) is frontmost — confirm that app stays frontmost and EchoNode's menu bar icon shows it's recording.
2. Add "Stop Dictation" to a shortcut (or use the menu bar) to end that session — confirm it transcribes normally and files to History like any other dictation.
3. Try "Transcribe a file with EchoNode" (via Siri or a shortcut with an audio file attached) on an existing recording — confirm the returned text matches what you'd get from the menu bar's own "Transcribe Audio File…" action, and that a sibling `.txt` file and a History entry are created the same way.
4. If you use a hotkey-launcher app (e.g. a Shortcuts keyboard shortcut, Raycast, BetterTouchTool triggering a shortcut) try wiring "Start Dictation"/"Stop Dictation" to a key combo of your choice for genuinely hands-free-of-the-menu-bar dictation.

**Please report:** an intent that steals focus or brings EchoNode's own window forward (it shouldn't, ever); a transcription result from "Transcribe Audio File" that differs from the menu bar's own file-transcription action on the same file; or any case where running one of these from Shortcuts leaves EchoNode in a stuck state (e.g. "Start Dictation" run twice in a row, or "Stop Dictation" run with nothing recording).

---

## Since `v2.2.1` (M31) — Whisper hallucination guard

**Where:** Settings → Transcription → "Meertalig"/Multilingual (Whisper large-v3-turbo) — no new UI, a behind-the-scenes fix to this existing engine's output.

**What changed:** the Whisper engine could occasionally fabricate a repeated stock phrase (most often "Thank you.") in place of a long, quiet, or ambiguous stretch of audio — a well-known failure mode of this model family, most likely to show up transcribing a longer file with a pause in it (a voice memo, a meeting recording) via "Transcribe Audio File…", though it could in principle affect any long-enough Whisper dictation too. A fix now automatically detects and collapses this kind of repeated-sentence loop.

**How to test:** if you use the Multilingual (Whisper) mode for longer recordings, especially anything with a pause or quiet stretch in the middle, keep an eye out for a phrase repeating itself several times in a row in the output — that's the exact failure this fix targets. Live dictation and the other three engines (Parakeet, Live (Bèta)/Nemotron, Instant/Apple Speech) were never affected by this specific failure mode (different model architecture), so this is Whisper-file-transcription-specific.

**Please report:** any repeated-phrase loop that still gets through in Whisper output (the fix has a floor of 3 identical sentences in a row before it steps in — a shorter run, or a loop where each repeat isn't quite word-for-word identical, could still slip past); or, on the flip side, a case where you *intentionally* repeated a short phrase 3+ times while dictating (e.g. "Stop. Stop. Stop.") and it got collapsed to one — that would be a real false positive worth flagging.

---

## Since `v2.8.0` (M39) — Apple Speech (Streaming), and a redesigned engine picker

**Where:** Settings → Transcription — the whole tab looks different, plus a new fifth engine choice; also the menu bar's engine/language quick-switches.

**What changed:** two things together.

1. A fifth transcription engine, **Apple Speech (Streaming)** — the same on-device Apple Speech engine as the existing "Apple Speech" option, but streamed live: your words grow in the recording pill as you speak, the same live-text experience Nemotron already offers. It supports your saved vocabulary terms and the per-word confidence signal, same as every other engine.
2. Every engine's name changed from a vague description ("Fast," "Multilingual," "Live (Beta)," "Instant") to its actual model name ("Parakeet," "Whisper," "Nemotron," "Apple Speech," "Apple Speech (Streaming)"), and each now shows a row of small badges — live text, custom vocabulary, confidence signal, no download — lit when supported and dimmed (with a hover explanation) when not, so it's clear at a glance what separates the five options. The old separate "Transcription mode" picker is gone — you now pick directly on each engine's own card. The menu bar also gained quick switches for Engine and Cleanup Intensity, alongside the existing Language one.

**How to test:** try Apple Speech (Streaming) for a normal dictation and confirm text actually grows in the pill as you speak, the same way Nemotron/"Live (Beta)" already does — this is the one part of this release that couldn't be verified against a real microphone this session, only against synthetic audio and the underlying mechanism in isolation. Also worth a look: hovering each badge in Settings → Transcription shows a real tooltip, and clicking anywhere on an engine's card (not just a radio dot) selects it.

**Please report:** if Apple Speech (Streaming) doesn't actually show live-growing text (falls back to appearing all at once, more like a batch engine); any crash or hang specifically when starting/stopping a dictation with it selected; or a badge that looks lit/dimmed backwards from what the engine actually does.

---

## Since `v2.8.1` (M44) — vocabulary boosting actually works now, plus three smaller fixes

**Where:** Settings → Vocabulary, with the Parakeet or Nemotron engine selected; Settings → Experimental's confidence highlighting toggle; "Transcribe Audio File…" with Parakeet selected.

**What changed:** a systematic validation pass across all five engines found and fixed real bugs, most importantly one that likely affected every user who ever tried vocabulary boosting.

1. **Vocabulary boosting for Parakeet and Nemotron had never actually worked, on any machine** — a bug meant the correction step silently failed every time, quietly falling back to the unboosted transcript. It's fixed now: a saved term like a name or piece of jargon the engine commonly mishears should actually get corrected. (Whisper and both Apple Speech engines were not affected — their vocabulary mechanism is separate and was already working.)
2. Once boosting could actually run, testing found it was sometimes *too* aggressive — occasionally replacing an unrelated correct word with a vocabulary term that didn't belong there. Tightened, and tested to eliminate every case found, while still catching the real corrections.
3. "Transcribe Audio File…" with Parakeet selected could show a raw, unfriendly error on a very short audio file (well under a second); now shows the same "No words were recognized" message other short/silent files already got.
4. Settings → Experimental's confidence-highlighting toggle no longer tries to highlight uncertain words for Nemotron transcripts specifically — that engine's confidence signal turned out to be a placeholder value, not real, so the highlighter could never have found anything there anyway.

**How to test:** add a name or piece of jargon you know the app mishears to Settings → Vocabulary, turn on "Enable vocabulary boosting," select Parakeet or Nemotron, and dictate a sentence using that term — it should come back corrected (or at least closer) more reliably than before. If you'd tried this feature before and it seemed to do nothing, that's exactly the bug this fixes — worth trying again.

**Please report:** a vocabulary term that still never gets corrected no matter how you say it; the opposite — an unrelated word getting wrongly swapped for one of your vocabulary terms; or anything unusual with "Transcribe Audio File…" on a very short clip.

---

## Since `v1.1.0` — near-term polish

### Recording length safety cap

Dictation and Command Mode both auto-stop after 20 minutes of continuous recording, instead of recording forever. Hard to test directly without actually holding the key for 20 minutes — low priority to verify unless you have a natural reason to dictate that long.

### Repositionable recording pill

**How to test:** drag the floating recording pill anywhere on screen during a dictation. Double-click it to snap back to its default position.

### Quick language switch in the menu bar

**Where:** menu bar → Language submenu (next to Start Command Mode)

**How to test:** switch languages from here instead of opening Settings — confirm the next dictation uses the newly selected language, and that the Settings → Dictation tab's own language picker reflects the change too.

### Remove Download (reclaim disk space)

**Where:** Settings → Transcription, on any engine that shows "Ready"

**How to test:** click "Remove Download," confirm the dialog, confirm the engine goes back to "Not Downloaded." Switch to it again (or dictate with it) and confirm it re-downloads and works normally.

---

## Full technical changelog

This guide covers what to *do*; [`CHANGELOG.md`](../../CHANGELOG.md) has the full, precise, technical description of everything listed above (and everything before `v1.0.0`).
