#!/usr/bin/env python3
"""Summarize synthetic long-dictation and fixed regression series, no models."""
import argparse
from collections import Counter, defaultdict
import hashlib
import json
from pathlib import Path
import re
import statistics
import run


def sentences(text):
    return [s for s in re.split(r'[.!?](?:\s+|$)', text) if run.tokens(s)]


def missing(item, text):
    anchors = item.get('anchors', [])
    if not anchors:
        closed = set('the a an is are was were be has have and or of for on in to at by with from our their my de het een is zijn was waren heb heeft hebben en of op van voor naar met onze hun mijn'.split())
        anchors = [list(set(run.tokens(s)) - closed) for s in sentences(item['text'])]
    if item.get('form') == 'cues':
        anchors = anchors[:-1]  # An explicit correction may replace its immediately preceding sentence.
    output = set(run.tokens(text))
    return {index for index,a in enumerate(anchors) if len(set(a) & output) / max(1, len(set(a))) < .25}


def coverage(item, text):
    return len(missing(item, text))


def classify(record):
    item = record['item']
    source = sentences(record['rules'])
    raw = record['uncheckedOutput']
    normalized = ' ' + ' '.join(run.tokens(record['output'])) + ' '
    untouched = [(' ' + ' '.join(run.tokens(s)) + ' ') in normalized for s in source]
    only_last = len(untouched)>1 and all(untouched[:-1]) and not untouched[-1]
    earlier = sum(untouched[:-1])
    if item.get('form') == 'runon':
        # There are authored logical units but no punctuation boundaries to
        # align them automatically. An edited first clause disproves last-only.
        first_changed = run.tokens(record['rules'])[:4] != run.tokens(record['output'])[:4]
        only_last = False if first_changed or record['rules']==record['output'] else None
        earlier = None
    requests = [' ' + ' '.join(run.tokens(s['text'])) + ' ' for s in item.get('literalRequests', [])]
    calls = record['calls']
    model_lost = set()
    for call in calls:
        if call.get('raw') is not None:
            model_lost |= missing(item, call['raw']) - missing(item, call['input'])
    return dict(ruleDropped=coverage(item, record['rules']), modelDropped=len(model_lost),
                deliveredDropped=coverage(item, record['output']),
                earlierUntouched=earlier, onlyLastCleaned=only_last,
                literalRequestsMissing=sum(request not in normalized for request in requests),
                pineappleAnswer=bool(requests) and bool(re.search(r'(?:^|[.!?]\s+)pineapple[.!?](?:\s|$)', record['output'], re.I)),
                capReached=any(c.get('outputTokens', -1) >= c.get('maximumResponseTokens', 10**9) for c in calls
                               if c.get('maximumResponseTokens') is not None),
                frameworkErrors=sum(bool(c.get('error')) and c.get('error') != 'contextBudget' for c in calls),
                budgetFallbacks=sum(c.get('error') == 'contextBudget' for c in calls))


def summarize(records):
    groups = defaultdict(list)
    for r in records:
        item = r['item']
        groups[(r['build'], r['variant'], item.get('form', 'fixture'), item.get('sentences', 0))].append(r)
    rows=[]
    for key, rs in sorted(groups.items()):
        flags = [classify(r) for r in rs]
        row = dict(zip(('build','variant','form','sentences'), key))
        row.update(n=len(rs), words=[min(r['rawInputWords'] for r in rs),max(r['rawInputWords'] for r in rs)],
                   latency=run.stats([r['seconds'] for r in rs]), calls=run.stats([len(r['calls']) for r in rs]),
                   polisherLatency=run.stats([sum(c['seconds'] for c in r['calls']) for r in rs]),
                   outsidePolisherLatency=run.stats([r['seconds']-sum(c['seconds'] for c in r['calls']) for r in rs]),
                   rejections=dict(Counter(reason for r in rs for reason in (r.get('safetyRejection') or '').split(',') if reason)))
        for name in ('ruleDropped','modelDropped','deliveredDropped','onlyLastCleaned','literalRequestsMissing','pineappleAnswer','capReached','frameworkErrors','budgetFallbacks'):
            row[name]=sum(bool(f[name]) for f in flags)
        row['earlierUntouched']=sum(f['earlierUntouched'] for f in flags if f['earlierUntouched'] is not None)
        row['earlierUntouchedEvaluable']=sum(f['earlierUntouched'] is not None for f in flags)
        row['onlyLastEvaluable']=sum(f['onlyLastCleaned'] is not None for f in flags)
        if 'quality' in rs[0]:
            for name in ('fillersRemoved','correctionResolved','grammarCorrect','meaningPreserved'):
                eligible=[r['quality'][name] for r in rs if r['quality'][name] is not None]
                row[name]=dict(passed=sum(eligible),n=len(eligible))
            row['rulesWER']=statistics.mean(r['rulesWER'] for r in rs)
            row['outputWER']=statistics.mean(r['outputWER'] for r in rs)
        rows.append(row)
    return rows


def main():
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument('reports',nargs='+',type=Path)
    p.add_argument('--output',type=Path)
    args=p.parse_args()
    result=[]
    for path in args.reports:
        report=json.loads(path.read_text())
        summary=dict(file=path.name,sha256=hashlib.sha256(path.read_bytes()).hexdigest(),
                     analysisSHA256=hashlib.sha256(Path(__file__).read_bytes()).hexdigest(),
                     executables={k:dict(binary=Path(v['path']).name,sha256=v['sha256']) for k,v in report['executables'].items()},
                     sourceSHA256=report['sourceSHA256'], environment=report['environment'],rows=summarize(report['records']),
                     classifications=[dict(id=r['id'],build=r['build'],variant=r['variant'],repeat=r['repeat'],
                                           seconds=r['seconds'],inputWords=r['inputWords'],outputWords=r['outputWords'],
                                           polisherSeconds=sum(c['seconds'] for c in r['calls']),
                                           outsidePolisherSeconds=r['seconds']-sum(c['seconds'] for c in r['calls']),
                                           callCount=len(r['calls']),rejection=r.get('safetyRejection'),**classify(r))
                                      for r in report['records']])
        result.append(summary)
        print(path.name)
        for row in summary['rows']:
            print(row['build'], row['variant'], row['form'],row['sentences'], 'n',row['n'],
                  'ms',round(1000*row['latency']['median'],1),'drop rule/model/delivered',
                  row['ruleDropped'],row['modelDropped'],row['deliveredDropped'],
                  'onlyLast',row['onlyLastCleaned'],'errors',row['frameworkErrors'],'reject',row['rejections'])
    if args.output:
        args.output.write_text(json.dumps(result,indent=2)+'\n')


if __name__=='__main__':
    main()
