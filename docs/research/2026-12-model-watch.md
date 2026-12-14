# December 2026 speech engine release tests

## Release checks

The unmodified FluidAudio 0.18.7 integration completed all 406 synthetic release checks. Two measurements exceeded the existing threshold. Against the 4.3.0 report, the entire English Auto difference was the 0.598 s “Hi.” clip going from correct to empty (mean WER 5.88% to 11.14%). The French explicit-language difference was the 0.462 s “Oui.” clip going from correct to empty (21.70% to 34.20%). Both used the Unified 0.6B engine. These results motivated a separate same-machine test of the two SDK revisions. [FluidAudio final-frame change](https://github.com/FluidInference/FluidAudio/pull/1226)

On identical audio, appending 160 ms of silence restored both words. EchoNode now retries once when at most one second of audio returns empty and the signal peak exceeds −60 dBFS. The retry keeps the original language, confidence and timing coordinate system. The final release gate produced “Hi” in Auto and “Oui” in French. All 35 engine/language combinations and 58 required clips passed with the baseline unchanged. A separate 104-decode comparison included silence and deterministic noise at three levels, using Auto and five explicit languages. The guarded retry changed only three spoken replies (“Hi”, “Go”, “Oui”). The English decoder already returned “Yeah” at two noise levels on its first pass. The retry added no words on any noise or silence control. The shortest clip in the 300-clip FLEURS comparison was 4.32 seconds.

The eight multilingual vocabulary fixtures all produced nonblank CTC frames, enabled streaming vocabulary and returned token timings on 0.18.7. A separate repair probe started with a missing tokenizer and a valid JSON vocabulary with the wrong token mapping, fetched the two real metadata files into a temporary directory, then verified that an offline second preparation needed neither file again. The recovered tokenizer encoded “Amsterdam” into five tokens. A second probe called the production vocabulary model’s prepare method on a damaged copy of the full cache. It reached the ready state both online and on a fresh offline launch, with all 1,024 token IDs and blank ID 1,024. The official 110M tokenizer and vocabulary have the same blobs in the January, March and current model snapshots. EchoNode verifies those files by SHA-256, which catches an incorrect but otherwise loadable token map. [CTC model revision](https://huggingface.co/FluidInference/parakeet-ctc-110m-coreml/tree/accdafd8cf8a2ff1cabe3c11e54416b405d409aa)

EchoNode keeps its existing vocabulary rescorer. The new SDK’s optional decode-time vocabulary bias was outside this measurement.

The 4.3.0 control used FluidAudio 0.18.3, the same Mac, the same cached models and the same 60 English and 60 Dutch FLEURS IDs. None of the 120 normalized transcripts per path changed for Parakeet, Ultra, Whisper, Unified explicit, Unified Auto or streaming Apple Speech. Ultra changed punctuation or case on one clip, Unified explicit on 21 and Unified Auto on 14. Apple’s batch recognizer changed words in ten recordings between runs, with Dutch mean WER 0.73 points lower in the 0.18.7 run. The Apple framework version was identical. These FLEURS results do not cover the gate’s two subsecond clips.

The long-form check joined 61 public clips into ten recordings of about 70–74 seconds, then decoded each with and without gaps between speakers. Both SDKs returned all 20 recordings for each engine. For Ultra, pooled WER was 5.29% with gaps and 4.86% without gaps on both SDKs. For Parakeet v3 it was 7.84% on both with gaps, and 7.04% → 7.10% without gaps. Two recordings per language give limited evidence about rare seam errors.

A separate ending test replayed six real utterances per language at eight offsets from an 80 ms encoder boundary. On the 30 cuts per language ending within 8 ms of a boundary, Unified’s English WER fell from 14.41% to 8.89% and Dutch from 17.59% to 10.88%. The other 18 cuts per language scored the same on both versions. These are repeated cuts of twelve clips, so the numbers describe the end-of-recording fix rather than general dictation accuracy.

The Meeting Notes speaker test compared four public four-speaker AMI meetings on both SDK versions. Both found four speakers in every meeting. Using a 0.25 s collar and ignoring overlapping speech, the error rates on 0.18.7 were 9.39%, 9.62%, 8.96% and 5.50% for EN2002b, EN2002d, ES2004a and ES2004b respectively. The largest before/after difference was 0.0021 percentage points. [AMI reference annotations](https://github.com/pyannote/AMI-diarization-setup)

## Offline candidates

Both candidates decoded the same 300 public FLEURS recordings on a 16 GB M4 running macOS 27.2.1. Each language contributes 60 clips. Each run used an explicit language and a separate process. The word error rate (WER) is the mean of the per-clip scores using EchoNode’s normalizer. Lower is better. The timing covers recognition after the audio was read and converted. It excludes model loading and insertion into another app.

| Measure | Cohere Transcribe 2 Nano, Core ML q8 | Phonon 2.5, Core ML |
| --- | ---: | ---: |
| Selected model files, decimal MB | 585 | 358 |
| English WER | 4.14% | 6.15% |
| Dutch WER | 6.07% | 8.91% |
| German WER | 4.64% | 5.82% |
| French WER | 5.80% | 8.46% |
| Spanish WER | 4.04% | 5.42% |
| Median seconds per 10 s of English audio | 0.279 | 0.064 |
| Median seconds per 10 s of Dutch audio | 0.363 | 0.074 |
| Process peak resident memory, decimal MB | 513 | 418 |
| Failed or empty transcripts | 0 / 300 | 0 / 300 |

With the language hint removed, both candidates returned text for all 120 English and Dutch recordings. Nano scored 4.14% English and 6.19% Dutch. Phonon scored 6.15% and 8.91%.

The full 0.18.7 run completed seven recognition paths on 448 distinct recordings (3,136 results, zero execution errors). The subset below uses the same 300 FLEURS IDs as the two candidates. Each entry is mean per-clip WER.

| Shipped recognition path | English | Dutch | German | French | Spanish |
| --- | ---: | ---: | ---: | ---: | ---: |
| Parakeet | 4.67% | 7.70% | 4.99% | 8.97% | 6.52% |
| Parakeet Ultra | 4.76% | 6.94% | 4.73% | 7.55% | 4.17% |
| Whisper | 4.20% | 6.64% | 5.12% | 7.63% | 3.93% |
| Apple Speech, batch | 11.33% | 15.77% | 14.50% | 16.77% | 7.82% |
| Apple Speech, streaming | 11.07% | 16.16% | 14.95% | 17.01% | 7.82% |
| Unified, explicit language | 5.25% | 8.73% | 5.75% | 9.29% | 5.30% |
| Unified, Auto | 6.06% | 7.94% | 5.60% | 10.45% | 5.52% |

Nano is worth tracking for offline dictation. Against Whisper its English advantage was 0.06 percentage points and its Dutch advantage was 0.57. The 95% paired clip bootstrap intervals for candidate minus incumbent include zero in both cases (English −0.90 to +0.96, Dutch −2.33 to +0.93, 4,000 resamples). Median time per ten seconds of English/Dutch speech was 0.73/0.94 s for Whisper and 0.07/0.07 s for Ultra. The incumbents shared a process, so these timings cannot establish isolated memory or end-to-end app latency. Phonon was close to Ultra in speed and made more word errors in both languages.

For the timing rows, divide each clip’s recognition time by its duration, multiply by ten, then take the median. No candidate emitted a literal `<unk>` in these runs. This test exercises whole-clip recognition. Live partials, dictation release latency, vocabulary boosting and the app’s word-confidence highlighting need separate tests before a candidate can take over those features.

Nano supports 14 languages. EchoNode’s picker exposes 28 explicit choices. Nine overlap with Nano. Parakeet and Unified support 25 of the 28, while Whisper covers the full picker. Bosnian, Belarusian and Serbian have FluidAudio script filters but fall outside Parakeet v3’s trained languages and Unified’s prompt table. [Parakeet model card](https://huggingface.co/nvidia/parakeet-tdt-0.6b-v3) A replacement would need a way to preserve existing language selections and route unsupported ones. Phonon uses FluidAudio’s Parakeet-family decoder with a fresh decoder state for each clip. The pinned conversion’s successor added only a configuration file. [Nano model and languages](https://huggingface.co/FluidInference/cohere-transcribe-2.0-nano-coreml/tree/79acae34e5ca9a7f6c21615788db8fd67305423e) · [Phonon model](https://huggingface.co/ferdinandl007/phonon-2.5-ane-coreml/tree/a3de99843d5a0c69ea83ba83aa2ff60f28783da8)

To reproduce the two Core ML runs, export the ValidationHarness benchmark manifest, keep the 60 FLEURS items per language, and pass it to the release configuration of ModelWatch. Use mode `cohere-nano` with the downloaded q8 directory or `phonon` with the downloaded model directory. Use an isolated copy of the incumbent models and the shared benchmark lock. See the [tool inventory](../../Tools/README.md).

## Alternate Parakeet Ultra runtime

The 30-second INT8 Core ML conversion decoded the same 120 English and Dutch recordings twice through speech-swift. There were no execution errors. The candidate scored 4.76% English and 6.78% Dutch, against 4.76% and 6.94% for the shipped FluidAudio implementation. Both paired 95% intervals include zero. The test required a commit newer than the latest speech-swift release to run the joint network on the correct compute unit. Keep the existing Ultra engine. [Runtime fix](https://github.com/soniqo/speech-swift/pull/575) · [30-second checkpoint](https://huggingface.co/aufklarer/Parakeet-Ultra-CoreML-INT8-30s)

## Full-size Cohere Transcribe 2

The selected checkpoint files total 2.10 GB. The 6-bit 2B model had the lowest English and Dutch error rates on these recordings. The Python MLX verbatim run scored 2.90% English and 3.75% Dutch. Clean mode scored 2.90% and 3.83%. Median verbatim recognition time per ten seconds of audio was 0.35 s English and 0.40 s Dutch. Against Whisper, the verbatim improvement was 1.30 and 2.90 percentage points. The 95% paired clip bootstrap intervals for candidate minus Whisper were −2.25 to −0.44 and −4.93 to −1.18 points (4,000 resamples). These results describe read speech from one corpus. [Model checkpoint](https://huggingface.co/mlx-community/cohere-transcribe-2.0-6bit/tree/5084d9c8cb806833dbd92568fb333dfb12a4c49a)

The Python control was deterministic on five repeats. An intentionally wrong English or Dutch language hint still produced speech in its original language. Four joined recordings, 32–60 seconds each, decoded in 1.10–2.05 seconds.

Native Swift support ships in mlx-audio-swift 0.2.2, including clean/verbatim output and word timestamps. With the same 6-bit checkpoint, the native Swift verbatim run returned byte-identical text to Python for all 120 clips. Native median recognition time per ten seconds of audio was 0.475 s in both languages and peak process RSS was 2.21 GB. Native clean mode scored 2.95% English and 3.83% Dutch, with 117/120 transcripts byte-identical to Python. A separate 20-clip native timestamp test returned word timings for every clip and reported no out-of-range or ordering errors. The model supports nine of EchoNode’s 28 selectable languages. [Issue #104](https://github.com/jmpijll/echonode/issues/104) tracks the in-app evaluation. Testing a separate offline engine preserves the languages and live behavior people already use. [Swift implementation](https://github.com/Neywa-Labs/mlx-audio-swift/blob/v0.2.2/Sources/MLXAudioSTT/Models/CohereTranscribe2/README.md)

## GigaAM multilingual v2

The fp16 MLX port used 1.56 GB of weights. The English/Dutch sample was identical to the incumbent comparison. All 480 streaming decodes and 120 full-context controls completed with text. Each column below is mean word error rate.

| Configuration | English | Dutch |
| --- | ---: | ---: |
| 320 ms, explicit | 6.06% | 6.15% |
| 320 ms, Auto | 6.17% | 6.86% |
| 640 ms, explicit | 5.95% | 5.75% |
| 640 ms, Auto | 6.08% | 5.65% |
| Full-context offline, explicit | 4.53% | 5.02% |

Against shipped Unified with an explicit language, the 640 ms stream gained 2.98 points in Dutch and lost 0.70 in English. Its first partial arrived on the second packet, about 1.28 s into the audio. Final flush took 34–54 ms across configurations. This was file replay with fixed packet boundaries. The shared Mac became busier during the 640 ms series, which limits timing comparisons. Peak RSS was 1.65 GB.

Keep Unified for live dictation. The measured GigaAM runtime uses Python MLX and supplies neither the token confidences nor the vocabulary boosting that EchoNode uses. A native integration with those capabilities and a better English result would justify another comparison. [GigaAM weights](https://huggingface.co/aystream/GigaAM-Multilingual-v2-mlx/tree/7b1658a966fe1d448d7545dc4270b81835629b78) · [MLX implementation](https://github.com/aystream/gigaam-mlx)
