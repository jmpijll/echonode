# 4.1 latency measurements

Streaming capture now starts before engine preparation and retains the opening audio. The file-fed measurements locate most warm release-processing time in Foundation Models. No engine warm-up or session-reuse optimization is shipped without a clear measured benefit.

**The regression gate is blocked, not passed.** Whisper reaches its tokenizer loader and waits on cloud-placeholder files in `~/Documents/huggingface`. This report supports a measurement and first-word-fix PR with `Refs #47`; it does not close the release gate.

## Method

Apple M4, 16 GB RAM, macOS 27.0.1 build 26A434, Xcode 27.2 build 27B5038j. FluidAudio 0.17.7 and argmax-oss-swift 1.1.1 are unchanged. Speech model weights were reused from disk. With owner approval, five FLEURS English clips and their manifest were fetched again because the corpus had been deleted, about 1.3 MB total. No new model weights or tokenizer files were downloaded.

The short workload is FLEURS `en_us_0000.wav`, 10.56 seconds, 16 kHz mono. Its SHA-256 is `7835bd6ffb54ce38a2a9bcde3905ba424faed94d50a474f21a9cbe9209b869df`. Each completed series has five fresh processes. Each process reports its first inference and five following inferences, so first-call cells have n=5 and warm cells n=25. Cold means first after process launch. Core ML and Foundation Models system caches are not purged, and a fresh process can hit a system cache.

All tables use **median [minimum, maximum]; spread**, where spread is maximum minus minimum. Unless stated otherwise, times are seconds. Load columns show the 1/5/15-minute averages before and after a series. Every series started only after a below-3.0 1-minute eligibility check. Some workloads raised the ending load themselves; exploratory elevated-load runs are retained and labelled in the raw data. The final long-replay and Apple preparation runs check eligibility before every process and wait in two-minute steps when needed.

Raw samples, token counts, complete load traces and update-probe hashes are in [the data file](2026-10-speed-pass-data.json). `Tools/LatencyAnalysis/summarize.py` produces the statistics and rejects missing or invalid timing data. Its offline checks pass.

## Engine timings before and after the capture fix

The standing release harness ran one speech engine per process. The capture fix does not change the engine implementations. Apple rows report the full file/feed wrapper including setup; the other first/warm columns report inference separately from loading. Whisper has no completed cell because its local tokenizer read blocks.

| Engine | Phase | Load averages before to after | Prepare/load, n=5 | First call, n=5 | Warm call, n=25 |
|---|---|---|---|---|---|
| Parakeet Ultra | Before | 1.99/2.88/2.95 to 2.32/2.86/2.94 | 0.1630 [0.1626, 21.3141]; 21.1515 | 0.1152 [0.1149, 0.1317]; 0.0168 | 0.0865 [0.0848, 0.0910]; 0.0062 |
| Parakeet Ultra | After | 2.14/2.88/2.80 to 2.92/3.00/2.85 | 0.1612 [0.1608, 22.1284]; 21.9675 | 0.1139 [0.1119, 0.1257]; 0.0137 | 0.0853 [0.0809, 0.0926]; 0.0116 |
| Parakeet | Before | 2.21/2.83/2.92 to 1.98/2.71/2.87 | 0.1544 [0.1503, 26.3149]; 26.1646 | 0.1106 [0.1097, 0.1126]; 0.0030 | 0.0845 [0.0835, 0.0891]; 0.0056 |
| Parakeet | After | 2.77/2.97/2.83 to 2.52/2.88/2.81 | 0.1549 [0.1536, 26.3021]; 26.1485 | 0.1121 [0.1082, 0.1132]; 0.0051 | 0.0851 [0.0838, 0.0891]; 0.0053 |
| Nemotron | Before | 1.91/2.68/2.86 to 2.07/2.63/2.84 | 0.2067 [0.2045, 21.5619]; 21.3575 | 0.3321 [0.3299, 0.3666]; 0.0367 | 0.3052 [0.2982, 0.3188]; 0.0206 |
| Nemotron | After | 2.52/2.88/2.81 to 2.92/2.90/2.81 | 0.2074 [0.2053, 22.2204]; 22.0152 | 0.3318 [0.3283, 0.3569]; 0.0286 | 0.3024 [0.2985, 0.3225]; 0.0240 |
| Apple batch | Before | 1.99/2.61/2.83 to 2.14/2.61/2.82 | n/a | 0.4629 [0.4587, 0.7806]; 0.3219 | 0.3523 [0.3469, 0.3762]; 0.0292 |
| Apple batch | After | 2.76/2.87/2.80 to 2.36/2.77/2.77 | n/a | 0.4678 [0.4621, 0.7185]; 0.2564 | 0.3513 [0.3434, 0.3569]; 0.0135 |
| Apple streaming | Before | 2.04/2.58/2.81 to 2.12/2.58/2.81 | n/a | 0.4504 [0.4488, 0.4869]; 0.0382 | 0.3466 [0.3406, 0.3552]; 0.0146 |
| Apple streaming | After | 2.36/2.77/2.77 to 2.14/2.70/2.74 | n/a | 0.4466 [0.4461, 0.4664]; 0.0203 | 0.3443 [0.3395, 0.3494]; 0.0099 |
| Whisper | Both | See blocked validation below | blocked | blocked | blocked |

The large load spreads matter: the first load in a series can take 21 to 26 seconds, while following launches load in about 0.15 to 0.21 seconds. The median alone would hide that first-load cost. These numbers do not establish a user-facing ASR speedup.

## App-path replay, with polish

The DEBUG runner calls the app's real `DictationOutcomeBuilder`, VAD, selected engine and enhancer. It creates a unique defaults suite and an in-memory SwiftData container before the live app composition root can start. No capture service, permission service, recovery spool or voice enrollment is constructed. Network access is denied. The insertion service writes through an in-memory `InsertionPlatform`; its figures measure plumbing, not an Accessibility round trip, clipboard paste or another application.

The app path uses explicit English, standard polish, casual tone, no field context, no standing instruction, no vocabulary boosting and no confidence tracking. Streaming input is replayed as fast as the file can be read. Its engine interval includes queue drain and finalization; this is not a real-time recording or a physical release-to-insertion measurement. Streaming does not use VAD.

All values in the next table are **milliseconds**. Each first row has n=5, each warm row n=25. The monotonic DEBUG hook records the same boundaries as the signposts; it avoids dependence on OSLog flush timing.

| Engine | Call | Load averages before to after | Total | VAD | Engine | Cleanup | Polish | Insertion, in memory |
|---|---|---|---|---|---|---|---|---|
| Ultra | first | 2.39/2.16/2.09 to 1.78/2.05/2.05 | 1809.1391 [1793.8704, 7442.4918]; 5648.6214 | 46.8654 [45.6268, 49.8513]; 4.2244 | 133.1372 [125.3367, 136.4155]; 11.0788 | 0.9134 [0.8597, 1.0979]; 0.2382 | 1621.3290 [1607.9499, 7256.6984]; 5648.7485 | 0.0236 [0.0213, 0.0295]; 0.0082 |
| Ultra | warm | 2.39/2.16/2.09 to 1.78/2.05/2.05 | 1741.5980 [1726.2397, 1936.0273]; 209.7876 | 12.7756 [12.2353, 13.5005]; 1.2652 | 112.5436 [109.9822, 116.9544]; 6.9722 | 0.3450 [0.3208, 0.3783]; 0.0575 | 1611.4139 [1599.0573, 1808.9539]; 209.8966 | 0.0108 [0.0094, 0.0277]; 0.0183 |
| Parakeet | first | 1.59/1.77/1.96 to 1.97/1.85/1.97 | 1697.2530 [1676.9448, 10179.3530]; 8502.4082 | 46.0649 [45.0991, 53.1006]; 8.0015 | 124.7540 [123.6143, 129.4212]; 5.8069 | 0.9258 [0.9168, 1.0420]; 0.1253 | 1520.3828 [1495.9134, 9996.5310]; 8500.6176 | 0.0405 [0.0305, 0.0549]; 0.0244 |
| Parakeet | warm | 1.59/1.77/1.96 to 1.97/1.85/1.97 | 1623.9480 [1611.9385, 1701.7430]; 89.8045 | 12.7975 [12.3656, 13.3840]; 1.0184 | 112.5247 [110.3157, 122.2148]; 11.8992 | 0.3539 [0.3138, 0.4897]; 0.1760 | 1494.5101 [1481.7625, 1572.7137]; 90.9511 | 0.0109 [0.0080, 0.0239]; 0.0158 |
| Nemotron | first | 1.89/1.84/1.96 to 2.34/2.08/2.04 | 1993.6778 [1955.3612, 3607.9045]; 1652.5434 | n/a | 442.0118 [434.3807, 455.3244]; 20.9437 | 0.9675 [0.9393, 1.1866]; 0.2473 | 1553.8114 [1511.2447, 3154.1795]; 1642.9348 | 0.0373 [0.0344, 0.0775]; 0.0430 |
| Nemotron | warm | 1.89/1.84/1.96 to 2.34/2.08/2.04 | 1923.8194 [1908.6970, 2456.9076]; 548.2106 | n/a | 427.7891 [417.9268, 725.7404]; 307.8136 | 0.3556 [0.3173, 0.6522]; 0.3350 | 1492.2576 [1483.2299, 1724.9846]; 241.7548 | 0.0111 [0.0085, 0.0296]; 0.0210 |
| Apple streaming | first | 2.31/2.08/2.04 to 2.21/2.08/2.04 | 2050.1730 [1912.7007, 3655.0733]; 1742.3726 | n/a | 350.3829 [346.1819, 627.8484]; 281.6665 | 0.8929 [0.8807, 1.0494]; 0.1687 | 1697.1448 [1560.4040, 3020.6640]; 1460.2600 | 0.0583 [0.0412, 0.0683]; 0.0272 |
| Apple streaming | warm | 2.31/2.08/2.04 to 2.21/2.08/2.04 | 2025.5445 [1885.8109, 2242.6272]; 356.8163 | n/a | 341.4572 [336.7374, 381.2142]; 44.4768 | 0.3425 [0.3191, 0.3819]; 0.0628 | 1681.6984 [1545.4598, 1891.9386]; 346.4788 | 0.0111 [0.0090, 0.0170]; 0.0079 |

## Rules-only replay and engine reload

These are separate configuration measurements, not a claimed speedup from changing polish policy. The reload probe switches its isolated setting away from the selected engine, invokes `requestInactiveEngineUnload`, then switches back and prepares. The same sweep handles engine switches and memory pressure. It loads no second engine. Apple Speech has no engine-wide loaded model to unload.

| Engine | Load averages before to after | First pipeline, n=5 | Warm pipeline, n=25 | Reload after switch, n=5 |
|---|---|---|---|---|
| Ultra | 2.31/2.16/2.08 to 2.97/2.32/2.14 | 0.1853 [0.1811, 0.5796]; 0.3984 | 0.1210 [0.1198, 0.1282]; 0.0084 | 0.1611 [0.1607, 0.1698]; 0.0091 |
| Parakeet | 1.53/2.01/2.03 to 1.92/2.05/2.05 | 0.1843 [0.1823, 0.5564]; 0.3740 | 0.1215 [0.1204, 0.1263]; 0.0060 | 0.1540 [0.1495, 0.1933]; 0.0438 |
| Nemotron | 1.92/2.05/2.05 to 2.35/2.13/2.07 | 0.4475 [0.4384, 0.4730]; 0.0345 | 0.4208 [0.4136, 0.4489]; 0.0353 | 0.2260 [0.2220, 0.2320]; 0.0100 |
| Apple streaming | 2.48/2.16/2.08 to 2.51/2.18/2.09 | 0.3585 [0.3546, 0.6474]; 0.2927 | 0.3457 [0.3380, 0.4353]; 0.0973 | n/a |

With polish on, Nemotron's reload median was 0.2302 [0.2269, 21.8503]; 21.6235 seconds. One 21.85-second tail remains. No extra speech models are kept resident to hide that tail.

## Ultra first load and a controlled update

The long-replay probe separates `AsrModels.download`'s cached-file check from `AsrModels.load`. The latter performs Core ML model loading. Files were present; no model transfer started. One slow load spent about 21.06 seconds in `AsrModels.load` after a cached-file check under 1 ms. The quiet-eligible repeat also showed an 18.21-second load tail. This localizes the large delay to the model-loading path, consistent with specialization; it is not a separate measurement of ANE compiler time.

Pinned WhisperKit source, `Sources/WhisperKit/Core/Configurations.swift`, describes Core ML specialization files as outside the app bundle, with eviction after OS updates or extended disuse. `Core/Models.swift` shows that prewarm calls the same `MLModel.load` and discards its result before the normal load. There is no cache-hit query in that API. This is upstream behavior documentation, not proof that every app update preserves a particular device cache.

The controlled update used two isolated DEBUG bundles with the same `com.jmpijll.EchoNode.latency` identifier and the same model directory. A small DEBUG code change produced different dylib hashes; bundle versions changed from 1 to 2 and the ad-hoc signature was regenerated. Revision A completed inference before B was rebuilt and run. The installed app was not launched. B's first load stayed fast in all five launches.

| Revision | Load averages before to after | Prepare, n=5 | Reload after switch, n=5 |
|---|---|---|---|
| A | 1.82/1.91/2.04 to 1.99/1.95/2.05 | 0.1875 [0.1858, 22.5453]; 22.3595 | 0.1590 [0.1590, 0.2044]; 0.0454 |
| B | 1.53/1.80/1.98 to 1.56/1.80/1.98 | 0.1879 [0.1852, 0.2262]; 0.0410 | 0.1590 [0.1567, 0.1605]; 0.0038 |

This proves that a short-interval binary/version update did not force the 22-second reload in this probe. It does not test reboot, OS update, deliberate eviction, or long inactivity. None of those caches was deleted or rebuilt manually.

Launch code in `AppDependencies.activateAndKickOffLaunchTasks` awaits the selected engine first, then vocabulary boosting if enabled, then voice lock if enabled. The auxiliary loads cannot delay selected-engine readiness in that sequence. They can overlap a first dictation that starts after readiness; that contention was not measured here. The ordering and the 4.0 inactive-engine unload policy are unchanged.

## Long-input throughput

The 180-second replay repeats a tight concatenation of the five fetched English FLEURS clips. It measures the full FluidAudio long-input path with fresh decoder state. It is not the original 56-minute meeting and has no new WER claim. The earlier exploratory repeat ended at load 3.65 and is labelled in the data file. The final repeat checks load before each process; one process raised its ending load to 3.47 and the script cooled for two minutes before the next process.

| Workload | Load averages before to after | First inference, n=5 | Warm inference, n=25 |
|---|---|---|---|
| 180-second replay | 1.54/2.06/2.07 to 2.84/2.39/2.21 | 0.8611 [0.8169, 0.9660]; 0.1491 | 0.9676 [0.9423, 1.0396]; 0.0973 |

Warm replay throughput was 186.0 times real time, range 173.1 to 191.0, spread 17.9, n=25. This does not validate or refute the earlier 53-times-real-time meeting result on a different recording.

## Foundation Models experiments

The real app polisher baseline is retained in the raw data before and after the capture fix. For the session experiments, the probe calls the real prompt builder and framework directly. The short input uses 1,856 instruction characters and 454 prompt characters, 547 input tokens including framing. Prewarm waits three seconds before each response; that lead time is outside the reported response time.

`reuse` restores the instruction-only transcript before every request using the macOS 27 mutable-transcript API. Each recorded history count before a request is one. A second trial alternates two independent sentences so the reuse result is not explained by caching the entire identical request. The app still creates a fresh session per dictation.

| Trial | Load averages before to after | First response, n=5 | Warm response, n=25 | Warm cached/input tokens |
|---|---|---|---|---|
| Fresh session | 2.00/2.47/2.36 to 1.72/2.35/2.32 | 1.1497 [1.1419, 2.6309]; 1.4890 | 1.1324 [1.1235, 1.7293]; 0.6058 | 0/547 |
| Prewarm instructions | 1.72/2.35/2.32 to 2.06/2.19/2.25 | 1.1953 [1.1847, 1.2143]; 0.0296 | 1.1935 [1.1705, 1.3783]; 0.2079 | 427/547 |
| Prewarm fixed prefix | 2.06/2.19/2.25 to 1.54/1.98/2.16 | 1.1523 [1.1449, 1.2017]; 0.0568 | 1.1523 [1.1337, 1.6973]; 0.5636 | 527/547 |
| Reset and reuse, identical input | 1.54/1.98/2.16 to 1.37/1.89/2.12 | 1.1434 [1.1384, 1.1780]; 0.0396 | 1.0966 [1.0861, 1.5448]; 0.4587 | 546/547 |
| Fresh, alternating input | 1.64/1.78/2.03 to 2.17/1.93/2.07 | 1.1544 [1.1448, 8.6794]; 7.5346 | 1.1297 [1.0919, 1.8609]; 0.7691 | 0/546 |
| Reset and reuse, alternating input | 2.17/1.93/2.07 to 1.80/1.87/2.05 | 1.1516 [1.1424, 1.7090]; 0.5667 | 1.0955 [1.0605, 1.6205]; 0.5600 | 527/546 |
| Fresh with fixed field context | 1.37/1.89/2.12 to 1.54/1.85/2.09 | 1.3131 [1.3079, 1.3331]; 0.0252 | 1.2996 [1.2941, 2.3072]; 1.0131 | 0/786 |

Prefix prewarming cached 527 of 547 tokens but did not lower warm median response time. Identical-input reuse saved about 36 ms in the median, with a much larger spread. The alternating-input test also shows only a small warm gain. The reset API is unavailable on the app's minimum macOS 26 target. These results do not justify shipping persistent session state or changing the prompt guardrails. First system-model loads remain noisy; the order of these experiments is recorded and the OS model was not forcibly unloaded.

The context trial adds about 1,000 fixed field characters, 1,198 prompt characters including framing, and 239 input tokens. Its warm median is about 0.17 seconds higher. The app's existing lazy, protected-field-safe context policy is retained.

## Apple Speech preparation

The installed Speech interface exposes `prepareToAnalyze(in:)` and `bestAvailableAudioFormat(compatibleWith:considering:)`. The preferred format in all 30 setup probes was 16 kHz, mono, Int16, matching the app's format. Explicit preparation moves work before feed/finalization but gives no clear full-replay total improvement.

| Trial | Load averages before to after | First total, n=5 | Warm total, n=25 | First feed/finalize, n=5 | Warm feed/finalize, n=25 |
|---|---|---|---|---|---|
| Normal setup | 2.01/2.13/2.13 to 2.47/2.23/2.16 | 0.4438 [0.4416, 0.5454]; 0.1039 | 0.3462 [0.3400, 0.3620]; 0.0219 | 0.3476 [0.3466, 0.4397]; 0.0931 | 0.3435 [0.3372, 0.3592]; 0.0220 |
| Explicit prepare | 1.74/2.12/2.13 to 1.77/2.11/2.13 | 0.4458 [0.4422, 0.4521]; 0.0099 | 0.3425 [0.3371, 0.3536]; 0.0165 | 0.2709 [0.2677, 0.2757]; 0.0079 | 0.2706 [0.2652, 0.2812]; 0.0160 |

Explicit setup including format negotiation measured 0.1752 [0.1743, 0.3138]; 0.1395 seconds first and 0.0665 [0.0652, 0.0700]; 0.0048 seconds warm, loads 1.63/2.12/2.12 to 1.63/2.12/2.12. The original normal-setup probe was 0.1040 [0.0964, 0.1049]; 0.0084 seconds first and 0.0022 [0.0019, 0.0025]; 0.0006 seconds warm, loads 1.98/3.35/3.06 to 2.14/3.36/3.07. No explicit analyzer warm-up is shipped.

## First-word fix and timing boundaries

Before the fix, `beginStreamingCapture` awaited engine preparation and session setup before calling `audio.start`. There was no tap from which to buffer speech during that wait. Batch capture already accumulated audio independently of later inference. Parakeet Ultra is a batch engine in this app; it has no streaming start path.

The new streaming path starts capture immediately and queues chunks in `AsyncStream` until the engine can consume them. Release stops capture before waiting for preparation. The destination is pinned at release. Cancellation closes the input immediately and cancels the consumer before queued discarded chunks can be transcribed. A generation identity prevents a delayed result from affecting a later recording.

Tests inject real PCM buffers through `AudioTapProcessor`: 3,200 samples before preparation plus 1,600 afterward reach the fake engine as the same ordered 4,800-sample recording, without gaps or duplicates. Separate cases cover a feed closed before preparation and cancellation while an append is in flight. There are no timing thresholds or microphone calls in these tests.

DEBUG intervals cover VAD, engine, cleanup, polish and insertion. The total interval begins at the physical hotkey-release handler and ends when successful delivery returns, before history writes. Menu/timer stops begin it when end-processing starts. The hotkey-to-first-sample interval ends at the first nonempty input buffer before resampling. Physical microphone start and actual external insertion remain owner-run checks in [DEVELOPMENT.md](../DEVELOPMENT.md). No absolute microphone-start speedup is claimed, and no unmeasured speed claim was added to the CHANGELOG.

## Verification and remaining work

- `make generate`, `make build`, `make test`, `make lint`: passed, 1,258 tests in 136 suites. The harness offline tests also pass (22 gate tests and 14 core tests), as do the latency-analysis offline checks.
- `make validate` before the capture fix: interrupted during Whisper load, no completed regression result.
- `make validate` after the fixes: repeated attempts also did not complete. The latest process sample after more than 17 minutes shows `LanguageModelConfigurationFromHub.loadConfig` blocked in `Data(contentsOf:)` reading the tokenizer config. The config and tokenizer JSON files are `dataless` cloud placeholders. Earlier samples caught Core ML compilation first; compilation is not the remaining blocker.
- No tokenizer files or new model weights were fetched. A request to retrieve the same tokenizer files, about 2.8 MB, into an isolated temporary directory is pending. The real cache is not deleted or rebuilt. Until Whisper can load, its timing cells and the 30-cell regression gate remain unverified.
- Real microphone timing, actual AX/paste delivery, auxiliary-model first-inference contention and the original 56-minute meeting workload remain unverified. The controlled bundle update covers a short-interval update only.

## Rerun

Use the commands in [Tools/README.md](../../Tools/README.md). Save raw logs and summarize them with `python3 Tools/LatencyAnalysis/summarize.py <logs>`. Each pipeline script checks the actual load with `os.getloadavg` as well as printing `uptime`. For a controlled update, retain a DEBUG app copy as A, make a harmless DEBUG output-marker change and rebuild B, give the copies distinct bundle versions, and run both via `LATENCY_APP=<copy> SKIP_BUILD=1 scripts/measure-pipeline.sh ...`. The script re-signs both with the same isolated bundle ID. Do not purge any model cache to manufacture a cold result.
