# Signing & Notarization

## Current approach: ad-hoc signing

EchoNode is built **without an Apple Developer account**:

- `CODE_SIGN_IDENTITY: "-"` (ad-hoc), `CODE_SIGN_STYLE: Manual`, no team — see `project.yml`.
- Hardened runtime is enabled for Release builds with the `com.apple.security.device.audio-input` entitlement; Debug builds disable it so unsigned unit-test bundles can load.
- App Sandbox is off (required for the Accessibility API used for text insertion).
- CI builds with `CODE_SIGNING_ALLOWED=NO` — CI artifacts are never distributed.

### Consequences of ad-hoc signing

- **TCC grants do not survive rebuilds.** macOS ties Microphone/Accessibility permission grants to the code signature; every rebuild looks like a new app, so grants must be re-issued. Onboarding detects missing permissions and can be re-run any time from the menu bar.
- **Gatekeeper**: a downloaded ad-hoc-signed app shows the "unidentified developer" warning; users must right-click → Open (or use `xattr -d com.apple.quarantine`). Locally built apps are unaffected.
- No notarization is possible without a Developer ID.

## Future: Developer ID + notarization (env-gated design)

The release pipeline (M9) will be written so that "real" signing turns on by **setting repository secrets — no workflow changes**. The steps below are the concrete walkthrough for setting that up once you have an active Apple Developer Program membership. **Do this entirely on your own machine, in your own terminal** — an agent should never see or handle your certificate password, private key, or notarization credentials (see "What to hand an agent" below).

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

### 7. What the M9 release workflow will do with these

Once the secrets exist, the M9 release workflow (not built yet — it's later in the roadmap) will:

- import the certificate into a temporary CI keychain from `MACOS_CERTIFICATE` + `MACOS_CERTIFICATE_PASSWORD`,
- `codesign --sign "Developer ID Application: … ($APPLE_TEAM_ID)" --options runtime --entitlements Support/EchoNode.entitlements` the app,
- `xcrun notarytool submit EchoNode.dmg --key <(echo "$NOTARY_KEY" | base64 -d) --key-id $NOTARY_KEY_ID --issuer $NOTARY_ISSUER_ID --wait` then `xcrun stapler staple`,
- fall back to the ad-hoc path (unsigned DMG, Gatekeeper caveat in release notes) if the secrets aren't present — so this stays optional and CI never breaks for lack of a certificate.

### What to hand an agent

An agent (Claude Code or otherwise) can safely: read this checklist, write/review the M9 workflow YAML that *consumes* `secrets.MACOS_CERTIFICATE` etc. by name, and tell you which secret names it expects. It should never see the certificate password, the `.p12`/`.p8` file contents, or the notarization key — those go straight from your terminal into GitHub Secrets, never into chat, a file the agent reads, or a command the agent runs. If an agent ever asks you to paste one of these values to it, decline and do that step yourself instead.

Until the secrets exist and the M9 workflow is built, tags produce ad-hoc builds only, and this file is the checklist for flipping the switch.
