# Stop-to-text latency

Investigation started 2026-11-09 against 4.2.0 (`8e70b72`), on the owner's
M4 / 16 GB / macOS 27.0.1 machine. The reported approximately 20-second delay
is the release blocker. The exact reported audio and target application are
unavailable; these are isolated file-fed pipeline replays, not microphone or
external AX/paste measurements.

## Method

`Tools/StopLatency` builds complete cached FLEURS clips into English/Dutch
9.90/10.08-second and exactly 45-second recordings. Long clips have four
complete source clips, joined with 500 ms silence; no spoken word is cut.
The generated manifest records source IDs, references and offsets. Inputs:

- en-10: `en_us_0009`.
- en-45: `en_us_0000`, `en_us_0001`, `en_us_0029`, `en_us_0031`.
- nl-10: `nl_nl_0007`.
- nl-45: `nl_nl_0000`, `nl_nl_0008`, `nl_nl_0014`, `nl_nl_0028`.

The DEBUG entry point uses the real outcome builder, VAD, Ultra, rules,
Foundation Models, coverage guard and insertion service. It constructs no
capture service, permissions service, live composition root, disk SwiftData
store, recovery spool or voice enrollment. An independent defaults suite sets
Ultra, Auto language, Light, Keep my words, no vocabulary and no translation.
Read-only owner defaults confirmed these choices; no saved tone dictionary or
language key exists. The standing instruction is empty.

The runner clones models and the DEBUG app into disposable APFS copies,
changes the bundle ID, signs the copy ad hoc and denies network access.
The same loaded graph survives the five-minute idle gap. Shipping recording
prewarm and VAD preload run; every recording gets its actual speaking duration
before simulated release. Model loading before recording is excluded from
release latency, as the live app requires a ready engine before recording.
The first run, two warm runs (one each side of idle), and the first after idle
are reported separately. The in-memory insertion platform measures service
plumbing only. Optional target-field context is absent from these timings.

Each timed series holds `/tmp/echonode-heavy-bench.lock` using mkdir/rmdir,
honors peer reservations, and starts below one-minute load 3.0. Compilation
never overlaps a timing series. Kernel pressure and load are sampled every
second. Pressure value 1 is normal, 2 warning, 4 critical. Process footprint
excludes separate ASR/ANE and Foundation Models service memory.

## Control measurements

Seconds; warm is the median of two calls. Cleanup and simulated insertion
round below 0.001 s. All English series recorded normal kernel pressure.
Dutch control and candidate measurements are pending in this working report.

| Clip | Condition | VAD | Engine | Cleanup | Polish | Insertion | Total | Model requests |
|---|---|---:|---:|---:|---:|---:|---:|---:|
| en 10 s | warm | 0.015 | 0.107 | <0.001 | 1.292 | <0.001 | 1.417 | 1 |
| en 10 s | 5 min idle | 0.019 | 0.758 | <0.001 | 2.560 | <0.001 | 3.339 | 1 |
| en 45 s | warm | 0.048 | 0.275 | <0.001 | 2.526 | <0.001 | 2.851 | 1 |
| en 45 s | 5 min idle | 0.055 | 0.278 | <0.001 | 3.692 | <0.001 | 4.028 | 1 |

First calls were 2.650 s (10-second input) and 4.210 s (45-second input).
The reported 20 seconds has not reproduced on this clean read-speech sample.
Polish accounts for most of the measured wait and grows with output length.
These controls make one generation each: #96 recovery is not the cause of
these particular delays. Its independent recorded failure cases did expand
one call into three to five, including 9.637 s for a Dutch recovery in the
[coverage investigation](2026-11-long-dictation-polish.md). That cost remains
part of the safety mechanism and must not be removed by accepting omissions.

Whole-clip English raw and delivered WER are identical: 0% for the short clip
and 4.819% for the long clip on all four runs. WER strips case/punctuation,
retains letters/numbers/diacritics and uses the harness's word Levenshtein
normalization. These are small fixed samples, not a population accuracy claim.

## Candidate under test

Ultra/Keep my words prepares guarded completed prose while recording. Every
second of captured PCM, a preview decodes the entire available prefix.
Final release still trims the complete recording. A completed preview is reused only for byte-identical trimmed PCM and the same engine/language; otherwise the unchanged engine decodes the entire clip. This retains word timings and avoids a new audio seam.
The measured final whole-clip decode costs only about 0.28 seconds at 45 s;
retaining it deliberately spends that cost to validate every preview word.
There is no second ASR model or persistent decoder state.

`RecordingPolish` groups at natural sentence boundaries with a 24-word target,
never cutting an indivisible sentence/run-on or detaching a corrective
continuation. It prepares groups followed by more prose, or a tail unchanged across two
one-second previews, because ASR can punctuate an unfinished tail. Foundation Models generations are serial; ASR
and polish can overlap recording. Each result passes the existing per-group
coverage check and falls back to its exact input on failure. Final reuse
requires exact cleaned text, instructions and first-group field context.
Changed words or settings regenerate only unmatched groups; a final document
coverage check falls back without re-polishing the whole block.

A field is pinned after capture starts without reading its text. The existing
focus, app, PID and secure-field checks run immediately before an actual first
background generation, after earlier queued work. At release the destination
is pinned afresh and its context read again through the existing secure path.
A changed context cannot reuse the prepared first-group edit. No context is
read for an empty preview, unavailable model or skipped polish.

Capture's original accumulator and recovery spool remain independent. Cancel
stops the preview stream, drops queued work and cancels this recording's polish;
late callbacks cannot feed another recording. Voice lock and retained audio
receive the final whole-clip trimmed samples. Streaming engines, Whisper,
Command Mode, translation, vocabulary boosting, Code and explicit rewriting
tones retain their existing paths. There is no polish deadline, idle timer,
forced word boundary, mid-recording insertion or new Settings control.

Long indivisible run-ons and changed destinations can still need full demand
polish. Their content fallback remains preferable to an unsafe word cut.
Candidate timings, boundary controls and gate results will be filled from the
isolated runs before this report is committed with the implementation.
