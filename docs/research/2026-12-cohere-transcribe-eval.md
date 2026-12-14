# Cohere Transcribe 2 6-bit on `mlx-audio-swift` 0.2.2 — Isolated Packaging Smoke & Paired M4 Evaluation

**Date:** 2026-12-14  
**Issue:** [#104](https://github.com/jmpijll/echonode/issues/104)  
**Status:** Spike complete; nothing applied to `project.yml`. Built and measured in an isolated standalone XcodeGen app (`/private/tmp/echonode-cohere-smoke`) reusing the cached 6-bit checkpoint (`mlx-community/cohere-transcribe-2.0-6bit`, snapshot `5084d9c8cb806833dbd92568fb333dfb12a4c49a`) and local `mlx-audio-swift v0.2.2` checkout under `HF_HUB_OFFLINE=1` and `sandbox-exec -p '(version 1)(allow default)(deny network*)'`, holding `/tmp/echonode-heavy-bench.lock` below 1-minute load 3.0.

**Machine:** Apple M4 (10 cores, 16 GB), macOS 27.2.1, Xcode 27.2 (`27B5038j`), Swift 6.4.2. Measured windows ran at 1-minute load 1.76–1.95.

---

## Verdict: **Conditional Go — optional/experimental engine only; Parakeet Ultra stays the default**

Nothing blocks integration technically: EchoNode's exact dependency graph plus `mlx-audio-swift 0.2.2` generates, resolves with zero collisions, builds Debug and Release, bundles `default.metallib` inside the `.app`, transcribes accurately from a copied Release bundle outside DerivedData with networking denied, and beats Parakeet Ultra on paired WER (4.72% vs. 7.33%).

Product trade-offs keep **Parakeet Ultra as the default**:
- **No live dictation text:** Cohere Transcribe 2 uses a 35 s chunked offline encoder; no tokens appear until after the clip ends, so EchoNode's live HUD cannot stream partial words.
- **Memory & download class:** 2.10 GB runtime download and ~2.14 GiB resident footprint while loaded, versus Ultra's ~0.3 GB footprint.
- **Latency:** 3.6–6.2× slower per clip than Ultra in ASR time (still 20–34× realtime), plus a **3.5–4.2 s one-time Metal pipeline compile** on first inference after a new metallib.
- **Language & confidence coverage:** supports 9 of EchoNode's 28 picker languages (`de, el, en, es, fr, it, nl, pl, pt`), emits no detected ISO code in `auto` mode for downstream polish, and emits no word-level confidence scores for History highlighting.

---

## 1. Isolated XcodeGen Release Packaging Smoke

The standalone project matched EchoNode's deployment target (macOS 26.0), Swift 6 mode, `SWIFT_DEFAULT_ACTOR_ISOLATION=MainActor`, Release hardened runtime, and pinned packages (`FluidAudio 0.18.7 [Diarizer]`, `KeyboardShortcuts 3.1.0`, `argmax-oss-swift 1.1.1` → `WhisperKit`) plus `mlx-audio-swift v0.2.2`.

| Check | Result | Notes |
| --- | --- | --- |
| `xcodegen generate` + SPM resolution | **PASS** (26 s) | 15 pins, zero identity/target collisions; `mlx-swift` resolved to `0.33.0` (`0.33.1` in earlier standalone audition, numerically faithful below); `MainActor` default isolation does not leak into packages. |
| Debug build (`arm64`, unsigned) | **PASS** (67 s) | Clean build. |
| Release build (`arm64`, unsigned) | **PASS** (157 s) | `CompileC` 230 tasks, `SwiftCompile` 27 tasks, `CompileMetalFile` 14 tasks. |
| Copied Release `.app` outside DerivedData | **PASS** (63 MB) | +26–27 MB over current Release app (36–37 MB); bundles `Contents/Resources/mlx-swift_Cmlx.bundle/Contents/Resources/default.metallib` (4.7 MB). |
| Real LaunchServices launch (`open -W`) | **PASS** | Transcribed cleanly from real `NSApplication` bundle outside DerivedData. |
| Hardened Runtime (`codesign --options runtime`) | **PASS** | Works with **no** `allow-jit` or `allow-unsigned-executable-memory` entitlement (precompiled metallib). |

### Two Build-System Caveats

1. **Project-level Metal math flags are silently ignored for the SPM Metal target.** Setting `MTL_FAST_MATH=NO`, `MTL_MATH_MODE=SAFE`, `MTL_MATH_FP32_FUNCTIONS=PRECISE` in `project.yml` still compiled `mlx-swift_Cmlx` with `-fmetal-math-mode=fast -fmetal-math-fp32-functions=fast`. Passing those three settings explicitly on the **`xcodebuild` command line** worked (`-fmetal-math-mode=safe -fmetal-math-fp32-functions=precise`, producing a distinct metallib hash). Transcripts were byte-identical across all 14 measured clips between fast and safe/precise, but MLX's own `Config/MLX.xcconfig` requires safe/precise to match Python MLX, so EchoNode's `Makefile` and `scripts/release-local.sh` must pass them explicitly and verify `default.metallib` in the bundle.
2. **Toolchain floor is Swift 6.3 (Xcode 26.3+), not 6.4.** Both `mlx-swift` and `mlx-audio-swift` declare `swift-tools-version: 6.3`. `swift-collections 1.7.6` ships `Package@swift-6.2.swift` alongside its 6.4 manifest, so EchoNode's documented Xcode 26.6 floor still holds (not directly build-tested on 26.6).

---

## 2. Paired M4 Measurements

All runs used the copied Release `.app` binary, offline (`HF_HUB_OFFLINE=1`, network denied), loading by local directory (`CohereTranscribe2Model.fromModelDirectory`).

### 2.1 Load, First Use, and Per-Clip Latency (median of 2 warm passes)

- **Warm process load:** 0.27–0.42 s (5 processes); **cold page-cache load:** 1.23 s.
- **First inference after a new metallib:** 3.48–4.16 s (one-time Metal pipeline compile cached by macOS; subsequent processes start at ~0.19 s).
- **Aggregate ASR RTF:** median **0.0387** (range 0.029–0.051, ~26× realtime); 191.9 s of joined long audio decoded in 6.14 s.

| Clip | Kind | Audio | Cohere | RTF | Parakeet Ultra | Ratio |
| --- | --- | ---: | ---: | ---: | ---: | ---: |
| `en_us_0071` | FLEURS short | 4.32 s | 0.187 s | 0.043 | 0.052 s | 3.6× |
| `nl_nl_0001` | FLEURS short | 4.38 s | 0.189 s | 0.043 | 0.047 s | 4.0× |
| `en_us_0027` | FLEURS medium | 14.66 s | 0.434 s | 0.030 | 0.070 s | 6.2× |
| `nl_nl_0100` | FLEURS medium | 16.98 s | 0.497 s | 0.029 | 0.114 s | 4.4× |
| `en-disfluent-1` | synthetic (`say`) | 5.38 s | 0.237 s | 0.044 | 0.052 s | 4.6× |
| `en-jargon-1` | synthetic (`say`) | 6.44 s | 0.284 s | 0.044 | 0.063 s | 4.5× |
| `en-multi-1` | synthetic (`say`) | 13.33 s | 0.456 s | 0.034 | 0.082 s | 5.6× |
| `en-numbers-1` | synthetic (`say`) | 5.32 s | 0.228 s | 0.043 | 0.057 s | 4.0× |
| `nl-disfluent-1` | synthetic (`say`) | 3.70 s | 0.189 s | 0.051 | 0.047 s | 4.0× |
| `nl-numbers-1` | synthetic (`say`) | 4.65 s | 0.200 s | 0.043 | 0.052 s | 3.8× |
| `en_00_4` | joined FLEURS long | 39.18 s | 1.231 s (2 seg) | 0.031 | ~0.16 s¹ | ~8× |
| `nl_00_4` | joined FLEURS long | 32.34 s | 1.117 s (1 seg) | 0.035 | ~0.13 s¹ | ~8× |
| `en_10_7` | joined FLEURS long | 59.98 s | 1.791 s (2 seg) | 0.030 | ~0.25 s¹ | ~7× |
| `nl_10_6` | joined FLEURS long | 60.36 s | 2.002 s (2 seg) | 0.033 | ~0.25 s¹ | ~8× |

¹ Ultra long-form estimates come from its measured 181–238× realtime long-form rate on the same machine rather than identical joined clips.

**Pipeline latency impact:** Adding VAD (~0.02–0.05 s) and Foundation Models polish (1.3–3.5 s, see [2026-11-stop-to-text-latency.md](2026-11-stop-to-text-latency.md)) moves a 10 s dictation from ~1.4 s release latency to ~1.7–1.8 s and a 45 s dictation from ~2.9 s to ~4.1 s, with no live partial text during speech.

### 2.2 Paired Accuracy, Seams, Offline & Language Behavior

- **Accuracy (10 paired clips, harness normalizer):** mean WER **4.72% vs. Ultra 7.33%** (Cohere better on 3, tied on 7, worse on 0; notably `nl_nl_0001` 0% vs. 7.1%, `en_us_0027` 0% vs. 3.6%, `nl-numbers-1` 0% vs. 15.4%). Joined long clips reproduced the Python MLX reference WER exactly (`9.8 / 9.3 / 2.4 / 3.7%`).
- **Offline loading:** 9/9 processes loaded purely from the local snapshot directory with networking denied. An EchoNode integration should own a revision-pinned directory rather than the SDK's default Hub cache.
- **Unsupported / `auto` languages:** `sv`, `fi`, and `zz` threw `STTError.invalidInput` cleanly via the throwing `generate(audio:generationParameters:options:)` overload before decoding audio. **API hazard:** the non-throwing `generate(audio:generationParameters:)` overload hits `preconditionFailure` on unsupported languages and must never be called. `auto` transcribed both test clips at 0% WER but emitted no detected ISO language code.
- **35 s chunk seams:** continuous synthetic `say` clips of 39.50 s (2 segments) and 77.07 s (3 segments, 2 seams) preserved every word deterministically with zero drops or duplication. Like Python MLX, the model aggressively normalizes numbers/dates even in verbatim mode (e.g., `"one two three … twelve"` → `123456789101112`), which conflicts with literal "keep my words" expectations.

### 2.3 Memory Footprint & 16 GB Coexistence

| Process | Peak `phys_footprint` | Peak RSS | MLX Peak |
| --- | ---: | ---: | ---: |
| Load only (cold / warm) | 2.02 / 2.06 GiB | 1.54 / 2.05 GiB | — |
| 14-clip series | **2.14 GiB (2.30 GB)** | 2.08 GiB | **2.28 GB** |
| Seam series (77 s clip) | 2.20 GiB | 2.07 GiB | 2.28 GB |

Footprint stays flat across clip length (~2.14–2.20 GiB); `Memory.clearCache()` releases allocator buffers after `generate`, while the 6-bit weights stay resident until unloaded. Worst-case coexistence alongside Meeting Notes diarizer (~0.8–1.0 GB) and Foundation Models (11 MB in-process; system model out-of-process) is **~3.6–4.0 GB in-process** — comfortable on 16 GB provided switching back to Ultra unloads Cohere.

---

## 3. Conditions Before Shipping Behind Experimental Toggle

1. **Build & release verification:** pass `MTL_FAST_MATH=NO MTL_MATH_MODE=SAFE MTL_MATH_FP32_FUNCTIONS=PRECISE` on `xcodebuild` command lines and verify `default.metallib` inside the Release `.app` in `scripts/release-local.sh`.
2. **Post-download warm-up:** run a cancellable short warm-up decode after download so the 3.5–4.2 s Metal pipeline compile is not paid on the user's first dictation.
3. **Language gating & safe API:** gate on `CohereTranscribe2Model.languages` (9 EchoNode languages) with an explicit notice when another language is active, never silently fall back to `auto`, and call only the throwing `generate` overload.
4. **Disclosure & owner check:** disclose the 2.10 GB download / ~2.1 GB resident footprint, unload on switch back to Ultra, and run an owner-run spontaneous EN/NL microphone dictation check (fillers, self-corrections, rare names) before promoting beyond experimental.
