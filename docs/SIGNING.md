# Signing & Notarization

## Local development builds: Developer ID signing (ADR 0008)

`make build`/`make test` and local Debug builds sign with the same Developer ID certificate the release pipeline uses ("Developer ID Application: Jamie van der Pijll", in the login keychain):

- `CODE_SIGN_IDENTITY: "Developer ID Application"`, `CODE_SIGN_STYLE: Manual`, `DEVELOPMENT_TEAM: PAW49RLWAA` — see `project.yml`.
- **TCC grants survive rebuilds** — the signature is stable across builds, so Microphone/Accessibility only need granting once. This was the whole point of the switch (see [ADR 0008](decisions/0008-developer-id-signing-for-local-builds.md)); before it, every rebuild dropped both grants.
- Hardened runtime is enabled for Release builds with the `com.apple.security.device.audio-input` entitlement; Debug builds disable it so the unit-test bundle can load into the app host.
- App Sandbox is off (required for the Accessibility API used for text insertion).
- CI builds with `CODE_SIGNING_ALLOWED=NO` (a command-line override — CI runners have no certificate and CI artifacts are never distributed). Building locally on a machine without the certificate needs the same override; the Makefile documents it.

### Historical note: ad-hoc signing (before 2026-07-15)

Local builds were ad-hoc signed from the project's start through `v1.1.0` (ADR 0005) because no Apple Developer membership existed yet. The consequence — TCC grants dropped on every rebuild — shaped several docs and workflows (onboarding's re-run support, the re-grant FAQ). Those remain useful for anyone building from source without the certificate, since that path is still ad-hoc.

## Two ways to release: the workflow or the local script

A release is a `vX.Y.Z` tag with a GitHub Release built from it. There are two ways to produce one, and **a given tag uses exactly one of them**. Both create the GitHub Release for the tag, so the second one fails.

1. **The `Release` workflow** (`.github/workflows/release.yml`) runs when a `vX.Y.Z` tag is pushed. See "Release builds" below.
2. **`scripts/release-local.sh`** (`make release-local VERSION=X.Y.Z`) runs the same archive, sign, package and publish steps on a Mac, as the manual alternative.

**Decide which one before you push the tag.** Pushing the tag starts the workflow, and disabling it afterwards cannot stop a run that has already started.

- **Default:** push the tag. The workflow does the rest.
- **Manual:** run `gh workflow disable Release`, push the tag, run `make release-local VERSION=X.Y.Z`, then run `gh workflow enable Release`. Re-enable the workflow even if the script fails.

Both release steps pass `--verify-tag` to `gh release create`, so a missing tag is an error and `gh` never creates one. The workflow also stops before building when a release for the tag already exists, but that is a backstop, not the plan.

Before either: bump `MARKETING_VERSION` in `project.yml`, add the version's section to `CHANGELOG.md`, merge to `main` and wait for a green CI run.

### Local release builds

`scripts/release-local.sh` signs with the same Developer ID certificate local `make build` already uses (ADR 0008, above). **Notarization is a separate, optional step** that needs its own one-time local setup, distinct from the GitHub Secrets walkthrough below — that guide uploads credentials *to GitHub* for the CI runner to use; it does not configure anything on this machine.

### Setting up a local notarytool credential profile

**Do this entirely in your own terminal — an agent should not run `store-credentials` for you, since it means typing/pasting a password or key into a command it constructs.** Two ways, matching the two notarization-credential kinds Apple supports:

**Option A — reuse the App Store Connect API key from the GitHub Secrets setup**, if you still have the `.p8` file (step 4 below) saved somewhere secure (a password manager, not `~/Downloads`):

```bash
xcrun notarytool store-credentials "echonode-notary" \
  --key /path/to/AuthKey_XXXXXXXXXX.p8 \
  --key-id <NOTARY_KEY_ID> \
  --issuer <NOTARY_ISSUER_ID>
```

**Option B — Apple ID + app-specific password**, if the `.p8` was already deleted (the guide below tells you to delete it once it's in GitHub Secrets) and generating a new API key feels like overkill for local-only use:

```bash
xcrun notarytool store-credentials "echonode-notary" \
  --apple-id <your Apple ID email> \
  --team-id PAW49RLWAA
# prompts for an app-specific password — generate one at appleid.apple.com →
# Sign-In and Security → App-Specific Passwords
```

Either way, this stores the credential in your login keychain under the profile name `echonode-notary` (or whatever name you pick) — `notarytool` reads it by name from then on; the credential itself never appears in a command an agent runs or a file an agent reads.

Once set, pass the profile name to the local release script:

```bash
NOTARY_PROFILE=echonode-notary make release-local VERSION=1.10.0
```

Without `NOTARY_PROFILE` set, `scripts/release-local.sh` still produces a real Developer-ID-signed DMG (not ad-hoc: local builds are Developer-ID-signed by default per ADR 0008, a better starting point than the workflow's ad-hoc fallback), just not notarized. Gatekeeper will show an "unidentified developer" warning on first launch, and the script adds the same caveat to the release notes that `release.yml`'s ad-hoc path adds.

## Sparkle's nested code (ADR 0009)

Xcode signs `Sparkle.framework` but not the helpers inside it, so `Autoupdate`, `Updater.app` and the XPC services keep Sparkle's ad-hoc signature, and notarization rejects that. After `xcodebuild archive`, and before notarizing, run `scripts/sign-sparkle.sh <EchoNode.app> "<Developer ID Application identity>"`. It removes the XPC services (EchoNode is not sandboxed, so it does not use them), signs the rest with hardened runtime and a secure timestamp, signs the app again with its entitlements and designated requirement kept, and verifies that every Sparkle binary has the app's team. Run it with `verify-only` as a third argument to check an app without changing it. The release tooling does not call it yet. Both release paths already run `scripts/check-sparkle-key.sh` before they build, which refuses to release while `SPARKLE_PUBLIC_ED_KEY` in `project.yml` is not a real EdDSA public key.

## Release builds: Developer ID + notarization (env-gated)

`.github/workflows/release.yml` (M9) builds on every `vX.Y.Z` tag push. It signs, hardens, notarizes, and staples automatically when all six secrets below exist on the repo. They are set on `jmpijll/echonode`, so a tag produces a Developer-ID-signed, notarized build. If all six are absent (a fork, or secrets removed on purpose), the workflow falls back to an ad-hoc DMG with a Gatekeeper note in the release body. If only some are set, it fails before building and lists the missing secret names, so a typo or a forgotten secret never silently ships an ad-hoc build.

Before it builds, the workflow checks that the tag is `vX.Y.Z`, that no GitHub Release for the tag exists yet, and that `MARKETING_VERSION` in `project.yml` equals the tag's version. After it builds, it runs `hdiutil verify` on the DMG, `codesign --verify --deep --strict` on the app, and compares the app's bundle version with the tag, and only then publishes. A notarized build is also checked with `stapler validate`. The workflow's runs are on a GitHub-hosted `macos-26` runner; `scripts/ci-select-xcode.sh` picks the newest stable Xcode on it and fails if none is 26.6 or newer.

The steps below are the concrete walkthrough for setting these secrets up from scratch, kept for reference (e.g. if the certificate needs renewing). **Do this entirely on your own machine, in your own terminal** — an agent should never see or handle your certificate password, private key, or notarization credentials (see "What to hand an agent" below).

### 1. Create a Developer ID Application certificate

Easiest path is Xcode, since it also creates and stores the private key for you:

1. Xcode → Settings → **Accounts** → select your Apple ID → your team → **Manage Certificates…**
2. Click **+** (bottom left) → **Developer ID Application**. Xcode generates the key pair, sends the CSR to Apple, and installs the resulting certificate in your login keychain in one step.

(Web-portal alternative: [developer.apple.com → Certificates, Identifiers & Profiles](https://developer.apple.com/account/resources/certificates/list) → **+** → **Developer ID** → **Developer ID Application**, which requires generating a CSR yourself first via Keychain Access → Certificate Assistant → Request a Certificate from a Certificate Authority. Only use this if Xcode's flow doesn't work — it's more steps for the same result.)

### 2. Export it as a `.p12`

1. Open **Keychain Access** → **My Certificates**.
2. Find "Developer ID Application: Jamie van der Pijll (TEAMID)" — expand it to confirm the private key is nested underneath (no key = the cert is useless for signing; redo step 1).
3. Right-click the certificate (not just the key) → **Export "Developer ID Application: …"** → format **Personal Information Exchange (.p12)** → save as `certificate.p12`.
4. You'll be asked to set a **password for the exported file** — pick a new one for this purpose, not an existing password. This becomes `MACOS_CERTIFICATE_PASSWORD`.

### 3. Get your Team ID

Xcode → Settings → Accounts → your team shows a 10-character ID (e.g. `A1B2C3D4E5`). This becomes `APPLE_TEAM_ID`.

### 4. Create notarization credentials (App Store Connect API key — recommended)

An API key doesn't expire or need 2FA-app-specific-password rotation like an Apple ID + app-specific password does, so it's the better long-term choice for CI:

1. [appstoreconnect.apple.com](https://appstoreconnect.apple.com) → **Users and Access** → **Integrations** tab → **Team Keys** → **+** to generate a key with the **Developer** role.
2. Note the **Key ID** and **Issuer ID** shown on that page (`NOTARY_KEY_ID`, `NOTARY_ISSUER_ID`).
3. Download the `.p8` private key file **immediately** — Apple only lets you download it once. This becomes `NOTARY_KEY` (base64-encoded, see below).

### 5. Base64-encode the secrets that need to be files

GitHub secrets are text, so binary files (the `.p12`, the `.p8`) get base64-encoded; the release workflow decodes them back to files at build time.

```bash
base64 -i certificate.p12 | pbcopy      # MACOS_CERTIFICATE — paste from clipboard
base64 -i AuthKey_XXXXXXXXXX.p8 | pbcopy  # NOTARY_KEY — paste from clipboard
```

### 6. Add the repository secrets yourself

Run these in your own terminal (or use the GitHub web UI: repo → Settings → Secrets and variables → Actions → New repository secret). Either way, **you** provide the values — an agent should not be asked to type or paste secret material into `gh secret set` on your behalf, since that means it handled credentials in plain text.

```bash
gh secret set MACOS_CERTIFICATE --repo jmpijll/echonode           # paste base64 .p12
gh secret set MACOS_CERTIFICATE_PASSWORD --repo jmpijll/echonode  # the export password from step 2
gh secret set APPLE_TEAM_ID --repo jmpijll/echonode               # from step 3
gh secret set NOTARY_KEY_ID --repo jmpijll/echonode                # from step 4
gh secret set NOTARY_ISSUER_ID --repo jmpijll/echonode             # from step 4
gh secret set NOTARY_KEY --repo jmpijll/echonode                   # paste base64 .p8
```

Delete `certificate.p12` and the `.p8` key file from disk once they're in GitHub Secrets (or move them somewhere encrypted, like a password manager) — don't leave signing keys sitting in `~/Downloads`.

### 7. What `.github/workflows/release.yml` does with these

On a `vX.Y.Z` tag push, once it detects that all six secrets are set:

- imports the certificate into a temporary CI keychain from `MACOS_CERTIFICATE` + `MACOS_CERTIFICATE_PASSWORD`, then reads the imported identity's exact name back out via `security find-identity` (rather than hardcoding "Developer ID Application: Jamie van der Pijll (…)" in the workflow, which would break if the certificate's registered name ever changes),
- runs `xcodebuild archive` with `CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY="$IDENTITY" DEVELOPMENT_TEAM="$APPLE_TEAM_ID"` — hardened runtime and the audio-input entitlement come from `project.yml`'s existing Release config, no override needed,
- zips the exported `.app`, `xcrun notarytool submit … --key notary_key.p8 --key-id … --issuer … --wait`, then `xcrun stapler staple` the `.app` itself (so the staple travels with it even outside the original DMG),
- packages the (possibly stapled) `.app` into a DMG with `scripts/make-dmg.sh` (plain `hdiutil` and the checked-in window layout, no Finder scripting), and publishes a GitHub Release with notes pulled from the matching `CHANGELOG.md` section.

If all six secrets are absent, it builds and packages an ad-hoc DMG instead and adds a Gatekeeper caveat to the release notes. `project.yml` defaults to Developer ID signing (ADR 0008), which a runner without the certificate cannot do, so the ad-hoc step passes `CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY=- DEVELOPMENT_TEAM=` explicitly.

### What to hand an agent

An agent (Claude Code or otherwise) can safely: read this checklist, write/review the release workflow YAML that *consumes* `secrets.MACOS_CERTIFICATE` etc. by name, and tell you which secret names it expects. It should never see the certificate password, the `.p12`/`.p8` file contents, or the notarization key — those go straight from your terminal into GitHub Secrets, never into chat, a file the agent reads, or a command the agent runs. If an agent ever asks you to paste one of these values to it, decline and do that step yourself instead.

The signing/notarization steps specifically (certificate import, `notarytool submit`, `stapler staple`) can only be exercised for real by actually pushing a tag with the real secrets present — an agent can validate everything else locally (the archive build, the DMG packaging with `scripts/make-dmg.sh --self-test`, the changelog-notes extraction, YAML/shellcheck linting) but cannot rehearse the signing path itself without seeing secret material, which it must never do. The first tag pushed after the secrets existed is the first real test of that path. The workflow was idle from July to December 2026 while releases went through `release-local.sh`, and was updated in that time, so treat the first tag pushed after it was re-enabled as a real test again, and check the release's DMG before announcing it.
