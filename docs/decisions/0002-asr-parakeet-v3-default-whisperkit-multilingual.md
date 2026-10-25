# 0002 — ASR: Parakeet TDT 0.6B v3 via FluidAudio (default), Whisper large-v3-turbo via WhisperKit (multilingual)

- Status: Accepted
- Date: 2026-07-11

## Context

Dictation lives or dies on transcription latency and accuracy. Requirements: fully on-device, fast enough to feel instant on an M4 with 16 GB RAM, excellent English and Dutch, and no hallucinated text on silence. The mid-2026 landscape (see [RESEARCH.md](../archive/RESEARCH.md)):

- **Parakeet TDT 0.6B v3**: 25 European languages incl. Dutch, avg WER 6.32% (Open ASR) vs 7.44% for Whisper large-v3, RTFx ~3333x vs ~146x, ~634 MB CoreML model using ~66 MB RAM on the Neural Engine. Transducer architecture cannot enter autoregressive hallucination loops. Swift support via the FluidAudio SPM package (which also ships Silero VAD).
- **Whisper large-v3-turbo via WhisperKit**: 99+ languages, ~2.2% English WER, real-time streaming; the strongest option when dictating outside Parakeet's 25 languages.
- Alternatives: Qwen3-ASR (strong but younger tooling), Apple SpeechAnalyzer (zero download but less accurate), whisper.cpp (C++ interop, less Swift-native than WhisperKit).

## Decision

- Define a **`TranscriptionEngine` protocol** so engines are swappable.
- **Default engine: Parakeet TDT 0.6B v3 via FluidAudio** — best accuracy-to-speed ratio for English/Dutch, tiny runtime footprint, hallucination-free by construction.
- **Multilingual option: Whisper large-v3-turbo via WhisperKit**, selectable in Settings → Models.
- Models are **downloaded in-app** to `~/Library/Application Support/EchoNode/Models`, never bundled or committed; Silero VAD via FluidAudio gates what audio reaches the engine.

## Consequences

- Two SPM dependencies (FluidAudio, WhisperKit) arrive in M3; CI must keep working without any model present.
- First-run experience needs a model download UI with progress and disk-space awareness (M3).
- The engine protocol keeps the door open for Qwen3-ASR or SpeechAnalyzer as future backends without touching the pipeline.
- ~66 MB inference RAM leaves ample headroom next to the ~3B Foundation Models runtime on a 16 GB machine.
