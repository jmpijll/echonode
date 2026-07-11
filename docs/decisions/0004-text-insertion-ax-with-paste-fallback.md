# 0004 — Text insertion: Accessibility direct insert with clipboard-paste fallback

- Status: Accepted
- Date: 2026-07-11

## Context

The transcribed text must land in the focused text field of *any* app. Options:

1. **CGEvent keyboard synthesis** — types character by character; slow for long text, breaks with some layouts/IMEs.
2. **Clipboard paste** — save clipboard, set text, synthesize ⌘V, restore clipboard; near-universal but briefly clobbers the clipboard and depends on the app honoring ⌘V.
3. **Accessibility API (AXUIElement)** — set the focused element's value/selected-text directly; clean and instant where supported, but many apps (Electron, some web views, terminals) have incomplete AX support.

All comparable apps converge on a hybrid. Both AX and paste-synthesis require the Accessibility permission, which the app needs anyway; App Sandbox must stay off (ADR 0001's entitlement setup already reflects this).

## Decision

- **Primary: AX direct insertion** — write to the focused element via `AXUIElement` (replacing the selection or inserting at the caret) when the element supports it.
- **Fallback: clipboard paste** — save the pasteboard, place the text, synthesize ⌘V, then restore the previous pasteboard contents.
- A per-app quirk table selects the strategy for known-problematic apps; insertion behavior is isolated behind an `InsertionService` (M4).

## Consequences

- Works across native, Electron, and web apps; degraded path still delivers text everywhere ⌘V works.
- Clipboard restore must be careful with non-string pasteboard types and races (clipboard managers) — needs targeted tests in M4.
- Requires the Accessibility permission; onboarding (M1) makes this a first-class setup step and keeps it re-checkable because ad-hoc signing drops the grant on rebuild (ADR 0005).
