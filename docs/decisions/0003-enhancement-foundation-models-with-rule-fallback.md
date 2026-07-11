# 0003 — Enhancement: Apple Foundation Models with deterministic rule-pipeline fallback

- Status: Accepted
- Date: 2026-07-11

## Context

Raw ASR output needs cleanup to match Wispr Flow quality: filler removal, self-correction resolution ("no wait, I mean…"), punctuation, list formatting, tone adjustment per app, and Command Mode rewrites. LLM-grade rewriting normally means a cloud API (violates the privacy rule) or bundling a local LLM (gigabytes of weights, heavy RAM competition with the ASR model on 16 GB).

macOS 26 ships the **Foundation Models framework**: a native Swift API to the on-device ~3B Apple Intelligence model with guided generation (`@Generable`) and tool calling — zero download, system-managed memory. But it is **not guaranteed available**: it requires Apple Intelligence to be enabled and reports availability via `SystemLanguageModel.default.availability`.

## Decision

- **Text enhancement uses Apple Foundation Models** for AI-grade polish: Auto Cleanup intensity levels, tone per app category, context-aware continuation, and Command Mode.
- A **deterministic rule-based pipeline** (fillers, self-corrections, punctuation, lists, dictionary, snippets) is implemented first (M5) and is the **always-available fallback**; Foundation Models polish (M6) layers on top when available.
- Every dictation runs the rule pipeline; the model is availability-gated at call time and failures degrade silently to rule-pipeline output.

## Consequences

- Nothing ever leaves the Mac and there are no LLM weights to download or manage.
- EchoNode stays fully functional with Apple Intelligence disabled — just with deterministic cleanup only.
- The rule pipeline is pure logic, so it gets heavy unit tests; model output is treated as best-effort and never load-bearing.
- Tied to Apple's model quality and prompt-size limits (~4k tokens context) — acceptable for dictation-sized text.
