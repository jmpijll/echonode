# Changelog

All notable changes to EchoNode are documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

## [4.5.0] - 2026-12-23

### Added

- **In-app updates.** EchoNode can now find and install new versions itself, through [Sparkle](https://sparkle-project.org). **More › Check for Updates…** in the menu bar checks right away, and the first time around EchoNode asks whether it may check automatically. You can change that later in Settings → General → About → **Automatically check for updates**. Updates are signed and verified before they are unpacked, and nothing installs unless you choose Install.
- An update does not interrupt your work. While you dictate, run Command Mode or a Transform, transcribe a file or take Meeting Notes (including while a result is still being saved), or while setup isn't finished, EchoNode holds back scheduled checks, the question about automatic checks and the restart after **Install and Relaunch**, and carries them out once it is idle. A scheduled update that turns up meanwhile waits in the menu, where the item reads **Update Available…**. Once the restart is under way, new dictation, Command Mode, file transcription and Meeting Notes are declined with a short notice (the Start Dictation and file transcription shortcut actions report an error), and so is saving a Meeting Notes result. That lasts until EchoNode restarts, or until the install fails, which returns EchoNode to normal. If it never restarts, quit and reopen EchoNode; the menu says so too. Quitting yourself is never blocked.
- Update checks contact GitHub, which sees your IP address and ordinary web request details. They send no dictation content and no usage data, and system profiling is off. [Privacy in detail](docs/PRIVACY.md#updates) has the full picture.

### Changed

- The app's build number now follows its version number (for example `4.5.0` instead of `1`), which is what lets updates be ordered.
- Speech engines updated to FluidAudio 0.18.8 and argmax-oss-swift 1.2.0. Nemotron Unified no longer drops the last word when a recording stops partway through a frame, Parakeet keeps its final punctuation when a recording ends in silence, and Whisper now transcribes clips of a second or shorter and invents fewer words during silence.

### Notes

- EchoNode 4.4.1 and earlier have no updater, so install 4.5.0 by hand once from [Releases](https://github.com/jmpijll/echonode/releases). From then on it can update itself.

## [4.4.1] - 2026-12-16

### Added

- **Acknowledgements, in Settings → General → About.** It lists the licenses and credits for the third-party software, speech models and Whisper tokenizer that EchoNode uses, and works offline.

### Changed

- EchoNode is now built for Apple silicon only, which makes the download smaller. Intel Macs were never supported.
- The voice lock setting is now called **Check my voice before inserting**. Its note explains that a dismissed transcript is still saved to History.
- About, onboarding, the privacy guide and the FAQ now describe what EchoNode processes on your Mac, when temporary audio can stay on disk, and that macOS may download Apple Speech language packs. Vocabulary help explains how Accessibility identifies protected fields.

### Fixed

- Recovery audio that EchoNode set aside after failed attempts is now deleted once it is seven days old. EchoNode checks at launch and every six hours while it runs.
- Cleaning up a recording backup only ever removes EchoNode's own backup files, and launch recovery skips a recovery folder that is a symbolic link.

## [4.4.0] - 2026-12-14

### Added

- **Languages you speak, in Settings → Dictation.** You can now edit the list of languages you speak, next to "Suggest switching language", without going back through setup. You can also reset it to all supported languages.

### Changed

- **History stays responsive in a large library.** Clearing History now deletes kept recordings in the background instead of holding up the window. Rows that highlight uncertain words redraw faster, and a transcript with thousands of words is highlighted without rescanning the whole text for every word.
- **Meeting Notes no longer count as dictation.** Meeting Notes exports no longer inflate "Words dictated", "Dictation time", "Time saved vs. typing", or the Dictation Coach's pace and filler-word rates.
- **Site rules in Settings → Apps are easier to use.** Pasted addresses such as `https://mail.google.com/inbox` become plain host names. A site rule takes any setting it leaves unset from a matching parent-domain rule before it falls back to the app's own setting. Each site has an Inherit / Enabled / Disabled choice for dictation, and experimental speech engines stay hidden there unless the experimental switch is on or the row already uses one.
- Menu bar Transforms and Casing actions now work whenever EchoNode is idle, including without Microphone permission, and stay disabled during a Command Mode recording.
- Behind the scenes, stricter automated checks keep the translations and Settings search complete, and the local release build verifies its disk image before publishing.

### Fixed

**Crash recovery and History**

- After a crash or force-quit, EchoNode now picks up unfinished recordings at launch, before your shortcuts start working, and loads each one without freezing the app. A recording that cannot be read, or that fails transcription three times, is set aside with a notice instead of being retried forever, and recovery no longer creates duplicate History entries. If History can only be kept in memory at that moment, the recording is kept for a later launch, when it is recovered once storage is back, and the menu bar offers **Discard Recovered Recording** for it.
- Deleting a History entry, or clearing History, now updates the database first and removes the recordings afterwards. A failure can no longer leave an entry pointing at a missing recording, a recording that could not be deleted is retried later, and if EchoNode cannot tell which recordings are linked it deletes none.
- Settings → Library shows an alert when deleting an entry or clearing History fails, and a notice when History is only being kept in memory because it cannot be saved to disk. Its statistics now tell a read error apart from an empty History instead of showing zero words.
- A short on-screen notice appears when a dictation or Command Mode result cannot be saved to History. The text is still inserted.
- The play and stop buttons for kept recordings in Settings → Library have tooltips and VoiceOver labels in English and Dutch.

**Command Mode and Transforms**

- Failures are described accurately instead of blaming Apple Intelligence for everything. A selection too long for the model, a cancelled request, an empty answer and a generation failure each get their own message, and your selected text is always left unchanged.
- A correction learned in Command Mode no longer keeps the trailing space that a double-click selects. That space used to swallow the next space in later dictations ("I saw Jamietoday"). Entries learned earlier with the space are trimmed when used.

**Meeting Notes**

- Meeting Notes no longer says the speaker transcript was saved when the Markdown file could not be written or is still being written. **Save Markdown…** (or **Retry Save**) is always offered once there is a transcript, even when no speakers were found. Clicking save while the automatic export is still writing never creates a second file, and EchoNode tells you when an entry could not be saved.
- Progress and results from a cancelled or restarted meeting no longer land in the new one, and a speech model that cancels itself ends the meeting as cancelled, not failed. The file is written without freezing the app.
- Speaker labels sort naturally (Speaker 1, Speaker 2, Speaker 10). Large meetings no longer crush the transcript with rename rows. Save Names is hidden when there are no speakers, updated Markdown is written even if the Library entry was deleted, and Library History shows a "Meeting Notes" badge. Rename fields and progress indicators have VoiceOver labels.

**Dictation, recording and the floating pill**

- A dictation no longer stays stuck, or ignores the next press, when macOS briefly turns off the Fn-key or spare-mouse-button listener. The Fn key checks whether it is still held when the listener returns, and a spare mouse button always ends its hold, because extra buttons cannot be queried. Recovery never starts a recording by itself. Changing the watched mouse button, or stopping shortcut monitoring, while a key is held now ends that recording cleanly.
- If the live speech engine rejects audio or cancels mid-recording, the dictation now reports a failure instead of inserting a partial transcript as if it were complete.
- Stopping a recording no longer risks dropping its final samples: audio that is already being processed finishes before the recording is wrapped up.
- Memory use stays bounded while recording: the live preview can no longer build up copies of a long recording, and the final transcription still uses all of the audio.
- The experimental Unified engine reports a clear error if it cannot reserve memory for audio, instead of crashing.
- Transcribing an audio file now refuses files longer than two hours instead of using memory for the whole file, and a file that ends earlier than it says is reported as incomplete.
- The floating pill respects macOS Reduce Motion for its waveform and cancel-button animations, and it remembers where you dragged it through temporary edge clamping and display changes. It appears in its place, not briefly in the corner or on the wrong display. It hides cleanly after a Transform or Casing action while an undo or language-suggestion pill is showing, and the waveform starts from a clean baseline in every recording.

**Text cleanup and words**

- Spoken lists keep numbers and web addresses intact: "3.50" and "mail.google.com" survive, commas inside an item stay where they were, "Dr." or "e.g." no longer starts a new item, and an ordinal with nothing after it adds no blank row.
- Cleanup no longer removes meaningful opening punctuation: Spanish "¿Cómo estás?" and "¡Hola!", quotes, parentheses, ".NET" and "./script", and snippet expansions such as "@jamie" and "#tag". Stray leading punctuation from a noisy start is still removed. Capitalization and the final period now look inside quotes and brackets, so "¿cómo estás?" becomes "¿Cómo estás?" and "“hello!”" no longer gains a period.
- Personal dictionary entries can replace terms that start or end with a symbol, such as "c++", "c#", ".net" and "@work". They still never match inside a longer word.
- Names written with a decomposed accent, such as "René" and "José", are learned from corrections just like their usual spelling. The 3–32 letter limit counts visible characters, so a combining mark cannot make a one-letter word pass as a name.
- Learned words are matched to the right language by exact language code or its regional variant, so a short code can no longer pick an unrelated language.
- Polish while you are still recording no longer passes the text field's context to the later parts of a long dictation.

**Speech models**

- Deleting a downloaded speech model can no longer collide with the model being unloaded or still being prepared, and a preparation that was waiting re-checks your cancellation and any removal before it loads. If a deletion fails partway, Settings shows what is actually left on disk, including a leftover Whisper tokenizer, so the offered action and message match.
- A duplicate request to unload a model no longer crashes the app, and download progress never jumps backwards.
- Preparing cross-language translation in Settings → Dictation now ties each download to the exact language pair, ignores stale results when you switch languages mid-download, and reports download failures instead of failing silently. The Prepare button only appears when a language pack is supported and not yet downloaded.

**Settings, setup and accessibility**

- App icons in Settings → Apps and the app picker load through one shared cache, which prevents repeated scans of `/Applications`, lost browsed-app entries and stale icons flashing in reused rows.
- Setup leaves unsupported macOS languages out of the language choices and scrolls the speech engine list cleanly when experimental engines are on. The Scratchpad opens centered, with its placeholder hidden from VoiceOver.
- VoiceOver labels were added to the "Languages you speak" Edit button, the icon-only remove buttons in Settings, and the Standing Instruction editor.
- The Shortcuts action for transcribing an audio file is now available in English and Dutch, "Speech Engine" is worded the same everywhere, and unused strings were removed.

## [4.3.1] - 2026-12-14

### Fixed

- Updated FluidAudio from 0.18.3 to 0.18.7. The update repairs missed speech near the end of long Parakeet recordings, preserves the final audio frame in Unified dictation, and improves custom vocabulary matching around punctuation. It also corrects how Meeting Notes groups speaker segments.
- Custom vocabulary now repairs missing or damaged tokenizer and vocabulary files. A healthy model cache works offline.
- Language-switch suggestions for Parakeet, Parakeet Ultra and Unified now offer only the 25 languages their models support.
- Experimental Unified dictation retries a short recording that returned no words when its audio rises above the noise floor. This recovers brief replies such as “Hi” and “Oui” after the speech SDK update.

## [4.3.0] - 2026-11-09

### Changed

- **Text appears much sooner after long dictations.** With Parakeet Ultra and Keep my words, AI polish now works on finished sentences while you are still speaking, so letting go of the key only has to handle the last bit. In replays of 45-second dictations on an M4, the wait from release to text fell from 2.9 s to 0.4 s in English and from 4.1 s to 1.0 s in Dutch. Short dictations are unchanged. The whole recording is still transcribed for the final text, so accuracy is the same, and every polished sentence still passes the safety and coverage checks.

### Fixed

- Slow or busy apps can no longer stall insertion for many seconds. Each Accessibility request now has a time limit, instead of macOS's default of about six seconds per request, which could add up when an app was slow to answer. Typing the text itself still gets up to two seconds, so slow editors still receive it. If EchoNode cannot confirm that the text arrived, it puts the text on the clipboard and shows "Copied to clipboard" rather than risk pasting it twice.
- Vocabulary boosting works again on Apple silicon Macs running macOS 27.0.1, where the CTC model produced no output. FluidAudio is updated to 0.18.3, which also resumes interrupted model downloads and fixes repeated words where live-text windows meet. Transcripts on the English and Dutch test set are identical to 0.18.0.
- Dictating into one of EchoNode's own windows no longer waits on the Accessibility API.

## [4.2.0] - 2026-11-05

### Fixed

- Long dictations no longer lose earlier sentences or long run-on openings when you say a self-correction such as "no wait, I mean". Short, single-sentence corrections keep their existing behavior. The destructive rule was present in 4.1.0 and dates back to 0.5.0, with Dutch support from 0.12.0.
- AI polish now checks for missing sentence content, accepts sentence breaks that preserve your words and checks that text fits the model's context. AI cleanup in 0.6.0–4.1.0 had no omission guard. If a long result fails the check, EchoNode retries in separate groups, keeping rule cleanup for unsafe groups and successful edits elsewhere. Ordinary dictations still use one call.
- A safety check for every tone falls back to rule cleanup when it detects answers, followed instructions, translations, added content or reordered correction details. All 12 literal question/command fixtures were retained in the measured Keep my words and Casual modes. The check is a heuristic and can reject legitimate edits.
- Parakeet and Parakeet Ultra have corrected word timings at long-recording seams. Vocabulary boosting zeroes CTC audio padding and uses less keyword-scoring memory and CPU work through FluidAudio 0.18.0.

### Changed

- **Keep my words** is now the default AI polish style for categories without a saved tone. It removes fillers, repeats and self-corrections and fixes grammar and punctuation while keeping your phrasing. Tones you pick can still reword; saved tones are kept, and Code still defaults to Literal.
- Polish was about 24% faster at the median in a paired 405-item run on a shared Mac. On clean read speech, word error rate fell from 27.8% to 6.1%, compared with 5.6% for rule cleanup alone.
- Dictation warms the polish model while you speak and preloads voice detection after the selected Speech Engine at launch. Warm-up skips memory pressure, and turning cleanup off skips polish warm-up.
- Command Mode warms its model while you speak after an idle break. It skips warm-up under memory pressure or after a recent response, and each command still uses an independent session.
- Experimental Nemotron now uses **Unified 0.6B**, covering 25 European languages at the same 1.12-second streaming latency. Mean word error fell from 10.15% to 6.86% on 300 FLEURS real-speech clips in English, Dutch, German, French and Spanish. It needs a new download of about 0.62 GB; the name and experimental opt-in stay the same.
- Nemotron supplies real confidence scores for uncertain-word highlighting and insertion prompts. Language advice recommends selecting a language, especially for short or uncertain openings. Belarusian, Bosnian and Serbian use Auto, and the picker explains that fallback.
- Nemotron Auto improves the final transcript without rewriting live text. Mean word error fell from 8.00% to 7.11% on the same 300 FLEURS clips, with no language worse in that sample. Confident English, French and Spanish openings can trigger a final replay; short or uncertain openings keep Auto. This uses extra decoding work. Selecting a language remains the reliable choice for the empty French edge case.

## [4.1.0] - 2026-10-28

A feature release, still fully on this Mac. EchoNode can learn names from your corrections, keep recordings for a week to replay or transcribe again, undo a cleanup, suggest switching language, fall back between ranked microphones, warn about a silent microphone, and turn an existing meeting recording into speaker-labelled notes. Settings is reorganised into six shorter panes, the pill works with VoiceOver, live-text Speech Engines no longer drop the first words, and Whisper no longer depends on an iCloud-synced Documents folder. Learning from corrections and keeping recordings are both off until you turn them on.

### Added

- Meeting Notes processes an existing audio or video recording locally with speaker labels and optional draft notes. It saves a Markdown file beside the recording and adds the text to Library. You can rename speakers throughout the transcript and notes. Speaker counts and notes need checking against the recording; words without reliable speaker timings stay in the transcript under an unknown speaker. The speaker models download separately from voice lock, and a transcript is still saved if notes cannot be generated.
- **Keep recordings for 7 days**, off by default in Settings → Library. Replay a dictation or choose **Transcribe Again With** to compare another downloaded Speech Engine's result, then copy it or replace the History text yourself. Kept audio stays compressed on this Mac. Expired recordings are removed at launch and during periodic checks; deleting a History entry deletes its audio, and turning the setting off asks to delete all kept audio. Cancelled, recovered and discarded dictations are never kept.
- **Learn words from my corrections**, off by default in Settings → Words → Vocabulary. For about a minute after dictation, EchoNode checks the one field it typed into, only while that field is focused in the frontmost app. Eligible corrected names and uncommon capitalized words are added to Vocabulary, marked ✨, for use with vocabulary boosting. The field text stays in memory only; the added word is the only thing saved, and no replacement rule is created. Remove learned words individually or all at once.
- **Undo cleanup** restores the original transcript when cleanup or polish changed your words. The pill offers it for eight seconds after insertion, with an optional shortcut in Settings → Cleanup. It edits only if the same field, app, text and caret still match the insertion; otherwise it copies the original to the clipboard and tells you. History reflects a successful undo. Dictations ending with a spoken "press enter" do not offer undo.
- A language suggestion after a dictation clearly spoken in another supported language. **Switch** changes the language for future dictations without changing the inserted text; **Don't suggest** turns suggestions off until re-enabled in Settings → Dictation. Offers require at least five words and high language-detection confidence, respect app and site language overrides, and appear at most once per language per 24 hours. Auto-detect and translation's destination language do not trigger them.
- A ranked microphone list in Settings → General. EchoNode tries connected microphones in order and falls back if one disappears during recording, keeping the audio already captured. System Default follows macOS's choice, including virtual devices. Other virtual devices must be explicitly ranked; automatic last-resort choices prefer real microphones. Existing microphone preferences carry over.
- A **No sound from…** warning when input stays at digital silence for the first second. Recording continues, and the warning clears when sound arrives. Its button opens Microphone settings.
- Copy the last dictation by choosing its preview in the menu while idle. It copies the latest History text, including an undone cleanup.
- A recording timer in the pill after ten seconds, and VoiceOver announcements for recording, cancellation prompts, warnings, outcomes, undo, language suggestions and review cards.

### Changed

- Settings has six panes: **General, Dictation, Cleanup, Words, Apps and Library**. Cleanup and Words replace Text; translation, voice lock, uncertain words and experimental Speech Engines move from Advanced into Dictation. Longer explanations sit behind an ⓘ button. Existing settings are preserved, and the former Text pane reopens on Cleanup.
- Settings search jumps to and briefly highlights the matching control, waits for controls to load, and can open Library insights and individual site rules. When nothing matches, it points to Library for saved data.
- Settings → Apps shows an alphabetical icon list and one detail panel, with app category, dictation, cleanup, Speech Engine, language and browser site rules. Adding an app selects it; removing one selects its neighbour. Tone by App Category stays at the top of the list.
- Setup asks which languages you speak and limits language suggestions to those choices. Your system language and English are preselected. Existing installs keep their previous suggestion behavior until they choose languages in setup. After first setup, a pointer shows where EchoNode lives in the menu bar and reminds you of your shortcut; if the icon is hidden, an on-screen reminder appears instead.
- The menu shows a short recent outcome, with full details on hover, and offers setup when microphone permission is missing.
- Pill alerts offer a button to open microphone privacy settings or copy a dictation after clipboard fallback or failed insertion. Alerts with actions stay visible for six seconds. The pill fits its content, including Dutch labels, and shortens long microphone names to fit the screen while keeping their full names in tooltips and VoiceOver. Review cards have a clear default **Insert Anyway** button; Dutch **Discard** is now **Weggooien**. Progress labels and Library original text have stronger contrast.
- Speech Engine cards show their capabilities as text chips, and **Remove Download** is visibly destructive.
- Dictation reads field context only just before AI polish will use it, from the same focused field in the same app. Password fields, protected or uncheckable fields, and EchoNode's own windows are excluded. Context is used only in the on-device prompt and is not stored. Undo and correction learning follow the same field protections.

### Fixed

- With live-text Speech Engines, words spoken right after pressing the key, while the engine is still starting, are no longer lost.
- Cancelling while a Speech Engine is starting no longer leaves dictation stuck, and a cancelled startup can be retried without relaunching. A late finish from the cancelled startup cannot interrupt a later dictation, Command Mode or file transcription; a live-text startup that never finishes reports an error instead of blocking dictation.
- Dutch wording polished throughout the new 4.1 features: clearer microphone-ranking, meeting-notes and language-suggestion text, and “zwevende balk” instead of “pil” for the floating bar.
- Whisper's tokenizer downloads with its model into Application Support, so loading it no longer depends on a Documents folder that iCloud could offload. Existing complete local tokenizer files migrate without changing the old Documents folder. Interrupted migrations recover complete local files; fetch failures offer a retry without re-downloading model weights. Cancelling a tokenizer download stops it without reporting a download error.
- Command Mode, Transforms and Casing no longer read selections from password fields, protected fields or fields whose security cannot be checked. The pill explains that the field was not read; spoken commands generate and insert nothing there.
- Setup requires Accessibility access before continuing with the Fn shortcut, and keeps step icons and titles in consistent positions.

## [4.0.0] - 2026-10-26

A cleanup release. First run now ends with a working dictation, Settings shrinks from twelve panes to five, the menu bar menu gets short, and Esc cancels a recording. Parakeet Ultra, a more accurate post-training of Parakeet v3, becomes the default Speech Engine for new installs. Underneath are fixes to text insertion, live dictation, recovery and Whisper's offline start, and the release gate now covers every engine. Existing installs keep their settings and their Speech Engine.

### Added

- First run ends with a working dictation. Onboarding starts the chosen Speech Engine's download as soon as you pick it (Parakeet Ultra preselected, one "best for" line per engine instead of a badge comparison) and shows its progress. It skips Microphone and Accessibility steps you have already granted, adds a shortcut step (Fn by default with the Globe-key "Do Nothing" tip, hold-to-talk or toggle, and a shortcut recorder for Macs without a usable Fn key), and finishes with a "Try it" step where you dictate into a text field.
- The menu bar icon shows what EchoNode is doing: its own shape while recording and while processing, and a warning triangle when a missing permission means dictation can't work yet.
- Opening EchoNode again while it is running (Finder, Spotlight) opens Settings when nothing else is on screen, so a hidden or crowded-out menu bar icon is no longer a dead end.
- Esc cancels a recording in dictation and Command Mode: under about 3 seconds it is dropped at once, longer ones ask "Press Esc again to cancel" first. A small ✕ on the pill, shown on hover, follows the same rule. A cancelled recording is discarded entirely: nothing is transcribed, inserted or saved to History, and the crash-recovery copy is deleted. Esc is only watched while recording.
- The HUD briefly says what happened when nothing else would show it: "No speech detected", "Pasted via clipboard", "Microphone access needed" and "Couldn't insert — saved to History".
- Right-click the HUD for Settings…, Open History and Reset Position.
- Command Mode's pill carries its own glyph and a "Command" label, so it can't be mistaken for dictation.
- Parakeet Ultra as a Speech Engine: a post-training of Parakeet v3 with the same 25 languages and about 150 MB more to download. It made fewer word errors than v3 on real speech in English, Dutch, German, French and Spanish (3,605 clips), and on 1–3 minute dictations (150 recordings, equal or better in every language). It leaves an `<unk>` marker where it would put some punctuation, which EchoNode removes. In a long dictation it repeats a word at a window boundary slightly more often than v3, about once in 1,400 words.
- Settings → General → About, and the README, credit the speech models and name their licenses (NVIDIA Parakeet and Nemotron, moondream Parakeet Ultra, OpenAI Whisper, Silero, pyannote; CC-BY-4.0, MIT, OpenMDW-1.1).

### Changed

- **New installs start on Parakeet Ultra instead of Parakeet.** An install with any EchoNode setting saved (finished onboarding, a downloaded engine, a language, a shortcut) keeps Parakeet on update, as does anyone who picked an engine themselves; only a first launch with nothing set up gets the new default. Ultra no longer sits behind Settings → General → Advanced → Show experimental Speech Engines (Nemotron still does) and is listed first in the pickers.
- **Settings is five panes instead of twelve**, and the window opens on the pane you used last, each pane with its own title. **General** holds startup, sound, microphone, an **Advanced** section (the former Experimental tab: Uncertain words, "Only transcribe my voice", translation, experimental Speech Engines) and About. **Dictation** holds the shortcut, language and Speech Engine. **Text** holds Cleanup & Polish, Vocabulary, Personal Dictionary, Voice Snippets, Command Mode and Transforms. **Apps** merges per-app settings with app categories and tone, with site rules behind a disclosure. **Library** is History with an Insights strip on top; the Coach appears (collapsed) once there are at least 20 dictations in the last 30 days. Controls moved; none were removed except the two below.
- **The menu bar menu is short**: status, Start/Stop Dictation, Language ▸, Speech Engine ▸, Transcribe Audio File…, History…, Settings…, More ▸ and Quit. Command Mode, Transforms, Casing, the scratchpad, Setup & Permissions and About moved into **More ▸**. The Cleanup Intensity submenu and the two quick toggles (whispered speech, mute system audio) left the menu; they live in Settings → Text, Dictation and General. History… opens the Library.
- One **Uncertain words** picker (Off / Highlight in History / Flag after inserting / Review before inserting, in Settings → General → Advanced) replaces the three confidence switches. Each level includes the ones before it. Your existing switches carry over once, at upgrade, to the closest level (the strictest behavior you had on). The migration is one-way: the old switches are removed, so a downgrade starts with them off.
- Settings → Dictation shows one **Dictation shortcut** (Fn by default, or a custom shortcut or spare mouse button), with the other two behind "Add another shortcut…". Every source keeps its own hold/toggle/hybrid behavior. When two of your shortcuts (dictation, Command Mode, scratchpad) are the same key combination, a warning appears under the recorder as soon as you record it.
- Removed "Show live-text Speech Engines first", which only reordered two groups: Best quality is listed first, then Live text. "Show experimental Speech Engines" moved to General → Advanced.
- Each Library entry has one Copy button (the final text) instead of two near-identical icons. "Copy Original", the pre-cleanup text, moved into the entry's right-click menu next to Copy, and only appears when the original differs from the final text.
- One name for the speech recognizer everywhere: **Speech Engine** (Dutch: *Spraakengine*) in the menu, the Settings pane (formerly "Transcription"), the per-app picker (formerly "Transcription mode"), Settings search, the README and the docs.
- The HUD pill and review cards use Liquid Glass. With Reduce Transparency or Increase Contrast on they fall back to a solid surface with a firm edge.
- Switching Speech Engine frees the memory held by the engines you left. Idle engines other than the selected one are unloaded once the app is idle, and when macOS reports memory pressure (deferred while you are dictating). Downloads are untouched, and an unloaded engine reloads when next used. "Remove Download" is disabled while the app is busy, so an engine can no longer be deleted under a running dictation or transcription.
- Vocabulary boosting reuses its encoded terms and rescorer across dictations instead of rebuilding them each time; they are rebuilt when your terms, aliases or the CTC model change.
- Transcribing an audio file decodes it off the main thread, one chunk at a time, so only a chunk of the source audio is in memory, and the decode can be cancelled. A file transcription cancelled during decoding, recognition or vocabulary rescoring commits nothing: no History entry, clipboard copy or text file.
- The crash-recovery backup of a recording is written by a background queue instead of the audio thread, so a slow disk can't stall capture, and stopping a recording no longer waits on the disk. If the disk falls about a minute behind (counted across recordings), the backup stops (and is logged) while the recording carries on.
- Updated the speech SDKs and pinned them exactly: FluidAudio 0.15.5 → 0.17.7 (Parakeet long-form fixes, including dropped trailing words and seam merges; Dutch Parakeet measurably better on the synthetic benchmark), WhisperKit (argmax-oss-swift 1.0.0 → 1.1.1: crash fixes, incremental file loading) and KeyboardShortcuts 3.0.1 → 3.1.0 (macOS 27 compatibility). A clean checkout builds the exact versions the release gate validated, and `make lint` fails if the app and the validation harness disagree. FluidAudio's unused text-normalisation engine is left out, which makes the app about 22 MB smaller than it would otherwise be.
- "Check for Updates…" is hidden from the menu until the public launch brings a real updater.
- Release gate: `make validate` fails closed instead of passing a run that measured less than it claims. A missing or unreadable `baseline.json`, a baseline cell that is missing or holds a non-finite or negative WER, a clean baseline cell the run never produced, a skipped item, an engine load or recognition error, or an invalid measurement all exit 2. Required coverage is fixed before any task is built (the six engines × five languages × profile, plus the canonical corpus manifest the tasks must match) rather than taken from the baseline or a truncated task list, and results are matched to the manifest on the whole item identity (id, language, profile), so a relabelled result cannot cover a different item. The pass line reports the cells and items actually compared (30 clean cells, not the baseline's 180 total). The gate logic is a dependency-free `HarnessGate` target with offline tests (`swift test` in `Tools/ValidationHarness`), checkable without models or network. Parakeet Ultra is part of the gate. No app changes.
- Documentation: finished history moved to `docs/archive/` (the milestone record, research log, code reviews, the 2026-07-30 audit and the M44–M56 reports), `docs/ROADMAP.md` lists only open, parked and deliberately-not-pursued work, and `docs/HANDOFF.md` is a lean current-state file. The README's screenshots are retaken for the new UI and can be regenerated with `scripts/retake-screenshots.sh`.

### Fixed

- Whisper starts without an internet connection. After a relaunch it used to ask the model server for a file listing first, so an offline Mac with Whisper already downloaded could not load it. EchoNode now loads the downloaded model straight from disk and only downloads when its files are missing or incomplete. A model that won't load can be removed and downloaded again from Settings: the engine card keeps "Remove Download" next to "Download" when a prepare failed with files on disk, and the message says the model couldn't be loaded instead of blaming the connection.
- Saying "press enter" no longer sends a Return keystroke when the text couldn't be inserted or you have switched to another app since you started dictating; it used to be able to submit a form in whatever app was in front.
- Clipboard paste insertion no longer leaves your clipboard replaced by the transcript when the paste keystroke can't be sent, and no longer overwrites something you copied while the paste was settling.
- Command Mode no longer adds a personal-dictionary correction when the rewritten text failed to reach the field. The result is still saved to History.
- Cross-language dictation: when a translation fails and your original text is kept, AI polish is no longer told the text is in the target language, which could make it rewrite or translate it unpredictably.
- Apple Speech live dictation kept only the last phrase of what you said: each pause finalizes a phrase, and the transcript was replaced by the newest result, so a multi-sentence dictation could come back as a single full stop. Every finalized phrase is now kept, with its word timings and confidence data, and the batch (file) path accumulates results the same way. It also reported a recognition failure as a successful partial transcript, and a failure while finalizing left the analyzer running; errors now surface and the session is always closed.
- Starting a live dictation with a Nemotron model downloaded in an earlier session (after a relaunch, a switch from another engine, or a per-app engine override) failed instead of loading it. The model is now prepared before the session begins, and a failure to do so is reported before the microphone starts. A live dictation whose microphone failed to start no longer leaves its recognition session open.
- Dictations that hit the 20-minute maximum length stopped via a timer that cancelled the very task running the transcription. The stop path no longer inherits that cancellation, in both dictation and Command Mode.
- Voice enrollment owns the microphone exclusively: starting it during a dictation or Command Mode capture is refused in the sheet (it used to appear to start and then stop your dictation), and a dictation or Command Mode hotkey pressed during enrollment is refused with a menu bar status. Cancelling or closing the sheet at any point, including while the voice model is preparing or the embedding is being extracted, can no longer save an enrollment afterwards.
- Recovering an interrupted recording at launch holds the app busy while it transcribes, so a hotkey press during it can no longer overlap the same engine; the menu bar shows "Recovering recording…".
- Onboarding: the "Try it" step receives the dictated text directly instead of through Accessibility, which for EchoNode's own window could stall for seconds. A dictation that starts in the Try-it field is delivered there or fails; one that starts in another EchoNode window is no longer typed anywhere but kept in History (the Scratchpad still receives dictation). Picking an engine and pressing Continue right away no longer cancels its download, clicking through the engines no longer leaves several downloading at once (only the one you stay on or confirm starts), and a download that fails after you reach "Try it" shows the error with a Try Again instead of a blank line. The Fn-key hint points back to the Accessibility step, and the microphone step no longer says audio is "never stored": it explains that audio sits in a temporary recovery file while you record and is deleted when the dictation ends.
- Vocabulary boosting: if the model downloaded but its tokenizer failed to load, boosting used to stay silently disabled and show "ready" with no way to retry short of removing the model. It now reports the failure and retries on the next prepare. Settings → Vocabulary no longer claims Whisper uses your terms (it ignores them for now) or refers to two Apple Speech engines (there is one).
- Insights: the Coach stats stay current as time passes (they used to keep numbers calculated before dictations aged out of the 30-day windows), and the Library opens instantly however long your history is. The history list renders at once; the stats are computed in the background, kept between visits and refreshed when a 30-day boundary passes while the Library is open; the Coach is only calculated once you expand it. (With 10,000 dictations the stats used to take tens of seconds on the main thread.)
- Transcribing an audio file: if the text file next to the audio can't be written (read-only folder, full disk), the transcript is still saved to History and copied to the clipboard instead of being thrown away, and the menu says the file couldn't be saved. The "Transcribe Audio File" Shortcuts action no longer leaves a stray `.txt` in the temporary folder when given audio that only exists in memory.
- The menu bar menu marks the current Speech Engine and Language with the system's own checkmark instead of an image, because macOS 27 hides menu item images and the selection would otherwise have no indicator.
- The Parakeet and Whisper descriptions on the Speech Engine cards, and History's "Originally: …" raw-text line in its plain form, had no working Dutch translation and showed in English under a Dutch UI.
- The Nemotron engine no longer shows a "Confidence signal" badge: it has no usable per-word confidence.
- FluidAudio's debug logging, which includes the words it recognised, is switched off: only warnings and errors are logged, and recognised text no longer reaches Xcode's console in debug builds.

## [3.1.0] - 2026-07-30

The M58–M61 audit-seeded backlog: everything found by the 2026-07-30 full codebase audit ([`docs/archive/AUDIT-2026-07-30.md`](https://github.com/jmpijll/echonode/blob/v4.2.0/docs/archive/AUDIT-2026-07-30.md)), fixed the same day. No correctness bugs in the audit itself, but two real bugs turned up while fixing its findings (both below). M59 (the FluidAudio/WhisperKit upstream watch) stays open — trigger-based, not scheduled, since neither upstream has shipped a release yet.

### Fixed

- Settings sidebar search: typing "voice", "translate", or "coach" (either language) found nothing, even though those features exist — the search index hadn't been updated since M35. Now indexes every control added by M47/M49/M51/M54/M55.
- "Only transcribe my voice" (Settings → Experimental) verified against the full, untrimmed recording — including whatever silence sits between pressing the hotkey and speaking, or finishing and releasing it. A harness spike found this was a real risk of the app not recognizing your own voice: 1.5s of silence alone could push a genuine match's distance past the threshold used to decide "not you." Now verifies against the same trimmed audio the transcription itself uses.
- Voice lock's verification no longer briefly freezes the app while it runs — it was blocking the main thread for the whole check on every gated dictation, worse the longer the recording.

### Changed

- Documentation: a full post-`v3.0.0` codebase audit (2026-07-30, [`docs/archive/AUDIT-2026-07-30.md`](https://github.com/jmpijll/echonode/blob/v4.2.0/docs/archive/AUDIT-2026-07-30.md)) — every app source file read, dependencies checked against upstream, build/test/lint verified green (419 tests). No correctness bugs found; quality/efficiency/staleness findings scheduled as M58–M61 in the roadmap history now kept in `docs/archive/HISTORY.md`. Doc staleness the audit itself found was fixed in the same pass: `docs/ARCHITECTURE.md` still described five engines (wrong since M47's Apple Speech merge), and the README/`docs/HANDOFF.md`/`docs/ROADMAP.md` still described `v3.0.0` as pending after it had been tagged and released.
- M58 (audit small-fixes batch, 2026-07-30): the two review gates' (`LowConfidenceReviewGate`/`VoiceLockGate`) duplicated continuation/timeout machinery is now one shared `ReviewDecisionAwaiter`, which also cancels its timeout task on early resolution instead of leaving it running for up to 20s; `AppleSpeechStreamingTranscriptionEngine`'s live Float→Int16 conversion is now a bulk `vDSP` pass instead of a per-sample loop (same class of fix M25 made in `writeCAFFile`); a small duplicated `recoverPendingRecording` snippet now calls `recordOnly` instead; `RecordingRecovery` takes an injectable base directory so its spool/claim contract has real test coverage; local release DMGs now land in gitignored `dist/` instead of the repo root (the 17 pre-existing root DMGs, all already on GitHub Releases, were deleted on the owner's go-ahead). `TransformStore` gained a test file (the only SwiftData store missing one). Re-confirmed live: the M13 Dutch shortcut-recorder placeholder truncation is still present on `KeyboardShortcuts` 3.0.1 (standing flag unchanged).
- Settings → Insights no longer re-runs its full stats pass over your dictation history on every render of the tab — only when history actually changes (M61, 2026-07-30).

## [3.0.0] - 2026-07-29

M45–M57, the road to `v3.0.0` — ten milestones since `v2.8.1`: engine consolidation (M47, informed by the M46/M47 benchmark sweeps: `docs/archive/reports/M46-BENCH-REPORT.md`, `docs/archive/reports/M47-MODEL-LANDSCAPE.md`), German/French/Spanish cleanup-pipeline validation (M48), insertion-time confidence review (M49), voice lock (M51), cross-language dictation (M54), and the Dictation Coach (M55). Three real research efforts found genuine signal but didn't clear the bar to ship: M50's second-opinion ensemble spike, M52's ambient-vocabulary work (which did surface and fix a severe, pre-existing Whisper vocabulary bug along the way, see Fixed below), and M53's live-insertion research (Chrome/Safari's web content turned out unreachable via Accessibility by default). M56's wake-word research was deferred on cost/UX grounds — every real candidate needed money, a from-scratch engineering effort, or a platform-level cost (a permanent privacy indicator, no idle sleep while listening) that applies regardless of which model wins. M57 closed the arc with a full code review across everything above — two more real bugs found and fixed, see Fixed below — and confirmed the Harness 2.0 regression gate green as a hard release gate for the first time. See the "Post-v2.8.1 roadmap" section of `docs/archive/HISTORY.md` and [`docs/archive/REVIEW-2026-07-29.md`](https://github.com/jmpijll/echonode/blob/v4.2.0/docs/archive/REVIEW-2026-07-29.md) for full detail.

### Added

- Settings → Experimental gained two new toggles, both off by default: "Flag uncertain words after inserting" briefly flashes a warning in the floating pill right after a dictation with uncertain words is typed — purely informational, never delays anything. "Review uncertain dictations before inserting" pauses insertion instead, showing the raw transcript with uncertain words highlighted and waiting for you to choose Insert Anyway or Discard (a click, not a keyboard shortcut) before anything is typed. Nemotron transcripts never trigger either one — its confidence signal isn't reliable enough yet, same reason it's skipped in the existing History highlight.
- Settings → Experimental gained "Only transcribe my voice" (off by default): enroll your voice with a few seconds of speech, and any dictation that doesn't sound like you — a TV, a colleague, someone else in the room — pauses before inserting so you can choose Insert Anyway or Discard, instead of silently typing someone else's words. Validated against real speech (`docs/archive/reports/M51-VOICELOCK-REPORT.md`) before building; a small one-time model download happens the first time you enroll.
- Settings → Experimental gained "Translate dictation to another language" (off by default): speak in whatever language comes naturally and EchoNode inserts it translated into a language you pick — fully on-device via Apple's Translation framework, no cloud round-trip. Does nothing when you're already dictating in the target language. The first time you use a new language pair it needs a one-time download; a status row shows readiness and a Prepare button to do that ahead of time. Real translation quality validated first (`docs/archive/reports/M54-CROSS-LANGUAGE-REPORT.md`) across all 5 of EchoNode's languages.
- Settings → Insights gained a "Coach" section: your filler-word rate, self-correction rate, and speaking pace over the last 30 days, each compared to the 30 days before that, plus a list of the words you correct yourself on most often. Entirely local, computed from history you already have — nothing new is recorded to get this.

### Fixed

- German dictation: saying "ich meine" ("I my...") as part of an ordinary sentence — e.g. "Dann werde ich meine graue Hose anziehen" — could silently delete everything before it, because the self-correction cleanup mistook the possessive "meine" ("my") for the discourse marker "I mean." Found via M48's real-text validation (`docs/archive/reports/M48-LANGUAGE-PARITY-REPORT.md`); genuine self-corrections ("Ich meine, das muss nicht sein") still work correctly.
- Whisper engine with any saved vocabulary term (Settings → Vocabulary): dictation would silently produce nothing — no error, no text inserted — because of a bug in the underlying WhisperKit library's vocabulary-hint mechanism. Found while researching M52 (`docs/archive/reports/M52-AMBIENT-VOCAB-REPORT.md`); fixed by disabling that hint for Whisper until the upstream bug is resolved, so Whisper dictation with saved vocabulary works normally again (without the hint — the "Custom vocabulary" badge on Whisper's Settings row now reflects that honestly). Parakeet, Nemotron, and both Apple Speech engines were never affected.
- A per-app override (Settings → Per-App Settings) set to a since-retired transcription engine (the pre-M47 "Apple Speech (Streaming)") silently stopped applying at dictation time — falling back to the global default engine instead — even though the Settings picker itself kept showing the override correctly. Found in the M57 review; fixed to migrate forward the same way a matching per-site rule already did.
- Turning on both "Only transcribe my voice" and "Review uncertain dictations before inserting" (both Settings → Experimental): a dictation that triggered *both* a voice mismatch and a low-confidence warning, and was inserted anyway from the voice-mismatch prompt, could show a second, broken review panel — a blank warning with no transcript to review, instead of the actual uncertain-words review it was supposed to show. Found in the M57 review; fixed so a voice-mismatch review (either outcome) is always the only review a given dictation shows, matching the original design intent.

### Changed

- The two former Apple Speech engines are now one "Apple Speech": it streams your words live as you dictate and uses the batch path for file transcription — one engine to choose, not two. A previously-selected "Apple Speech (Streaming)" migrates to it automatically.
- Nemotron is now an experimental engine: it still works and stays selected for anyone using it, but it's hidden from the engine picker by default (reveal it via Settings → Transcription → "Show experimental engines"). Now that Apple Speech also streams, Nemotron is no longer the only live-streaming option, and it's the least accurate engine on real speech. No existing selection is lost.
- The Whisper engine now uses a quantized build of the same large-v3-turbo model — about 40% the download size (~650 MB instead of ~1.5 GB) with byte-identical transcription output, verified across a 448-sample benchmark. Whisper users get the smaller download automatically the next time the model is fetched.
- Settings → Transcription (and onboarding, and the menu bar's Engine submenu) now group engines into "Live text" and "Best quality" instead of one flat list, with a "Show live-text engines first" toggle to pick which group you see first. Every engine already worked for regular dictation regardless of whether it streams — this is purely about making that clearer, not a new restriction.
- Settings → Insights' Coach section no longer re-detects each history entry's language up to three times per render — found in the M57 review; same numbers, less redundant work opening the tab with a lot of history.

## [2.8.1] - 2026-07-22

M44, "Comprehensive synthetic-sample validation gate" — patch release: real bugs found and fixed, no new capability.

### Fixed

- Vocabulary boosting (custom vocabulary correction) for Parakeet and Nemotron never actually worked — two independent directory-mismatch bugs (found via M44's validation gauntlet) meant the CTC tokenizer it depends on silently failed to load on every machine, misdiagnosed in prior sessions as a network/download issue. Both fixed.
- Vocabulary boosting could also replace a correct word with an unrelated vocabulary term (e.g. "for inference" becoming "Parakeet") — tightened the acoustic matching threshold and disabled a FluidAudio-documented over-firing mechanism for short vocabularies; live-tested to eliminate every observed false positive while still recovering the real terms.
- "Transcribe Audio File…" with Parakeet selected showed a raw system error instead of "No words were recognized in that file" for audio shorter than ~300ms — now shows the same friendly message the live-dictation path already used for this case.
- Settings → Experimental's "Highlight uncertain words in History" no longer runs against Nemotron transcripts — Nemotron's confidence signal is a hardcoded constant in FluidAudio's own code, not a real per-word measurement, so the highlighter could never have found anything for it; the description text and its Dutch translation were also corrected to stop claiming otherwise.

### Changed

- Nemotron now logs a diagnostic warning (not user-visible) when it returns an empty transcript after processing enough audio that genuine silence is implausible — a real, reproduced failure mode found via M44's validation gauntlet (isolated to specific synthesized-voice audio, not a language-support gap). Root cause isn't understood well enough yet for an automatic fix.

## [2.8.0] - 2026-07-21

M39, "Apple Speech real streaming" — minor release: a genuine new capability, plus an app-wide redesign of how engines are presented.

### Added

- A fifth transcription engine, "Apple Speech (Streaming)" (M39): the same on-device Apple Speech engine as "Apple Speech," but streamed live — text grows in the recording pill as you speak, the same live-text experience Nemotron already offers. Supports custom vocabulary and the per-word confidence signal, same as every other engine.

### Changed

- Engine names across Settings, onboarding, and Per-App Settings now match their underlying model ("Parakeet," "Whisper," "Nemotron," "Apple Speech") instead of vague marketing labels ("Fast," "Multilingual," "Live (Beta)," "Instant") — with two engines now sharing "Apple Speech" as a base name, a fuzzy adjective could no longer tell them apart on its own.
- Every engine now shows a row of small badges (live text, custom vocabulary, confidence signal, no download) — lit when supported, dimmed with a hover explanation when not — instead of describing capabilities only in prose. Hovering a badge now actually shows its explanation.
- Settings → Transcription no longer has a separate mode picker above the engine list — each engine card is itself the selector.
- Every engine's description now stands on its own (no more "a little slower" or "the same as X" that only made sense read right after another card).
- The menu bar now has a quick "Engine" switch (next to the existing "Language" one) plus "Cleanup Intensity" and the whisper-mode/mute-system-audio toggles — all at the top level, no nested submenu, matching every other menu item's depth.

## [2.7.1] - 2026-07-20

M38.1, "Two bugs found while verifying M38" — patch release: fixes, not new capabilities.

### Fixed

- Instant (Apple Speech) failed every transcription whenever a specific dictation language was selected instead of "Auto-detect" — a real, severe bug (not just an occasional miss). Fixed.
- "Transcribe Audio File…" never used your saved vocabulary terms (Settings → Vocabulary) for any engine, silently, since that feature shipped. Now it does, for all four engines, the same as live dictation already did.

## [2.7.0] - 2026-07-19

M38, "Apple Speech vocabulary boosting" — minor release: a genuine new capability.

### Added

- Instant (Apple Speech) now uses your saved vocabulary terms (Settings → Vocabulary) to bias recognition toward names and jargon it commonly mishears — the same terms Fast, Multilingual, and Live (Beta) already use, now covering all four engines. No extra download, applied immediately. Partial, not guaranteed, like every other on-device biasing mechanism in EchoNode.

## [2.6.1] - 2026-07-19

M37, "Fix Nemotron's leaked `<unk>` token" — patch release: a fix, not a new capability.

### Fixed

- Live (Beta) dictation could occasionally leak a literal `<unk>` token into the transcript between sentences — a real artifact from the model's own vocabulary that wasn't being filtered out, unlike the language tags it already strips. Fixed.

## [2.6.0] - 2026-07-19

M36, "Universal language auto-detect" — minor release: a genuine new capability. Every transcription engine now gets a real detected-language signal, not just the two that already had one.

### Added

- Fast (Parakeet) and Instant (Apple Speech) — previously with no language auto-detection at all — now get one, computed from the transcript's own text after transcription finishes. Multilingual (Whisper) and Live (Beta)'s own detection is now cross-checked the same way, so a wrong or uncertain signal from either no longer goes unquestioned.

## [2.5.0] - 2026-07-19

M35, "Settings window redesign" — minor release: the sidebar's inline search is a genuine new capability, alongside the reorganization itself. Replaces the classic top icon toolbar (widened four times across M13/M18/M22/M34 as tabs were added) with a native macOS-style sidebar, matching current System Settings.

### Added

- Settings has a real search field at the top of the sidebar, like System Settings — type to narrow the list to matching tabs, with the specific setting that matched shown underneath.

### Changed

- Settings now navigates via a left sidebar with colored icon tiles, like System Settings, instead of a row of toolbar icons across the top. All 12 tabs and their content are unchanged — only how you get between them.
- The Settings window is narrower by default (800pt vs. the previous 960pt) — a sidebar has no equivalent to the toolbar's "ran out of room" ceiling, so it no longer needs to widen every time a tab is added.
- The sidebar can no longer be collapsed, and the window is now a fixed size instead of resizing on every tab switch.

### Fixed

- The Experimental tab (added in 2.4.0) was missing its Dutch translations entirely — Dutch-language users were seeing raw English text ("Experimental", the toggle label, and both explanatory paragraphs). Now translated.

## [2.4.0] - 2026-07-19

M34, "Universal per-word confidence signal" — minor release: a genuine new capability. The first feature to land behind a new **Settings → Experimental** tab: a place for capabilities that are real but not yet validated by the planned 100-sample test pass (M44), so they can be tried without being presented as production-ready. Part of the M33 research arc — see `docs/archive/RESEARCH.md`/`docs/archive/HISTORY.md`.

### Added

- Every transcription engine (Parakeet, Whisper, Instant, Live) can now report how confident it was about each word it heard — previously only computed internally by two of the four engines and never surfaced.
- Settings → Experimental (new): a "Highlight uncertain words in History" toggle. When on, words an engine was unsure about are highlighted in the original (pre-cleanup) transcript shown in Settings → History, making real recognition problems easy to spot at a glance. Off by default.

## [2.3.0] - 2026-07-19

M32, "Hotkey ergonomics & engine guidance" — minor release: two genuine new capabilities. Part 1 matches VoiceInk's own shipped per-shortcut Toggle/Push-to-Talk/Hybrid design (PR #579), confirmed by reading its merged diff before implementing. Part 2 builds the lower-risk half of the engine-guidance research (better in-app comparison); real content-aware auto-routing was researched but deliberately deferred to its own future milestone (M33) — see `docs/archive/RESEARCH.md`/`docs/archive/HISTORY.md`.

### Added

- **Hybrid** hotkey behavior: a quick tap toggles recording on and off, while holding the key down for at least half a second behaves like Hold to talk, stopping the moment you release.
- Hotkey behavior (Hold to talk / Toggle / Hybrid) is now set independently for the Fn key, the custom keyboard shortcut, and the spare mouse button, instead of one setting applying to all three. Anyone upgrading keeps their prior choice on all three sources.
- Settings → Transcription now shows every engine's tradeoff summary side-by-side, instead of only the currently-selected engine's — a real comparison instead of one you only see after picking.
- A new onboarding step lets you compare and pick your default transcription engine during first-time setup, instead of silently landing on Parakeet without ever seeing the alternatives.

## [2.2.1] - 2026-07-19

M31, "Whisper hallucination guard" — patch release: a fix, not a new feature. Reproduced live against the real Whisper large-v3-turbo model before fixing. See `docs/archive/RESEARCH.md`'s newest entry.

### Fixed

- The Multilingual (Whisper) transcription mode could occasionally fabricate a repeated stock phrase (most commonly "Thank you.") in place of a long, quiet stretch of audio — most likely to affect file transcription of longer recordings with pauses. A defensive filter now collapses this kind of repetition loop automatically.

## [2.2.0] - 2026-07-19

M30, "Scriptability lite" — minor release: a genuine new feature. Reading the real macOS 26 App Intents SDK settled the mechanism before any code was written; a real `shortcuts run` against the actual running app confirmed it behaves as documented. See `docs/archive/RESEARCH.md`'s newest entry.

### Added

- Three Shortcuts/Spotlight/Siri actions: **Start Dictation**, **Stop Dictation**, and **Transcribe Audio File** — all run in the background without switching away from whatever app you're using, so you can trigger EchoNode from a keyboard shortcut, an Automation, or a script without it stealing focus. "Transcribe Audio File" returns the transcript text directly, so it can chain into further Shortcuts steps.

## [2.1.0] - 2026-07-19

M29, "Standing instructions" — minor release: a genuine new feature (unlike M26–M28's patches), plus a bundled fix for a pre-existing bug found while testing it against the real on-device model. See `docs/archive/RESEARCH.md`'s newest entry.

### Added

- A "Standing Instruction" field in Settings → AI Polish: an always-on style preference (e.g. "never use em dashes," "always write numbers as digits") applied to every AI polish, on top of tone and cleanup intensity.

### Fixed

- The "Excited" tone option (Settings → AI Polish → Tone by App Category) could leak a "Sure! Here's the rewritten text:"-style preamble directly into your dictated text — a pre-existing bug, live since `v0.6.0`, unrelated to the new Standing Instruction feature. Found and fixed as part of this milestone's own testing.

## [2.0.3] - 2026-07-19

M28, "Mute-audio robustness" — patch release: a fix, not a new feature. Research confirmed one real bug by direct code reading and defended against a second, driver-level one that isn't reproducible on this machine's own hardware. See `docs/archive/RESEARCH.md`'s newest entry.

### Fixed

- "Mute system audio while dictating" could get permanently stuck unable to unmute after a single failed unmute attempt, since the failure was silently forgotten instead of retried — it now retries automatically before the next dictation until confirmed successful, and also restores the device's exact volume level as an independent safety net alongside the mute toggle.

## [2.0.2] - 2026-07-19

M27, "Insertion & capture bulletproofing" — patch release: a fix, not a new feature (see `docs/archive/HISTORY.md`'s versioning note). Research found one real, confirmed gap and ruled out two other suspects with direct measurement rather than assumption. See `docs/archive/RESEARCH.md`'s newest entry.

### Fixed

- Dictated text, a Command Mode rewrite, or a Transform/Casing result could land in the wrong app or field if you switched windows while EchoNode was still processing (transcribing, AI-polishing, or rewriting) — insertion now targets the exact field that was focused when you finished speaking or triggered the action, not whatever happens to be focused once processing completes. The clipboard-paste fallback now also declines to paste if the frontmost app changed in the meantime, rather than risk delivering text into an unrelated app.

## [2.0.1] - 2026-07-19

M26, "Live (Beta) fix & finish" — patch release: a fix, not a new feature. A research spike (real `say`-generated audio through the real `StreamingNemotronMultilingualAsrManager` and this machine's already-downloaded model) found the parked v1.2.0 Auto-detect bug's real, reproducible mechanism: word loss at the very start or end of a streaming session, not the AI-polish language-hint assertion originally suspected. See `docs/archive/RESEARCH.md`'s newest entry for the full sweep data.

### Fixed

- Live (Beta) dictation could lose its first spoken word (and occasionally more) when speech began the instant a session started, with no silence beforehand — every streaming session is now primed with a short silence buffer first.

### Changed

- The AI-polish language hint no longer asserts a language auto-detected from speech as a certainty the way it does for a language the user explicitly selected — it's now presented as a likely guess the model should override if the actual words disagree.

## [2.0.0] - 2026-07-17

M25, "v2.0 readiness" — mirrors M14's role ahead of `v1.0.0`: a review-and-polish milestone closing out the M15–M24 arc, not a new feature. EchoNode has been feature-complete with a steadily growing feature set since `v1.0.0`; this release folds in a full code review across every file shipped through M15–M24 (five confirmed bugs found and fixed), a fresh Wispr Flow / category parity check, a documentation pass fixing real staleness in `docs/ARCHITECTURE.md` and elsewhere, and refreshed README screenshots. See [`docs/archive/REVIEW-2026-07-17.md`](https://github.com/jmpijll/echonode/blob/v4.2.0/docs/archive/REVIEW-2026-07-17.md) for the full review, [`docs/archive/RESEARCH.md`](docs/archive/RESEARCH.md) for the parity findings, and the [README](README.md) for the current full feature set.

### Fixed

- A very quick press-and-release with the Live (Beta) engine selected could leave the microphone running (with the recording pill stuck on screen and system audio still muted, if that option is on) with no way to stop it short of quitting — the begin and end of a streaming dictation could race each other.
- Vocabulary boosting (Settings → Vocabulary) silently stopped working after every app restart: its model was only ever loaded by the enable toggle itself, so a relaunch left it inert until the setting was toggled off and on again. It now reloads at launch like the transcription engines do.
- Starting or ending a dictation while a browser was the frontmost app paid a needless synchronous round trip into that browser (and could stall if the browser was busy) even when no site rules exist — now the browser is only consulted when there are actually site rules to match.
- Each dictation transcribed with the default (Fast/Parakeet) engine was subtly influenced by the previous dictation's ending — decoder state meant for continuing one audio stream was being carried across unrelated dictations. Every dictation now starts from a clean slate, matching the ASR library's own usage.
- Two simultaneous triggers of the same model download (e.g. the automatic launch download racing a Download click in Settings) could start duplicate downloads of the same files — they now share one.
- Live (Beta) audio chunks are now fed to the streaming recognizer with a guaranteed ordering, and the recording's final moments can no longer be lost to a race when a dictation ends.

### Changed

- Vocabulary boosting no longer re-reads its tokenizer from disk on every dictation, and the "Instant" engine prepares its audio measurably faster for long recordings.

## [1.12.0] - 2026-07-17

M24, "Code-aware dictation" — a "Code" app category that dictates identifiers/code more faithfully, plus a Casing menu for reliable camelCase/snake_case/PascalCase/kebab-case conversion. The tenth milestone of the post-1.0 roadmap toward `v2.0.0` (see `docs/archive/HISTORY.md`).

### Added

- New "Code" app category (Settings → AI Polish → App Categories), alongside Personal/Work/Email/Other — assign an editor/terminal/IDE to it the same way as any other category.
- New "Literal" tone, the default for the Code category: AI polish preserves exact wording, casing, and technical terms instead of rewording them.
- Dictating into an app assigned to the Code category skips the deterministic pipeline's auto-capitalize-first-letter and auto-add-trailing-period — both actively corrupt a dictated identifier ("user name" no longer becomes "User name.").
- New menu bar "Casing" submenu: convert the current text selection to camelCase, snake_case, PascalCase, or kebab-case. Fully deterministic — no AI model involved, so it works even without Apple Intelligence, unlike a saved Transform or Command Mode.

## [1.11.0] - 2026-07-17

M23, "Apple SpeechAnalyzer as a third engine" — a new "Instant" transcription mode using Apple's on-device `DictationTranscriber` (macOS 26), with no download at all for languages already provisioned by the system. The ninth milestone of the post-1.0 roadmap toward `v2.0.0` (see `docs/archive/HISTORY.md`).

### Added

- "Instant" transcription mode (Settings → Transcription): built into macOS, ready to use immediately for languages the system already has installed (English and Dutch, on a typical Mac already used for dictation) — a real download only kicks in the first time a genuinely new language is used with it.

## [1.10.0] - 2026-07-17

M22, "ASR-level custom vocabulary" — a new Settings → Vocabulary tab lets you save names or jargon the transcript often gets wrong, corrected using real acoustic evidence (Parakeet, Live (Beta)) or a decode-time hint (Whisper) rather than the after-the-fact text find/replace the Personal Dictionary already offered. The eighth milestone of the post-1.0 roadmap toward `v2.0.0` (see `docs/archive/HISTORY.md`).

### Added

- Settings → Vocabulary (new 11th tab): an opt-in "Enable vocabulary boosting" toggle plus a saved-term list (each with optional aliases for common mishearings). Off by default — turning it on downloads a one-time ~97.5 MB auxiliary model for Parakeet/Live (Beta); Whisper uses its own already-loaded tokenizer immediately, no extra download.
- For Parakeet (default engine) and Live (Beta) streaming: acoustic CTC-based rescoring, run once a dictation finishes (on the complete audio and the transcript's own token timings) — catches a misheard name however it got mangled, not just a specific wrong spelling you'd have to already know to list in the Dictionary.
- For Whisper: your saved terms become a decode-time prompt hint (no second model, no extra pass) — a softer nudge than the acoustic path, but immediate and free.

### Fixed

- `project.yml`'s `MARKETING_VERSION` was left at `1.8.0` after the M21/`v1.9.0` tag (every prior release had bumped it) — corrected, and the built app's own reported version was verified against the fix.

## [1.9.0] - 2026-07-17

M21, "More cleanup-pipeline languages" — the deterministic cleanup pipeline (filler words, self-correction, the "press enter" command, spoken-list formatting) now recognizes German, French, and Spanish cue words, not just English and Dutch (M12). The seventh milestone of the post-1.0 roadmap toward `v2.0.0` (see `docs/archive/HISTORY.md`).

### Added

- Conservative German/French/Spanish cue-word tables for all four cleanup-pipeline stages, built to the same false-positive-avoidance bar M12 set for Dutch — e.g. German "um" (a common preposition) is deliberately excluded from the German filler-word list, and Spanish "este" (a common demonstrative) is excluded from the Spanish one. **Not yet verified by a native speaker of any of the three languages** — flagged for correction from real-world beta-tester reports rather than blocking on a native-check precondition that wasn't available this session; see `docs/HANDOFF.md`'s M21 entry.
- German, French, and Spanish were already selectable as transcription languages (Parakeet v3 supports all three, ADR 0002) — this milestone is the cleanup pipeline catching up to that existing ASR support, not a new language becoming dictatable for the first time.

## [1.8.0] - 2026-07-16

M20, "Whisper mode" — a new Settings → Dictation toggle recognizes quiet/whispered speech that the default voice detection would otherwise treat as pure silence. The sixth milestone of the post-1.0 roadmap toward `v2.0.0` (see `docs/archive/HISTORY.md`).

### Added

- "Recognize whispered speech" (Settings → Dictation): when enabled, uses a far more permissive voice-detection threshold so genuinely whispered speech is captured at all, instead of being silently dropped. Off by default — turn it on before dictating quietly in a shared space; leaving it on all the time may pick up more background noise as speech. Verified against a real whispered recording: the default threshold missed it completely, this setting recovered the full transcript.

## [1.7.0] - 2026-07-16

M19, "Per-URL browser overrides" — Per-App Settings now supports site-specific rules for Safari and Chromium-based browsers, so a single browser can carry different dictation settings per site (e.g. always disable dictation on a banking site, or use a different tone on a work wiki than the rest of the browser). The fifth milestone of the post-1.0 roadmap toward `v2.0.0` (see `docs/archive/HISTORY.md`).

### Added

- Site rules (Settings → Per-App Settings, nested under a recognized browser's own override): add a site pattern (e.g. `gmail.com`) with its own disable/cleanup-intensity/transcription-engine/language settings, which win over that browser's own override whenever the current tab matches. A "Detect Current URL" button fills in the pattern from whatever page the browser currently has open, rather than requiring it to be typed by hand.
- Recognizes Safari and the Chromium family (Chrome, Brave, Edge, Vivaldi, Opera, Arc) via each browser's own AppleScript scripting support — Firefox does not expose its current tab this way and isn't supported. The first time EchoNode reads a browser's URL, macOS asks for one-time Automation permission for that specific browser, the same way it already asks for Microphone/Accessibility access.

## [1.6.0] - 2026-07-16

M18, "Local Insights" — a stats view over the history store that already has the data, all local, no telemetry. The fourth milestone of the post-1.0 roadmap toward `v2.0.0` (see `docs/archive/HISTORY.md`).

### Added

- Insights (Settings → Insights, new tab): words dictated, total dictation time, an estimated time saved vs. typing (assuming a 40 words-per-minute typing speed), and a per-app breakdown, all computed from history entries already on disk. Counts only entries with a real recorded audio duration — live dictation and file transcription; Command Mode instructions and Transforms don't track a duration today, so they're excluded rather than counted as free words.

## [1.5.1] - 2026-07-16

A Dutch-localization quality pass, not a new milestone. Several `nl` strings across Settings, onboarding, and status messages read as too literal/calqued from the English source rather than natural Dutch — fixed roughly 20 of them (e.g. "Annuleer" → "Annuleren" to match the standard macOS button-label convention; "Cleanup intensity" → "Opschoonniveau" instead of a stiff compound; "Granted"/"Not granted" now use "Toegestaan"/"Niet toegestaan" for consistency with the rest of the permission UI; a few sentences with English idioms translated word-for-word, like "one key away," were reworded to a natural Dutch equivalent). No user-facing English text or app behavior changed.

## [1.5.0] - 2026-07-16

M17, "File transcription (lite)" — transcribe an existing audio file from the menu bar, reusing whichever engine/language dictation is already configured to use. The third milestone of the post-1.0 roadmap toward `v2.0.0` (see `docs/archive/HISTORY.md`).

### Added

- "Transcribe Audio File…" (menu bar): pick an audio file (mp3, wav, m4a, aac, and other common formats), and EchoNode transcribes it with your default transcription engine — the exact same models used for dictation, no separate download. The result is written to a sibling `.txt` file next to the source (numbered to avoid overwriting an existing file with the same name), copied to the clipboard, and recorded to History with its real duration. Deliberately *lite*: one file at a time, plain text out — no batch folders, no subtitle export, no diarization.

## [1.4.0] - 2026-07-16

M16, "Transforms" — saved, named rewrite instructions runnable from the menu bar without speaking them each time, extending the Command Mode plumbing from M7. The second milestone of the post-1.0 roadmap toward `v2.0.0` (see `docs/archive/HISTORY.md`).

### Added

- Transforms (Settings → Transforms, new tab): save a name and a rewrite instruction once (e.g. "Summarize" → "Summarize this in one sentence"), then apply it to any selected text from a new "Transforms" submenu in the menu bar — no need to speak the instruction the way Command Mode's own hotkey requires. Requires a selection; unlike spoken Command Mode, there's no "generate inline" fallback when nothing is selected. Respects the same Per-App Settings "Command Mode disabled for this app" override as spoken Command Mode.

## [1.3.0] - 2026-07-16

M15, "capture control & reliability" — the first milestone of the post-1.0 roadmap now that it's restructured into numbered milestones building toward `v2.0.0` (see `docs/archive/HISTORY.md`). Three independent capture-layer improvements, bundled the way M2 originally bundled several capture features into one milestone.

### Added

- Microphone control (Settings → General): pick a specific input device instead of always following whatever macOS considers the system default, or turn on "Prefer built-in microphone" to automatically avoid a Bluetooth headset — a Bluetooth mic as the default input is the single most common hardware complaint across this category, since macOS quietly drops to low-bandwidth call-quality audio and transcription accuracy collapses with no explanation.
- Mouse button push-to-talk (Settings → Dictation): bind an extra mouse button (a multi-button mouse's side/back buttons — left, right, and middle click stay reserved for their normal use) to start/stop dictation, alongside the Fn key and the existing keyboard shortcut. Off by default; shares the same hold-to-talk/toggle behavior and Accessibility requirement as the Fn key.
- Mid-dictation crash recovery: while a dictation is recording, its audio is also spooled to disk as a safety net, on top of (not instead of) the normal in-memory capture. If EchoNode crashes or is force-quit mid-recording, the next launch recovers that audio, transcribes it, and files it straight to History — never inserted anywhere, since there's no real "frontmost app" context left after a fresh launch — surfaced via the normal menu bar status line rather than a launch-time dialog.

### Known limitation

- Crash recovery always treats recovered audio as plain dictation, even if the crash happened during a Command Mode recording — Command Mode's real context (the original text selection at the time) isn't recoverable either way, so this is a deliberate simplification, not an oversight.

## [1.2.0] - 2026-07-16

Live streaming transcription — the "Bigger bets" roadmap item, researched and built the previous day, tagged after a real on-device pass turned up two rough edges tracked below. See `docs/archive/RESEARCH.md`'s three-part v1.2 entry for the full research trail (an initial candidate was tested and rejected before this one).

### Added

- A new "Live (Beta)" transcription option (Settings → Transcription): speak, and your words appear in the recording pill as you say them, instead of only after you release the key. Opt-in — Parakeet stays the default engine. Supports English, Dutch, and more; downloads its own model (~640 MB) the first time you select it, and — like the other two engines — can be removed later from the same tab to reclaim the space.
- As a side effect of the above, dictating with the Live engine and no explicit language selected now gives AI polish a real signal for which language you're speaking, the same way Whisper's auto-detect already did — closing a gap that's existed since v0.9.1 for the every-other-engine "auto-detect" combination.

### Known limitations (Live (Beta) engine, Auto-detect specifically)

Found in real on-device testing right after tagging this release, and still being actively investigated — not yet fixed. If you hit either of these, it's a known, tracked issue, not a sign something's broken; if you can, note whether Auto-detect or an explicit language (English/Dutch) was selected when it happens, since that distinction is the main open question:

- **The detected language can be wrong.** With Auto-detect selected, the Live engine's language guess comes from a soft hint over a very small first slice of audio (no hard language lock), which testing has already shown can be wrong (e.g. an English "Hello" transcribed in place of a spoken "Hallo" during earlier synthesized-audio testing) — real speech has now reproduced a version of this too.
- **The first word(s) of a dictation can be missing from the final text, even though they appeared correctly in the live pill while speaking.** Traced so far to somewhere in the cleanup/AI-polish step, not to audio capture or the speech engine itself (the raw transcript behind the live pill and the raw transcript handed to cleanup are provably identical) — leading theory is that a wrong detected-language guess feeds AI polish a wrong "the input is in X" instruction, which can then mishandle text it doesn't recognize as that language. Selecting an explicit language instead of Auto-detect may avoid this — not yet confirmed.

### Changed

- Local development builds now sign with the project's Developer ID certificate instead of ad-hoc ([ADR 0008](docs/decisions/0008-developer-id-signing-for-local-builds.md)) — Microphone and Accessibility permissions now persist across rebuilds when building from source on a machine with the certificate. Building without it still works via an explicit `CODE_SIGNING_ALLOWED=NO` override (documented in the Makefile); CI and the release pipeline are unaffected.

## [1.1.0] - 2026-07-15

The first post-1.0 release: all four items from `docs/archive/HISTORY.md`'s "near term" post-1.0 roadmap tier, done in one phase the same day as `v1.0.0`.

### Added

- A dictation or Command Mode recording now stops itself automatically after 20 minutes (matching Wispr Flow's own cap) instead of recording indefinitely — protects against a stuck key or a forgotten toggle-mode recording growing the in-memory audio buffer without bound. The recording ends exactly as if you'd released the key or toggled it off; whatever was said up to that point is still transcribed and inserted normally.
- The recording pill can now be dragged anywhere on screen — click and drag it like any other window. Double-click it to put it back in its default position. Its position is remembered across launches.
- The menu bar now has a "Language" submenu (next to Start Command Mode) that mirrors the Dictation settings tab's language picker, with a checkmark on the current selection — switch languages between dictations without opening Settings.
- A downloaded transcription model can now be removed to reclaim disk space — "Remove Download" on its row in Settings → Transcription, with a confirmation dialog. If you switch back to it (or a per-app override needs it), it downloads again automatically, exactly like the first time.

## [1.0.0] - 2026-07-15

The first stable release. EchoNode has been feature-complete since `v0.9.0`; this release folds in M14 ("v1.0 readiness," the fourth milestone from the [2026-07-15 full review](https://github.com/jmpijll/echonode/blob/v4.2.0/docs/archive/REVIEW-2026-07-15.md)) plus a final pre-1.0 review pass ([`docs/archive/REVIEW-2026-07-15-FINAL.md`](https://github.com/jmpijll/echonode/blob/v4.2.0/docs/archive/REVIEW-2026-07-15-FINAL.md)) that re-verified the app end to end, checked feature parity against Wispr Flow, and fixed two small remaining gaps. See the [README](README.md) for the full feature set and [`docs/archive/HISTORY.md`](docs/archive/HISTORY.md) for what's planned next.

### Added

- A "Check for Updates…" menu bar item opens the [Releases page](https://github.com/jmpijll/echonode/releases) in the browser. There's no automatic in-app check — see [ADR 0007](docs/decisions/0007-manual-update-check-not-automatic.md) for why (the repo must stay private, which rules out an anonymous version check or Sparkle).
- README now includes a Screenshots section (menu bar, Dictation/AI Polish/About settings tabs) and an FAQ covering connectivity, privacy, permission re-granting, app compatibility, Apple Intelligence fallback, supported languages, and updates.

### Fixed

Small gaps found in the 2026-07-15 final pre-1.0 review pass ([`docs/archive/REVIEW-2026-07-15-FINAL.md`](https://github.com/jmpijll/echonode/blob/v4.2.0/docs/archive/REVIEW-2026-07-15-FINAL.md)):

- The app picker now also finds apps that live one folder deep — Terminal, Disk Utility, and the rest of `/System/Applications/Utilities`, plus apps grouped in vendor folders inside `/Applications` — instead of only apps at the top level of the standard application directories.
- Searching dictation history now also matches the original, pre-cleanup text — previously a word you actually said (but cleanup or AI polish rewrote) couldn't be found, even though that original text is stored and shown.

## [0.13.1] - 2026-07-15

Same-day follow-up to `v0.13.0`'s app picker, based on direct owner feedback that the initial design still exposed a technical concept ("app identifier") end users shouldn't need to know.

### Changed

- The app picker for bundle-ID fields (AI Polish app categories, Per-App Settings) is now a real dropdown: a button showing the chosen app's icon and name, which opens a small panel with a live search filter over every installed app plus a "Browse for App…" option (a real Finder-style picker) for the rare app not found automatically. The bundle identifier itself is no longer shown to or typed by the user anywhere in this flow.

## [0.13.0] - 2026-07-15

M13, "native polish" — the third milestone from the 2026-07-15 full review ([`docs/archive/REVIEW-2026-07-15.md`](https://github.com/jmpijll/echonode/blob/v4.2.0/docs/archive/REVIEW-2026-07-15.md), §4): closing the gap between "works" and "feels finished."

### Added

- Settings window now sizes itself per tab (measured against each tab's real content) instead of one fixed height for all eight — short tabs no longer sit in a mostly-empty window, and taller tabs have more headroom for added content.
- Bundle-identifier fields (AI Polish app categories, Per-App Settings) now show live suggestions with the app's icon and name as you type, instead of requiring you to already know or go look up the exact identifier — still a plain text field underneath, so pasting a known identifier directly still works. Existing per-app entries now show the app's name instead of its raw identifier where it can be resolved.
- The menu bar icon now pulses while recording or processing, instead of staying static regardless of what the app is doing.
- The About tab shows the app's real icon instead of a generic placeholder glyph.
- Dictation history rows now show which app a dictation went to, how long it took, and which engine transcribed it — all of which were already being recorded but never shown. A dictation with a different pre-cleanup version now has its own "copy original text" button alongside the existing copy button.
- The scratchpad shows placeholder text when empty instead of a bare, unexplained rectangle.
- A model download that's finished fetching files but is still loading into memory now shows "Finishing setup…" instead of a progress bar stuck at 100% with no further feedback.

### Fixed

- The HUD recording pill no longer briefly flashes its idle content for one frame right as a dictation or Command Mode finishes.
- Assigning an app to an AI Polish category it's already assigned to no longer creates a silent duplicate entry — it now updates the existing one.

### Known limitation

- The Dictation tab's two unbound keyboard-shortcut recorders (Custom shortcut, Command Mode shortcut) still show truncated placeholder text in Dutch. This is a hardcoded 130pt width inside the third-party `KeyboardShortcuts` package's own recorder control (confirmed by reading its source and testing directly), with no public way to override it from this app's code — not fixed in this pass; see `docs/HANDOFF.md`.

## [0.12.0] - 2026-07-15

M12, "Dutch-first dictation quality" — the second milestone from the 2026-07-15 full review ([`docs/archive/REVIEW-2026-07-15.md`](https://github.com/jmpijll/echonode/blob/v4.2.0/docs/archive/REVIEW-2026-07-15.md), §3). The deterministic cleanup pipeline (filler words, self-correction, the "press enter" command, spoken-list formatting) only ever recognized English cue words, even though the app is localized in Dutch and the default engine was chosen partly for Dutch support. Real Dutch dictation history showed every one of these gaps.

### Added

- Filler-word removal now recognizes Dutch fillers ("eh", "ehm", "uhm", "euh") in addition to the existing English ones.
- Self-correction resolution ("no wait, I mean…") now recognizes Dutch correction cues ("nee wacht", "ik bedoel", "beter gezegd", and others).
- The "press enter" spoken command now also works in Dutch ("druk op enter"/"druk op return"), and additionally recognizes a bare "Enter" spoken as its own sentence between lines — the exact pattern found in real Dutch dictation history, where "enter" (unlike in English) isn't an ordinary word that could be meant literally.
- Spoken-list formatting now recognizes Dutch ordinal words ("eerst", "tweede", "derde", …) and a second, distinctly Dutch way of introducing a list item — "Op 1 staat …" ("At 1 is …") — also found in real dictation history.
- When no language is explicitly selected and the engine doesn't report a detected language (Parakeet, the default, combined with Auto-detect — the out-of-the-box configuration for every new install), the pipeline now checks for both English and Dutch cues instead of English only.
- An explicitly selected language other than English or Dutch no longer risks having its real words stripped by English/Dutch-tuned rules (e.g. German "um," a common preposition, was previously at risk of being removed as an English filler word) — these rule stages are skipped entirely for a language with no verified cue-word table.
- A dictation that's entirely a personal-dictionary/snippet cue (e.g. just "my email") no longer gets its expansion corrupted with forced sentence-casing or a trailing period.

## [0.11.0] - 2026-07-15

M11, "nothing fails silently" — the first milestone from the 2026-07-15 full review ([`docs/archive/REVIEW-2026-07-15.md`](https://github.com/jmpijll/echonode/blob/v4.2.0/docs/archive/REVIEW-2026-07-15.md)): every way the app could decline or fail without saying anything now gets a visible, friendly, localized explanation.

### Fixed

- **The "Setting up speech recognition (NN%)" status could never be shown in Dutch.** The String Catalog key didn't match the one the runtime actually generates for an interpolated whole number, so the lookup silently missed and always fell back to English. Fixed by formatting the percentage into text before it's localized, and centralized into one shared message so this can't drift out of sync again.
- **Stray leading punctuation from the speech engine no longer survives cleanup.** The ASR engine occasionally transcribes a leading noise segment as a stray ". " before the real sentence — visible in real dictation history (e.g. ". How many sandwiches do you want today?"). The cleanup pass now strips it.
- **Pressing the dictation or Command Mode hotkey without microphone access now says so**, instead of silently doing nothing — the menu bar shows "Microphone access is needed…" with where to grant it.
- **A failure to start recording (e.g. no input device, or another app has exclusive use of the microphone) now shows a clear status** instead of the hotkey looking like it did nothing.
- **Quitting EchoNode while a recording is in progress no longer leaves system audio muted.** The Quit menu item now stops any in-progress capture and unmutes before the app exits.
- Long dictated text or a raw system error message in the menu bar's status line is now truncated, so an unusually long result or error can no longer stretch the menu.
- The menu bar no longer shows a status from an earlier session as if it just happened — it now only appears for 10 minutes after the fact.
- **Clear All (Settings → History) now asks for confirmation before deleting every dictation** — previously one click, no undo.

## [0.10.1] - 2026-07-12

### Fixed

- **Three of the eight Settings tabs (Per-App Settings, History, About) were invisible**, tucked behind a "more toolbar items" overflow menu — the window was too narrow for all 8 tab icons. Widened the window so all 8 tabs show directly at the top, same as before.
- **The App Categories section (AI Polish tab), and the "add new" rows on the Dictionary and Per-App Settings tabs, were invisible.** The Settings window doesn't resize itself when switching tabs — it kept whatever size it had from the first tab shown (General, a short one), silently clipping the bottom of taller tabs with no visible scrollbar. Gave the window a fixed height tall enough for the tallest tab (AI Polish) to show in full.
- **Several text fields (App identifier, dictionary Say/Insert-instead, snippet Say/Expands-to) had no visible border or background**, making them indistinguishable from plain text at a glance even though they were always clickable and typeable. All now use the same rounded-border style as the History tab's search field.
- Settings/onboarding windows now more reliably receive real keyboard focus when opened — briefly shows a Dock icon while the window is open (a known trade-off other menu-bar utilities use for this exact `LSUIElement` limitation), reverting once it closes.

## [0.10.0] - 2026-07-12

M10, "Localization" — a minor release: the interface ships in Dutch as well as English.

### Added

- Localization: EchoNode's interface now speaks Dutch as well as English, matching whichever language macOS is set to (System Settings → General → Language & Region) — no in-app language switcher needed, and it falls back to English on any other system language. Covers the menu bar, onboarding, all Settings tabs, and every status message the app shows, including AI polish's language/tone names.
- `DictationLanguage` gained a locale-invariant `englishName`, used only for the AI polish language hint — keeps that hint in English regardless of the app's own display language, since the on-device model's instructions were tuned and live-verified specifically against English language names.

## [0.9.2] - 2026-07-12

### Fixed

- **Every dictation attempt failed with "The operation couldn't be completed. (EchoNode.TranscriptionError error 0.)" after relaunching the app once a model had already been downloaded.** `ModelManager` treated its own optimistic "downloaded in a previous session" flag as proof the model was already loaded in memory, so on a fresh launch it never actually loaded the model into the running process — the first (and every) transcription then failed outright. It now checks the transcription engine's real in-memory state instead of the cached flag, so a fresh launch always loads the model for real before transcribing, same as the very first run.

## [0.9.1] - 2026-07-12

### Fixed

- **Crash on every dictation attempt**: pressing the dictation hotkey crashed the app immediately (`EXC_BREAKPOINT`/`SIGTRAP` in `AudioCaptureService`). The project's default main-actor isolation setting caused the microphone tap callback to be silently mis-inferred as running on the main actor, when it actually runs on a real-time Core Audio thread — Swift's runtime isolation checker caught the mismatch and crashed. Fixed by explicitly marking the callback `@Sendable`.
- **AI polish was translating non-English dictation to English and answering dictated questions instead of transcribing them.** Both were the on-device AI model being "too helpful" — the polish step's instructions didn't explicitly forbid either behavior. Rewrote the instructions with explicit, tested rules against translating and against answering/responding to the text, and — where the dictation language is known (either you picked one, or Whisper detected one automatically) — now tell the model that language explicitly rather than asking it to guess, which measurably improved reliability in testing.
- Also fixed a related, smaller issue found during the same testing: the AI polish output would occasionally come back wrapped in `**markdown bold**` formatting, which now gets stripped automatically (dictated text never legitimately contains markdown).
- EchoNode now starts downloading its default speech-recognition model as soon as it launches, instead of waiting for your first dictation — the first real use should no longer involve an unexpected long wait.
- If you try to dictate before that download finishes, EchoNode now tells you clearly ("Setting up speech recognition — NN%") instead of silently making you wait.

### Changed

- Reworded settings and onboarding text throughout for clarity — removed leftover technical/development-era language (e.g. the ad-hoc-signing notice in onboarding now only appears for local source builds, not the notarized release).
- The Transcription tab (formerly "Models") now shows plain-language names — "Fast (Recommended)" and "Multilingual" — instead of model names; the underlying model name is still shown in small print for anyone curious.
- Renamed "App Overrides" to "Per-App Settings."

## [0.9.0] - 2026-07-12

### Added

- Release pipeline: `.github/workflows/release.yml` builds a DMG and publishes a GitHub Release on every version tag. Signing is env-gated — with the Developer ID + notarization secrets present (as they are on this repo), releases are signed, hardened, notarized, and stapled automatically; without them, it still produces a working ad-hoc DMG with a Gatekeeper note in the release body.
- App icon: a waveform-on-gradient squircle, matching the menu bar glyph.

## [0.8.1] - 2026-07-12

### Fixed

- Dictation now reads the frontmost app's bundle identifier once per dictation and reuses it consistently for engine/language/cleanup-intensity/tone resolution, insertion targeting, and the history entry — previously it was read again after transcription and AI polish finished, so switching apps mid-processing could resolve settings against one app but record/insert against another. Command Mode was already correct; this brings dictation in line with it.
- The menu bar now shows a clear status ("Dictation is turned off for this app") when a per-app override blocks the hotkey, instead of the hotkey silently doing nothing.
- Settings → App Overrides now notes that forcing an engine you haven't used yet triggers a model download on the next dictation into that app.

## [0.8.0] - 2026-07-12

### Added

- Per-app overrides (Settings → App Overrides): disable dictation and Command Mode entirely for a given app, or force a specific transcription engine, language, or AI polish cleanup intensity while that app is frontmost — independent of the global defaults and M6's per-category tone.
- Floating scratchpad window (Option+S by default, rebindable in Settings → Dictation): a small persistent notepad. It needs no dedicated capture loop — dictation and Command Mode insert into it exactly like any other app's text field.
- Sound feedback (Settings → General): short chimes mark recording start/stop; on by default.
- Mute system audio while dictating (Settings → General): temporarily silences the default output device for the duration of a recording so background music or video doesn't bleed into the microphone; off by default.

## [0.7.1] - 2026-07-12

### Added

- Dictionary auto-learning: when Command Mode rewrites a short selection (a name or term, not a sentence) into a different short result — "select the misheard word, say the right one" — it's automatically added as a personal dictionary correction. Learned entries are flagged in Settings → Dictionary and can be reviewed or removed like any other entry.
- Dictation history now retains the raw pre-cleanup text alongside the final text (the ASR transcript for dictation, the transcribed instruction for Command Mode), shown as a secondary line in Settings → History whenever it differs from the final result.

### Fixed

- Command Mode now checks Apple Intelligence availability before recording, not after transcribing an instruction it has no way to act on.
- The AI polish prompt now explicitly preserves numbered/bulleted list structure instead of risking a "helpful" reformat.

## [0.7.0] - 2026-07-12

### Added

- Command Mode (ADR 0006): a dedicated hold-to-talk shortcut (Settings → Dictation), separate from plain dictation. Select text and speak an instruction ("make this more concise") to rewrite the selection; speak with nothing selected to generate text inline at the cursor instead.
- Menu bar gains a Start/Stop Command Mode entry and status line.
- Foundation Models only — Command Mode has no deterministic fallback for open-ended rewriting, so it declines with a clear status message when Apple Intelligence is unavailable rather than doing something degraded.

## [0.6.0] - 2026-07-12

### Added

- AI polish via Apple Foundation Models (on-device, macOS 26+): after the deterministic cleanup pipeline runs, dictation is optionally rewritten for natural phrasing and tone. Availability is checked live on every dictation and never assumed — any unavailability or model failure silently falls back to the cleanup pipeline's output, so AI polish is always additive, never load-bearing.
- Cleanup intensity setting (Settings → AI Polish): Off / Light / Standard / Aggressive, controlling how much the AI rewrites.
- Tone per app category (Settings → AI Polish): Personal / Work / Email / Other, each with an independent tone (Formal / Casual / Very Casual / Excited); apps are assigned to a category by bundle identifier.
- Context-aware output: text already present in the focused field is read via Accessibility and given to the model so dictation continues naturally instead of starting fresh.

## [0.5.0] - 2026-07-12

### Added

- Deterministic cleanup pipeline applied to every transcript before insertion: filler-word removal ("um", "uh"), self-correction resolution ("no wait, I mean…" keeps only the correction), whitespace/punctuation/capitalization normalization, and spoken-list reformatting into a numbered list.
- Personal dictionary (Settings → Dictionary): manual "say this, get that" corrections for words the ASR engine consistently mishears. Auto-learning from in-app corrections is deferred to M7 (Command Mode), which will have the selection/edit observation needed to detect them.
- Voice snippets (Settings → Dictionary): a spoken cue expands into stored full text.
- "Press enter" spoken command: stripped from the transcript, sends a Return keystroke after insertion instead.

### Notes

- History now records the *cleaned* text (what actually got inserted), not the raw ASR output — there is currently no way to see the pre-cleanup transcript for a given dictation.

## [0.4.0] - 2026-07-12

### Added

- Text insertion (ADR 0004): the transcript from a dictation is delivered into the frontmost app's focused text field via Accessibility direct insertion, falling back to a save/paste/restore clipboard cycle for apps with incomplete AX support. A per-app strategy table allows special-casing quirky apps.
- Dictation history: every dictation with recognized text is recorded (text, timestamp, target app, duration, engine used) to a local SwiftData store. Settings → History is now a real, searchable list with copy and delete/clear-all actions.
- Menu bar "Open History" now opens Settings on the History tab.

This completes the core dictation loop: hold Fn (or a shortcut) → speak → release → transcribed text appears at the cursor, with a history entry.

## [0.3.0] - 2026-07-11

### Added

- On-device transcription: dictation is transcribed after capture via a swappable `TranscriptionEngine` (ADR 0002) — Parakeet TDT 0.6B v3 (FluidAudio, default) or Whisper large-v3-turbo (WhisperKit, 99+ languages), selectable in Settings → Models.
- Model download manager: per-engine download with real progress and a "Ready" status in Settings → Models; models land in `~/Library/Application Support/EchoNode/Models`, never bundled or committed.
- Language selection in Settings → Dictation: auto-detect by default, or a manual override across the languages Parakeet v3 supports.
- Menu bar now shows the transcribed text from the last dictation.

## [0.2.0] - 2026-07-11

### Added

- System-wide dictation capture: hold the Fn (Globe) key — or a custom shortcut recorded in Settings → Dictation — to record, in hold-to-talk or toggle mode.
- Microphone capture at 16 kHz mono via AVAudioEngine, with Silero VAD (FluidAudio) trimming leading/trailing silence; silent recordings (accidental taps) are discarded.
- Floating recording pill showing a live level waveform and pipeline state; it never steals focus from the app being dictated into.
- Menu bar Start/Stop Dictation action with last-capture status. Transcription of captured audio arrives in M3.

## [0.1.0] - 2026-07-11

### Added

- Menu bar app shell (`MenuBarExtra`, no Dock icon) with pipeline status line and placeholder Start Dictation / Open History actions.
- Dictation phase state machine (idle → recording → transcribing → inserting) with validated transitions.
- Settings window with General, Dictation, Models, Dictionary, History, and About tabs; About includes version, links, and the privacy statement.
- First-launch onboarding walking through Microphone and Accessibility permissions with live status, System Settings deep links, and re-run support from the menu bar ("Setup & Permissions…") — needed because ad-hoc builds lose permission grants on rebuild.
- Launch at login toggle (SMAppService) in General settings.
- Unified `os.Logger` categories: app, audio, asr, insertion, ai.
- Repository bootstrap: XcodeGen project definition, SwiftLint/SwiftFormat configuration, lean macOS CI workflow, documentation set (architecture, roadmap, development, signing, research log) and ADRs 0001–0005.

[Unreleased]: https://github.com/jmpijll/echonode/compare/v4.5.0...HEAD
[4.5.0]: https://github.com/jmpijll/echonode/compare/v4.4.1...v4.5.0
[4.4.1]: https://github.com/jmpijll/echonode/compare/v4.4.0...v4.4.1
[4.4.0]: https://github.com/jmpijll/echonode/compare/v4.3.1...v4.4.0
[4.3.1]: https://github.com/jmpijll/echonode/compare/v4.3.0...v4.3.1
[4.3.0]: https://github.com/jmpijll/echonode/compare/v4.2.0...v4.3.0
[4.2.0]: https://github.com/jmpijll/echonode/compare/v4.1.0...v4.2.0
[4.1.0]: https://github.com/jmpijll/echonode/compare/v4.0.0...v4.1.0
[4.0.0]: https://github.com/jmpijll/echonode/compare/v3.1.0...v4.0.0
