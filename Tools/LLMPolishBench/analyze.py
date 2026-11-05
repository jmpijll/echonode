#!/usr/bin/env python3
"""Aggregate completed series without allowing partial/probe rows into quality."""
import argparse
from collections import Counter
import json
from pathlib import Path
import statistics
import bench


def aggregate(paths):
    reports = [json.loads(p.read_text()) for p in paths]
    completed = [p for p in reports if p['complete'] and p['scope']['limit'] is None]
    records = [r for p in completed for r in p['records'] if not r['request']['warmup']]
    for record in records:
        if record['item']['source'] == 'long':
            record['rulesDroppedUnits'] = bench.dropped_units(record['item'], record['rules'])
    rows = bench.summarize(records)
    # Each paired Apple control stays attached to its candidate in per-series
    # summaries. Do not compare an unpaired pooled Apple median as a speedup.
    for row in rows:
        group = [r for r in records if r['request']['backend'] == row['backend']
                 and r['request']['tone'] == row['tone']]
        row['languages'] = []
        for language in ('en', 'nl', 'de', 'fr', 'es'):
            short = [r for r in group if r['item']['language'] == language and r['item']['source'] == 'fixture']
            rates = {}
            for field in ('correctionResolved', 'grammarCorrect'):
                cases = [r['quality'][field] for r in short if r['quality'].get(field) is not None]
                rates[field] = dict(passed=sum(cases), n=len(cases))
            row['languages'].append(dict(language=language, n=len(short),
                                         rulesWER=statistics.mean(r['rulesWER'] for r in short) if short else None,
                                         scores=rates))
        row['longSizes'] = []
        for language in ('en', 'nl'):
            for count in (5, 10, 20):
                long = [r for r in group if r['item']['language'] == language
                        and r['item'].get('sentenceCount') == count]
                row['longSizes'].append(dict(language=language, sentences=count, n=len(long),
                                            seconds=bench.stats([r['seconds'] for r in long]),
                                            firstText=bench.stats([r.get('firstTextSeconds') for r in long]),
                                            droppedFlags=sum(len(r['droppedUnits']) for r in long),
                                            rawDroppedFlags=sum(len(r['rawDroppedUnits']) for r in long),
                                            rulesDroppedFlags=sum(len(r['rulesDroppedUnits']) for r in long),
                                            introducedDroppedFlags=sum(len({u['id'] for u in r['droppedUnits']} - {u['id'] for u in r['rulesDroppedUnits']}) for r in long)))
        row['rejectionReasons'] = dict(Counter(r.get('safetyRejection') for r in group if r.get('safetyRejection')))
        row['lengthStops'] = None if row['backend'] == 'apple' else sum('length' in r.get('stopReason', '').lower() for r in group)
        row['emptyResponses'] = sum(not r['raw'].strip() for r in group)
        row['werStats'] = bench.stats([r['rulesWER'] for r in group if r['item']['source']=='fixture'])
    loads = {}
    for candidate in dict.fromkeys(p['candidate'] for p in reports):
        series = [p for p in reports if p['candidate'] == candidate]
        loads[candidate] = dict(loadSeconds=None if candidate == 'apple' else bench.stats([p.get('load', {}).get('loadSeconds') for p in series]),
                                firstCalls=bench.stats([r['seconds'] for p in series for r in p['records']
                                                        if r['request']['warmup'] and r['request']['backend'] == candidate]),
                                rssPeaks=bench.stats([max([p['sampledPeakRSSBytes'],p.get('load',{}).get('peakRSSBytes',0)]+[r['peakRSSBytes'] for r in p['records']]) for p in series]),
                                footprintPeaks=bench.stats([p.get('sampledPeakFootprintBytes') for p in series if p.get('sampledPeakFootprintBytes')]),
                                mlxPeaks=bench.stats([max((r['mlxPeakBytes'] for r in p['records']),default=0) for p in series if p['records']]),
                                completed=sum(p['complete'] for p in series),
                                aborts=[p.get('abortReason') for p in series if not p['complete']])
    return dict(inputs=[dict(path=str(p), sha256=bench.sha(p)) for p in paths], summary=rows, loads=loads,
                pairedSeries=[dict(candidate=p['candidate'], scope=p['scope'], summary=p['summary'],
                                   load=p.get('load'), sampledPeakRSSBytes=p['sampledPeakRSSBytes'],
                                   sampledPeakFootprintBytes=p.get('sampledPeakFootprintBytes'),
                                   pressurePolicy=p.get('pressurePolicy'),
                                   pressureCounts=dict(Counter(t['pressure'] for t in p['trace'])),
                                   complete=p['complete'], abortReason=p.get('abortReason'),
                                   traceStart=p['trace'][0], traceEnd=p['trace'][-1]) for p in reports])


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('reports', nargs='+', type=Path)
    parser.add_argument('--output', type=Path)
    parser.add_argument('--review', choices=['literal', 'grammar', 'long', 'rejected'])
    args = parser.parse_args()
    if args.review:
        for path in args.reports:
            report = json.loads(path.read_text())
            if not report['complete'] or report['scope']['limit'] is not None:
                continue
            for r in report['records']:
                if r['request']['warmup']:
                    continue
                category = r['item']['category']
                include = ((args.review == 'literal' and category in ('question', 'command'))
                           or (args.review == 'grammar' and category == 'grammar')
                           or (args.review == 'long' and category == 'long')
                           or (args.review == 'rejected' and r.get('safetyRejection')))
                if include:
                    print(json.dumps(dict(series=path.name, backend=r['request']['backend'], tone=r['request']['tone'],
                                          id=r['item']['id'], rules=r['rules'], raw=r['raw'],
                                          output=r['output'], reject=r.get('safetyRejection'), error=r.get('error'),
                                          dropped=r['droppedUnits'], rawDropped=r['rawDroppedUnits']), ensure_ascii=False))
    else:
        result = json.dumps(aggregate(args.reports), indent=2, ensure_ascii=False) + '\n'
        if args.output:
            args.output.write_text(result)
        else:
            print(result)


if __name__ == '__main__':
    main()
