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

The release pipeline (M9) will be written so that "real" signing turns on by **setting repository secrets — no workflow changes**:

1. Join the Apple Developer Program; create a **Developer ID Application** certificate.
2. Export it as `certificate.p12` and add repository secrets:
   - `MACOS_CERTIFICATE` — base64 of the .p12 (`base64 -i certificate.p12`)
   - `MACOS_CERTIFICATE_PASSWORD` — .p12 password
   - `APPLE_TEAM_ID` — 10-character team ID
   - `NOTARY_APPLE_ID` / `NOTARY_PASSWORD` — Apple ID + app-specific password for `notarytool` (or an App Store Connect API key: `NOTARY_KEY_ID`, `NOTARY_ISSUER_ID`, `NOTARY_KEY`)
3. The release workflow will check `if: secrets are present` and then:
   - import the certificate into a temporary keychain,
   - `codesign --sign "Developer ID Application: …" --options runtime --entitlements Support/EchoNode.entitlements` the app,
   - `xcrun notarytool submit EchoNode.dmg --wait` and `xcrun stapler staple`,
   - otherwise fall back to the ad-hoc path (unsigned DMG with the Gatekeeper caveat documented in release notes).

Until then, tags produce ad-hoc builds only, and this file is the checklist for flipping the switch.
