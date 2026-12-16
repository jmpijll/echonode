# Contributing

Bug fixes and focused improvements are welcome. EchoNode is a spare-time project, so expect replies in days, not hours.

For anything bigger than a fix, open an issue first. The scope is on-device dictation, cleanup and insertion; [docs/ROADMAP.md](docs/ROADMAP.md) lists what is open, parked or out of scope. Nothing that sends audio or text off the Mac will be accepted.

## Setting up

You need an Apple silicon Mac with Xcode 27+ and Homebrew. The app itself runs on macOS 26+.

```bash
git clone https://github.com/jmpijll/echonode.git
cd echonode
./scripts/bootstrap.sh
```

`EchoNode.xcodeproj` is generated from `project.yml` and is not committed. Run `make generate` after adding, removing or renaming files. See [docs/DEVELOPMENT.md](docs/DEVELOPMENT.md) for the details.

`make build` and `make test` sign with the maintainer's Developer ID certificate when it is in your keychain. Without it they build unsigned automatically, so macOS asks for Microphone and Accessibility again after each rebuild.

## Before opening a pull request

Run these, in this order, and make sure they pass:

```bash
make generate
make build
make test
make lint      # swiftlint --strict + swiftformat --lint
```

`make lint` needs exactly SwiftLint 0.65.0 and SwiftFormat 0.62.1, because other versions flag different things. `./scripts/bootstrap.sh` (or `scripts/lint-tools.sh install`) installs them into `.tools/bin`, and `make lint` stops with a clear message if yours differ.

CI (`.github/workflows/ci.yml`) runs the same four steps on every pull request. Please run them locally first and say in the pull request which ones you ran.

## Conventions

[AGENTS.md](AGENTS.md) is the full list; it is written for coding agents but applies to everyone. The ones people trip over:

- **Conventional Commits** (`feat:`, `fix:`, `docs:`, `test:`, `refactor:`, `chore:`), one logical change per commit.
- **`CHANGELOG.md`**: a user-facing change adds an entry under `[Unreleased]` in the same commit.
- **Strings**: every new user-facing string needs matching `en` and `nl` entries in `EchoNode/Resources/Localizable.xcstrings`. Dutch should read as natural Dutch, not a word-for-word translation.
- **Settings**: every new control also gets a `SettingsView.searchIndex` entry, or sidebar search will not find it.
- **Tests** must not need Microphone or Accessibility permission, the real `UserDefaults`, the real SwiftData store or any network access, and must pass on any system language. Use fakes and in-memory stores.
- **Never commit** model files, certificates, API keys or `.env` files. Models are downloaded at runtime.
- **Logging** goes through `Core/Logging`, never `print`.

Before changing code, read [docs/CODEBASE-NOTES.md](docs/CODEBASE-NOTES.md); it records the gotchas that cost time before.

## Reporting bugs

Use the bug report template and include your macOS version, chip, EchoNode version and the Speech Engine. Say which app you were dictating into if it matters. Do not attach recordings or transcripts you would not want public. Security problems go through [SECURITY.md](SECURITY.md), not a public issue.

## License

By contributing you agree that your contribution is licensed under the [MIT License](LICENSE).
