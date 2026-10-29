#!/usr/bin/env python3
"""Summarize ModelWatch traces without dropping empty/error results.

Usage: analyze-auto.py REPORT.json [REPORT.json ...]
Times describe the measured feeder, not physical microphone or AX latency.
"""

import json
import statistics
import sys
from pathlib import Path


def summarize(path):
    records = json.loads(Path(path).read_text())
    ids = [row["id"] for row in records]
    if len(ids) != len(set(ids)):
        raise ValueError(f"duplicate item IDs in {path}")
    errors = [row for row in records if row.get("error")]
    if errors:
        raise ValueError(f"{len(errors)} recognition errors in {path}")
    languages = sorted({row["language"] for row in records})
    means = {
        language: 100 * statistics.mean(row["wer"] for row in records if row["language"] == language)
        for language in languages
    }
    traces = [row["streaming"] for row in records]
    times = sorted(trace["finishSeconds"] for trace in traces)
    has_experiment = any(row.get("experiment") is not None for row in records)
    locked = [row for row in records if (row.get("experiment") or {}).get("detectedPrompt")]
    first_partials = [next((event["audioSeconds"] for event in trace["events"]
                            if event["text"] and not event["final"]), None) for trace in traces]
    first_partials = [time for time in first_partials if time is not None]
    realtime = [trace["realTimeReleaseSeconds"] for trace in traces if trace.get("realTimeReleaseSeconds") is not None]
    realtime_gaps, realtime_first = [], []
    for row, trace in zip(records, traces):
        if trace.get("realTimeReleaseSeconds") is None:
            continue
        partials = [event["elapsedSeconds"] for event in trace["events"]
                    if event["text"] and not event["final"] and event["elapsedSeconds"] < row["audioSeconds"]]
        if partials:
            realtime_first.append(partials[0])
            realtime_gaps.extend(b - a for a, b in zip(partials, partials[1:]))
    realtime_gaps.sort()
    lock_times = [row["experiment"]["lockAudioSeconds"] for row in locked]
    replay_times = [row["experiment"]["replaySeconds"] for row in locked]
    result = {
        "report": Path(path).name,
        "items": len(records),
        "werPercent": means,
        "meanWerPercent": 100 * statistics.mean(row["wer"] for row in records),
        "empty": [row["id"] for row in records if not row["transcript"].strip()],
        "medianFirstPartialAudioSeconds": statistics.median(first_partials) if first_partials else None,
        "partialCallbacks": sum(trace["callbacks"] for trace in traces),
        "rewrittenClips": sum(trace["rewrites"] > 0 for trace in traces),
        "liveRewrittenClips": sum(trace["liveRewrites"] > 0 for trace in traces),
        "liveRewriteUpdates": sum(trace["liveRewrites"] for trace in traces),
        "finalChangedClips": sum(trace["finalRemovedCharacters"] > 0 for trace in traces),
        "liveRemovedCharacters": sum(trace["removedCharacters"] - trace["finalRemovedCharacters"] for trace in traces),
        "rewriteUpdates": sum(trace["rewrites"] for trace in traces),
        "removedCharacters": sum(trace["removedCharacters"] for trace in traces),
        "maxRemovedCharacters": max(trace["maximumRemovedCharacters"] for trace in traces),
        "medianFinishSeconds": statistics.median(times),
        "medianRealTimeFirstPartialSeconds": statistics.median(realtime_first) if realtime_first else None,
        "p90RealTimePartialGapSeconds": realtime_gaps[len(realtime_gaps) * 9 // 10] if realtime_gaps else None,
        "medianRealTimeReleaseSeconds": statistics.median(realtime) if realtime else None,
        "medianEstimatedReleaseSeconds": statistics.median(trace["estimatedReleaseSeconds"] for trace in traces),
        "p90FinishSeconds": times[len(times) * 9 // 10],
        "locks": len(locked) if has_experiment else None,
        "wrongLocks": [row["id"] for row in locked if row["experiment"]["detectedPrompt"] != row["language"]],
        "handedOff": sum(row["experiment"]["handedOff"] for row in locked) if has_experiment else None,
        "medianLockAudioSeconds": statistics.median(lock_times) if lock_times else None,
        "medianReplaySeconds": statistics.median(replay_times) if replay_times else None,
        "maxReplaySeconds": max(replay_times) if replay_times else None,
    }
    return result


def screen_thresholds(auto_path, explicit_path):
    """Paired-output screening only. Wrong prompts cannot be scored from an
    explicit-reference run and invalidate that row, rather than getting an
    oracle correction. Selected candidates still need causal replay runs.
    """
    auto = json.loads(Path(auto_path).read_text())
    explicit = {row["id"]: row for row in json.loads(Path(explicit_path).read_text())}
    if {row["id"] for row in auto} != explicit.keys():
        raise ValueError("paired reports must cover exactly the same IDs")
    output = []
    for words in (3, 5, 8, 12):
        for confidence in (0.8, 0.9, 0.95, 0.99):
            for deadline in (4, 6, 1000):
                locks, wrong, rows, times = 0, [], [], []
                for row in auto:
                    event = next((event for event in row["streaming"]["events"]
                                  if not event["final"] and event["audioSeconds"] <= deadline
                                  and (event.get("confidence") or 0) >= confidence
                                  and len([word for word in event["text"].split() if any(c.isalpha() for c in word)]) >= words
                                  and event.get("language") in ("en", "nl", "de", "fr", "es")), None)
                    if event:
                        locks += 1
                        times.append(event["audioSeconds"])
                        if event["language"] != row["language"]:
                            wrong.append(row["id"])
                        rows.append(explicit[row["id"]])
                    else:
                        rows.append(row)
                output.append({
                    "minimumWords": words, "minimumConfidence": confidence, "deadlineSeconds": deadline,
                    "locks": locks, "wrongLocks": wrong,
                    "medianLockSeconds": statistics.median(times) if times else None,
                    "screenedMeanWerPercent": None if wrong else 100 * statistics.mean(row["wer"] for row in rows),
                    "werPercent": None if wrong else {
                        language: 100 * statistics.mean(row["wer"] for row in rows if row["language"] == language)
                        for language in ("en", "nl", "de", "fr", "es")
                    },
                })
    return output


if __name__ == "__main__":
    if sys.argv[1] == "--screen":
        print(json.dumps(screen_thresholds(*sys.argv[2:]), indent=2))
    else:
        print(json.dumps([summarize(path) for path in sys.argv[1:]], indent=2))
