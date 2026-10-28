#!/usr/bin/env python3
"""Summarize latency probe logs without hiding missing or invalid samples."""
import argparse
import json
import math
import re
import statistics
from collections import defaultdict
from pathlib import Path


def summarize(text):
    samples = defaultdict(list)
    loads = []
    tokens = []
    history_entries = []
    scenario = "default"
    phase = None
    for line in text.splitlines():
        if "load averages:" in line or line.startswith(("eligible_loads=", "eligibility_load=")):
            loads.append(line.strip())
        token = re.fullmatch(r"input_tokens=(\d+) cached_tokens=(\d+)", line.strip())
        if token:
            tokens.append({"input": int(token[1]), "cached": int(token[2])})
        if line.startswith("history_entries_before="):
            history_entries.append(int(line.split("=", 1)[1]))
        if line.startswith("mode="):
            fields = dict(re.findall(r"(\w+)=(\S+)", line))
            scenario = f'{fields["mode"]}-prompt{fields["prompt_chars"]}'
            if fields.get("variant") == "alternating":
                scenario += "-alternating"
        if line.startswith("pipeline_"):
            phase = "first" if "pipeline_first_" in line else "warm"
        stage = re.fullmatch(r"stage=(\w+) seconds=(\S+)", line.strip())
        if stage and phase is None:
            raise ValueError("Stage before pipeline measurement")
        measurements = [(f"stage.{stage[1]}.{phase}", stage[2])] if stage else re.findall(r"(\w+_seconds)=([^\s]+)", line)
        for key, value in measurements:
            value = float(value)
            if not math.isfinite(value) or value < 0:
                raise ValueError(f"Invalid {key}: {value}")
            samples[f"{scenario}/{key}"].append(value)
    if not samples:
        raise ValueError("No completed measurements")
    return {
        "loads": loads,
        "tokens": tokens,
        "history_entries_before": history_entries,
        "metrics": {
            key: {"n": len(values), "median": statistics.median(values), "min": min(values),
                  "max": max(values), "spread": max(values) - min(values), "samples": values}
            for key, values in sorted(samples.items())
        },
    }


def self_test():
    parsed = summarize("pipeline_first_seconds=2\nstage=engine seconds=1\npipeline_warm_seconds=1\nstage=engine seconds=0.5")
    assert parsed["metrics"]["default/stage.engine.first"]["samples"] == [1]
    assert parsed["metrics"]["default/stage.engine.warm"]["samples"] == [0.5]
    for invalid in ["load_seconds=nan", "load_seconds=-1", "no measurement"]:
        try:
            summarize(invalid)
        except ValueError:
            pass
        else:
            raise AssertionError(invalid)
    print("Latency summary checks passed")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("logs", nargs="*", type=Path)
    parser.add_argument("--self-test", action="store_true")
    args = parser.parse_args()
    if args.self_test:
        self_test()
    elif not args.logs:
        parser.error("Provide at least one probe log")
    else:
        print(json.dumps({str(path): summarize(path.read_text()) for path in args.logs}, indent=2))


if __name__ == "__main__":
    main()
