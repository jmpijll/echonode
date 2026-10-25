# Development

## Setup

```bash
git clone https://github.com/jmpijll/echonode.git
cd echonode
./scripts/bootstrap.sh
```

The bootstrap script installs `xcodegen`, `swiftlint`, `swiftformat` and `create-dmg` via Homebrew and generates `EchoNode.xcodeproj`. Requirements: Apple Silicon Mac, macOS 26+, Xcode 26.6+.

## XcodeGen workflow

The Xcode project is **generated, not committed**. `project.yml` is the single source of truth — it also produces `Support/Info.plist` and `Support/EchoNode.entitlements` (all gitignored).

- After adding, removing, or renaming source files: `make generate` (source directories are globbed, so no `project.yml` edit is needed — just regenerate).
- After changing build settings, Info.plist keys, or entitlements: edit `project.yml`, then `make generate`.
- Never edit the `.xcodeproj` or anything in `Support/` directly; changes will be lost on the next generation.

## Make targets

| Target | What it does |
| --- | --- |
| `make generate` | Regenerate `EchoNode.xcodeproj` from `project.yml` |
| `make build` | Generate + `xcodebuild build` (arm64; signs with the Developer ID certificate if present, ADR 0008 — otherwise pass `CODE_SIGNING_ALLOWED=NO` for an ad-hoc build, see below) |
| `make test` | Generate + `xcodebuild test` (unit tests, Swift Testing) |
| `make lint` | `check-pins`, then `swiftlint --strict` + `swiftformat --lint .` |
| `make check-pins` | Offline parity check (`scripts/check-dependency-pins.sh`): `project.yml` and `Tools/ValidationHarness/Package.swift` must pin the same FluidAudio and argmax-oss-swift versions and traits, all exactly, and the harness `Package.resolved` must record them. |
| `make format` | Apply SwiftFormat to the whole repo |
| `make validate` | M46's pre-tag regression gate: the synthetic clean corpus through all five engines, mean WER per engine × language diffed against `Tools/ValidationHarness/baseline.json`. Fails closed (exit 2) on a missing baseline, a cell absent from the run, skipped input, an engine/recognition error, or any cell regressing beyond tolerance. Needs this machine's downloaded models — local only, never CI. Run before tagging. |
| `make release-local VERSION=X.Y.Z` | Archive, sign, optionally notarize (`NOTARY_PROFILE=...`), package a DMG, and publish a GitHub Release — see [SIGNING.md](SIGNING.md). Used while `.github/workflows/release.yml` is paused (see `docs/HANDOFF.md`). |

## Dependency pins

The app resolves its Swift packages through `project.yml`, whose generated `.xcodeproj` (and its lock file) is gitignored. Every package there is therefore pinned with `exactVersion:`, never `from:`, so a clean checkout builds the SDKs the release gate validated. `Tools/ValidationHarness/Package.swift` pins FluidAudio and argmax-oss-swift to the same versions with `exact:`, and `make check-pins` (part of `make lint`) fails when the two disagree, when either side uses a range, or when the harness `Package.resolved` differs.

To bump a package: change the version in `project.yml` and in `Tools/ValidationHarness/Package.swift`, run `swift package resolve` in the harness directory, `make check-pins`, then `make generate build test lint` and `make validate`. Re-record `baseline.json` only deliberately (`bench --write-baseline`), with the reason in the commit body.

FluidAudio links a prebuilt text-normalisation library (NemoTextProcessing) that EchoNode does not use. Both manifests set `traits: []` on FluidAudio to leave it out; `traits:` in `project.yml` needs XcodeGen 2.46.0 or newer.

## Commit conventions

- **[Conventional Commits](https://www.conventionalcommits.org/)**: `feat:`, `fix:`, `docs:`, `ci:`, `build:`, `refactor:`, `test:`, `chore:`.
- **One logical change per commit.** Write a body when the rationale isn't obvious from the diff.
- Update `CHANGELOG.md` (and the README/ROADMAP status when a milestone completes) in the same commit as the user-facing change.
- **Push in batches** at the end of a work phase, not per-commit — every push burns 10x-billed macOS CI minutes.
- Before pushing, everything in the next section must pass locally.

## Verifying locally

```bash
make generate   # project must generate cleanly
make build      # app must build
make test       # unit tests must pass
make lint       # swiftlint --strict and swiftformat --lint must be clean
```

CI (`.github/workflows/ci.yml`) runs the same steps on a `macos-26` runner, using `build-for-testing` + `test-without-building` so the app and tests share one build — **currently paused** (private-repo macOS minutes; see `docs/HANDOFF.md`'s "GitHub Actions paused" note), so the commands above are the only verification a push gets until it's re-enabled.

## Running the app

`make build` products land in Xcode's default DerivedData. Easiest during development: open the project in Xcode and run the `EchoNode` scheme. The app is menu-bar-only (`LSUIElement`) — look for the waveform icon in the menu bar, not the Dock.

Local builds sign with the owner's Developer ID certificate (ADR 0008), so Microphone/Accessibility grants persist across rebuilds. On a machine without that certificate, build with `xcodebuild … CODE_SIGNING_ALLOWED=NO` (the ad-hoc path CI uses) — then grants drop on every rebuild; re-run onboarding from the menu ("Setup & Permissions…") after rebuilding. See [SIGNING.md](SIGNING.md).

## Testing

Unit tests use **Swift Testing** (`import Testing`, `@Test`/`#expect`) and live in `EchoNodeTests/`. Keep logic that doesn't need UI (state machines, rule pipelines, mappers) in plain types so it stays testable without the app running. No test may depend on network access, TCC permission grants, or downloaded models — CI has none of those.
