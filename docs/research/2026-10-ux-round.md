# UX round, October 2026: audit and ranked proposals

Phase 1 of #51 (part of 4.1, #49). Research only: nothing in the app changes except the DEBUG screenshot run that took the pictures.

## Owner decisions (2026-10-27)

Build in 4.1: T2, T3, T8, T7, T1 (languages only), T5, and T4 last. Skip T6. The Dutch for Discard is **Weggooien**. Implementation issues: [#62](https://github.com/jmpijll/echonode/issues/62), [#63](https://github.com/jmpijll/echonode/issues/63), [#64](https://github.com/jmpijll/echonode/issues/64), [#65](https://github.com/jmpijll/echonode/issues/65), [#66](https://github.com/jmpijll/echonode/issues/66), and [#67](https://github.com/jmpijll/echonode/issues/67).

Every picture below is a real capture from the Debug build on this Mac (macOS 27, light appearance, English unless the caption says otherwise), taken with the isolated screenshot run described in [How the screenshots were made](#how-the-screenshots-were-made). Where something could not be captured or checked, the text says so.

## Read this first

**Clear fixes** are bugs, inconsistencies, truncation, contrast, wording and accessibility gaps. Nobody needs to choose between ways of doing them. **Taste proposals** change how EchoNode feels or what it asks of the user, the owner’s choices are recorded above.

Effort: **S** is a few hours with tests, **M** about a day, **L** several days. "Belongs to" names the 4.1 issue it would fold into, or a new issue.

### Ranked summary

Clear fixes:

| # | Fix | Effort | Belongs to |
|---|---|---|---|
| F1 | Announce HUD states to VoiceOver | S–M | new, HUD accessibility |
| F2 | Menu status lines: shorten and show one | S | new, menu status |
| F3 | Dutch HUD: stop text shrinking and wrapping | S | new, HUD polish |
| F4 | Review cards: make "Insert Anyway" look like the default; fix the Dutch "Negeren" | S | new, HUD polish |
| F5 | Apps pane: sort by app name, not bundle ID | S | new, Settings polish |
| F6 | Menu: say why "Start Dictation" is disabled, and offer the fix | S | new, menu status |
| F7 | Onboarding: stop the icon and title jumping between steps | S | new, onboarding |
| F8 | Onboarding: Fn needs Accessibility, so offer the button on that step | S | new, onboarding |
| F9 | Settings search: jump to the matching control | S–M | new, Settings polish |
| F10 | Lift the lowest-contrast text (the "Originally" line, the HUD progress label) | S | new, Settings polish |
| F11 | Speech Engine cards: say in words what the four icons mean | S | new, Settings polish |

Taste proposals:

| # | Proposal | Effort | Belongs to |
|---|---|---|---|
| T1 | Onboarding that asks what you write and which languages you speak, then demos in that context | M–L | new, onboarding (touches #43) |
| T2 | Actionable alerts in the HUD (Open Settings, Copy, Try again) | M | new, HUD alerts (touches #41, #44) |
| T3 | An elapsed timer in the recording pill, after the first 10 seconds | S | new, HUD (touches #41) |
| T4 | Settings: short labels, long text behind an info button; move Translate and Voice lock | M–L | new, Settings structure |
| T5 | Apps pane as a list with icons and one detail card | M | new, Settings structure |
| T6 | Optional idle indicator (a small always-visible pill) | M | new, HUD |
| T7 | A first-run pointer at the menu bar icon | S–M | new, onboarding |
| T8 | "Copy Last Dictation" in the menu | S | new, menu |

### Related issue coverage

The captures below audit the merged #41, #44 and #46 UI using fixture states. #42 remains in flight.

| Surface | Issue | Effect on this report |
|---|---|---|
| HUD, silent-microphone warning | #41 (merged) | Captured below; T2 and T3 share the pill with it, and F1 should cover the warning. |
| HUD, undo cleanup after inserting | #44 (merged) | Captured below; T2 should fit the existing undo offer. |
| Settings → General → Microphone | #42 | Not audited beyond the screenshot. The text in [General](#settings-general-structure) about the microphone section will be out of date. |
| Library | #46 (merged) | Replay controls and Keep recordings are captured in [Library](#settings-library); F10 still applies. |

## Method

I read the UI code for every surface, captured each one, and compared against what the category does (sources at the end). Three things limit what I can claim:

- **VoiceOver, Reduce Transparency and Increase Contrast were not run.** There is no per-process switch for them and I did not touch system settings. Findings under those headings come from reading the code.
- **Only the first level of the menu was captured.** Submenus and right-click menus need a pointer.
- **Nothing clicked into SwiftUI disclosure groups.** The Library's By App and Coach rows are collapsed in every picture (the Coach row does appear with a month of fixture history).

## Surface by surface

### First run (onboarding)

Six steps in one 540×600 window: welcome, microphone, accessibility, engine, shortcut, try it. Permission steps already granted are skipped.

![The six onboarding steps](images/ux-round/onboarding-steps.png)

What works: the order ends in a real dictation, the engine download starts while the user carries on, and the denied and failed states say what to do (picture below). Compared with Wispr Flow's setup ([setup guide](https://docs.wisprflow.ai/articles/3152211871-setup-guide): setup questions, a microphone test, shortcut, "My languages", then practice demos that can each be skipped), EchoNode asks nothing about the user and never asks which language they speak.

![Microphone denied, download failed, custom shortcut](images/ux-round/onboarding-states.png)

**F7. The icon and title jump between steps.** ([code](../../EchoNode/UI/Onboarding/OnboardingSteps.swift#L8)) Each step centers its own content vertically, so the title sits at a different height on every step (welcome, microphone and accessibility are clearly different in the sheet above). Flipping through with Continue feels like the window is rearranging itself. Fix: anchor every step's icon and title at the same top offset and let only the body vary. Effort S, onboarding.

**F8. Fn without Accessibility is a dead end on the shortcut step.** ([code](../../EchoNode/UI/Onboarding/HotkeyStepView.swift#L83)) With "Fn (Globe) key" selected and Accessibility not granted, the step shows an orange line, "go back to the Accessibility step to grant it", and still lets Continue through:

![Shortcut step with Fn selected and Accessibility not granted](images/ux-round/onboarding-5-shortcut-fn.png)

Fix: put "Request Access" / "Vraag toegang" and "Open System Settings" / "Open Systeeminstellingen" buttons in that warning, or disable Continue until a working shortcut exists (the custom shortcut path already does this). Effort S, onboarding.

**T1. Ask what the user writes, and which languages, then demo in that context.** Wispr's first run asks setup questions and ends with demos. EchoNode could add one step: "What do you mostly write?" / "Wat schrijf je meestal?" (“Messages” / “Berichten”, “Email” / “E-mail”, “Code” / “Code”, “Notes” / “Notities”) which sets the per-category tone defaults already in Apps, plus "Which languages do you speak?" / "Welke talen spreek je?", which feeds #43's language suggestion. The try-it step could then show the cleanup working on a sentence in that style. This adds a step to a flow that promises "about a minute", and the owner chose the languages part only. Everything stays local. Effort M–L, new onboarding issue (touches #43).

**T7. A first-run pointer.** EchoNode is `LSUIElement`: after Finish the window closes and nothing says where the app went. A one-time popover or a HUD flash after Finish ("EchoNode lives up here" / "EchoNode staat hier bovenaan", anchored at the menu bar icon) would close the loop. Wispr opens its hub instead; a menu-bar app has no hub, so a pointer is the equivalent. Effort S–M.

### Menu bar icon and menu

The icon has four states, each with its own shape (idle waveform, filled circle while recording, ellipsis while processing, triangle when a permission is missing), so they stay distinct in a monochrome menu bar. Drawn from `MenuBarIconState`, not photographed from the status item:

![The four icon states](images/ux-round/menu-bar-icons.png)

The menu itself is short and well ordered. The rarely used items sit under More. Three variants, idle with recent outcomes, recording, and microphone missing:

![Menu variants](images/ux-round/menu-variants.png)

**F2. A failure line can make the menu a thousand points wide.** ([code](../../EchoNode/App/StatusMessageFormatting.swift#L14)) Status lines are single-line disabled text. A 160-character engine error (the `truncatedError` limit) makes the menu about 1,000 pt wide and the system then cuts the line anyway, so the part that matters is lost ("…could not be restar…"). Up to four of these can stack: the model download, the last dictation, the last command and the last file:

![Menu with a download line and three failure lines](images/ux-round/menu-errors.png)

Fix: keep the menu line to one short sentence ("Last capture failed — audio device changed" / "Laatste opname mislukt — audioapparaat gewijzigd"), put the full text in a `.help` tooltip and in the log, and show only the most recent outcome of the three. The disabled grey is also about 1.9:1 against the menu (measured from the capture); that is the system's disabled style, so the fix is fewer lines, not a different grey. Effort S.

**F6. A disabled "Start Dictation" gives no reason.** ([code](../../EchoNode/UI/MenuBar/MenuBarView.swift#L128)) With the microphone not granted the item is just greyed (right-hand menu above); the reason is a tooltip nobody sees on a disabled item. The icon turns into a warning triangle, so there is a signal, but no way to act on it. Fix: swap the item for "Allow Microphone Access…" / "Geef toegang tot de microfoon…" (opens Setup & Permissions) while the microphone is missing. The status line in that picture ("turned off for this app") is only my fixture, not what the real state shows. Effort S.

**T8. "Copy Last Dictation" / "Kopieer laatste dictaat".** The status line shows a truncated preview of the last dictation and is not clickable. A menu item that copies it is the cheapest safety net when insertion went somewhere unexpected. This is my own judgment from how menu-bar dictation tools behave; I did not find a source that documents it for a specific competitor. Effort S.

### The HUD pill

The pill is a Liquid Glass capsule at the bottom of the screen. Shot over a fake document with the real panel code:

![Recording, command, live text, cancel, progress and uncertain states](images/ux-round/hud-states.png)

![Outcome flashes: no speech, pasted, microphone access, insertion failed, and the two from the merged undo work (#44)](images/ux-round/hud-outcomes.png)

![The two review cards](images/ux-round/hud-review-cards.png)

What works: Command Mode is unmistakable (indigo, a label, a different glyph); the cancel confirmation replaces the waveform instead of stacking on it; problems get a warning glyph and stay up longer (3 s against 1.8 s). The dark appearance is fine:

![Dark appearance](images/ux-round/hud-dark.png)

Compared with the category: Wispr's Flow Bar and superwhisper's recording window show a moving waveform as proof the microphone works, and superwhisper cancels recordings under 30 seconds at once and asks for confirmation on longer ones ([recording window](https://superwhisper.com/docs/get-started/interface-rec-window)). EchoNode uses the same two-step rule but with a 3-second limit, so a 10-second dictation already needs a second Esc; whether 3 seconds is the right limit is a taste call I have not made a proposal of. Wispr also names the selected microphone in its no-audio warning and adds "Open Sound Settings" or "Select microphone" buttons ([why isn't Flow recording](https://docs.wisprflow.ai/articles/2841416128-why-isn-t-flow-recording-my-voice)).

**F1. Nothing the HUD shows is announced to VoiceOver.** ([code](../../EchoNode/UI/HUD/HUDFlash.swift#L103)) The panel is non-activating by design, so VoiceOver focus never reaches it, and nothing in the code posts an accessibility announcement (a search of `EchoNode/` for `NSAccessibility.post`, `AccessibilityNotification` and `announcement` finds none). A VoiceOver user gets no spoken feedback for "No speech detected", "Couldn't insert — saved to History", "Microphone access needed", or the start of recording, apart from the optional sounds. Fix: post `NSAccessibility.Notification.announcementRequested` from `HUDFlashPresenter.flash` and on the recording, cancel-confirmation and review transitions, and make the review card's buttons reachable. #41's silent-microphone warning should use the same path. I could not run VoiceOver, so the announcements themselves are unverified. Effort S–M.

**F3. Dutch text shrinks or wraps in the pill.** ([code](../../EchoNode/UI/HUD/RecordingHUDView.swift#L308)) The pill is a fixed 230×44. In Dutch "Nogmaals Esc om te annuleren" is scaled down until it is small, and "Transformatie wordt toegepast…" wraps onto two lines inside a 44 pt capsule:

![Dutch HUD states](images/ux-round/hud-dutch.png)

Fix: size the pill to its content with a minimum width instead of fixed metrics per state, or shorten the Dutch strings ("Transforming…" / "Transformeren…"). Check every phase name in `AppPhase.displayName` with the longer language, since the same width serves all of them. Effort S.

**F4. The review card's default button does not look like the default.** ([code](../../EchoNode/UI/HUD/RecordingHUDView.swift#L230)) The card asks the user to choose, but "Discard" and "Insert Anyway" are drawn in the same grey. `Insert Anyway` is `.borderedProminent`, which the panel draws grey because it is never the key window (see the first picture of the review cards). Fix: draw the prominent button with an explicit accent fill so it does not depend on window state. In Dutch the pair reads "Negeren" and "Toch invoegen"; "Negeren" means "ignore" and sits ambiguously next to a warning, so the owner chose "Weggooien" for Discard. The cards are off by default (Advanced), so this affects few people, but the fix is small. Effort S.

**F10 (HUD part). The progress label is 3.0:1.** ([code](../../EchoNode/UI/HUD/RecordingHUDView.swift#L115)) "Transcribing…", "Typing…" and the like use `.secondary` on glass; measured from the capture, 3.0:1. They are on screen for a second or two, so the harm is small, but `.primary` costs nothing. Effort S.

![Silent input warning](images/ux-round/hud-silent-input.png)

![Silent input with a long device name](images/ux-round/hud-silent-input-long-name.png)

![Undo cleanup offer](images/ux-round/hud-undo-offer.png)

The merged silent-input warning names the microphone; a long device name is truncated in the fixed-width pill. The merged undo offer is already a clickable action. These are fixture states, not microphone or insertion tests.

**T2. Alerts that can be acted on.** Wispr's failed transcripts appear with a retry button, interrupted dictations come with a "saved" notice, and its microphone warnings carry "Open Sound Settings" or "Select microphone" ([what's new](https://wisprflow.ai/whats-new), June 17 and October 19 entries). EchoNode's flashes are text only: "Microphone access needed" lasts 3 seconds and offers nothing to click, and "Pasted via clipboard" has no way to undo or copy. The panel does accept mouse clicks (it is draggable), so the flash could carry one button: “Open Settings” / “Instellingen openen”, “Copy” / “Kopiëren”, or “Try Again” / “Opnieuw proberen” where a retry exists. Fit those actions alongside the existing #44 undo offer and #41 warning; the warning already opens General → Microphone when clicked, so it fits the same one-button shape. Effort M.

**T3. An elapsed timer.** The pill shows no time. Wispr added an always-on live timer on iOS in June (the only entry I found); I found nothing about a desktop timer, so this is optional. A timer that appears only after about 10 seconds avoids clutter on short dictations and tells a long dictation how long it has run (there is a silent auto-stop at 20 minutes). It also gives #41's warning a natural place to sit. Effort S.

**T6. An idle indicator.** The pill appears only while something happens. superwhisper's mini window can stay on screen as a small indicator, and Wispr lets the user place its Flow Bar anywhere (July 9); an idle indicator lets the user see that the app is alive and reach it with the pointer. The cost is screen space and a permanent overlay, which some people dislike, so make it opt-in. Effort M.

### Settings: general structure

Five panes: General, Dictation, Text, Apps, Library. Searchable sidebar. The window is one fixed size.

**T4. The panes read like documentation.** Nearly every control has a two- to eight-line grey explanation under it. In General it is more text than control:

![General, second page: voice lock and translation](images/ux-round/settings-general-2.png)

Measured from the captures, the explanatory text is about 3.9:1, the system's own secondary grey. Suggested direction: a short label and, for anything over two lines, an info button that opens a popover. Move "Translate dictation to another language" and "Only transcribe my voice" out of General → Advanced into Dictation, where the language and engine already live ("Show experimental Speech Engines" also sits in General while the engine list is in Dictation). The Text pane is five screens tall and mixes seven topics:

![Text pane, first page](images/ux-round/settings-text-1.png)

and the Command Mode and Scratchpad shortcuts live there while the dictation shortcut lives in Dictation. A single "Shortcuts" section (nl "Sneltoetsen"), or splitting Text into "Cleanup" (nl "Opschonen") and "Words and snippets" (nl "Woorden en fragmenten", matching the catalog's "Spraakfragmenten"), would help. This is a restructure, so it is a taste call. Effort M–L.

**F9. Search finds the pane, not the control.** ([code](../../EchoNode/UI/Settings/SettingsView.swift#L186)) Typing "mic" lists General with the matching labels as sub-rows, and clicking it opens General at the top; the matching control is wherever it is on the page. The Text and Apps panes are five screens long.

![Sidebar search for "mic"](images/ux-round/settings-search-mic.png)

Search covers control labels only, so searching for a saved vocabulary term gives nothing ("kube" finds no "Kubernetes"):

![Sidebar search for "kube"](images/ux-round/settings-search-kube.png)

Fix: scroll to and briefly highlight the matched control (`ScrollViewReader` with an id per indexed label); tell the user when nothing matches that their data is searched in the Library, not here. Effort S–M.

**F11. The Speech Engine icons are explained only on hover.** ([code](../../EchoNode/UI/EngineFeatureBadgeRow.swift#L5)) Each engine card carries four capability icons, lit when supported and grey when not. Supported versus not is tint alone, and the meaning is a tooltip (the VoiceOver label and value are present). The cards also give "Download" and "Remove Download" the same weight:

![Dictation pane, Speech Engine cards](images/ux-round/settings-dictation-2.png)

Fix: a short text line instead of or beside the icons ("Live · Offline · Dutch" / "Live · Offline · Nederlands"), and a destructive style or confirmation-first order for Remove Download (a confirmation already exists). Effort S.

### Settings: Apps

**F5. The list is not in name order.** ([code](../../EchoNode/UI/Settings/AppsSettingsTab.swift#L11)) The app cards sort by bundle ID (`@Query(sort: \AppOverride.bundleID)`), and the sort is case-sensitive, so the fixture's Mail (`com.apple.mail`) comes last, after Xcode:

![Apps pane, second page](images/ux-round/settings-apps-2.png)

Fix: sort by display name with `localizedStandardCompare`. Effort S.

**T5. One long page of identical cards.** Each app gets a five-row card (category, disable, cleanup, engine, language) plus "Remove app", with no app icon. Six apps fill five screens. A list with icons on the left and one detail card on the right would show every app at once and make a row findable by its icon. Effort M.

### Settings: Library

After #46, the Library has headline stats, collapsed By App and Coach rows, a search field, replay buttons on kept recordings, and the enabled seven-day setting:

![Library](images/ux-round/settings-library-1.png)

**F10 (Library part). The "Originally" line is 1.9:1.** ([code](../../EchoNode/UI/Settings/HistoryRow.swift#L72)) It remains pre-cleanup text in tertiary grey at caption size alongside the new replay controls; the earlier capture measured about 1.9:1 against white. It is the line a user reads to see what cleanup changed, so it should be `.secondary`. Effort S.

Other notes: the search field is a plain text field in the content rather than the window's own search; the Coach row appears only with 20 or more recent dictations (with fewer, the section is absent and nothing says why), and I could not open the disclosure rows to look inside.

### Scratchpad

A utility panel with an empty-state hint. It works, and the hint is clear. Its only entry point is More → Show Scratchpad or its hotkey, which is easy to miss.

![Scratchpad, empty and with text](images/ux-round/scratchpad.png)

### Other surfaces

- **Command Mode, Transforms, Casing, file transcription:** they have no windows of their own. Their feedback is the HUD (Command and Transform pills) and the menu status lines, so F1, F2 and T2 cover them. The file transcription outcomes read well ("Transcribed "interview.m4a" — copied to the clipboard") but share the long-error problem in F2.
- **Error and permission states:** microphone denied, Accessibility missing and download failed are all covered in onboarding with a button; Settings shows an in-line warning for Fn without Accessibility. The remaining gap is F6.
- **Dutch:** settings, onboarding and menu fit and read natively. Only the HUD (F3) and the Discard wording (F4) need work.

![General and Library in Dutch](images/ux-round/settings-dutch.png)

- **Dark:** nothing breaks.

![General and the menu in dark](images/ux-round/settings-dark.png)

- **Reduce Motion:** the waveform and icon pulse have no explicit Reduce Motion check (a search for `reduceMotion` finds none). The pulse is a system symbol effect, which the system may already tone down; I did not verify either.

## Not verified

- VoiceOver output (F1 is from reading the code).
- Increase Contrast and Reduce Transparency on the HUD. `HUDSurfaceStyle` handles both; the screenshot run's `contrast` appearance changes AppKit controls but did not trigger it, so there is no picture of either state.
- Submenus, right-click menus, the Library's disclosures, playback and retranscription of actual kept audio, and anything needing a real microphone. The replay fixture names do not point to audio files.
- Contrast ratios are measured from screenshots (darkest text pixel against the most common background pixel), so they are close but not exact.
- Wispr's Oct 9 dates in #49 and Oct 19 on their page differ for the no-sound warning; I used their page.

## Found along the way (not UX, not fixed)

- `HUDPanelController.makePanel` sets `panel.level = .statusBar` and then `isFloatingPanel = true`. The panel reports level 3 (`.floating`), not `.statusBar`, in the screenshot run, so the second assignment seems to override the first. Probably harmless, but the comment and the behaviour disagree.
- The onboarding try-it step prints the "Building from source resets these permissions" note in the screenshot copy, because the ad-hoc signed copy counts as a source build. Release builds do not show it.

## How the screenshots were made

`scripts/retake-screenshots.sh` now takes `SCREENSHOT_SCENES` (a list, or `all`), `SCREENSHOT_LANG` and `SCREENSHOT_APPEARANCE`; see [`docs/DEVELOPMENT.md`](../DEVELOPMENT.md#ux-capture-scenes). Each scene is its own launch of the isolated copy (`com.jmpijll.EchoNode.screenshots`, in-memory store, fake granted permissions, no audio, shortcuts or network), and the script confirms the real defaults domain is unchanged. The raw captures also include more Settings pages, the Dutch and dark sets, and the other onboarding steps; only the pictures this report uses are checked in.

## Sources

- Wispr Flow: [what's new](https://wisprflow.ai/whats-new) (no-sound warning and language prompt, ranked microphones, history audio, retry for failed transcripts, dark mode, Flow Bar position), [setup guide](https://docs.wisprflow.ai/articles/3152211871-setup-guide), [why isn't Flow recording my voice](https://docs.wisprflow.ai/articles/2841416128-why-isn-t-flow-recording-my-voice). The what's-new page has no "Undo AI Edit" entry in the June–October window.
- superwhisper: [recording window](https://superwhisper.com/docs/get-started/interface-rec-window) (waveform as microphone proof, mini window, cancel rules), [modes](https://superwhisper.com/docs/modes).
- Aqua Voice, Monologue, VoiceInk, Spokenly: product and review pages only described pricing, models and privacy. I found no documentation of their recorder windows or onboarding, so this report makes no claims about them. VoiceInk's and Spokenly's recent changes are in #49.
- Apple HIG pages for the menu bar, Settings and Accessibility did not load their body text in the fetch tool, so nothing here is quoted from them. The Increase Contrast, Reduce Transparency, VoiceOver label and "don't rely on color alone" points come from the documented SwiftUI environment values (`colorSchemeContrast`, `accessibilityReduceTransparency`, `accessibilityDifferentiateWithoutColor`) and general accessibility practice; check the HIG before quoting them elsewhere.
