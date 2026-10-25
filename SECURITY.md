# Security policy

EchoNode is a local-only macOS app: no server, no telemetry, and no network traffic beyond model and
language-pack downloads.

## Reporting a vulnerability

Report privately to the maintainer via the contact options on their [GitHub profile](https://github.com/jmpijll).
Please don't open a public issue for security problems. Include what you did, what happened, and the macOS and
EchoNode versions from the menu bar's About window. This is a spare-time solo project — expect a first reply within
about a week, not within hours.

GitHub private vulnerability reporting will be enabled if this repository becomes public.

## What EchoNode does with your data

- **No telemetry.** No analytics, no crash reporting, no usage pings.
- **No network traffic beyond model and language-pack downloads.** The app's only outbound requests fetch the
  on-device assets a feature needs when it needs them: transcription models (Parakeet, Whisper, Nemotron), voice
  lock's diarizer model, and — through macOS rather than EchoNode itself — Apple Speech and Translation language
  packs.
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
