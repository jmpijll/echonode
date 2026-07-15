# 0005 — Ad-hoc signing now; env-gated Developer ID + notarization later

- Status: Partially superseded by [0008](0008-developer-id-signing-for-local-builds.md) (2026-07-15) — local builds now sign with the Developer ID certificate; the env-gated release-pipeline half below remains the live design
- Date: 2026-07-11

## Context

Proper macOS distribution (Developer ID signing + notarization) requires a paid Apple Developer membership. EchoNode is currently a personal-use app built from source on the machine it runs on; there is no membership today, but the option should stay one configuration change away — not a release-pipeline rewrite.

Signing choice has a real UX consequence: macOS TCC ties permission grants (Microphone, Accessibility) to the code signature. Ad-hoc signatures change on every rebuild, so grants are dropped each time the binary changes.

## Decision

- **Now**: ad-hoc signing (`CODE_SIGN_IDENTITY: "-"`, manual style, no team). Hardened runtime ON for Release with the audio-input entitlement; App Sandbox OFF (Accessibility API requirement). CI never signs (`CODE_SIGNING_ALLOWED=NO`).
- **Later**: the M9 release workflow is written **env-gated** — if Developer ID secrets (`MACOS_CERTIFICATE`, `MACOS_CERTIFICATE_PASSWORD`, `APPLE_TEAM_ID`, notarytool credentials) exist, it imports the cert, signs, notarizes with `xcrun notarytool`, and staples; if not, it produces the ad-hoc build. Exact steps live in [SIGNING.md](../SIGNING.md).

## Consequences

- Zero cost today; flipping to real signing means adding secrets, not editing workflows.
- **Permissions must be re-granted after every rebuild.** Onboarding and the menu bar expose a re-runnable permissions check, and UI copy explains why grants disappear (this is the main day-to-day friction of the no-paid-account route).
- Distributed ad-hoc builds hit Gatekeeper's "unidentified developer" flow (right-click → Open); documented in SIGNING.md and future release notes.
