<p align="center">
  <img src="EchoNode/Assets.xcassets/AppIcon.appiconset/icon_256x256.png" width="96" alt="EchoNode app icon">
</p>

<h1 align="center">EchoNode</h1>

<p align="center">
  Dictation for macOS that stays on your Mac.<br>
  Hold a key, speak, and cleaned-up text appears in whatever app you are using.
</p>

<p align="center">
  <a href="#get-started">Get started</a> ·
  <a href="#screenshots">Screenshots</a> ·
  <a href="#privacy">Privacy</a> ·
  <a href="CONTRIBUTING.md">Contribute</a>
</p>

<p align="center">macOS 26+ / Apple silicon · Fully on-device · MIT license</p>

<p align="center">
  <img src="docs/images/hud-recording.png" width="440" alt="The EchoNode recording pill showing live text while dictating">
</p>

## Get started

Download the latest `.dmg` from [Releases](https://github.com/jmpijll/echonode/releases/latest).

| | |
| --- | --- |
| Platform | macOS 26 (Tahoe) or newer, Apple silicon (M1 or later). No Intel support. |
| Download | Signed and Apple-notarized `.dmg` |
| Updates | In the app, through Sparkle: EchoNode asks once whether it may check for updates, and **More › Check for Updates…** checks on demand. Versions up to 4.4.1 have no updater, so install the first version that has one by hand. |

Open the `.dmg`, drag EchoNode to Applications and open it. The setup window asks for two permissions and explains why:

- **Microphone**, to hear you.
- **Accessibility**, to type into other apps and to detect the Fn key.

It then sets up your speech engine, lets you pick a shortcut (the Fn key by default) and ends with a "Try it" box so you can see it work before you leave. EchoNode lives in the menu bar and has no Dock icon.

**Disk space.** EchoNode downloads its speech-engine models on first use and stores them under `~/Library/Application Support/EchoNode`. The default, Parakeet Ultra, is about 630 MB. Parakeet is about 480 MB and Whisper about 630 MB. Vocabulary boosting adds about 100 MB if you turn it on. macOS may download a language pack for Apple Speech. After the downloads, everything works offline.

**AI polish is optional.** It uses Apple Intelligence, so it needs a Mac with Apple Intelligence turned on. Without it, EchoNode still cleans up your text with its built-in rules.

EchoNode is developed and tested on an M4 Mac with 16 GB of memory.

## Use it

Hold the Fn key in any text field, speak, and let go. The text is inserted where your cursor is. Tap-to-toggle and a hybrid of the two are in Settings, as are a custom shortcut and an extra mouse button. Press Esc to throw a recording away. A small pill near the screen edge shows what is happening, including live text for engines that stream.

What happens to your words:

- **Cleanup.** Filler words are removed, spoken corrections ("no wait, I mean...") are applied, and punctuation and spoken lists are formatted. English, Dutch, German, French and Spanish each have their own rules.
- **AI polish.** Apple's on-device model copy-edits the result. The default, *Keep my words*, fixes mistakes without rephrasing. Other tones rewrite more freely. A safety check falls back to the rule-based text if the model's output looks wrong.
- **Undo cleanup.** For eight seconds after insertion, the pill offers to restore exactly what you said.
- **Your words.** A dictionary, snippets that expand to longer text, and vocabulary boosting for names and jargon the engine gets wrong.
- **Per app.** Turn dictation off, or pick a different engine, language or cleanup level, for a given app or website. Code editors get a Code category so identifiers arrive without capital letters or full stops.

Beyond dictation:

- **Command Mode.** Select text, speak an instruction such as "make this shorter", and the selection is rewritten.
- **Transcribe Audio File.** Transcribe an existing recording to a `.txt` file next to it.
- **Meeting Notes.** Process a recording on this Mac into a transcript with anonymous, renameable speaker labels and optional draft notes. It works on files you choose, not live meetings.
- **Library.** Searchable history with time-saved stats, and an opt-in way to keep dictation audio for seven days.
- **Shortcuts app.** Start Dictation, Stop Dictation and Transcribe Audio File are available as Shortcuts actions.

The complete list is in [docs/FEATURES.md](docs/FEATURES.md).

## Speech engines

You choose the engine in Settings → Dictation. All of them run on your Mac.

| Engine | Languages | Notes |
| --- | --- | --- |
| **Parakeet Ultra** | 25 European | Default for new installs. NVIDIA Parakeet TDT 0.6B v3, post-trained by moondream. Lower word error rates than Parakeet in our tests. |
| **Parakeet** | 25 European | NVIDIA Parakeet TDT 0.6B v3. Smaller download. |
| **Whisper** | 99+ | OpenAI Whisper large-v3-turbo, quantized. The widest language coverage. |
| **Apple Speech** | Many | Built into macOS. A language pack may download on first use. Shows live text as you speak. |
| **Nemotron** | 25 European | Experimental, hidden until you enable it. Streams live text. Pick a language explicitly for short utterances. |

The word error rates behind these choices were measured on real speech in five languages. See [docs/FAQ.md](docs/FAQ.md) and the reports in [docs/research](docs/research/) for numbers and limits.

## Screenshots

<table>
  <tr>
    <td width="50%"><b>Menu bar</b><br><img src="docs/images/menu-bar.png" alt="EchoNode menu bar menu with Start Dictation, Language, Speech Engine, Transcribe Audio File, Meeting Notes, History, Settings, More and Quit" width="55%"></td>
    <td width="50%"><b>General</b><br><img src="docs/images/settings-general.png" alt="General settings: launch at login, sounds, ranked microphone list and About" width="100%"></td>
  </tr>
  <tr>
    <td width="50%"><b>Dictation</b><br><img src="docs/images/settings-dictation.png" alt="Dictation settings scrolled to the Speech Engine list, with Parakeet Ultra selected" width="100%"></td>
    <td width="50%"><b>Cleanup</b><br><img src="docs/images/settings-cleanup.png" alt="Cleanup settings: intensity, AI polish status, standing instruction and Command Mode" width="100%"></td>
  </tr>
  <tr>
    <td width="50%"><b>Words</b><br><img src="docs/images/settings-words.png" alt="Words settings: vocabulary boosting, learned words and saved terms" width="100%"></td>
    <td width="50%"><b>Apps</b><br><img src="docs/images/settings-apps.png" alt="Apps settings: a list of apps and the selected app's cleanup, engine and language overrides" width="100%"></td>
  </tr>
  <tr>
    <td width="50%"><b>Library</b><br><img src="docs/images/settings-library.png" alt="Library: dictation stats and a list of recent dictations with their original transcripts" width="100%"></td>
    <td width="50%"><b>Undo cleanup</b><br><img src="docs/images/hud-undo.png" alt="The recording pill offering Undo after text was cleaned up" width="55%"></td>
  </tr>
</table>

The screenshots use built-in sample data. `scripts/retake-screenshots.sh` regenerates them from a Debug build without touching real settings (see [docs/DEVELOPMENT.md](docs/DEVELOPMENT.md)).

## Privacy

Speech recognition, translation and AI polish run on your Mac. EchoNode does not upload recordings or transcripts. There is no account, telemetry or crash reporting.

- Model downloads use Hugging Face and its download hosts by default. macOS handles Apple language pack downloads. Update checks contact GitHub, which sees your IP address and ordinary HTTP metadata, and never include dictation content; system profiling is off.
- Dictation uses a temporary recovery file, normally removed when you stop. If a recording is interrupted, the file can remain for recovery at launch. EchoNode sweeps quarantined audio older than seven days. Keeping playable dictation audio in the Library is opt-in.
- History is stored locally. Clearing it in **Settings → Library** leaves Scratchpad text, dictionary entries and recovery files in place.
- EchoNode can read the target field to verify insertion or provide AI polish context. It can also read a selection you ask it to change. These reads skip fields identified as secure or protected through Accessibility and fields EchoNode cannot classify.

[Privacy in detail](docs/PRIVACY.md) covers recovery, voice lock, per-site rules, the clipboard and exports. To report a security issue, see [SECURITY.md](SECURITY.md).

## Good to know

- Dictation works in most text fields. A few apps block both Accessibility insertion and paste (some custom-drawn editors, for example); turn dictation off for those in Settings → Apps.
- The AI polish safety check is a heuristic. It can reject a legitimate edit, in which case you get the rule-cleaned text.
- Cleanup rules for German, French and Spanish are deliberately conservative and have not been checked by native speakers.
- Nemotron is experimental.
- The app's own text is English and Dutch, following your macOS language.
- Some paths have mostly been tested with fakes rather than on every kind of hardware: switching microphones mid-recording, insertion into every kind of app, and Meeting Notes on long recordings. Reports are welcome.
- macOS may play its own Globe-key action alongside the Fn key. Set System Settings → Keyboard → "Press 🌐 key to" to "Do Nothing" if that bothers you.

## Build from source

You need an Apple silicon Mac with Xcode 27 or newer and Homebrew. The app itself runs on macOS 26 or newer.

```bash
git clone https://github.com/jmpijll/echonode.git
cd echonode
./scripts/bootstrap.sh   # installs xcodegen, swiftlint and swiftformat, then generates the project
make build
```

`EchoNode.xcodeproj` is generated from `project.yml` and not checked in. `make build` and `make test` sign with the maintainer's Developer ID certificate when it is in your keychain and otherwise build unsigned automatically. An unsigned build is ad-hoc signed by Xcode, so macOS treats each rebuild as a new app and asks for Microphone and Accessibility again. The setup window walks you through it.

The app is Swift 6 and SwiftUI. See [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) for how it fits together, [docs/DEVELOPMENT.md](docs/DEVELOPMENT.md) for the full development workflow and [docs/SIGNING.md](docs/SIGNING.md) for release signing.

## Documentation

| Document | What is in it |
| --- | --- |
| [docs/FEATURES.md](docs/FEATURES.md) | Every feature in detail |
| [docs/FAQ.md](docs/FAQ.md) | Offline use, languages, permissions, per-site rules |
| [docs/PRIVACY.md](docs/PRIVACY.md) | What is read, stored and when |
| [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) | Pipeline and module map |
| [docs/DEVELOPMENT.md](docs/DEVELOPMENT.md) | Setup, tests, screenshots, smoke tests |
| [docs/ROADMAP.md](docs/ROADMAP.md) | What is open, parked or out of scope |
| [docs/MILESTONES.md](docs/MILESTONES.md) | Release history by milestone |
| [CHANGELOG.md](CHANGELOG.md) | Changes per release |
| [AGENTS.md](AGENTS.md) | Repository conventions for contributors and coding agents |

## Contributing

Bug reports and focused fixes are welcome. [CONTRIBUTING.md](CONTRIBUTING.md) lists the checks to run and the commit conventions.

## License and acknowledgements

EchoNode is [MIT](LICENSE) licensed, © 2026 Jamie van der Pijll. It was inspired by [Wispr Flow](https://wisprflow.ai) and is not affiliated with it.

The speech models are downloaded at runtime and are not part of this repository. They come from NVIDIA, moondream, OpenAI, Silero and others under their own licenses; see [THIRD_PARTY.md](THIRD_PARTY.md) for the full list. Built with [FluidAudio](https://github.com/FluidInference/FluidAudio), [WhisperKit](https://github.com/argmaxinc/argmax-oss-swift) and [KeyboardShortcuts](https://github.com/sindresorhus/KeyboardShortcuts).
