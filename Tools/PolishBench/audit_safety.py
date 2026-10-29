#!/usr/bin/env python3
"""Model-free false-reject audit of authored legitimate edits, plus live rejections."""
import argparse
from collections import Counter
import json
from pathlib import Path
import subprocess

ROOT = Path(__file__).resolve().parent


def check_pairs(pairs):
    requests = ''.join(json.dumps(dict(input=x['input'], output=x['output'], tone=x['tone']))+'\n' for x in pairs)
    result = subprocess.run([str(ROOT/'.build/polish-bench'), '--check-safety'], input=requests,
                            capture_output=True, text=True, check=True)
    decisions = [json.loads(line) for line in result.stdout.splitlines()]
    if len(decisions) != len(pairs):
        raise ValueError('Safety audit lost records')
    return [dict(**pair, decision=decision) for pair, decision in zip(pairs, decisions)]


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('report', type=Path)
    parser.add_argument('--output', required=True, type=Path)
    args = parser.parse_args()
    report = json.loads(args.report.read_text())
    fixtures = json.loads((ROOT/'fixtures.json').read_text()) + json.loads((ROOT/'grammar-fixtures.json').read_text())
    # Authored before these candidates. Compare actual rules with the intended
    # edit, not raw ASR: the guard never sees raw ASR in the application.
    by_id = {x['id']: x for x in report['records'] if x['variant'] == 'baseline'}
    pairs = [dict(id=x['id'], category=x['category'], input=by_id[x['id']]['rules'], output=x['expected'], tone=tone)
             for x in fixtures for tone in ('keepMyWords', 'casual')]
    decisions = check_pairs(pairs)
    live = [dict(id=x['id'], variant=x['variant'], intensity=x['intensity'], source=x['source'], input=x['rules'],
                 output=x['uncheckedOutput'], delivered=x['output'], rejection=x['safetyRejection'])
            for x in report['records'] if x.get('safetyRejection')]
    summary = {tone: dict(total=sum(x['tone'] == tone for x in decisions),
                          changed=sum(x['tone'] == tone and x['input'] != x['output'] for x in decisions),
                          rejected=[x['id'] for x in decisions if x['tone'] == tone and x['decision']['rejection']])
               for tone in ('keepMyWords', 'casual')}
    args.output.write_text(json.dumps(dict(authoredEditSummary=summary, authoredEdits=decisions, liveRejections=live),
                                          indent=2, ensure_ascii=False)+'\n')
    print(json.dumps(summary, indent=2))
    print('Live rejections:', Counter((x['variant'],x['rejection']) for x in live))


if __name__ == '__main__':
    main()
