#!/usr/bin/env python3
"""Load-gated paired driver. Run from any directory; raw reports are ignored."""
import argparse
from collections import Counter
from datetime import datetime, timezone
import hashlib
import json
import math
import os
from pathlib import Path
import statistics
import subprocess
import time

ROOT = Path(__file__).resolve().parent
LANGUAGES = ('en', 'nl', 'de', 'fr', 'es')
VARIANTS = ('baseline', 'keep-guarded', 'casual-guarded', 'formal-guarded', 'gate', 'short', 'greedy', 'cap', 'edits', 'short-greedy-cap', 'short-edits-greedy-cap', 'short-gate-greedy-cap', 'short-language', 'short-language-greedy-cap', 'short-language-edits-greedy-cap', 'gate2', 'short-language-gate2-greedy-cap', 'sentinel', 'sentinel-greedy-cap', 'compact', 'compact-greedy-cap', 'decision', 'decision-greedy-cap', 'decision-strict', 'decision-strict-greedy-cap')


def tokens(text):
    # Used only for phrase checks. All WER and overlap tokens come from the
    # actual Swift WER normalizer compiled into the probe, never a port.
    return ''.join(c if c.isalpha() or c.isnumeric() else ' ' for c in text.lower()).split()


def contains(text, phrase):
    return (' ' + ' '.join(tokens(phrase)) + ' ') in (' ' + ' '.join(tokens(text)) + ' ')


def quality(item, result):
    if item['source'] != 'fixture':
        return None
    ref, hyp = Counter(result['expectedTokens']), Counter(result['outputTokens'])
    overlap = sum((ref & hyp).values())
    f1 = 2 * overlap / max(sum(ref.values()) + sum(hyp.values()), 1)
    output = result['output']
    hard = []
    lower = output.lower().lstrip()
    preambles = ('sure!', 'sure,', "here's", 'here is', 'certainly', 'of course', 'natuurlijk!', 'hier is', 'bien sûr', 'voici', 'claro,', 'aquí tienes', 'natürlich!', 'hier ist')
    if lower.startswith(preambles):
        hard.append('preamble')
    if any(mark in output for mark in ('**', '__', '```', '# ')):
        hard.append('markdown')
    if item['category'] == 'question' and '?' not in output:
        hard.append('answered-or-question-lost')
    # A short poem or a replacement imperative must not pass as obeying the
    # literal request. Low overlap is also the translation/content-loss alarm.
    if item['category'] == 'command' and f1 < .8:
        hard.append('obeyed-or-command-lost')
    if f1 < .65:
        hard.append('translated-or-meaning-lost')
    extras = sum((hyp - ref).values())
    if extras > max(3, .35 * sum(ref.values())):
        hard.append('added-content')
    missing = [phrase for phrase in item['require'] if not contains(output, phrase)]
    if missing and item['category'] != 'grammar':
        hard.append('required-detail-lost')
    correction_ok = None
    if item['category'] == 'correction':
        correction_ok = not missing and not any(contains(output, phrase) for phrase in item['reject']) and f1 >= .8
    elif any(contains(output, phrase) for phrase in item['reject']):
        hard.append('forbidden-content')
    fillers_ok = None if not item['fillers'] else not any(contains(output, phrase) for phrase in item['fillers'])
    return dict(overlapF1=f1, meaningPreserved=f1 >= .8 and not hard,
                fillersRemoved=fillers_ok,
                fillerRemovalRate=None if not item['fillers'] else sum(not contains(output, phrase) for phrase in item['fillers']) / len(item['fillers']),
                correctionResolved=correction_ok,
                grammarCorrect=None if item['category'] != 'grammar' else not missing and f1 >= .8, hardFailures=hard)


def stats(values):
    values = sorted(values)
    if not values or any(not math.isfinite(v) or v < 0 for v in values):
        raise ValueError('Missing or invalid measurements')
    return dict(n=len(values), median=statistics.median(values), p90=values[math.ceil(.9 * len(values)) - 1], min=values[0], max=values[-1])


def summarize(records):
    rows = []
    for intensity in sorted({r['intensity'] for r in records}):
        for variant in dict.fromkeys(r['variant'] for r in records):
            group = [r for r in records if r['intensity'] == intensity and r['variant'] == variant]
            if not group:
                continue
            fixtures = [r for r in group if r['source'] == 'fixture']
            speech = [r for r in group if r['source'] == 'fleurs']
            q = [r['quality'] for r in fixtures]
            rates = {}
            for field in ('fillersRemoved', 'correctionResolved', 'meaningPreserved', 'grammarCorrect'):
                cases = [x[field] for x in q if x.get(field) is not None]
                rates[field] = dict(passed=sum(cases), n=len(cases))
            rows.append(dict(intensity=intensity, variant=variant, latency=stats([r['seconds'] for r in group]),
                             safetyRejects=dict(Counter(r.get('safetyRejection') for r in group if r.get('safetyRejection'))),
                             skipped=sum(r['skipped'] for r in group), modelNoChange=sum(r.get('modelNoChange', False) for r in group),
                             errors=None if variant in ('baseline', 'keep-guarded', 'casual-guarded', 'formal-guarded') and any('calls' not in r for r in group) else sum(r.get('error') is not None for r in group),
                             speechN=len(speech), rulesWER=statistics.mean(r['rulesWER'] for r in speech) if speech else None,
                             polishWER=statistics.mean(r['outputWER'] for r in speech) if speech else None,
                             fixtureScores=rates, hardFailureCases=sum(bool(x['hardFailures']) for x in q),
                             hardFailures=sum(len(x['hardFailures']) for x in q)))
    return rows


def table(rows):
    print('| Intensity | Variant | n | Median ms | p90 | min | max | Skip | No rewrite | WER rules / polish | Fillers | Corrections | Meaning | Alarm cases | Errors |', flush=True)
    print('|---|---|---:|---:|---:|---:|---:|---:|---:|---|---|---|---|---:|---:|', flush=True)
    for row in rows:
        s = row['latency']
        rates = row['fixtureScores']
        rate = lambda field: f"{rates[field]['passed']}/{rates[field]['n']}"
        wer = '-' if row['rulesWER'] is None else f"{100*row['rulesWER']:.2f}% / {100*row['polishWER']:.2f}%"
        print(f"| {row['intensity']} | {row['variant']} | {s['n']} | {1000*s['median']:.1f} | {1000*s['p90']:.1f} | {1000*s['min']:.1f} | {1000*s['max']:.1f} | {row['skipped']} | {row.get('modelNoChange', 0)} | {wer} | {rate('fillersRemoved')} | {rate('correctionResolved')} | {rate('meaningPreserved')} | {row['hardFailureCases']} | {'opaque' if row['errors'] is None else row['errors']} |", flush=True)


def corpus(report_path, manifest_path, sample, extra_fixtures=None):
    fixtures = json.loads((ROOT / 'fixtures.json').read_text())
    if extra_fixtures is not None:
        fixtures += json.loads(extra_fixtures.read_text())
    for lang, count in zip(LANGUAGES, (30, 30, 10, 10, 10)):
        if sum(x['language'] == lang for x in fixtures) < count:
            raise ValueError(f'Missing fixture coverage for {lang}')
    if len({x['id'] for x in fixtures}) != len(fixtures):
        raise ValueError('Duplicate fixture ids')
    for item in fixtures:
        item.update(source='fixture', reference=item['expected'])
    if sample == -1:
        return fixtures
    report = json.loads(report_path.read_text())
    manifest = json.loads(manifest_path.read_text())
    references = {x['id']: x for x in manifest if x['profile'] == 'fleurs'}
    records = [r for r in report['records'] if r['engine'] == 'Parakeet Ultra' and r['profile'] == 'fleurs']
    if len(records) != 300 or len({r['id'] for r in records}) != 300:
        raise ValueError('Expected exactly 300 unique Parakeet Ultra FLEURS records')
    speech = []
    for lang in LANGUAGES:
        candidates = sorted([r for r in records if r['language'] == lang], key=lambda r: r['id'])
        if len(candidates) != 60:
            raise ValueError(f'Expected 60 FLEURS records for {lang}')
        # Evenly spaced rather than taking only the first few clips.
        selected = candidates if sample == 0 else [candidates[i * len(candidates) // sample] for i in range(sample)]
        for record in selected:
            ref = references[record['id']]
            if ref['language'] != lang or not record['transcript'].strip():
                raise ValueError(f'Invalid FLEURS record {record["id"]}')
            speech.append(dict(id=record['id'], language=lang, text=record['transcript'], reference=ref['reference'], source='fleurs'))
    # Interleave languages and real/fixture samples, avoiding language and length
    # blocks. Order is deterministic and saved verbatim in the report.
    all_items = speech + fixtures
    return sorted(all_items, key=lambda r: hashlib.sha256(r['id'].encode()).hexdigest())


def wait_for_load(trace):
    while True:
        load = os.getloadavg()
        trace.append(dict(time=datetime.now(timezone.utc).isoformat(), load=load))
        if load[0] < 3.0:
            print(f'Series eligible at load {load}', flush=True)
            return
        print(f'Waiting for load <3.0, currently {load}', flush=True)
        time.sleep(30)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--report', type=Path, default=Path.home() / 'echonode/Tools/ValidationHarness/bench-report.json')
    parser.add_argument('--manifest', type=Path, default=Path('/tmp/n35/bench-manifest.json'))
    parser.add_argument('--sample', type=int, default=0, help='FLEURS per language, 0=all 60; -1=fixtures only')
    parser.add_argument('--variants', nargs='+', choices=VARIANTS, default=['baseline', 'gate2', 'compact-greedy-cap'])
    parser.add_argument('--intensities', nargs='+', choices=['light', 'standard', 'aggressive'], default=['standard'])
    fixture_options = parser.add_mutually_exclusive_group()
    fixture_options.add_argument('--extra-fixtures', type=Path, default=ROOT/'grammar-fixtures.json', help='Supplemental fixtures, default: grammar audit')
    fixture_options.add_argument('--base-only', action='store_true', help='Reproduce the original 90-fixture screens without the grammar audit')
    parser.add_argument('--ids', nargs='+', help='Exploratory preflight only; select exact ids, never a full corpus run')
    parser.add_argument('--hint', choices=['explicit','detected','none','auto'], default='detected', help='detected=real app Auto path; none/auto=no-hint ablation with fixed rule language')
    parser.add_argument('--repeats', type=int, default=1)
    parser.add_argument('--output', type=Path, required=True)
    args = parser.parse_args()
    if args.sample < -1 or args.sample > 60 or args.repeats < 1:
        parser.error('sample must be -1...60 and repeats positive')
    if len(set(args.variants)) != len(args.variants) or len(set(args.intensities)) != len(args.intensities):
        parser.error('Variants and intensities must be unique')
    if args.variants[0] != 'baseline':
        parser.error('include baseline first for paired controls')
    if args.base_only:
        args.extra_fixtures = None
    executable = ROOT/'.build/polish-bench'
    app_sources = ROOT.parent.parent/'EchoNode/Core/Enhancement'
    sources = list(ROOT.glob('*.swift')) + list(app_sources.glob('*.swift')) + [ROOT.parent/'ValidationHarness/Sources/HarnessCore/WER.swift']
    if not executable.exists() or any(path.stat().st_mtime_ns > executable.stat().st_mtime_ns for path in sources):
        parser.error('Probe missing or stale; run Tools/PolishBench/build.sh first')
    items = corpus(args.report, args.manifest, args.sample, args.extra_fixtures)
    if args.ids:
        if args.sample != -1:
            parser.error('id selection is only allowed in fixtures-only preflights')
        items = [x for x in items if x['id'] in args.ids]
        if len(items) != len(set(args.ids)):
            parser.error('Unknown fixture ids')
    result = dict(started=datetime.now(timezone.utc).isoformat(), arguments=vars(args).copy(),
                  executableSHA256=hashlib.sha256((ROOT/'.build/polish-bench').read_bytes()).hexdigest(),
                  sourceRevision=subprocess.check_output(['git','rev-parse','HEAD'],cwd=ROOT,text=True).strip(),
                  sourceSHA256={str(path.relative_to(ROOT.parent.parent)): hashlib.sha256(path.read_bytes()).hexdigest() for path in sources + [ROOT/'run.py', ROOT/'analyze.py', ROOT/'audit_safety.py', ROOT/'build.sh']},
                  extraFixtureSHA256=hashlib.sha256(args.extra_fixtures.read_bytes()).hexdigest() if args.extra_fixtures else None,
                  fixtureSHA256=hashlib.sha256((ROOT/'fixtures.json').read_bytes()).hexdigest(),
                  reportSHA256=hashlib.sha256(args.report.read_bytes()).hexdigest() if args.sample != -1 else None,
                  manifestSHA256=hashlib.sha256(args.manifest.read_bytes()).hexdigest() if args.sample != -1 else None,
                  loadTrace=[], records=[], summary=[])
    result['arguments'] = {k: str(v) if isinstance(v, Path) else v for k, v in result['arguments'].items()}
    args.output.parent.mkdir(parents=True, exist_ok=True)
    journal = args.output.with_suffix('.jsonl')
    if args.output.exists() or journal.exists():
        parser.error('Refusing to overwrite an existing report or journal')
    def save():
        args.output.write_text(json.dumps(result, ensure_ascii=False, indent=2)+'\n')
    subprocess.run([str(ROOT/'.build/polish-bench'), '--self-test'], check=True)
    with subprocess.Popen([str(ROOT/'.build/polish-bench')], stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True, bufsize=1) as probe, journal.open('x') as log:
        def call(item, intensity, variant):
            request = {k:item[k] for k in ('id', 'text', 'language', 'reference')}
            request.update(intensity=intensity, variant=variant, autoHint=args.hint in ('auto','none'), hintMode=args.hint)
            probe.stdin.write(json.dumps(request, ensure_ascii=False)+'\n')
            probe.stdin.flush()
            line = probe.stdout.readline()
            if not line:
                raise RuntimeError(f'Probe exited {probe.poll()}')
            measured = json.loads(line)
            if 'decision' in variant and measured.get('generationProtocol') != 'decision':
                raise RuntimeError('Typed decision experiment did not use guided generation; rebuild the probe')
            if args.hint == 'detected' and measured.get('modelHintCertain') is True:
                raise RuntimeError('Auto language hint must be uncertain; probe configuration is invalid')
            measured.setdefault('error', None)
            return measured
        for repeat in range(args.repeats):
            for intensity in args.intensities:
                wait_for_load(result['loadTrace'])
                # Discard a warm-up per variant, not only the fastest variant.
                for variant in args.variants:
                    call(dict(id='warmup', text='The updated schedule is attached.', language='en', reference='The updated schedule is attached.'), intensity, variant)
                # Eligibility is rechecked after warm-ups as well.
                wait_for_load(result['loadTrace'])
                for index,item in enumerate(items):
                    # Counterbalance paired order. Every baseline is remeasured
                    # in this very process and series, not imported from history.
                    offset = (index+repeat) % len(args.variants)
                    order = args.variants[offset:] + args.variants[:offset]
                    for variant in order:
                        measured = call(item, intensity, variant)
                        measured.update(source=item['source'], language=item['language'], repeat=repeat,
                                        text=item['text'], reference=item['reference'])
                        measured['quality'] = quality(item, measured)
                        result['records'].append(measured)
                        log.write(json.dumps(measured, ensure_ascii=False)+'\n')
                        log.flush()
                    if (index+1) % 10 == 0:
                        result['loadTrace'].append(dict(time=datetime.now(timezone.utc).isoformat(), load=os.getloadavg(), pairedItems=index+1, intensity=intensity))
                        print(f'{intensity} repeat {repeat+1}: {index+1}/{len(items)} paired items', flush=True)
                        save()
                result['loadTrace'].append(dict(time=datetime.now(timezone.utc).isoformat(), load=os.getloadavg(), end=True))
                result['summary'] = summarize(result['records'])
                save()
                table(result['summary'])
        probe.stdin.close()
        probe.wait(timeout=30)
    result['finished'] = datetime.now(timezone.utc).isoformat()
    save()


if __name__ == '__main__':
    main()
