# 0008 — Developer ID signing for local builds

- Status: Accepted (supersedes the "now: ad-hoc" half of [0005](0005-adhoc-signing-now-developer-id-later.md))
- Date: 2026-07-15

## Context

ADR 0005 chose ad-hoc signing for local builds because there was no paid Apple Developer membership. That constraint is gone: the membership exists, releases have been Developer-ID-signed and notarized since `v0.9.0`, and the certificate ("Developer ID Application: Jamie van der Pijll") sits in the login keychain of the one machine this app is developed on.

The daily cost of keeping ad-hoc local builds was real: macOS ties TCC permission grants (Microphone, Accessibility) to the code signature, an ad-hoc signature changes on every rebuild, so **every rebuild dropped both grants** — the single biggest recurring friction of developing and hand-testing this app, worked around by onboarding re-runs and documented in five different places.

Two things had to be true for the switch to be safe, and both were verified rather than assumed:

- **CI must not need the certificate.** It never sees the project default — `ci.yml` passes `CODE_SIGN_IDENTITY=- CODE_SIGNING_ALLOWED=NO` on the `xcodebuild` command line, and `release.yml` passes its own imported-certificate identity. Both override the project setting, so neither is affected.
- **The Makefile was the hidden second half of the problem.** `make build`/`make test` passed the same `CODE_SIGNING_ALLOWED=NO` overrides as CI — so changing `project.yml` alone did nothing (verified empirically: the built app stayed `linker-signed, adhoc` until the Makefile overrides were removed).

## Decision

- `project.yml` base settings: `CODE_SIGN_IDENTITY: "Developer ID Application"`, `DEVELOPMENT_TEAM: PAW49RLWAA` (style stays Manual). Xcode resolves the identity name against the keychain.
- The Makefile no longer disables signing; `make build`/`make test` produce Developer-ID-signed products. Building on a machine without the certificate means passing `CODE_SIGNING_ALLOWED=NO` manually (documented in the Makefile itself).
- The `EchoNodeTests` bundle gains `GENERATE_INFOPLIST_FILE: YES` — a signed bundle must carry an Info.plist, which the test target never needed while local signing was disabled.
- Debug keeps hardened runtime OFF (unchanged from 0005): it's what lets the test bundle load into the app host, and local debug builds don't need it.

## Consequences

- **TCC grants now survive rebuilds** — the signature (team + identifier) is stable across builds. One final re-grant is needed on the first signed build, since the signature changes one last time (ad-hoc → Developer ID).
- A future contributor without the certificate can't `make build` out of the box; the Makefile documents the one-line override. Accepted: this is a single-owner project, and CI proves the no-certificate path continuously.
- ADR 0005's release-pipeline half (env-gated signing in `release.yml`) is unchanged and remains the live design.
