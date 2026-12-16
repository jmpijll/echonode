# FAQ

Longer answers than the [README](../README.md) has room for.

**Does EchoNode need an internet connection?**
EchoNode downloads models and supporting files from Hugging Face by default. macOS downloads any Apple speech or translation language packs you need. After those downloads, processing runs offline; only update checks, which you can turn off, contact GitHub.

**Where does my audio and transcript data go?**
EchoNode processes audio and text on your Mac. You can clear the local transcript history in **Settings → Library**. A normal stop or cancel queues deletion of the temporary recovery file. If recording is interrupted, EchoNode tries to recover it at launch. If History can only save in memory, the file stays available for a later launch or until you discard it from the menu bar. Once a failed recording moves out of the retry queue, EchoNode checks it for deletion seven days after its last write. Saving playable dictation audio separately is optional. See [Privacy](PRIVACY.md) for locations and retention details.

**Why do I have to grant Microphone/Accessibility access again after rebuilding from source?**
This only happens for ad-hoc builds — building without a Developer ID certificate (`CODE_SIGNING_ALLOWED=NO`) gives the app a new signature on every rebuild, and macOS ties TCC permissions to the exact signature, so each rebuild looks like a new app to the system. The onboarding flow (Setup & Permissions…) detects this and walks you through re-granting. Builds signed with a stable Developer ID certificate — including the notarized DMG releases from the [Releases page](https://github.com/jmpijll/echonode/releases) — keep the same signature across rebuilds and updates, so permissions persist. See [docs/SIGNING.md](SIGNING.md).

**Does dictation work in every app?**
In most native and web-based text fields, yes. EchoNode tries Accessibility first. If it uses clipboard paste, it restores the prior plain text after 400 milliseconds unless the clipboard changed. Images and other rich clipboard data are not restored. If EchoNode cannot verify an uncertain Accessibility write, it leaves the transcript on the clipboard for you to paste. Some apps block both insertion methods. You can disable dictation there with a per-app override.

**What happens if Apple Intelligence isn't available or enabled on my Mac?**
AI polish falls back to a deterministic rule-based cleanup pipeline (filler-word removal, self-corrections, punctuation, list formatting) that works without it — Apple Intelligence adds optional copy-editing or tone/style-aware rewriting on top. The default Keep my words keeps phrasing; selected writing tones reword. In Keep my words, a standing instruction applies only where it preserves your wording.

**Which languages are supported?**
The UI is English and Dutch, following your system language automatically. For transcription, Parakeet and Parakeet Ultra (the default Speech Engine for new installs) cover the same 25 European languages, Whisper covers 99+, and Nemotron streams in 25 European languages; the real-time cleanup pipeline (filler words, self-corrections, etc.) has hand-tuned cue words for English, Dutch, German, French, and Spanish (the latter three conservative and not yet native-speaker verified), with other transcription languages passing through unedited.

**Is the Nemotron (streaming) Speech Engine reliable?**
It remains experimental. Unified 0.6B reduced mean word error from 10.15% to 6.86% on our 300 real-speech FLEURS clips. Auto final replay reduced mean word error from 8.00% to 7.11% on those clips, with no language worse in the sample and no live-text rewrites. It uses extra decoding work and still leaves one empty French transcript, so choose an explicit language for short or uncertain openings. Belarusian, Bosnian and Serbian use Auto; choose another Speech Engine for an explicit prompt in those languages. Explicit language prompts need no silence primer; Auto retains 350 ms after a separate accuracy check. Real-microphone and external-app delivery checks are still owner-run. See the [Auto measurements and limits](research/2026-10-nemotron-auto-lock.md).

**What audio formats does "Transcribe Audio File…" support?**
It supports common formats macOS can read, including MP3, WAV, M4A and AAC, for files up to two hours long. It handles one file at a time and produces plain text. EchoNode tries to write the transcript next to the source file (`recording.mp3` → `recording.txt`) and copies it to the clipboard.

**What counts toward the Library's Insights stats?**
Only entries with a real recorded audio duration — live dictation and file transcription. Command Mode instructions and Transforms don't currently track a duration (there's no audio session to measure the same way), and multi-speaker Meeting Notes exports are also excluded so meeting transcripts and summaries don't skew your personal dictation totals or Coach rates. "Time saved vs. typing" assumes a fixed average typing speed of 40 words per minute; it's an estimate, not a measurement of your own typing speed.

**How do I know if a new version is out?**
Use **More › Check for Updates…** in the menu bar. EchoNode also asks, once, whether it may check automatically; you can change that in Settings → General → About → **Automatically check for updates**. An update is always yours to install, and it waits while you are dictating. Versions up to 4.4.1 have no updater, so install the first version that has one from [Releases](https://github.com/jmpijll/echonode/releases) by hand. See [Privacy](PRIVACY.md#updates) for what a check sends, and [ADR 0009](decisions/0009-sparkle-in-app-updates.md) for the design.

**Which browsers support per-site rules, and why does macOS ask for another permission?**
Safari, Chrome, Chrome Canary, Brave, Edge, Vivaldi, Opera and Arc support site rules. EchoNode asks the browser via AppleScript for the active tab’s address in the front window when it has site rules to match or you choose **Detect Current URL**. It uses the hostname to match or fill in a rule. This can trigger the macOS Automation prompt the first time, separate from Microphone and Accessibility permissions. Firefox is unsupported.

**Why is "Recognize whispered speech" off by default instead of always on?**
It works by making voice detection much more permissive, which also makes it more likely to pick up background noise (room tone, HVAC hum, a nearby conversation) as if it were speech. That trade-off is worth it when you actually need to dictate quietly, but not as a default for everyday use at a normal speaking volume.

**An app isn't in the app picker's list — what do I do?**
Click "Browse for App…" at the bottom of the picker to select it directly via a Finder-style dialog; it's remembered afterward like any other app.
