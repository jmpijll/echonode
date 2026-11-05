#!/usr/bin/env python3
"""Reservation-aware, pressure-checked series through the real app polisher."""
import argparse
from contextlib import contextmanager
from datetime import datetime, timezone
import hashlib
import json
import os
from pathlib import Path
import subprocess
import time
import run

ROOT = Path(__file__).resolve().parent
LOCK = Path('/tmp/echonode-heavy-bench.lock')
NEXT = Path('/tmp/echonode-heavy-bench.next')


def environment():
    pressure = int(subprocess.check_output(['sysctl', '-n', 'kern.memorystatus_vm_pressure_level'], text=True))
    return dict(time=datetime.now(timezone.utc).isoformat(), load=os.getloadavg(), pressure=pressure)


@contextmanager
def locked():
    while True:
        if NEXT.exists() and NEXT.read_text().strip() != 'polish':
            print('Waiting for reserved peer series', flush=True)
            time.sleep(30)
            continue
        try:
            LOCK.mkdir()
        except FileExistsError:
            # Reserve our next turn only after the peer has acquired its series.
            owner = LOCK/'owner'
            if owner.exists() and owner.read_text().strip() != 'polish' and not NEXT.exists():
                try:
                    with NEXT.open('x') as reservation:
                        reservation.write('polish\n')
                except FileExistsError:
                    pass
            print('Waiting for benchmark lock', flush=True)
            time.sleep(30)
            continue
        if NEXT.exists() and NEXT.read_text().strip() != 'polish':
            LOCK.rmdir()
            continue
        break
    (LOCK/'owner').write_text('polish\n')
    if NEXT.exists() and NEXT.read_text().strip() == 'polish':
        NEXT.unlink()
    try:
        yield
    finally:
        (LOCK/'owner').unlink()
        LOCK.rmdir()


def eligible(trace):
    while True:
        state = environment()
        trace.append(state)
        if state['load'][0] < 3 and state['pressure'] != 4:
            return
        print(f'Waiting for noncritical pressure and load <3: {state}', flush=True)
        time.sleep(30)


def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument('--executable', type=Path, required=True)
    p.add_argument('--control', type=Path)
    p.add_argument('--release', type=Path)
    p.add_argument('--variants', nargs='+', default=['keep-guarded','casual-guarded','formal-guarded'])
    p.add_argument('--cohort', choices=['sentences','runon','long','instructions','owner','cues','fixtures','context'], required=True)
    p.add_argument('--output', type=Path, required=True)
    p.add_argument('--repeats', type=int, default=1)
    p.add_argument('--ids', nargs='+')
    args = p.parse_args()
    if args.cohort == 'fixtures':
        items = run.corpus(None, None, -1, ROOT/'grammar-fixtures.json')
    elif args.cohort == 'instructions':
        items=json.loads((ROOT/'instruction-fixtures.json').read_text())['fixtures']
    elif args.cohort == 'context':
        base = json.loads((ROOT/'long-fixtures.json').read_text())
        items = []
        for lang in ('en','nl'):
            item = next(i for i in base if i['language']==lang and i['sentences']==20 and i['form']=='sentences')
            for copies in (3,6,10):
                marker=f'ZEBRA{copies}'
                tail=f'The final parcel identifier is {marker}.' if lang=='en' else f'Het laatste pakketnummer is {marker}.'
                text=(' '+item['text'])*copies+' '+tail
                items.append(dict(item, id=f'context-{lang}-{copies}', text=text, reference=text,
                                  sentences=20*copies+1, anchors=item['anchors']+[[marker.lower()]]))
    else:
        forms=('sentences','runon') if args.cohort=='long' else (args.cohort,)
        items = [x for x in json.loads((ROOT/'long-fixtures.json').read_text()) if x['form'] in forms]
    if args.ids:
        items = [i for i in items if i['id'] in args.ids]
        if len(items) != len(set(args.ids)):
            raise ValueError('Unknown or duplicate fixture ids')
    paths = {'candidate':args.executable.resolve()}
    if args.control:
        paths['control']=args.control.resolve()
    if args.release:
        paths['release']=args.release.resolve()
    report = dict(cohort=args.cohort, sourceRevision=subprocess.check_output(['git','rev-parse','HEAD'],text=True).strip(),
                  executables={k:dict(path=str(v),sha256=hashlib.sha256(v.read_bytes()).hexdigest()) for k,v in paths.items()},
                  sourceSHA256={str(p.relative_to(ROOT.parent.parent)):hashlib.sha256(p.read_bytes()).hexdigest()
                                for p in [*ROOT.glob('*.swift'),*ROOT.parent.parent.glob('EchoNode/Core/Enhancement/*.swift'),Path(__file__),ROOT/'run.py',ROOT/'long_analyze.py',ROOT/'build.sh',ROOT/'long-fixtures.json',ROOT/'instruction-fixtures.json',ROOT/'fixtures.json',ROOT/'grammar-fixtures.json']},
                  environment=[],records=[])
    args.output.parent.mkdir(parents=True, exist_ok=True)
    if args.output.exists() or args.output.with_suffix('.jsonl').exists():
        raise ValueError('Refusing to overwrite results')
    def save():
        args.output.write_text(json.dumps(report,ensure_ascii=False,indent=2)+'\n')
    with locked(), args.output.with_suffix('.jsonl').open('x') as journal:
        eligible(report['environment'])
        processes={k:subprocess.Popen([str(v)],stdin=subprocess.PIPE,stdout=subprocess.PIPE,text=True,bufsize=1) for k,v in paths.items()}
        def call(process, item, variant):
            request={k:item[k] for k in ('id','text','language','reference')}
            request.update(intensity='standard',variant=variant,hintMode='detected')
            process.stdin.write(json.dumps(request,ensure_ascii=False)+'\n')
            process.stdin.flush()
            line=process.stdout.readline()
            if not line:
                raise RuntimeError(f'Probe exited {process.poll()}')
            return json.loads(line)
        try:
            for process in processes.values():
                for variant in args.variants:
                    call(process,dict(id='warmup',text='The two reports is ready.',language='en',reference='The two reports are ready.'),variant)
            eligible(report['environment'])
            for repeat in range(args.repeats):
                for index,item in enumerate(items):
                    variants=args.variants[:]
                    variants=variants[index%len(variants):]+variants[:index%len(variants)]
                    for variant in variants:
                        order=list(processes)
                        if (index+repeat)%2:
                            order.reverse()
                        for label in order:
                            if label == 'release' and variant != args.variants[0]:
                                continue
                            record=call(processes[label],item,'baseline' if label == 'release' else variant)
                            record.update(build=label,repeat=repeat,item=item)
                            if args.cohort=='fixtures':
                                record['quality']=run.quality(item,record)
                            report['records'].append(record)
                            journal.write(json.dumps(record,ensure_ascii=False)+'\n');journal.flush()
                            print(f'{label} {item["id"]} {variant}: {record["seconds"]:.2f}s {record.get("safetyRejection", "accepted")} {record.get("error", "")[:100]}',flush=True)
                    report['environment'].append(environment())
                    save()
        finally:
            for process in processes.values():
                process.stdin.close()
                process.wait(timeout=30)
            report['environment'].append(environment())
            save()


if __name__=='__main__':
    main()
