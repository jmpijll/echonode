# Security policy

EchoNode is a local-only macOS app: no server, no telemetry, and no network traffic beyond model downloads.

## Reporting a vulnerability

Report it privately through [GitHub's private vulnerability reporting](https://github.com/jmpijll/echonode/security/advisories/new)
rather than in a public issue. Include what you did, what happened, and the macOS and EchoNode versions from the
menu bar's About window. This is a spare-time solo project — expect a first reply within about a week, not within hours.

## What EchoNode does with your data

- **No telemetry.** No analytics, no crash reporting, no usage pings.
- **No network traffic beyond model downloads.** The app's only outbound requests fetch speech-recognition model
  files from public model repositories into `~/Library/Application Support/EchoNode/Models`, and only when you
  select an engine for the first time.
- **Audio, transcripts and history never leave the Mac.** Recognition and AI polish run on-device; history is local
  SwiftData you can clear at any time.
- **No credentials.** EchoNode stores no API keys and asks for none.

## Supported versions

Only the [latest release](https://github.com/jmpijll/echonode/releases/latest) gets fixes. Older tags are kept for
the record, not patched.

## Scope

In scope: anything that breaks the guarantees above (data leaving the machine, a permission used beyond its stated
purpose), a crash triggered by dictating or opening a file, or a signed, notarized release that macOS refuses to
open. Out of scope: transcription-quality complaints (file those as normal bugs), and vulnerabilities in
third-party dependencies (report those upstream — see the pinned versions in `project.yml`).
