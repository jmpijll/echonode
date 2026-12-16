# 0007 — Update-availability: a manual "Check for Updates…" link, not an automatic checker or Sparkle

- Status: Accepted
- Date: 2026-07-15
- Status note (2026-12-16): the private-repo constraint described below no longer applies, because the repository is public. The decision itself is unchanged for now. In-app updates (Sparkle) are tracked in [issue #16](https://github.com/jmpijll/echonode/issues/16), and `AppInfo.offersUpdateCheck` stays `false` until they ship.

## Context

M14 ("v1.0 readiness," `docs/archive/REVIEW-2026-07-15.md` §4) called for an update-availability mechanism — someone who downloaded a DMG from the Releases page has no way to learn a newer version exists, short of manually revisiting GitHub.

Two conventional options exist for a native Mac app:

1. **Sparkle** — the standard third-party auto-update framework. Downloads and installs updates automatically from a signed "appcast" XML feed.
2. **A lightweight in-app check** against GitHub's own Releases API, comparing the latest tag against `AppInfo.version`.

Both assume the update source is reachable **anonymously** — the shipped app has no user identity and cannot safely embed a credential (any token baked into a distributed binary can be extracted and abused by anyone who downloads the DMG).

`AGENTS.md` has a hard rule: **the repo must stay private** (`gh repo view jmpijll/echonode --json isPrivate` → `true`). This directly conflicts with anonymous reachability — verified live before deciding, not assumed:

```
$ curl -s -o /dev/null -w "%{http_code}\n" "https://api.github.com/repos/jmpijll/echonode/releases/latest"
404
```

A private repo's Releases API returns `404` to an unauthenticated request, identical to "repo doesn't exist" — there is no way to distinguish "no releases" from "no access" from outside, and no way to fix this without either making the repo (or a separate public artifact) public, or embedding a credential in the app.

## Decision

- **No automatic version check.** The app never makes a background network call to determine whether it's current — this would either silently fail forever (private repo, unauthenticated) or require infrastructure (a separate public manifest, a scoped token, a second thing to keep in sync on every release) disproportionate to "lightweight" for a project at this stage (single owner, small audience).
- **No Sparkle.** Sparkle's whole value proposition — automatic background download and install — needs the same anonymous-reachability precondition (a public, signed appcast feed) that the private-repo constraint rules out, plus EdDSA signing key management this project doesn't otherwise need. Not worth the dependency weight for a mechanism that can't do its core job here.
- **A manual "Check for Updates…" menu item** (`MenuBarView`, near "About EchoNode") that opens `AppInfo.releasesURL` (`https://github.com/jmpijll/echonode/releases`) in the default browser. The repo owner's own authenticated `github.com` session already has access to the private repo — this works today, requires no new infrastructure, and is the same category of action as the existing "GitHub"/"Report an Issue" links in the About tab (an explicit, user-initiated browser navigation, not an automatic background network call — so `AppInfo.privacyStatement`'s "nothing leaves your device" claim, which is about *automatic* app behavior, doesn't need updating for this).

## Consequences

- No proactive "a new version is available" notification — the user has to think to click "Check for Updates…", the same limitation as clicking "GitHub" today. Acceptable for a private, single-owner-tested tool; revisit if/when this app has a broader distribution story that would also resolve the private-repo/anonymous-reachability conflict (e.g. a public releases mirror).
- Zero new dependencies, zero new secrets, zero new CI steps.
- If the repo's visibility model ever changes (e.g. a public releases-only mirror repo), the lightweight in-app version-check design considered here becomes viable without revisiting this decision's reasoning — only the "no automatic check" conclusion would need reopening, not the "no Sparkle" one.
