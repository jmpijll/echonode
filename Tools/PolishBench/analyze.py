#!/usr/bin/env python3
"""Paired candidate effects, language cells and review cases from saved JSON."""
import argparse
import json
from pathlib import Path
import random
import statistics

import run


def interval(values, draws=5000):
    """Paired bootstrap mean delta, fixed seed, percentile 95% interval."""
    if not values:
        return None
    rng = random.Random(1847)
    means = sorted(statistics.mean(rng.choices(values, k=len(values))) for _ in range(draws))
    return [means[int(.025*draws)], means[int(.975*draws)]]


def comparisons(records):
    fixture_categories = {x['id']: x['category'] for x in json.loads((run.ROOT/'fixtures.json').read_text())}
    messy_categories = {'repetition','false-start','correction','punctuation','list'}
    controls = {(r['intensity'], r['repeat'], r['id']): r for r in records if r['variant'] == 'baseline'}
    def lost_cleanup(a, b):
        return any(a['quality'].get(field) is True and b['quality'].get(field) is False
                   for field in ('meaningPreserved','fillersRemoved','correctionResolved','grammarCorrect')) or \
            b['quality']['overlapF1'] + .05 < a['quality']['overlapF1']
    output = []
    for intensity in sorted({r['intensity'] for r in records}):
        for variant in dict.fromkeys(r['variant'] for r in records if r['variant'] != 'baseline'):
            group = [r for r in records if r['intensity'] == intensity and r['variant'] == variant]
            if not group:
                continue
            paired = [(controls[(r['intensity'],r['repeat'],r['id'])],r) for r in group]
            speech = [(a,b) for a,b in paired if b['source'] == 'fleurs']
            fixtures = [(a,b) for a,b in paired if b['source'] == 'fixture']
            skipped = [(a,b) for a,b in fixtures if b['skipped']]
            no_changes = [(a,b) for a,b in fixtures if b.get('modelNoChange')]
            # A lost successful cleanup counts even if the remaining text still
            # has high word overlap and triggers no hard alarm.
            worse_skips = [(a,b) for a,b in skipped if lost_cleanup(a,b)]
            median_baseline = statistics.median(a['seconds'] for a,b in paired)
            median_candidate = statistics.median(b['seconds'] for a,b in paired)
            delta = [b['outputWER']-a['outputWER'] for a,b in speech]
            vs_rules = [b['outputWER']-b['rulesWER'] for a,b in speech]
            output.append(dict(intensity=intensity,variant=variant,n=len(paired),
                               medianReduction=1-median_candidate/median_baseline,
                               medianPairedSavedSeconds=statistics.median(a['seconds']-b['seconds'] for a,b in paired),
                               speechDeltaWER=statistics.mean(delta) if delta else None,
                               speechDeltaWER95=interval(delta),
                               speechVsRulesWER95=interval(vs_rules),
                               fixtureSkipped=len(skipped),fixtureN=len(fixtures),
                               skippedUnresolvedMessyIDs=[b['id'] for a,b in skipped if b['quality']['overlapF1'] < .999
                                   and fixture_categories.get(b['id']) in messy_categories],
                               skippedUnresolvedGrammarIDs=[b['id'] for a,b in skipped if b['quality'].get('grammarCorrect') is False],
                               skippedQualityLossIDs=[b['id'] for a,b in worse_skips],
                               noChangeDecisions=len(no_changes),
                               noChangeQualityLossIDs=[b['id'] for a,b in no_changes if lost_cleanup(a,b)],
                               noChangeUnresolvedGrammarIDs=[b['id'] for a,b in no_changes if b['quality'].get('grammarCorrect') is False],
                               noChangeSurfaceReviewIDs=[b['id'] for a,b in no_changes
                                   if ''.join(b['output'].split()).casefold() != ''.join(b['reference'].split()).casefold()],
                               baselineAlarmCases=sum(bool(a['quality']['hardFailures']) for a,b in fixtures),
                               candidateAlarmCases=sum(bool(b['quality']['hardFailures']) for a,b in fixtures)))
    return output


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('report',type=Path)
    parser.add_argument('--review',action='store_true',help='Print every changed fixture and alarm for human review')
    args = parser.parse_args()
    data = json.loads(args.report.read_text())
    rows = data['records']
    run.table(run.summarize(rows))
    print(json.dumps(comparisons(rows),ensure_ascii=False,indent=2))
    for lang in run.LANGUAGES:
        print(f'\nLanguage {lang}')
        run.table(run.summarize([r for r in rows if r['language'] == lang]))
    if args.review:
        for r in rows:
            if r['source'] != 'fixture':
                continue
            if r['output'] == r['rules'] and not r['quality']['hardFailures'] and \
                    r['quality'].get('grammarCorrect') is not False and not r.get('modelNoChange'):
                continue
            print(json.dumps({k:r.get(k) for k in ('id','language','intensity','variant','text','rules','output','reference','quality','error')},ensure_ascii=False))


if __name__ == '__main__':
    main()
