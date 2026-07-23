#!/usr/bin/env python3
"""Cohere Transcribe (official 2B weights) candidate column, M47 re-sweep.
The reference transformers path — the community MLX conversions produced
token salad (500-800% WER); this settles whether the *model* is good.
FLEURS subset for tractability (2B on MPS). Emits bench-report records.
Usage: cohere_bench.py <manifest.json> <out.json> [per_lang_sample]
"""
import json
import sys
import time

import librosa
import torch
from transformers import AutoProcessor, CohereAsrForConditionalGeneration


def tokens(t):
    return "".join(c if c.isalnum() else " " for c in t.lower()).split()


def wer(ref, hyp):
    r, h = tokens(ref), tokens(hyp)
    if not r and not h:
        return 0.0
    if not r:
        return float(len(h))
    prev = list(range(len(h) + 1))
    for i in range(1, len(r) + 1):
        cur = [i] + [0] * len(h)
        for j in range(1, len(h) + 1):
            cost = 0 if r[i - 1] == h[j - 1] else 1
            cur[j] = min(prev[j] + 1, cur[j - 1] + 1, prev[j - 1] + cost)
        prev = cur
    return prev[-1] / max(len(r), 1)


manifest_path, out_path = sys.argv[1], sys.argv[2]
per_lang = int(sys.argv[3]) if len(sys.argv) > 3 else 40
manifest = json.load(open(manifest_path))
by_lang, subset = {}, []
for item in manifest:
    if item["source"] != "fleurs":
        continue
    n = by_lang.get(item["language"], 0)
    if n < per_lang:
        subset.append(item)
        by_lang[item["language"]] = n + 1
print(f"Cohere Transcribe 2B (official) — {len(subset)} FLEURS items ({per_lang}/lang)", flush=True)

device = "mps" if torch.backends.mps.is_available() else "cpu"
processor = AutoProcessor.from_pretrained("CohereLabs/cohere-transcribe-03-2026")
model = CohereAsrForConditionalGeneration.from_pretrained(
    "CohereLabs/cohere-transcribe-03-2026", torch_dtype=torch.float32).to(device)
model.eval()
print("Model ready.", flush=True)


def transcribe(path, lang):
    audio, _ = librosa.load(path, sr=16000, mono=True)
    inputs = processor(audio, sampling_rate=16000, return_tensors="pt", language=lang).to(device)
    with torch.no_grad():
        outputs = model.generate(**inputs, max_new_tokens=256)
    decoded = processor.decode(outputs, skip_special_tokens=True)
    if isinstance(decoded, (list, tuple)):
        decoded = " ".join(str(x) for x in decoded)
    return decoded.strip()


records = []
for i, item in enumerate(subset):
    if i % 10 == 0:
        print(f"[{i + 1}/{len(subset)}] {item['id']} ({item['language']})", flush=True)
    try:
        start = time.time()
        text = transcribe(item["audio"], item["language"])
        records.append({"engine": "CohereTranscribe-2B*", "id": item["id"], "language": item["language"],
                        "profile": item["profile"], "source": item["source"],
                        "category": item.get("category", "fleurs"),
                        "wer": wer(item["reference"], text),
                        "elapsedSeconds": time.time() - start, "transcript": text})
    except Exception as exc:  # noqa: BLE001
        records.append({"engine": "CohereTranscribe-2B*", "id": item["id"], "language": item["language"],
                        "profile": item["profile"], "source": item["source"],
                        "category": item.get("category", "fleurs"), "wer": 1.0,
                        "elapsedSeconds": 0, "transcript": "", "error": str(exc)})

sums = {}
for r in records:
    if "error" in r:
        continue
    k = (r["language"],)
    tot, cnt = sums.get(k, (0.0, 0))
    sums[k] = (tot + r["wer"], cnt + 1)
print("\n| Lang | Mean WER |\n| --- | --- |", flush=True)
for (lang,), (tot, cnt) in sorted(sums.items()):
    print(f"| {lang} | {tot / cnt * 100:.1f}% |", flush=True)
print("sample:", next((r["transcript"][:90] for r in records if r["language"] == "nl" and "error" not in r), ""), flush=True)
json.dump(records, open(out_path, "w"), indent=1, sort_keys=True)
print(f"\nReport written to {out_path}", flush=True)
