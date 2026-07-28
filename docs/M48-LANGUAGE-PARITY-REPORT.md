# M48 — Language parity: cue-table validation against real text

**Date:** 2026-07-28 · **Corpus:** Common Voice Sentence Collector exports (CC0, no audio needed) · **Method:** run the app's own de/fr/es cue-table regexes (filler words, self-correction phrases, ordinal list-leaders, enter-command phrases) against real, native-written sentences and count matches that aren't the pattern's intended meaning.

M21 shipped German/French/Spanish cleanup cue tables (filler-word removal, self-correction resolution, spoken-list formatting, enter-command detection) unverified by any native speaker, flagged as a standing risk ever since. This milestone closes that flag using real text instead of waiting on testers who never came (`docs/HANDOFF.md` standing-flags list).

## Corpus

Mozilla's Common Voice project publishes its sentence corpus separately from the audio dataset — plain CC0-licensed `.txt` files per locale in the `common-voice/common-voice` GitHub repo (`server/data/<locale>/sentence-collector.txt`), no Hugging Face gating, no audio download. These are real sentences crowd-submitted for people to read aloud, not transcripts of spontaneous speech, but they're genuine native-written prose — the right instrument for this question, which is about *regex false positives against real language*, not about ASR accuracy (FLEURS/M46 already covers that).

| Language | Sentences scanned |
| --- | --- |
| de | 39,447 |
| fr | 95,798 |
| es | 13,026 |

Method: replicated each Swift cue table's exact regex (word-boundary, case-insensitive; clause-leading anchor `^` for the ordinal list) in Python and ran it over every sentence, then hand-inspected every hit category to classify it as a genuine positive (the pattern's real meaning) or a false positive (an unrelated, ordinary use of the same words).

## Findings

### 1. German self-correction: "ich meine" collides with the possessive "meine" — confirmed real bug

`SelfCorrectionResolver`'s German cue list includes `"ich meine"` ("I mean"). But German "meine" is also the extremely common feminine/plural possessive ("my"), so "ich meine [noun]" ("I my [noun]") is ordinary grammar, not a correction — e.g. *"ich meine Frau"* ("my wife," inside a larger sentence) not *"ich meine, Frau..."* ("I mean, ma'am...").

Of 33 real sentences matching `\bich meine\b`, **26 (79%) were the possessive collision** (on hand review — an initial automated pass that only checked the word immediately after "meine" undercounted this at 22/33, missing collisions with an adjective between "meine" and the noun, e.g. "meine eigene Intelligenz"), only 5 were the intended discourse marker with real content to correct to, and 2 more were genuine "I mean" uses with nothing meaningful after them (already harmless via the resolver's own empty-remainder fail-safe). Since `SelfCorrectionResolver` keeps only the text *after* the last match, a possessive hit doesn't just fail to fire correctly — it **silently deletes everything before it**, exactly the failure mode the code's own doc comment says it was designed to avoid ("a false positive there would silently truncate a real sentence, which is worse than leaving an unresolved correction untouched"). Example: dictating *"Dann werde ich meine graue Hose anziehen"* ("Then I'll put on my grey pants") would be silently cut down to *"graue Hose anziehen."*

The right-hand side (what follows "meine") can't discriminate the two cases — both a possessive object ("meine Hose") and a genuine correction target ("meine, Freitag" or a corrected proper noun) can be any capitalized noun. The left-hand side can: **every one of the 5 genuine, actionable hits was clause-initial** (start of the utterance, or right after a `.`/`,`), while **none of the 26 false positives were** — all of them sit mid-clause after a fronted element that inverts subject and verb ("dann werde ich...", "wie kann ich...", "wo bekomme ich...", "wo ich..."), which is ordinary German word order, not rare. **Fix applied**: bare `"ich meine"` in `SelfCorrectionResolver.swift` now only matches at a real clause boundary; the existing "nein warte ich meine X" chained-correction case (no punctuation between the two cues) still works because "nein warte" was extended to optionally swallow a following "ich meine" as part of the same match. Re-run against the full corpus after the fix: **0/33 false positives, all 5 genuine corrections still fire.** 4 new tests.

Every other language's self-correction table came back clean: French `"je veux dire"` (35 hits, all genuine) and Spanish `"quiero decir"` (5 hits, all genuine) have no equivalent possessive-pronoun collision.

### 2. List-ordinal leading words: German "dann" and French "enfin" are common ordinary words, but double-triggering in one utterance is rare

`ListFormatter` only reformats text into a list when **two or more clauses in the same dictation each independently start with** a recognized ordinal word — a single clause-leading match does nothing by itself.

Raw single-clause hit rates for the highest-risk words (both are common, non-list, standalone adverbs — "then" and "finally"/"well," respectively):

| Language | Word | Clause-leading hits | % of corpus |
| --- | --- | --- | --- |
| de | `dann` ("then") | 339 | 0.86% |
| fr | `enfin` ("finally"/discourse "well") | 235 | 0.25% |
| es | `luego` ("then"/"later") | 11 | 0.08% |

But actual **double-triggers within one written sentence** (the real false-positive condition) were rare: **0/39,447** German, **0/95,798** French, **3/13,026** Spanish. One of the three Spanish hits (*"andele, luego, luego"* — "come on, hurry hurry") is a genuine false-positive class (repeated "luego" as an interjection, not enumeration); the other two (*"Primero yo, luego yo, y después yo"*, *"Quinto levanta..."*) are arguably real enumerations, so reformatting them as a list isn't wrong.

Caveat: this corpus is single written sentences, and EchoNode dictations can span multiple sentences in one recording — the real per-dictation double-trigger rate for narrated sequences ("I did X. Then I did Y.") is plausibly higher than this proxy shows, since two separate sentences narrating sequential actions are a normal, extremely common speech pattern that this corpus (one sentence per line) can't fully capture. Flagged as a residual real-mic verification item rather than a proven bug — no clean way to quantify it from text alone.

### 3. Filler words: clean across all three languages, existing exclusions hold up

Word-boundary hits in real text were rare and, on inspection, matched the design intent:

- German `äh`/`ähm`: 4 total hits in 39,447 sentences — confirms the M21 decision to exclude bare "ah" and preposition "um" was the right call; the narrow list stays narrow because it needs to.
- French `euh`/`hum`: 17 total hits in 95,798 sentences, all genuine filler use.
- Spanish `eh`/`em`: 29 hits, almost all the tag-question `¿eh?` ("right?"/"huh?") — a real but already-documented accepted risk (M21's own comment calls this out), not a new finding.

### 4. Enter-command phrases: zero false positives, as expected

Zero hits across all three corpora for any of the six enter-command phrases (`drücke enter`, `appuie sur entrée`, `presiona intro`, etc.) — multi-word, imperative-mood commands don't occur in ordinary declarative prose. No action needed.

## Verdict

- **Confirmed, real bug: German self-correction's `"ich meine"` cue — fixed.** Was silently truncating real dictated sentences containing the possessive "meine [noun]" (79% of raw hits in the validation corpus). Fixed by requiring a real clause boundary before bare "ich meine" fires; 0/33 false positives and all genuine corrections still work after the fix, 4 new tests, 367 total.
- **No action needed:** filler-word tables (all three languages), enter-command tables (all three languages), French/Spanish self-correction tables.
- **Residual, unquantifiable from text alone:** German/French/Spanish list-ordinal double-triggering across a multi-sentence dictation (narrated sequences). Carried forward as a real-mic verification item alongside the other standing mic-verification flags already in `docs/HANDOFF.md`, rather than claimed proven or disproven here.
- **M21's standing flag** ("German/French/Spanish cue tables unverified by any native speaker") is resolved for the parts real text *can* verify: three of four cue tables are now evidence-clean, and the fourth has a specific, well-characterized, fixable bug instead of a generic "unverified" risk.
