#!/usr/bin/env python3
"""Compare guard policies on identical generations and authored expectations."""
import argparse
from collections import Counter
import hashlib
import json
from pathlib import Path
import subprocess

ROOT=Path(__file__).resolve().parent


def check(executable, requests):
    result=subprocess.run([str(executable),'--check-safety'], input=''.join(json.dumps(r)+'\n' for r in requests),
                          text=True,capture_output=True,check=True)
    rows=[json.loads(line) for line in result.stdout.splitlines()]
    if len(rows)!=len(requests):
        raise ValueError('Incomplete guard replay')
    return rows


def main():
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument('report',type=Path)
    p.add_argument('--before',type=Path,required=True)
    p.add_argument('--after',type=Path,required=True)
    p.add_argument('--output',type=Path,required=True)
    args=p.parse_args()
    report=json.loads(args.report.read_text())
    records=report['records']
    requests=[]
    identities=[]
    for r in records:
        if len(r['calls'])!=1:
            raise ValueError('Use short fixture generations without retries')
        tone={'keep-guarded':'keepMyWords','casual-guarded':'casual','formal-guarded':'formal','baseline':'casual'}[r['variant']]
        requests.append(dict(input=r['rules'],output=r['uncheckedOutput'],tone=tone))
        identities.append(dict(build=r['build'],id=r['id'],variant=r['variant']))
    before=check(args.before, requests);after=check(args.after, requests)
    changes=[dict(identity, before=b, after=a) for identity,b,a in zip(identities,before,after) if b['text']!=a['text']]
    expectations=json.loads((ROOT/'fixtures.json').read_text())+json.loads((ROOT/'grammar-fixtures.json').read_text())
    by_id={r['id']:r for r in records if r['build']=='candidate' and r['variant']=='keep-guarded'}
    authored=[dict(input=by_id[i['id']]['rules'],output=i['expected'],tone=tone)
              for i in expectations for tone in ('keepMyWords','casual','formal')]
    authored_after=check(args.after,authored)
    summary={tone:dict(total=sum(x['tone']==tone for x in authored),
                       changed=sum(x['tone']==tone and x['input']!=x['output'] for x in authored),
                       rejected=[expectations[index//3]['id'] for index,(x,d) in enumerate(zip(authored,authored_after))
                                 if x['tone']==tone and d['rejection']]) for tone in ('keepMyWords','casual','formal')}
    rules_changes=[]
    for i in expectations:
        candidate=by_id[i['id']]['rules']
        control=next(r['rules'] for r in records if r['build']=='control' and r['id']==i['id'])
        if candidate!=control:rules_changes.append(i['id'])
    output=dict(reportSHA256=hashlib.sha256(args.report.read_bytes()).hexdigest(),n=len(requests),guardOutputChanges=changes,
                changedRuleInputs=rules_changes,authored=summary,
                beforeRejections=dict(Counter(r['rejection'] for r in before)),afterRejections=dict(Counter(r['rejection'] for r in after)))
    args.output.write_text(json.dumps(output,ensure_ascii=False,indent=2)+'\n')
    print(json.dumps(output,ensure_ascii=False,indent=2))


if __name__=='__main__':
    main()
