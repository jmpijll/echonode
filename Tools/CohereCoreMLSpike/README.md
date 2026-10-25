# Cohere Transcribe CoreML adapter — spike (reference code, not a build target)

**Result (2026-07-24):** a from-scratch Swift/CoreML driver against the Apache-2.0
4-bit conversion of `CohereLabs/cohere-transcribe-03-2026` works correctly.
75 real FLEURS clips (15/language × 5 languages), zero errors: **en 4.8% / nl 7.6% /
de 2.9% / fr 7.2% / es 4.2% WER** — nearly identical to the official reference
weights (confirming both the conversion and this driver are faithful), and
better than every other engine measured so far on German. Warm latency ~1.2–1.3s
for a ~4s utterance (~3x real-time), completely unoptimized.

See `docs/archive/reports/M47-MODEL-LANDSCAPE.md` for the full writeup, the license situation
(only the **4-bit** conversion is Apache-2.0 — its 6-bit/8-bit/fp16 siblings from
the same uploader are GPL-3.0), and what remains before this could become a real
EchoNode engine (>30s audio chunking, a live-streaming variant, an actual
`TranscriptionEngine` conformance).

This directory holds the driver source only — no model weights (not committed,
~1GB, Apache-2.0, re-downloadable). To re-run:

```bash
# 1. Fetch the Apache-2.0 conversion (NOT the 6bit/8bit/fp16 GPL-3.0 siblings)
huggingface-cli download BarathwajAnandan/cohere-transcribe-03-2026-CoreML-4bit \
  --local-dir /tmp/cohere-4bit

# 2. Compile each .mlpackage
cd /tmp/cohere-4bit
for pkg in cohere_frontend cohere_encoder cohere_cross_kv_projector \
           cohere_decoder_fullseq_masked cohere_decoder_cached; do
  xcrun coremlcompiler compile "${pkg}.mlpackage" .
done

# 3. Copy this driver + coreml_manifest.json alongside the .mlmodelc dirs, then:
swift transcribe.swift path/to/audio.wav en
swift transcribe.swift fleurs /path/to/ValidationHarness/bench-manifest.json 15
```

`MLModelConfiguration.computeUnits = .cpuAndGPU` is required — the uploader's own
benchmark JSON documents ANE cold-compile of palettized weights for this model
family taking 16–50 minutes; GPU avoids that entirely.
