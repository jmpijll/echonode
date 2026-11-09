#!/usr/bin/env python3
"""Summarize stage timings and lexical accuracy from the file-fed app replay."""
import argparse
import json
from pathlib import Path
import statistics

STAGES = ('vad', 'engine', 'cleanup', 'polish', 'insertion')


def tokens(text):
    return ''.join(c if c.isalnum() else ' ' for c in text.lower()).split()


def wer(reference, hypothesis):
    reference, hypothesis = tokens(reference), tokens(hypothesis)
    previous = list(range(len(hypothesis) + 1))
    for i, expected in enumerate(reference, 1):
        current = [i]
        for j, actual in enumerate(hypothesis, 1):
            current.append(min(current[-1] + 1, previous[j] + 1, previous[j - 1] + (expected != actual)))
        previous = current
    return previous[-1] / max(1, len(reference))


def records(path):
    rows = []
    row = None
    for line in path.read_text().splitlines():
        if line.startswith('pipeline_started_at='):
            if row is not None:
                rows.append(row)
            row = dict(phase=line.split('phase=')[1], stages={})
        elif row is not None:
            if line.startswith('pipeline_') and '_seconds=' in line:
                row['seconds'] = float(line.split('=', 1)[1])
            elif line.startswith('stage='):
                name, seconds = line.removeprefix('stage=').split(' seconds=')
                row['stages'][name] = row['stages'].get(name, 0) + float(seconds)
            elif line.startswith(('raw_transcript=', 'delivered_transcript=', 'polish_requests=', 'background_polish_requests=')):
                key, value = line.split('=', 1)
                row[key] = int(value) if key.endswith('requests') else value
    if row is not None:
        rows.append(row)
    for row in rows:
        assert 'seconds' in row and all(stage in row['stages'] for stage in STAGES), (path, row)
    return rows


def main(args):
    summary = []
    for clip in json.loads(args.manifest.read_text()):
        path = args.results / f'{clip["id"]}.log'
        if not path.exists():
            continue
        rows = records(path)
        for phase in ('first', 'warm', 'idle'):
            group = [r for r in rows if r['phase'] == phase]
            if not group:
                continue
            pressure = [json.loads(line) for line in path.with_name(path.stem + '-pressure.jsonl').read_text().splitlines()]
            summary.append(dict(clip=clip['id'], phase=phase, n=len(group),
                                seconds=statistics.median(r['seconds'] for r in group),
                                stages={s: statistics.median(r['stages'][s] for r in group) for s in STAGES},
                                requests=[r['polish_requests'] for r in group],
                                backgroundRequests=[r.get('background_polish_requests', 0) for r in group],
                                rawWER=[wer(clip['reference'], r['raw_transcript']) for r in group],
                                deliveredWER=[wer(clip['reference'], r['delivered_transcript']) for r in group],
                                pressureLevels=sorted(set(p['level'] for p in pressure))))
    print(json.dumps(summary, indent=2))


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('results', type=Path)
    parser.add_argument('manifest', type=Path)
    main(parser.parse_args())
