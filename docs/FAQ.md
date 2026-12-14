# FAQ

Longer answers than the [README](../README.md) has room for.

**Does EchoNode need an internet connection?**
An internet connection is needed for initial model downloads, including Whisper's tokenizer and the separate speaker models for Meeting Notes. Once the required models are available, processing runs locally without a network connection.

**Where does my audio and transcript data go?**
Nowhere. Speech recognition and AI enhancement both run on-device — see [Privacy](PRIVACY.md). History is stored locally in SwiftData and can be cleared at any time from **Settings → Library**. While you record, audio is written to a temporary crash-recovery file so an unexpected crash or force-quit can recover it on the next launch, and that file is deleted as soon as the dictation ends. Audio is only kept afterward if you opt in to "Keep recordings for 7 days" in **Settings → Library**, and then only on this Mac.

**Why do I have to grant Microphone/Accessibility access again after rebuilding from source?**
This only happens for ad-hoc builds — building without a Developer ID certificate (`CODE_SIGNING_ALLOWED=NO`) gives the app a new signature on every rebuild, and macOS ties TCC permissions to the exact signature, so each rebuild looks like a new app to the system. The onboarding flow (Setup & Permissions…) detects this and walks you through re-granting. Builds signed with a stable Developer ID certificate — including the notarized DMG releases from the [Releases page](https://github.com/jmpijll/echonode/releases) — keep the same signature across rebuilds and updates, so permissions persist. See [docs/SIGNING.md](SIGNING.md).

**Does dictation work in every app?**
In most native and web-based text fields, yes — EchoNode inserts directly via the Accessibility API, and falls back to a clipboard paste for apps that don't expose an editable field to Accessibility. A handful of apps that block both (custom-drawn editors, some sandboxed or DRM'd apps) may not accept inserted text; use a per-app override to disable dictation there if needed.

**What happens if Apple Intelligence isn't available or enabled on my Mac?**
AI polish falls back to a deterministic rule-based cleanup pipeline (filler-word removal, self-corrections, punctuation, list formatting) that works without it — Apple Intelligence adds optional copy-editing or tone/style-aware rewriting on top. The default Keep my words keeps phrasing; selected writing tones reword. In Keep my words, a standing instruction applies only where it preserves your wording.

**Which languages are supported?**
The UI is English and Dutch, following your system language automatically. For transcription, Parakeet and Parakeet Ultra (the default Speech Engine for new installs) cover the same 25 European languages, Whisper covers 99+, and Nemotron streams in 25 European languages; the real-time cleanup pipeline (filler words, self-corrections, etc.) has hand-tuned cue words for English, Dutch, German, French, and Spanish (the latter three conservative and not yet native-speaker verified), with other transcription languages passing through unedited.

**Is the Nemotron (streaming) Speech Engine reliable?**
It remains experimental. Unified 0.6B reduced mean word error from 10.15% to 6.86% on our 300 real-speech FLEURS clips. Auto final replay reduced mean word error from 8.00% to 7.11% on those clips, with no language worse in the sample and no live-text rewrites. It uses extra decoding work and still leaves one empty French transcript, so choose an explicit language for short or uncertain openings. Belarusian, Bosnian and Serbian use Auto; choose another Speech Engine for an explicit prompt in those languages. Explicit language prompts need no silence primer; Auto retains 350 ms after a separate accuracy check. Real-microphone and external-app delivery checks are still owner-run. See the [Auto measurements and limits](research/2026-10-nemotron-auto-lock.md).

**What audio formats does "Transcribe Audio File…" support?**
Anything AVFoundation can read — mp3, wav, m4a, aac, and most other common formats. It's a single-file, plain-text tool by design (see the [archive](archive/HISTORY.md)'s M17 entry): no batch folders, subtitle export, or speaker diarization. The transcript is written next to the source file (`recording.mp3` → `recording.txt`) and copied to the clipboard.

**What counts toward the Library's Insights stats?**
Only entries with a real recorded audio duration — live dictation and file transcription. Command Mode instructions and Transforms don't currently track a duration (there's no audio session to measure the same way), and multi-speaker Meeting Notes exports are also excluded so meeting transcripts and summaries don't skew your personal dictation totals or Coach rates. "Time saved vs. typing" assumes a fixed average typing speed of 40 words per minute; it's an estimate, not a measurement of your own typing speed.

**How do I know if a new version is out?**
EchoNode does not check for updates yet, and it never contacts GitHub on its own. Watch the repository's [Releases](https://github.com/jmpijll/echonode/releases) (Watch → Custom → Releases) or check there now and then. In-app updates through Sparkle are planned ([issue #16](https://github.com/jmpijll/echonode/issues/16)); [ADR 0007](decisions/0007-manual-update-check-not-automatic.md) records the earlier design.

**Which browsers support per-site rules, and why does macOS ask for another permission?**
Safari and Chromium-based browsers (Chrome, Brave, Edge, Vivaldi, Opera, Arc) — they each let other apps ask for their current tab's address. Firefox doesn't support this and isn't offered. The first time you use "Detect Current URL" (or dictate on a site with a rule set up) for a given browser, macOS shows a one-time "EchoNode wants to control [Browser]" prompt — that's the system's Automation permission, separate from Microphone/Accessibility, and only that one address is ever read; nothing is sent anywhere.

**Why is "Recognize whispered speech" off by default instead of always on?**
It works by making voice detection much more permissive, which also makes it more likely to pick up background noise (room tone, HVAC hum, a nearby conversation) as if it were speech. That trade-off is worth it when you actually need to dictate quietly, but not as a default for everyday use at a normal speaking volume.

**An app isn't in the app picker's list — what do I do?**
Click "Browse for App…" at the bottom of the picker to select it directly via a Finder-style dialog; it's remembered afterward like any other app.
