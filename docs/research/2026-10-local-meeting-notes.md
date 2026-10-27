# Research: a fully local meeting-notes mode

**Date:** 2026-10-27 · **Issue:** #48 (context: #49) · **Status:** research only. No app code changed, nothing built.
**Machine:** Apple M4, 16 GB, macOS 27.0.1, Xcode 27.2 (the owner's machine; another job may have been using it during the timed runs).
**Spike code:** `Tools/MeetingSpike/` (isolated package, FluidAudio 0.17.7 only, not in ValidationHarness's graph).

## Short answer

**Recommendation: build a minimal version, in two gated stages, and do not build the live or calendar features.**

1. **Stage 1: "Transcribe a recording with speakers and notes".** Take an audio file (EchoNode already transcribes files), add speaker labels and a chunked Foundation Models summary. It needs no new permission and no new capture code. On this machine an hour of audio took about 4 minutes end to end. Ship it only if the owner wants to test the idea cheaply.
2. **Stage 2: capture a call's system audio** plus the microphone, as separate tracks. This is the expensive part: a new permission, a new recorder, and the mic collision with dictation. Decide it after Stage 1, and only after the owner runs a real-call capture test that I was not allowed to run (see "What was not measured").

If the owner would rather not take on a second product surface now, the fallback is **wait**, with this trigger: real users ask for it after the public launch (#16), or Stage 1 is tried and found useful. The scope guard's "keep rejected" no longer fits the facts. Nothing technical blocks it.

The parts that are *not* settled by this report: how well diarization and transcription hold up on real call audio (Zoom/Teams codecs, echo, laptop speakers), the permission wording the owner would accept, and the consent question.

## What was measured, and how

All numbers are from one run on the machine above, `swift build -c release`, no repeats unless stated. Single-run timings vary with load.

**Data.** Two public AMI meetings, ES2004a (17.5 min) and ES2004b (39.1 min), from the [FluidInference AMI mirror](https://huggingface.co/datasets/FluidInference/ami-corpus-mirror) (the `sdm/*.Mix-Headset.wav` files, 16 kHz mono). Reference speaker turns: the [pyannote AMI-diarization-setup](https://github.com/pyannote/AMI-diarization-setup) `only_words` RTTMs. For the memory and speed run I concatenated the two files into one 56.6-minute file (no scoring on that file). The files stayed in `/tmp`, nothing from them is in the repo.

**Caveat on the corpus.** Despite the "SDM" (single distant microphone) label that FluidAudio's tooling uses, these files are the *headset mix* ([`DatasetDownloader.swift`](https://github.com/FluidInference/FluidAudio) in the CLI says `Mix-Headset.wav`). That is close-talk audio, cleaner than a laptop microphone in a room. It resembles a remote-call stream (each remote voice arrives clean) better than it resembles an in-room recording. I did not test far-field audio.

### 1. Diarization (offline VBx pipeline, FluidAudio 0.17.7, default config)

| Meeting | Length | Time | Speed | DER, overlap ignored, collar 0.25 s | DER, overlap scored, collar 0.25 s | Speakers (ref / found) |
| --- | ---: | ---: | ---: | ---: | ---: | --- |
| ES2004a | 17.5 min | 10.9 s | 96× | **8.9 %** (miss 5.9, false alarm 1.8, confusion 1.2) | 18.5 % | 4 / 4 |
| ES2004b | 39.1 min | 21.9 s | 107× | **5.4 %** (miss 2.2, false alarm 2.2, confusion 1.0) | 11.8 % | 4 / 4 |
| ES2004a+b joined | 56.6 min | 34.8 s | 97× | not scored | not scored | 4 / 4 |

- Scoring uses FluidAudio's own `DiarizationDER.compute`. "Overlap ignored" cuts the reference's 2+-speaker regions out of both reference and output, which approximates the `ignoreOverlap=true` setting of the upstream table; it is my reimplementation, not pyannote.metrics. The first diarizer call in a fresh process took 17 s for model download and compile; later runs 0.2 s.
- First run of ES2004a on this machine was 71× (cold), the rerun 96×; I report the rerun. Treat speeds as ±20 %.
- Upstream's own claim for the same pipeline on all 16 AMI meetings is 10.6 % DER ([FluidAudio Benchmarks.md](https://github.com/FluidInference/FluidAudio/blob/main/Documentation/Benchmarks.md), M5 Pro, ignoreOverlap). My two meetings (8.9 %, 5.4 %) are both on the easier side of that table (its ES2004a is 10.4 %), and two meetings are not a corpus. Upstream also shows the tail: TS3003a found 2 of 4 speakers (17.2 %), TS3003d 26.0 %. Expect a speaker count error in roughly 4 of 16 meetings.
- Streaming diarizers are much worse. Upstream's AMI numbers: Sortformer 31.7 %, LS-EEND 20.7 % (both over 16 meetings), and the online pyannote-style pipeline 26.2 % on a 7-meeting set ([Benchmarks.md](https://github.com/FluidInference/FluidAudio/blob/main/Documentation/Benchmarks.md), [BenchmarkAMISubset.md](https://github.com/FluidInference/FluidAudio/blob/main/Documentation/Diarization/BenchmarkAMISubset.md); Sortformer also caps at 4 speakers). So **speaker labels should be computed after the meeting, not live.**
- Model download: the offline set is roughly 25 MB (Segmentation, FBank, Embedding, PLDA files out of a 129 MB repo; sizes from the [Hugging Face API](https://huggingface.co/FluidInference/speaker-diarization-coreml)). EchoNode already depends on the same repo for voice lock (`DiarizerModels.download()`), and the licence notes are already in the M51/Ultra reports (CC-BY-4.0 credit, pyannote Community-1).

### 2. Transcription (Parakeet Ultra, whole file, the same call the app's file transcription makes)

On the 56.6-minute file: **63.7 s = 53× real time**, 8,412 words, model load 27 s (first load). Peak physical footprint **292 MB**, peak resident set 890 MB (`/usr/bin/time -l`), after decoding the audio into a 217 MB sample array (the footprint figure includes that array). Neural Engine memory is not in either figure, as in the earlier audition reports.

- This is slower than FluidAudio's published 457× for Ultra on a 60-minute file ([Benchmarks.md](https://github.com/FluidInference/FluidAudio/blob/main/Documentation/Benchmarks.md), M5 Pro) and slower than the 86× warm speed the repo's own audition measured on this M4 for short clips. I did one run, with no warm-up pass, and did not investigate the gap. For planning, an hour is about one to two minutes of ASR on this machine.
- **WER was not measured.** I did not build word-level references from the AMI annotations. The existing long-form check (`docs/archive/reports/PARAKEET-ULTRA-AUDITION.md`) covers 1–3 minute single-topic recordings from FLEURS, not spontaneous overlapping meeting speech, so the engine's accuracy on meetings is still an open question.

### 3. Memory on a 16 GB Mac

| Stage | Peak physical footprint |
| --- | ---: |
| Diarizer, 17.5 min | 862 MB |
| Diarizer, 39.1 min | 991 MB |
| Diarizer, 56.6 min | 1,095 MB |
| Parakeet Ultra, 56.6 min | 292 MB (RSS 890 MB) |
| Foundation Models summary process | 11 MB peak, 21 MB RSS (the system model runs outside our process; its own memory is not attributed to us and I did not measure it) |

Diarizer memory grows by roughly 6 MB per minute of audio in these three points (the whole sample array plus per-chunk embeddings), so a two-hour meeting would be roughly 1.8 GB by simple extrapolation; I did not run it. Run the stages one after another and none of this is a problem on 16 GB. **Not measured:** memory *during* a live meeting with the microphone and a system-audio tap running next to a loaded engine. That needs a capture session, which I could not run (below).

### 4. Foundation Models: context window and summary quality

- `SystemLanguageModel.default.contextSize` is **8192 tokens** on this macOS 27.0.1. The SDK interface (`FoundationModels.swiftinterface` in the macOS 27.2 SDK) back-deploys the property before macOS 26.4 and its fallback body returns **4096** when the OS does not provide the real value. So the window is 4096 on some OS versions and 8192 here; I could not test macOS 26.x.
- `tokenCount(for:)`, the call that tells you whether text fits, is marked available only from **macOS 26.4**. Building against the app's macOS 26.0 deployment target fails ("only available in macOS 26.4 or newer"), so using it needs an `#available` check and a character-based estimate as the fallback.
- The 56.6-minute transcript (146 speaker lines, 8,559 words) is **11,992 tokens, about 1.4 tokens per word**. That is more than the whole 8192 window, before instructions or the answer. An hour of meeting cannot be summarised in one call; even at the full window it needs 2+ chunks, and at 4096 it needs 5+. I did not try the one-shot call; the arithmetic is enough.
- **Map-reduce run:** split on speaker-line boundaries into four chunks of 2,555–3,366 tokens, one session each ("3 to 6 bullet points, decisions and action items"), then one reduce call over the four partial summaries (880 tokens). **Times: 111.6 s for the four chunk calls (23–31 s each), 16.4 s for the reduce, 128 s in total, no failed chunks.**
- **Quality (my reading only, no scoring, one meeting).** I read the output against the transcript and grepped it for the specific claims. The partial summaries are useful and mostly faithful: the figures I checked (25 euros price, 12.50 production cost, 75 % / 80 % survey figures, banana-shaped design, docking station, Video Plus, US/Japan variants) all appear in the transcript. Problems I saw: (a) the final notes lost most of Parts 1, 2 and 4 and kept mainly Part 3, so the reduce step discarded content; (b) every action item reads "**Owner**: Project team", filler, because the summary prompt asked for an owner and the transcript names none, so a real design would have to say "owner: unknown" or leave the field out; (c) it merged two separate meetings (the file is two joined AMI sessions) into one set of notes; (d) speaker names are not used, since the labels are `S1`–`S4` and the model never learned who is who. Treat it as a draft skeleton that needs a person's pass, not as finished minutes. The output is in `/tmp` and not committed.
- Dutch is in `supportedLanguages` (the list on this machine: da de en es fr it ja ko nb nl pt sv tr vi zh), so summaries in Dutch are possible; I only ran an English meeting.
- The SDK also exposes `PrivateCloudComputeLanguageModel` (macOS 27). It is a cloud model and must not be used here; any summary code has to name `SystemLanguageModel` explicitly.

**Pipeline total for an hour, this machine, run in sequence:** diarize 35 s + ASR 64 s + merge (milliseconds) + summarise 128 s ≈ **4 minutes** after the meeting ends, excluding first-time model loads. Word-to-speaker assignment is a plain midpoint-in-turn lookup (`Merge.swift`); the example transcript reads sensibly but I did not score it.

## Question 1: what a fully local version needs on macOS 26/27

### System-audio capture: two ways

| | Core Audio process tap | ScreenCaptureKit stream |
| --- | --- | --- |
| API | `CATapDescription` + `AudioHardwareCreateProcessTap`, then an aggregate device (header `CoreAudio/CATapDescription.h`, `AudioHardwareTapping.h`; available from macOS 14.2 per the header, sample code says 14.4 in practice) | `SCStream` with `capturesAudio`, optionally `captureMicrophone` (macOS 15), outputs `.audio` and `.microphone` (header `SCStream.h`) |
| Permission | Info.plist `NSAudioCaptureUsageDescription` (you must add it by hand), one system prompt for audio only; no public API to check or request it, and a denied/missing grant can silently return buffers of zeros ([AudioCap](https://github.com/insidegui/AudioCap), [Recall.ai](https://docs.recall.ai/docs/macos-permissions), [a developer's write-up](https://dev.to/nickdelv/2000-buffers-of-nothing-3i8)) | "Screen & System Audio Recording" (superwhisper's setup page names it, [docs](https://superwhisper.com/docs/modes/meeting)). It is the screen-recording grant; Sequoia added a recurring re-confirmation for it ([9to5Mac, 2024](https://9to5mac.com/2024/08/14/macos-sequoia-screen-recording-prompt-monthly/); current macOS 27 behaviour not checked) |
| Scope | All processes except some, or chosen processes by PID or bundle ID (`bundleIDs` is macOS 26+). A tap per app (e.g. only Zoom) avoids capturing music or notifications | Whole display/app filter plus audio; the stream exists to carry video, so audio-only use is a workaround |
| Mixing with mic | Microphone stays on `AVAudioEngine` (what `AudioCaptureService` already does) | The stream can deliver mic samples as a second output type; the format is the device's native one, so you resample anyway |
| Caveat | Poorly documented; every `Stop`/`Destroy` call matters; aggregate device should be private | Heavier, more alarming permission text for users |

**My reading:** the Core Audio tap is the better fit for EchoNode. It asks for a narrower, less alarming permission, keeps the mic path unchanged, and does not drag a screen-recording grant into an app whose pitch is privacy. This is a judgement from headers and third-party write-ups, not something I tried: **I did not create a tap or a stream and triggered no prompts** (the job forbids touching permissions). Whether the tap prompt on macOS 27 looks and behaves as the 14.x write-ups describe is unverified.

Both mechanisms are what the competitors use: superwhisper's Meeting mode asks for Microphone plus Screen & System Audio Recording and says no bot joins ([superwhisper docs](https://superwhisper.com/docs/modes/meeting)); Wispr's notetaker "uses system audio to transcribe a meeting without joining one" ([TechCrunch, 2026-08-05](https://techcrunch.com/2026/08/05/wispr-flow-is-preparing-to-launch-a-meeting-notetaker-updated-terms-suggest/)).

### Mixing microphone and system audio

Do not mix them for transcription. Keep **two tracks**: the mic is "You", the system tap is "everyone else". That gives a free "me vs them" split and sends only the remote track through the diarizer (fewer speakers, no cross-talk from your own voice). Mixing into one stream is only needed for a single playback file. Echo is the catch: if the user listens on laptop speakers, the mic also hears the remote people, and the transcript doubles. Headphones avoid it; echo cancellation is not something to build in a first version. The existing `SystemAudioMuter` (mutes the default output while dictating) would work against the tap and must be off during a meeting.

### Long-form transcription with the existing engines

Parakeet (v3 or Ultra) takes the whole file in one call and chunks internally (about 15 s windows with 2 s overlap, see `docs/CODEBASE-NOTES.md`); see the 56.6-minute run above. File transcription already holds the whole decoded file as one array at about 230 MB per hour, with no length cap, and that is acceptable for meetings up to a few hours. The streaming engines (Apple Speech, Nemotron) exist for a *live* transcript, but a live view is not necessary for a first version and was not measured here.

### Diarization on device

Works, and at a useful level on clean audio (section 1 above): 5–9 % DER on two meetings, upstream 10.6 % over 16 meetings, with occasional wrong speaker counts. The output gives anonymous labels (`S1`…). Mapping labels to names would need a calendar invite or an enrolled voice. EchoNode already has voice lock, which extracts one speaker embedding, so labelling "You" is possible without a calendar. Calendar names are Wispr's feature and need a Calendar permission; not recommended for a first version.

### Summaries with Foundation Models

Feasible only with chunking (section 4). The window differs by OS version, `tokenCount` needs 26.4+, and quality is draft level. A summary is also the part most likely to disappoint a user who has used a cloud notetaker; superwhisper's local summary options are Tiny Aya 3B and Qwen 3.5 2B ([superwhisper docs](https://superwhisper.com/docs/modes/meeting)), models of a similar small size.

## Question 3: what it would cost EchoNode

**New surface**

- **Permission:** one new TCC grant (system audio), the Info.plist string, `project.yml` change, a row in onboarding and the permissions UI, and Dutch copy. A denied grant can look like success (zeros), so the recorder needs a "heard nothing" check, which is the same idea as #41 (silent-mic warning).
- **Recorder:** a second capture path (tap + aggregate device) with its own lifecycle and crash recovery; `RecordingRecovery` is built for short dictations and would need to handle hour-long files.
- **Storage:** an hour of 16 kHz mono 16-bit is about 115 MB per track. A meeting library needs its own SwiftData model (meeting, tracks, speaker turns, notes) and a retention rule. That ties directly to the opt-in "keep recordings for 7 days" decision in #46: the same disk and privacy questions, and the owner should answer them once for both.
- **UI:** start/stop control and a visible "recording" state, a meeting detail view (transcript by speaker, notes, copy/export), a Library entry, Settings controls with search-index entries, en + nl strings.
- **Pipeline code:** a coordinator that runs diarize → ASR → merge → summarise, with progress and cancel. All four pieces are small (the whole spike is about 350 lines). The summary step needs OS-version handling.
- **Tests:** everything with fakes; the permission and capture parts cannot be tested in CI (AGENTS.md rule), so they would be covered only by the owner's manual pass. The repo already has an open gap of never having had a real-microphone verification session; a meeting recorder adds a second path in that same state.

**Risk to the dictation core**

- **Microphone ownership.** 4.0 made enrollment and recovery take exclusive ownership of the microphone. A meeting holds the mic for an hour while the user may want to dictate. Either dictation is blocked during a meeting, or both share one input stream. I did not test two `AVAudioEngine`s on one input device. This is the main risk and the main design fork.
- **Engine memory.** Dictation has idle-engine unloading; a meeting pipeline loads Ultra (about 600 MB on disk), the diarizer and the system model together. Run in sequence after the meeting, this is fine (section 3); during the meeting it is unmeasured.
- **Isolation.** The new work can sit in its own coordinator and store without touching the dictation path (ADR 0006's "three similar lines" rule applies: do not abstract a shared recorder base). The shared parts are the mic device selection, permissions UI and the model storage directory.

**Legal and trust.** Recording or transcribing a call that other people are on raises consent questions. Practitioner sources say that even listening-and-transcribing without storing audio may be in scope of wiretap laws, that a handful of US states (counts differ between 10 and 12 depending on the source) require everyone's consent, and that a multi-state call should follow the strictest rule ([Data Privacy & Security Insider](https://www.dataprivacyandsecurityinsider.com/2025/12/when-ai-notetakers-take-the-stand-the-legal-risks-lurking-in-your-virtual-meetings/), [JD Supra](https://www.jdsupra.com/legalnews/the-ai-notetaker-an-uninvited-party-8690877/), [BuildBetter's 2026 lawsuit roundup](https://blog.buildbetter.ai/ai-notetaker-lawsuits-2026-how-to-record-meetings-legally/); these are law-firm and vendor posts, not rulings, and none of this is legal advice). Neither Wispr's coverage nor superwhisper's docs describe a consent mechanism. A bot-free local tool removes the bot, not the duty. EchoNode would need at least an unmissable recording indicator and a one-line reminder at first use. Fully local helps with data handling (nothing is uploaded) but does not change the consent question.

## Question 4: a minimal first version worth shipping

**Stage 1 (no new permission):** "Transcribe with speakers" on the existing file transcription path.
- Input: any audio or video file the app already accepts.
- Steps: ASR with timings → offline diarization → merge → speaker-labelled text → optional notes (chunked Foundation Models, English/Dutch).
- Output: copy or `.txt`/`.md` next to the file, plus a History entry. Anonymous labels the user can rename in the view.
- Works for recordings made by anything (QuickTime, a phone, a conferencing app's own recording).
- Needs: the diarizer model download (~25 MB, already a dependency for voice lock), a "Notes" action, and OS-version handling for `tokenCount`. No capture code, no TCC change, no risk to the dictation path.
- Honest limits to show in the UI: speaker count can be wrong; notes are a draft.

**Stage 2 (decide later):** record a call from the menu bar.
- Core Audio tap for system audio (global tap excluding EchoNode, or a picked app) plus the mic as a second track; no live transcript; processing after Stop.
- Needs the owner's decisions on the mic collision, retention, and the consent text first.

**Not in either stage:** live captions with live speaker labels (streaming diarizers are 2–3× worse), calendar names, auto-detection of meetings, MCP access to transcripts, import from Otter/Granola, cloud anything.

## What was not measured, or only partly

- **Real system-audio capture, any permission prompt, or mic + tap together.** Forbidden by the job's rules (no TCC activity, no prompts). Everything about the tap, its prompt text and macOS 27 behaviour comes from headers and third-party write-ups. The next step is a short capture spike the owner runs, in `Tools/MeetingSpike/`, on a real call.
- **WER on meeting speech.** Not computed.
- **Far-field or laptop-mic recordings, echo, real call codecs.** The corpus is a headset mix.
- **Dutch (or any non-English) meeting** for ASR, diarization or summary.
- **Diarization on more than two meetings** and the Sortformer / LS-EEND alternatives; their numbers above are upstream's.
- **Memory during a live meeting;** memory for meetings longer than 57 minutes (extrapolated, not run); the system model's own memory.
- **Foundation Models on macOS 26.0–26.3** (context window there), and summary quality beyond one meeting and my own reading.
- **Repeat runs.** Every timing is a single run.
- I did not read Wispr's or superwhisper's apps; their features are from their own docs and press coverage, which may be marketing.

## How to reproduce

```bash
cd Tools/MeetingSpike && swift build -c release
B=.build/release/MeetingSpike; D=<dir with ES2004a.wav and ES2004a.rttm>
$B fm-info
$B diarize $D/ES2004a.wav $D/ES2004a.rttm /tmp/turns.json     # downloads ~25 MB of diarizer models on first run
$B asr $D/ES2004a.wav /tmp/words.json                          # uses the Parakeet Ultra files already on disk
$B merge /tmp/words.json /tmp/turns.json /tmp/transcript.txt
$B summarize /tmp/transcript.txt /tmp/summary.md
swift package clean   # when done
```

## Sources

- Issue #48 and #49 (this repo); `docs/ROADMAP.md` scope-guard entry on meeting transcription.
- On disk: macOS 27.2 SDK headers `CoreAudio/CATapDescription.h`, `AudioHardwareTapping.h`, `ScreenCaptureKit/SCStream.h`, `FoundationModels.swiftinterface`; FluidAudio 0.17.7 checkout (`Documentation/Benchmarks.md`, `Documentation/Diarization/*`, `DiarizationDER.swift`, the CLI's `DatasetDownloader.swift`).
- [FluidAudio Benchmarks.md](https://github.com/FluidInference/FluidAudio/blob/main/Documentation/Benchmarks.md) · [speaker-diarization-coreml model repo](https://huggingface.co/FluidInference/speaker-diarization-coreml) · [AMI corpus mirror](https://huggingface.co/datasets/FluidInference/ami-corpus-mirror) · [pyannote AMI-diarization-setup](https://github.com/pyannote/AMI-diarization-setup)
- [AudioCap (Core Audio tap sample)](https://github.com/insidegui/AudioCap) · [Recall.ai macOS permissions](https://docs.recall.ai/docs/macos-permissions) · [2000 buffers of nothing](https://dev.to/nickdelv/2000-buffers-of-nothing-3i8) · [9to5Mac on Sequoia's screen-recording prompt](https://9to5mac.com/2024/08/14/macos-sequoia-screen-recording-prompt-monthly/)
- [TechCrunch on Wispr Flow's notetaker](https://techcrunch.com/2026/08/05/wispr-flow-is-preparing-to-launch-a-meeting-notetaker-updated-terms-suggest/) · [superwhisper Meeting mode docs](https://superwhisper.com/docs/modes/meeting) · [Let's Data Science on superwhisper + Cohere](https://letsdatascience.com/news/superwhisper-and-cohere-launch-local-ai-meeting-recording-3cebe8b5)
- Consent: [Data Privacy & Security Insider](https://www.dataprivacyandsecurityinsider.com/2025/12/when-ai-notetakers-take-the-stand-the-legal-risks-lurking-in-your-virtual-meetings/) · [JD Supra](https://www.jdsupra.com/legalnews/the-ai-notetaker-an-uninvited-party-8690877/) · [BuildBetter](https://blog.buildbetter.ai/ai-notetaker-lawsuits-2026-how-to-record-meetings-legally/)
