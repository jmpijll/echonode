#!/usr/bin/env python3
"""Collect three resource-qualified on/off pairs, preserving every attempt.

Compile resource_status.swift once before starting. Waiting holds no bench lock.
Only the process group created for this script's disposable probe is signalled.
"""
import argparse
import datetime
import fcntl
import json
import os
from pathlib import Path
import signal
import subprocess
import time

from analyze_model_warmth import analyze, stats
from matched_warmth_policy import QuietWindow, healthy, matching_pair, power_signature

REPO = Path(__file__).resolve().parents[2]
LOCK = Path('/tmp/echonode-heavy-bench.lock')
NEXT = Path('/tmp/echonode-heavy-bench.next')
ORDERS = ('120,300,600', '600,120,300', '300,600,120')


def save(path, value):
    temporary = path.with_suffix('.tmp')
    temporary.write_text(json.dumps(value, indent=2) + '\n')
    temporary.replace(path)


def check_series(directory, mode):
    result = analyze(directory)
    resources = [json.loads(line) for line in (directory / 'resources.jsonl').read_text().splitlines()]
    assert resources and all(healthy(row) for row in resources)
    # The off arm has fewer model events. Use the same five-second power
    # observations in both arms, plus every model-side observation, for pairing.
    power = result['power_states'] + [
        {'at': row['at'], 'source': 'AC_Power', 'low_power_mode': row['low_power_mode']}
        for row in resources]
    power.sort(key=lambda row: row['at'])
    result['observed_power_states'] = power
    assert result['keep_polish_ready'] == (mode == 'on')
    assert result['power_states'] and all(s['source'] == 'AC_Power' for s in result['power_states'])
    primary = [r for r in result['responses'] if r['label'].startswith('idle_')]
    assert sorted(r['label'] for r in primary) == ['idle_120', 'idle_300', 'idle_600']
    for row in primary:
        gap = int(row['label'].split('_')[1])
        assert gap + 3 <= row['age_seconds'] <= gap + 5, 'Foreground wait changed idle phase'
        assert row['pressure_normal'] and row['load'][0] < 3
        assert row['chars'] > 0 and row['recording_hints_issued'] in (0, 1)
        if mode == 'off':
            assert row['recording_hints_issued'] == 1
    assert result['pressure_levels'] == [1]
    immediate = [r['seconds'] for r in result['responses']
                 if 'warm' in r['label'] and r['age_seconds'] <= result['speaking_lead'] + 1
                 and r['pressure_normal']]
    result['immediate_warm_seconds'] = stats(immediate)
    save(directory / 'summary.json', result)
    return power_signature(dict(result, power_states=power))


def main():
    def interrupted(_signal, _frame):
        raise KeyboardInterrupt

    signal.signal(signal.SIGTERM, interrupted)
    signal.signal(signal.SIGHUP, interrupted)
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('output', type=Path)
    parser.add_argument('--status-helper', type=Path, required=True)
    args = parser.parse_args()
    root = args.output.resolve()
    root.mkdir(parents=True, exist_ok=True)
    singleton = (root / 'supervisor.lock').open('w')
    fcntl.flock(singleton, fcntl.LOCK_EX | fcntl.LOCK_NB)
    state_path = root / 'state.json'
    commit = subprocess.check_output(['git', 'rev-parse', 'HEAD'], cwd=REPO, text=True).strip()
    state = json.loads(state_path.read_text()) if state_path.exists() else {
        'commit': commit, 'attempts': [], 'slots': [{'runs': [], 'pair': None} for _ in ORDERS]}
    assert state['commit'] == commit, 'Resume with the same source commit'
    save(state_path, state)

    def event(kind, **fields):
        row = dict(at=datetime.datetime.now(datetime.timezone.utc).isoformat(), event=kind, **fields)
        with (root / 'supervisor.jsonl').open('a') as stream:
            stream.write(json.dumps(row) + '\n')
        print(json.dumps(row), flush=True)

    def status():
        try:
            return json.loads(subprocess.check_output([str(args.status_helper.resolve())], text=True, timeout=10))
        except (subprocess.SubprocessError, ValueError) as error:
            return {'pressure': 0, 'load': [999], 'ac': False, 'error': str(error)}

    for index, slot in enumerate(state['slots']):
        while not slot['pair']:
            gate = QuietWindow()
            while True:
                current = status()
                ready = gate.observe(time.time(), current)
                available = not LOCK.exists() and not NEXT.exists()
                event('waiting', slot=index + 1, status=current, quiet_since=gate.started,
                      bench_available=available)
                if ready and available:
                    break
                time.sleep(120)
            # Prefer the missing side for the current AC profile. Mixed AC
            # histories stay valid and saved even when no counterpart exists yet.
            initial = current.get('low_power_mode')
            stable = [r for r in slot['runs'] if r['power_signature'][0] == [initial]]
            modes = {r['mode'] for r in stable}
            first = 'on' if index == 1 else 'off'
            mode = ('off' if 'on' in modes else 'on') if len(modes) == 1 else first
            directory = root / f'attempt-{len(state["attempts"]) + 1:03d}-{mode}-pair-{index + 1}'
            directory.mkdir()
            attempt = {'directory': str(directory), 'mode': mode, 'slot': index + 1,
                       'status': 'running', 'initial_status': current}
            state['attempts'].append(attempt)
            save(state_path, state)
            abort_file = directory / 'resource-abort.json'
            flags = [f'--gaps={ORDERS[index]}', '--prewarm-recording', '--speaking-lead=3']
            if mode == 'on':
                flags.append('--keep-polish-ready')
            env = dict(os.environ, SKIP_BUILD='1', PREQUALIFIED='1', MEMORY_INTERVAL='1',
                       FOOTPRINT_INTERVAL='2', RESOURCE_ABORT_FILE=str(abort_file))
            event('begin', **attempt)
            process = None
            reason = None
            try:
                with (directory / 'driver.log').open('w') as driver, (directory / 'resources.jsonl').open('w') as resources:
                    process = subprocess.Popen(['scripts/measure-model-warmth.sh', str(directory), *flags],
                                               cwd=REPO, env=env, stdout=driver, stderr=subprocess.STDOUT,
                                               start_new_session=True)
                    previous = time.time()
                    while process.poll() is None:
                        current = status()
                        resources.write(json.dumps(current) + '\n')
                        resources.flush()
                        now = time.time()
                        if not healthy(current) or abort_file.exists() or now - previous > 20:
                            reason = {'status': current, 'sampler_abort': abort_file.exists(),
                                      'sampling_gap': now - previous}
                            break
                        previous = now
                        time.sleep(5)
                    if reason:
                        # This PID is the leader of the new session above.
                        os.killpg(process.pid, signal.SIGTERM)
                        process.wait(timeout=60)
                    else:
                        process.wait()
                if reason:
                    raise ValueError(json.dumps(reason))
                if process.returncode:
                    raise ValueError(f'Driver exit {process.returncode}')
                if abort_file.exists():
                    raise ValueError('Resource sampler rejected series')
                signature = check_series(directory, mode)
                slot['runs'].append({'mode': mode, 'directory': str(directory), 'power_signature': signature})
                slot['pair'] = matching_pair(slot['runs'])
                attempt['status'] = 'complete'
                attempt['power_signature'] = signature
            except (ValueError, AssertionError) as error:
                attempt['status'] = 'requeued'
                attempt['reason'] = str(error)
            except BaseException:
                if process is not None and process.poll() is None:
                    os.killpg(process.pid, signal.SIGTERM)
                    process.wait(timeout=60)
                raise
            save(state_path, state)
            event('end', **attempt, paired=bool(slot['pair']))
    event('all_pairs_complete', pairs=[s['pair'] for s in state['slots']])


if __name__ == '__main__':
    main()
