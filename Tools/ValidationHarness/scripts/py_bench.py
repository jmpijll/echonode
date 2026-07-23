#!/usr/bin/env python3
"""M47 candidate columns via Python/MLX runtimes (Cohere Transcribe, Canary).
Reads the harness bench-manifest.json, emits records in the exact
bench-report.json shape so columns merge trivially.
Usage: py_bench.py <manifest.json> <cohere|canary> <output.json>
"""
import json
import sys
import time


def tokens(text):
    return "".join(c if c.isalnum() else " " for c in text.lower()).split()


def wer(reference, hypothesis):
    ref, hyp = tokens(reference), tokens(hypothesis)
    if not ref and not hyp:
        return 0.0
    if not ref:
        return float(len(hyp))
    prev = list(range(len(hyp) + 1))
    for i in range(1, len(ref) + 1):
        cur = [i] + [0] * len(hyp)
        for j in range(1, len(hyp) + 1):
            cost = 0 if ref[i - 1] == hyp[j - 1] else 1
            cur[j] = min(prev[j] + 1, cur[j - 1] + 1, prev[j - 1] + cost)
        prev = cur
    return prev[-1] / max(len(ref), 1)


manifest_path, engine_name, output_path = sys.argv[1], sys.argv[2], sys.argv[3]
manifest = json.load(open(manifest_path))
print(f"py_bench [{engine_name}] — {len(manifest)} items", flush=True)

if engine_name == "cohere":
    from mlx_audio.stt.utils import load_model

    model = load_model("beshkenadze/cohere-transcribe-03-2026-mlx-4bit")
    label = "CohereTranscribe-2B-4bit*"

    def transcribe(path, lang):
        out = model.generate(path, language=lang)
        return getattr(out, "text", str(out))

elif engine_name == "canary":
    from canary_mlx import load_model

    model = load_model("qfuxa/canary-mlx")
    label = "Canary-1b-v2-q8*"

    def transcribe(path, lang):
        out = model.transcribe(path, language=lang)
        return getattr(out, "text", out if isinstance(out, str) else str(out))

else:
    sys.exit(f"unknown engine {engine_name}")

print("Model ready.", flush=True)
records = []
for index, item in enumerate(manifest):
    if index % 25 == 0 or index == len(manifest) - 1:
        print(f"[{index + 1}/{len(manifest)}] {item['id']} ({item['language']}/{item['profile']})", flush=True)
    try:
        start = time.time()
        text = transcribe(item["audio"], item["language"])
        elapsed = time.time() - start
        if engine_name == "canary":
            import mlx.core as mx
            mx.clear_cache()
        records.append({
            "engine": label, "id": item["id"], "language": item["language"],
            "profile": item["profile"], "source": item["source"],
            "category": item.get("category", "unknown"),
            "wer": wer(item["reference"], text),
            "elapsedSeconds": elapsed, "transcript": text,
        })
    except Exception as exc:  # noqa: BLE001 — record and continue, never abort the sweep
        records.append({
            "engine": label, "id": item["id"], "language": item["language"],
            "profile": item["profile"], "source": item["source"],
            "category": item.get("category", "unknown"),
            "wer": 1.0, "elapsedSeconds": 0, "transcript": "", "error": str(exc),
        })

sums = {}
for r in records:
    if "error" in r:
        continue
    key = (r["engine"], r["language"], r["profile"])
    total, count = sums.get(key, (0.0, 0))
    sums[key] = (total + r["wer"], count + 1)
print("\n| Engine | Language | Profile | Mean WER |\n| --- | --- | --- | --- |", flush=True)
for (eng, lang, prof), (total, count) in sorted(sums.items()):
    print(f"| {eng} | {lang} | {prof} | {total / count * 100:.1f}% |", flush=True)

json.dump(records, open(output_path, "w"), indent=1, sort_keys=True)
print(f"\nReport written to {output_path}", flush=True)
