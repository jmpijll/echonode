# 0006 — Command Mode: dedicated hotkey, reuses `InsertionService`'s replace-or-insert behavior

- Status: Accepted
- Date: 2026-07-12

## Context

Command Mode (per `docs/archive/RESEARCH.md`'s Wispr Flow parity list): highlight text and speak an instruction ("make this more concise"); with no selection, it generates inline instead. Several things need deciding that the source material doesn't spell out:

1. **Trigger UX** — is Command Mode entered via the same Fn/dictation hotkey (inferred from whether text happens to be selected), or a separate trigger?
2. **How the rewrite/generation is produced** — this needs an LLM; M5's deterministic rule pipeline has no equivalent for open-ended instruction-following.
3. **How the result actually lands** in the target app — replacing a selection vs. inserting at a bare caret are different operations.

## Decision

- **Separate, dedicated hotkey** (`KeyboardShortcuts.Name.commandMode`, configurable in Settings → Dictation), hold-to-talk only. Not inferred from selection state during normal dictation — a user mid-sentence with an incidental selection (e.g. double-clicked a word) must not have a normal dictation silently reinterpreted as a rewrite command. Not bound to Fn, which stays dedicated to plain dictation.
- **Foundation Models only, no rule-pipeline fallback.** Unlike M5/M6 dictation cleanup, instruction-following rewrite/generation has no sensible deterministic substitute. When `SystemLanguageModel.default.availability != .available`, Command Mode declines with a status message rather than doing something degraded or wrong.
- **Selection is read via AX** (`FocusedAXElement.currentSelection()`, a new `kAXSelectedTextAttribute` *get* — the existing `InsertionService` only ever *sets* that attribute) at the moment recording ends, before transcription, so the prompt reflects exactly what was selected when the user finished speaking.
- **Insertion reuses `InsertionService.insert(_:targeting:)` unchanged.** Setting `kAXSelectedTextAttribute` already replaces a non-empty selection *or* inserts at a collapsed caret — precisely "rewrite the selection" and "generate inline" are the same mechanism from `InsertionService`'s point of view. No new insertion code.
- Shares `AppState`'s phase machine, `AudioCaptureService`, VAD, and `ModelManager` with `DictationCoordinator` (now hoisted to shared `AppDependencies` properties) — recording/transcribing/inserting is the same pipeline shape either way, and sharing `AppState` also means the two coordinators can't run concurrently (`phase != .idle` blocks the other from starting), which is exactly the mutual exclusion needed since both drive the same HUD.
- The transcribed instruction gets light cleanup (`FillerWordRemover` + `TextNormalizer` only — not the full M5 `EnhancementPipeline`, whose dictionary/snippet/list-formatting stages don't apply to an instruction) before being used as the prompt.

## Consequences

- One more user-configurable shortcut to explain in onboarding/settings, but zero ambiguity about which mode a given dictation is in.
- Command Mode is unavailable exactly when M6's AI polish is unavailable (Apple Intelligence off) — consistent, predictable, and requires no separate messaging system.
- `InsertionService` gains no new methods; `FocusedAXElement` gains one new read method, symmetric with its existing write-side use in `InsertionService`.
