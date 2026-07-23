#!/usr/bin/env python3
"""ARK-ASR language-conditioned candidate driver (M47 re-sweep).
Parameterized over model + dtype. The first ARK run proved the model needs
an explicit target language in the prompt — without it, Dutch audio comes
back as German. FLEURS subset. Emits bench-report records.
Usage: ark_lang_bench.py <manifest> <out> <model_id> <fp16|fp32> [per_lang]
"""
import json
import sys
import time

import torch
from transformers import AutoModelForCausalLM, AutoProcessor, AutoTokenizer

LANG_NAME = {"en": "English", "nl": "Dutch", "de": "German", "fr": "French", "es": "Spanish"}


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


manifest_path, out_path, model_path, dtype_arg = sys.argv[1:5]
per_lang = int(sys.argv[5]) if len(sys.argv) > 5 else 40
dtype = torch.float16 if dtype_arg == "fp16" else torch.float32
manifest = json.load(open(manifest_path))
by_lang, subset = {}, []
for item in manifest:
    if item["source"] != "fleurs":
        continue
    n = by_lang.get(item["language"], 0)
    if n < per_lang:
        subset.append(item)
        by_lang[item["language"]] = n + 1
label = model_path.split("/")[-1] + f"-{dtype_arg}*"
print(f"{label} — {len(subset)} FLEURS items ({per_lang}/lang), language-conditioned", flush=True)

device = "mps" if torch.backends.mps.is_available() else "cpu"
processor = AutoProcessor.from_pretrained(model_path, trust_remote_code=True)
tokenizer = AutoTokenizer.from_pretrained(model_path, trust_remote_code=True)
model = AutoModelForCausalLM.from_pretrained(
    model_path, trust_remote_code=True, torch_dtype=dtype, attn_implementation="sdpa").to(device)
model.eval()
print("Model ready.", flush=True)

eos = tokenizer.eos_token_id
keep = {eos} if isinstance(eos, int) else set(eos or [])
bad = set(tokenizer.all_special_ids) - keep
bad.update(tid for tok, tid in tokenizer.get_added_vocab().items()
           if tok.startswith("<") and tok.endswith(">") and tid not in keep)
bad_words_ids = [[t] for t in sorted(bad)]


def transcribe(path, lang):
    name = LANG_NAME.get(lang, "the spoken")
    conv = [{"role": "user", "content": [
        {"type": "audio", "path": path},
        {"type": "text", "text": f"Please transcribe this audio in {name}."}]}]
    inputs = processor.apply_chat_template(
        conv, add_generation_prompt=True, return_tensors="pt", sampling_rate=16000,
        audio_padding="longest", text_kwargs={"padding": "longest"}, audio_max_length=30 * 16000).to(device)
    if dtype == torch.float16:
        inputs = inputs.to(torch.float16)
    with torch.no_grad():
        out = model.generate(**inputs, max_new_tokens=256, do_sample=False, bad_words_ids=bad_words_ids)
    gen = out[0][inputs["input_ids"].shape[1]:]
    return tokenizer.decode(gen, skip_special_tokens=True).strip()


records = []
for i, item in enumerate(subset):
    if i % 10 == 0:
        print(f"[{i + 1}/{len(subset)}] {item['id']} ({item['language']})", flush=True)
    try:
        start = time.time()
        text = transcribe(item["audio"], item["language"])
        records.append({"engine": label, "id": item["id"], "language": item["language"],
                        "profile": item["profile"], "source": item["source"],
                        "category": item.get("category", "fleurs"),
                        "wer": wer(item["reference"], text),
                        "elapsedSeconds": time.time() - start, "transcript": text})
    except Exception as exc:  # noqa: BLE001
        records.append({"engine": label, "id": item["id"], "language": item["language"],
                        "profile": item["profile"], "source": item["source"],
                        "category": item.get("category", "fleurs"), "wer": 1.0,
                        "elapsedSeconds": 0, "transcript": "", "error": str(exc)})

sums = {}
for r in records:
    if "error" in r:
        continue
    tot, cnt = sums.get(r["language"], (0.0, 0))
    sums[r["language"]] = (tot + r["wer"], cnt + 1)
print("\n| Lang | Mean WER |\n| --- | --- |", flush=True)
for lang, (tot, cnt) in sorted(sums.items()):
    print(f"| {lang} | {tot / cnt * 100:.1f}% |", flush=True)
print("nl sample:", next((r["transcript"][:80] for r in records if r["language"] == "nl" and "error" not in r), ""), flush=True)
json.dump(records, open(out_path, "w"), indent=1, sort_keys=True)
print(f"\nReport written to {out_path}", flush=True)
