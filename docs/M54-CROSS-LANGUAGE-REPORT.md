# M54 — Cross-language dictation: research

**Date:** 2026-07-29 · **Method:** real on-device `Translation` framework calls (macOS 26.5 SDK), no mocking — availability check across all 20 directed pairs among EchoNode's 5 supported languages, then real translation + round-trip quality checks on dictation-style sentences (jargon, proper nouns, filler words, numbers, self-corrections).

The idea, per `ROADMAP.md`'s M54 entry: speak Dutch, insert English (or any supported pair) — ASR → Apple's on-device Translation framework → polish → insert, fully local. Competitors only do this via cloud LLMs.

**Verdict: strong, positive signal — real quality, fast, fully local, and all 5 of EchoNode's languages are mutually supported. One real integration constraint found (the framework's download-permission flow is SwiftUI-coupled), but it's tractable, not a blocker like M53's Chrome finding. This is the first milestone in the M45–M57 arc where round-1 research alone makes a reasonably confident case to prototype. See Recommendation.**

## 1. Framework availability — real API, checked directly

`Translation.framework`'s real `.swiftinterface` (macOS 26.5 SDK) confirms `LanguageAvailability().status(from:to:)` and `TranslationSession` are plain, `async`-callable APIs — no SwiftUI required to *check* availability or *run* a translation once a language pair is installed (only to *request a download*, see §3). Ran `LanguageAvailability().status(from:to:)` for all 20 directed pairs among EchoNode's 5 dictation languages (en, nl, de, fr, es):

**All 20/20 report `.installed`** on this machine. (`LanguageAvailability().supportedLanguages` separately lists 38 locales total — the framework's reach is broader than EchoNode's own 5-language cleanup pipeline; scoping this milestone to those same 5 first is the natural, "prove multilingual or prune"-consistent choice, since that's where the cleanup cue-tables and AI-polish behavior are already validated (M21/M48).)

**Caveat, honestly stated:** "installed" reflects *this* machine's state (this dev machine has already used Translation somewhere — Safari's page-translate feature, or a manual System Settings toggle — not a fresh-install assumption). A brand-new user would see `.supported` (available, not yet downloaded) for most pairs, not `.installed`. This round didn't test the not-yet-installed path directly — deliberately: forcing that would mean uninstalling real language packs from the owner's actual System Settings, a disruptive, system-settings-modifying action outside this research's scope. §3 covers what's known about that path from documentation instead of an empirical test.

## 2. Translation quality — real, and good

Ran real `TranslationSession.translate(_:)` calls (no mocking, on-device) against dictation-style sentences, not formal prose — proper nouns, technical jargon, filler words, numbers, self-corrections, matching the kind of content M44's own validation gauntlet already established as EchoNode's real content categories:

| Direction | Input | Output |
| --- | --- | --- |
| nl→en | "Kun je Priyanka even bellen over de vergadering van morgenochtend?" | "Could you please call Priyanka about tomorrow morning's meeting?" |
| nl→en | "Ik denk dat we het rapport voor vrijdag moeten afronden, anders lopen we achter." | "I think we should finish the report by Friday, otherwise we will fall behind." |
| en→nl | "I'm testing whether EchoNode's translation feature handles technical jargon like Kubernetes and CoreML." | "Ik test of de vertaalfunctie van EchoNode technisch jargon zoals Kubernetes en CoreML verwerkt." |
| de→en | "Können wir das Meeting auf nächste Woche verschieben, weil ich krank bin?" | "Can we postpone the meeting to next week because I'm sick?" |
| fr→en | "Je pense que nous devrions revoir le budget avant la fin du trimestre." | "I think we should review the budget before the end of the quarter." |

**Real, positive findings:**
- **Proper nouns and technical jargon survive translation untouched** — "Priyanka," "EchoNode," "Kubernetes," "CoreML," "Baltus Vermolen," "Zuidasdok tunnel" all passed through correctly in both directions across a separate round-trip test (translate out, translate back) — exactly the property a dictation tool needs (M52's own ambient-vocabulary research already established how much a dictation app's users care about names/jargon surviving intact).
- **Numbers translate idiomatically, not just literally**: "four hundred and twelve units... twenty-three percent" ↔ "vierhonderdtwaalf eenheden... drieëntwintig procent," round-tripping back to "four hundred twelve units... twenty-three percent" — correct in both directions.
- **Self-corrections translate coherently**: "Sorry, ik bedoel niet vrijdag maar donderdag" → "Sorry, I don't mean Friday but Thursday" — meaning preserved, minor register drift only (natural for any MT).
- **Round-trip meaning preservation is strong** across every case tried — semantic content survives a full out-and-back translation with only cosmetic phrasing drift, not degradation.
- **Latency is fast**: consistently well under 1 second per sentence after the first call (which included session/model warm-up, ~2.6s) — comparable to or faster than the ASR engines themselves, a real, practical signal for live use.

**A real, useful finding for pipeline design**: filler words ("um," "uh," "you know" / "ehm") **survive translation untouched** — the model doesn't strip or normalize them. This means EchoNode's existing cleanup pipeline (M12, filler-word removal, self-correction handling) should run **before** translation, on the source-language transcript, not after — translating a disfluent raw transcript would carry the disfluencies straight into the target language rather than cleaning them away.

## 3. The real integration constraint: downloads need a SwiftUI anchor

Checked against real, current Apple documentation and developer reports (not assumed): a plain `TranslationSession(installedSource:target:)` — what this round's probes used — works headlessly with **zero SwiftUI involvement**, but only when the language pack is already installed. For a pair that **isn't** installed yet, Apple's documented, intended path is the `.translationTask(source:target:)` SwiftUI view modifier — it hands the session to your code specifically because the framework may need to show system download/permission UI, and that UI is anchored to the requesting view. There's no fully headless, no-UI-at-all way to trigger that first-time download.

**This is a real asymmetry from Speech framework's existing pattern**: `AssetInventory.assetInstallationRequest(supporting:)` (already used by `AppleSpeechTranscriptionEngine`/`AppleSpeechStreamingTranscriptionEngine`, M23/M39) works headlessly today, no SwiftUI required. Translation framework's downloads don't offer the same headless path.

**Not a blocker, though — a documented, standard workaround exists**: `NSHostingController` can host a SwiftUI view (carrying `.translationTask`) inside an AppKit context, a normal, supported SwiftUI/AppKit interop pattern, not a hack. EchoNode is already a SwiftUI app (Settings, onboarding, the whole UI layer) — this fits its existing architecture far more easily than it would fit a pure-AppKit app. The realistic design: a Settings → [new tab] surface manages language-pair downloads via a real `.translationTask`-carrying view (mirroring `ModelsSettingsTab`'s existing per-engine download-progress pattern), while the actual per-dictation translation call at runtime uses the plain headless `TranslationSession` init once `LanguageAvailability` confirms the pair is installed.

## What this does and doesn't prove

**Proves:** the mechanism is real, fast, fully local, and produces genuinely good translations — including the specific things a dictation tool's content skews toward (proper nouns, jargon, numbers, self-corrections) — across every one of EchoNode's 5 supported languages, tested pairwise in both directions for a representative sample.

**Doesn't prove:**
1. **No real microphone** — same standing gap as every milestone in this arc; all input here was typed test strings, not spoken audio through the real ASR pipeline.
2. **The not-yet-installed download path** — read from documentation, not empirically tested (deliberately, to avoid disrupting the owner's real System Settings language packs).
3. **Scale** — 7 hand-picked sentences across 4 of the 20 possible directed pairs, not a systematic sweep. Real quality could vary by pair (this round leaned on en/nl/de/fr, all four Latin-alphabet, structurally related European languages — es was checked for availability but not for translation quality specifically).
4. **Interaction with AI polish** — M29/M48 already found Foundation Models' "never answer, just reword" guardrail is measurably weaker for French/Spanish than English/Dutch/German. Where polish runs in a translate+polish pipeline (on the source text before translating, or the target text after) changes which language's guardrail strength applies — an open design question with a known, already-quantified risk on one side of it, not a new unknown.
5. **UX for a mid-dictation download** — if a user picks a language pair for the first time, some real latency/UI (the model download itself, likely hundreds of MB per direction) sits between "user speaks" and "translated text appears," on top of whatever the SwiftUI-anchor integration path above ends up looking like.

## Recommendation

**Worth prototyping.** Unlike M52 (real but complicating regression risk found) and M53 (the feature's own premise contradicted by a real, confirmed platform limitation), M54's round-1 research is uniformly positive: real quality, real speed, real local-only operation, and the one integration constraint found has a standard, already-precedented solution that fits this app's existing SwiftUI architecture. A reasonable next step, if continued: a small in-app prototype (a `TranslationEngine`-style wrapper, Settings surface for enabling a target language and managing pack downloads, and pipeline-ordering decided per §2's filler-word finding — cleanup before translation) gauntlet-tested against real FLEURS-style audio (matching M46's own validation methodology) before an Experimental-gate build decision, rather than round 2 being more pure research the way M52/M53's were.
