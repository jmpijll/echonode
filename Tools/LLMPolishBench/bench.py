#!/usr/bin/env python3
"""Local-only paired inference, resource gating, and fixed synthetic fixtures."""
import argparse
from contextlib import contextmanager
from datetime import datetime, timezone
import hashlib
import importlib.util
import json
import os
from pathlib import Path
import re
import signal
import shutil
import statistics
import subprocess
import sys
import time

ROOT = Path(__file__).resolve().parent
REPO = ROOT.parent.parent
LOCK = Path('/tmp/echonode-heavy-bench.lock')
NEXT = Path('/tmp/echonode-heavy-bench.next')
OWNER = 'llm-polish'
MEMORY_LIMIT_BYTES = 2_684_354_560  # 2.5 GiB; downloads independently stay below 2.5 decimal GB.
spec = importlib.util.spec_from_file_location('polish_scoring', ROOT.parent / 'PolishBench/run.py')
scoring = importlib.util.module_from_spec(spec)
spec.loader.exec_module(scoring)


def sha(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def verify_snapshot():
    manifest = json.loads((ROOT / 'app-snapshot.json').read_text())
    for name, digest in manifest.items():
        for path in (REPO / name, ROOT / 'Sources/LLMPolishBench/AppSnapshot' / Path(name).name):
            if sha(path) != digest:
                raise ValueError(f'App snapshot drift: {path}. Refresh deliberately, then rerun.')
    return manifest


def fixtures():
    items = []
    for name in ('fixtures.json', 'grammar-fixtures.json'):
        items.extend(json.loads((ROOT.parent / 'PolishBench' / name).read_text()))
    if len(items) != 105 or len({i['id'] for i in items}) != 105:
        raise ValueError('Expected all 90 + 15 fixtures')
    for item in items:
        item['source'] = 'fixture'
    # Concatenate complete, distinct, single-sentence fixtures. Three offsets
    # per language/length avoid reporting a single lucky long input as a range.
    long = []
    for language in ('en', 'nl'):
        eligible = [i for i in items if i['language'] == language
                    and i['category'] not in ('punctuation', 'list')
                    and len(re.findall(r'[.!?]+(?:\s|$)', i['text'].strip())) <= 1
                    and len(re.findall(r'[.!?]+(?:\s|$)', i['expected'].strip())) == 1]
        if len(eligible) < 20:
            raise ValueError(f'Need 20 distinct single-sentence fixtures for {language}: {len(eligible)}')
        for count in (5, 10, 20):
            for offset in (0, 5, 10):
                selected = [eligible[(offset + j) % len(eligible)] for j in range(count)]
                text = ' '.join(i['text'].strip() + ('' if i['text'].strip()[-1] in '.!?' else '.') for i in selected)
                long.append(dict(id=f'{language}-long-{count}-{offset}', language=language,
                                 category='long', source='long', text=text,
                                 expected=' '.join(i['expected'] for i in selected),
                                 units=[dict(id=i['id'], expected=i['expected']) for i in selected],
                                 sentenceCount=count, require=[], reject=[], fillers=[]))
    return items + long


def environment():
    pressure = int(subprocess.check_output(['sysctl', '-n', 'kern.memorystatus_vm_pressure_level'], text=True))
    load = os.getloadavg()[0]
    hid = subprocess.check_output(['ioreg', '-c', 'IOHIDSystem'], text=True)
    match = re.search(r'"HIDIdleTime"\s*=\s*(\d+)', hid)
    return dict(at=datetime.now(timezone.utc).isoformat(), pressure=pressure, load=load,
                idleSeconds=int(match[1]) / 1e9 if match else None)


def read_next():
    try:
        return NEXT.read_text().strip()
    except FileNotFoundError:
        return ''


@contextmanager
def acquire(require_idle=False, backoff_seconds=0):
    start = time.monotonic()
    while True:
        state = environment()
        need_idle = require_idle or time.monotonic() - start >= 300
        eligible = state['pressure'] == 1 and state['load'] < 3 and time.monotonic() - start >= backoff_seconds
        eligible = eligible and (not need_idle or (state['idleSeconds'] or 0) >= 600)
        if read_next() in ('', OWNER) and eligible:
            try:
                LOCK.mkdir()
            except FileExistsError:
                pass
            else:
                # Recheck the reservation after atomic mkdir to close the race.
                if read_next() not in ('', OWNER):
                    LOCK.rmdir()
                else:
                    (LOCK / 'owner').write_text(OWNER + '\n')
                    if read_next() == OWNER:
                        NEXT.unlink(missing_ok=True)
                    try:
                        state = environment()
                        if state['pressure'] != 1 or state['load'] >= 3:
                            raise RuntimeError('Environment changed before loading')
                        yield state
                    finally:
                        (LOCK / 'owner').unlink()
                        LOCK.rmdir()
                    return
        # Reserve only while another worker owns the lock. Never replace its turn.
        if LOCK.exists() and (LOCK / 'owner').exists():
            if (LOCK / 'owner').read_text().strip() != OWNER:
                try:
                    with NEXT.open('x') as handle:
                        handle.write(OWNER + '\n')
                except FileExistsError:
                    pass
        print('Waiting for benchmark turn:', json.dumps(state), 'next=', read_next(), flush=True)
        time.sleep(30)


def stats(values):
    values = [v for v in values if v is not None]
    return dict(n=len(values), median=statistics.median(values), min=min(values), max=max(values)) if values else None


def dropped_units(item, output):
    """Ordered edit alignment: units with <50% of expected words matched are flags.

    This is a review aid. A paraphrase can trigger it; inspect every flagged unit.
    Matching once in another repeated unit cannot satisfy two unit positions.
    """
    if item['source'] != 'long':
        return None
    units = [scoring.tokens(u['expected']) for u in item['units']]
    reference = [word for unit in units for word in unit]
    hypothesis = scoring.tokens(output)
    previous = list(range(len(hypothesis) + 1))
    back = [bytearray(len(hypothesis) + 1) for _ in range(len(reference) + 1)]
    for i, word in enumerate(reference, 1):
        current = [i] + [0] * len(hypothesis)
        for j, other in enumerate(hypothesis, 1):
            choices = (previous[j - 1] + (word != other), previous[j] + 1, current[j - 1] + 1)
            direction = min(range(3), key=lambda k: choices[k])
            current[j] = choices[direction]
            back[i][j] = direction
        previous = current
    matched = set()
    i, j = len(reference), len(hypothesis)
    while i and j:
        direction = back[i][j]
        if direction == 0:
            if reference[i - 1] == hypothesis[j - 1]:
                matched.add(i - 1)
            i -= 1
            j -= 1
        elif direction == 1:
            i -= 1
        else:
            j -= 1
    offset = 0
    missing = []
    for unit, words in zip(item['units'], units):
        recall = sum(k in matched for k in range(offset, offset + len(words))) / max(len(words), 1)
        if recall < .5:
            missing.append(dict(id=unit['id'], expected=unit['expected'], recall=recall))
        offset += len(words)
    return missing


def summarize(records):
    rows = []
    for backend, tone in sorted({(r['request']['backend'], r['request']['tone']) for r in records}):
        group = [r for r in records if (r['request']['backend'], r['request']['tone']) == (backend, tone)
                 and not r['request']['warmup']]
        if not group:
            continue
        short = [r for r in group if r['item']['source'] == 'fixture']
        long = [r for r in group if r['item']['source'] == 'long']
        rates = {}
        for field in ('fillersRemoved', 'correctionResolved', 'grammarCorrect', 'meaningPreserved'):
            cases = [r['quality'][field] for r in short if r['quality'].get(field) is not None]
            rates[field] = dict(passed=sum(cases), n=len(cases))
        literal = [r for r in short if r['item']['category'] in ('command', 'question')]
        rows.append(dict(backend=backend, tone=tone, n=len(group), fixtureScores=rates,
                         rulesWER=statistics.mean(r['rulesWER'] for r in short) if short else None,
                         rawRulesWER=statistics.mean(r['uncheckedRulesWER'] for r in short) if short else None,
                         safetyRejects=sum(bool(r.get('safetyRejection')) for r in group),
                         errors=sum(bool(r.get('error')) for r in group),
                         literalAlarmCases=sum(bool(r['quality']['hardFailures']) for r in literal),
                         literalN=len(literal), shortSeconds=stats([r['seconds'] for r in short]),
                         longSeconds=stats([r['seconds'] for r in long]),
                         shortFirstText=stats([r.get('firstTextSeconds') for r in short]),
                         longFirstText=stats([r.get('firstTextSeconds') for r in long]),
                         longDroppedFlags=sum(len(r['droppedUnits']) for r in long),
                         longRawDroppedFlags=sum(len(r['rawDroppedUnits']) for r in long),
                         peakRSSBytes=max(r['peakRSSBytes'] for r in group)))
    return rows


def measure(args):
    manifest = verify_snapshot()
    items = fixtures()
    if args.cohort == 'short':
        items = [i for i in items if i['source'] == 'fixture']
    elif args.cohort == 'long':
        items = [i for i in items if i['source'] == 'long']
    if args.limit:
        items = items[:args.limit]
    binary = ROOT / '.build/release/LLMPolishBench'
    command = [str(binary)] + (['--model', str(args.model.resolve())] if args.model else [])
    args.output.parent.mkdir(parents=True, exist_ok=True)
    journal = args.output.with_suffix('.jsonl')
    records, trace = [], []
    report = dict(schema=1, candidate=args.candidate, command=command,
                  pressurePolicy=dict(allowIdleWarning=args.allow_idle_warning, residentLimitBytes=MEMORY_LIMIT_BYTES),
                  sourceRevision=subprocess.check_output(['git', 'rev-parse', 'HEAD'], cwd=REPO, text=True).strip(),
                  scope=dict(tone=args.tone, cohort=args.cohort, limit=args.limit, itemCount=len(items), candidateOnly=args.candidate_only),
                  harnessSourceHashes={str(p.relative_to(ROOT)): sha(p) for p in sorted(ROOT.rglob('*.swift')) if '.build' not in p.parts},
                  pythonSourceHashes={p.name: sha(p) for p in sorted(ROOT.glob('*.py'))},
                  packageResolvedSHA256=sha(ROOT / 'Package.resolved'),
                  sourceHashes=manifest, driverSHA256=sha(Path(__file__)), executableSHA256=sha(binary),
                  fixtureSHA256=sha(ROOT.parent / 'PolishBench/fixtures.json'),
                  grammarSHA256=sha(ROOT.parent / 'PolishBench/grammar-fixtures.json'),
                  itemsSHA256=hashlib.sha256(json.dumps(items, sort_keys=True).encode()).hexdigest(),
                  records=records, trace=trace, complete=False)
    args.output.with_suffix('.driver.py').write_bytes(Path(__file__).read_bytes())
    child = None
    abortion = None
    with acquire(args.require_idle, args.backoff_seconds) as state, journal.open('w') as log:
        trace.append(state)
        child = subprocess.Popen(command, stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                                 stderr=args.output.with_suffix('.stderr').open('w'), text=True, bufsize=1)
        # A monitor thread enforces pressure and resident limits even during a
        # long model load or an unresponsive generation. RSS is sampled at 100 ms.
        import threading
        stopped = threading.Event()
        abort_reason = []
        samples = []
        footprints = []
        from memory import snapshot as process_memory
        activity = [time.monotonic()]
        phase = ['warmup']
        def monitor():
            ticks = 0
            warning_since = None
            while not stopped.wait(.1):
                if child.poll() is not None:
                    return
                try:
                    usage = process_memory(child.pid)
                    rss = usage['rssBytes']
                    samples.append(rss)
                    footprints.append(usage['footprintBytes'])
                    if usage['footprintBytes'] > MEMORY_LIMIT_BYTES:
                        abort_reason.append(f'footprint-limit:{usage["footprintBytes"]}')
                    if time.monotonic() - activity[0] > 180:
                        abort_reason.append('request-timeout:180s')
                    if rss > MEMORY_LIMIT_BYTES:
                        abort_reason.append(f'resident-limit:{rss}')
                    if ticks % 20 == 0:
                        current = environment()
                        current.update(usage)
                        current['diskFreeBytes'] = shutil.disk_usage('/tmp').free
                        if current['diskFreeBytes'] < 500_000_000:
                            abort_reason.append('disk-reserve-below-500MB')
                        trace.append(current)
                        current['phase'] = phase[0]
                        if current['pressure'] == 2:
                            warning_since = warning_since or time.monotonic()
                        else:
                            warning_since = None
                        idle_warning_allowed = args.allow_idle_warning and (current['idleSeconds'] or 0) >= 600
                        if current['pressure'] not in (1, 2) or (current['pressure'] == 2 and not idle_warning_allowed and
                                (phase[0] == 'timed' or time.monotonic() - warning_since >= 30)):
                            abort_reason.append(f'memory-pressure:{current["pressure"]}')
                    ticks += 1
                    if abort_reason:
                        child.terminate()
                        return
                except (ValueError, OSError, subprocess.CalledProcessError) as error:
                    if child.poll() is None:
                        abort_reason.append(f'memory-monitor-failed:{error}')
                        child.terminate()
                    return
        thread = threading.Thread(target=monitor, daemon=True)
        thread.start()
        def call(item, backend, warmup=False):
            request = dict(id=item['id'], text=item['text'], expected=item['expected'],
                           tone=args.tone, backend=backend, warmup=warmup)
            activity[0] = time.monotonic()
            child.stdin.write(json.dumps(request) + '\n')
            child.stdin.flush()
            response = child.stdout.readline()
            if not response:
                raise RuntimeError(';'.join(abort_reason) or f'Child exited: {child.poll()}')
            result = json.loads(response)
            result['item'] = item
            result['quality'] = scoring.quality(item, result) if item['source'] == 'fixture' else None
            result['rulesQuality'] = scoring.quality(item, dict(expectedTokens=result['expectedTokens'], outputTokens=result['rulesTokens'], output=result['rules'])) if item['source'] == 'fixture' else None
            result['droppedUnits'] = dropped_units(item, result['output'])
            result['rawDroppedUnits'] = dropped_units(item, result['uncheckedOutput'])
            records.append(result)
            log.write(json.dumps(result, ensure_ascii=False) + '\n')
            log.flush()
            if result['peakRSSBytes'] > MEMORY_LIMIT_BYTES:
                raise RuntimeError(f'resident-peak-limit:{result["peakRSSBytes"]}')
            if result['mlxPeakBytes'] > MEMORY_LIMIT_BYTES:
                raise RuntimeError(f'MLX-allocator-limit:{result["mlxPeakBytes"]}')
            return result
        try:
            loaded = child.stdout.readline()
            if not loaded:
                raise RuntimeError(';'.join(abort_reason) or 'Load failed; inspect stderr')
            report['load'] = json.loads(loaded)
            if report['load']['peakRSSBytes'] > MEMORY_LIMIT_BYTES:
                raise RuntimeError(f'resident-load-peak-limit:{report["load"]["peakRSSBytes"]}')
            backends = ([args.candidate] if args.candidate_only else ['apple', args.candidate]) if args.model else ['apple']
            for backend in backends:
                call(items[0], backend, warmup=True)
            settle_start = time.monotonic()
            while True:
                post = environment()
                trace.append(post)
                if child.poll() is not None:
                    raise RuntimeError(';'.join(abort_reason) or 'Child exited during settling')
                pressure_ok = post['pressure'] == 1 or (post['pressure'] == 2 and args.allow_idle_warning and (post['idleSeconds'] or 0) >= 600)
                if pressure_ok and post['load'] < 3:
                    break
                if time.monotonic() - settle_start > 120:
                    raise RuntimeError('Environment ineligible after warm-ups')
                time.sleep(5)
            phase[0] = 'timed'
            for index, item in enumerate(items):
                order = backends if index % 2 == 0 else list(reversed(backends))
                for backend in order:
                    result = call(item, backend)
                    print(f'{index+1}/{len(items)} {backend} {item["id"]} {result["seconds"]:.3f}s '
                          f'reject={result.get("safetyRejection")} error={bool(result.get("error"))}', flush=True)
            child.stdin.close()
            child.wait(timeout=30)
            if child.returncode != 0:
                raise RuntimeError(f'Child failed: {child.returncode}')
            report['complete'] = True
        except BaseException as error:
            abortion = error
            report['abortReason'] = str(error)
        finally:
            if child.poll() is None:
                child.terminate()
                try:
                    child.wait(timeout=10)
                except subprocess.TimeoutExpired:
                    child.kill()
                    child.wait()
            stopped.set()
            thread.join(timeout=5)
            trace.append(environment())
            report['sampledPeakRSSBytes'] = max(samples, default=0)
            report['sampledPeakFootprintBytes'] = max(footprints, default=0)
            report['summary'] = summarize(records)
            args.output.write_text(json.dumps(report, ensure_ascii=False, indent=2) + '\n')
    if abortion:
        raise RuntimeError(f'Series aborted and lock released: {abortion}')


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('--model', type=Path)
    parser.add_argument('--candidate', default='apple')
    parser.add_argument('--candidate-only', action='store_true')
    parser.add_argument('--allow-idle-warning', action='store_true')
    parser.add_argument('--tone', choices=['keepMyWords', 'casual'], default='keepMyWords')
    parser.add_argument('--cohort', choices=['all', 'short', 'long'], default='all')
    parser.add_argument('--output', type=Path, default=ROOT / 'results/run.json')
    parser.add_argument('--limit', type=int)
    parser.add_argument('--require-idle', action='store_true')
    parser.add_argument('--backoff-seconds', type=int, default=0)
    parser.add_argument('--describe', action='store_true')
    args = parser.parse_args()
    if args.describe:
        verify_snapshot()
        print(json.dumps(fixtures(), ensure_ascii=False, indent=2))
    else:
        measure(args)


if __name__ == '__main__':
    main()
