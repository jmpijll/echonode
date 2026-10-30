#!/usr/bin/env python3
"""Collect three resource-qualified on/off pairs, preserving every attempt.

Compile resource_status.swift once before starting. Waiting holds no bench lock.
Only the process group created for this script's disposable probe is signalled.
"""
import argparse
import datetime
import fcntl
import hashlib
import json
import os
from pathlib import Path
import signal
import subprocess
import time

from analyze_model_warmth import analyze, epoch, stats
from matched_warmth_policy import (QuietWindow, abort_reasons, apply_backoff, healthy,
                                   hid_idle_seconds, limit_reason, matching_pair, may_start,
                                   owner_is_away, power_signature)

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
    assert all(owner_is_away(row) for row in resources)
    assert all(not abort_reasons(b, a) for a, b in zip(resources, resources[1:]))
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
    parser.add_argument('--stop-at', required=True, help='ISO 8601 timestamp with time zone')
    parser.add_argument('--max-additional-aborts', type=int, default=12)
    args = parser.parse_args()
    deadline = datetime.datetime.fromisoformat(args.stop_at)
    if deadline.tzinfo is None or args.max_additional_aborts < 1:
        parser.error('A zoned deadline and positive abort limit are required')
    root = args.output.resolve()
    root.mkdir(parents=True, exist_ok=True)
    singleton = (root / 'supervisor.lock').open('w')
    fcntl.flock(singleton, fcntl.LOCK_EX | fcntl.LOCK_NB)
    state_path = root / 'state.json'
    commit = subprocess.check_output(['git', 'rev-parse', 'HEAD'], cwd=REPO, text=True).strip()
    state = json.loads(state_path.read_text()) if state_path.exists() else {
        'commit': commit, 'attempts': [], 'slots': [{'runs': [], 'pair': None} for _ in ORDERS]}
    # Wrapper-only changes may resume this dataset if app source AND the
    # measured protocol are byte-identical. Preserve both source identities.
    fixed_paths = ['EchoNode', 'project.yml', 'scripts/measure-model-warmth.sh',
                   'Tools/LatencyAnalysis/sample_model_memory.py']
    subprocess.run(['git', 'diff', '--quiet', state['commit'], '--', *fixed_paths], cwd=REPO, check=True)
    assert not subprocess.check_output(['git', 'ls-files', '--others', '--exclude-standard', '--', *fixed_paths], cwd=REPO)
    if 'limits' not in state:
        cooldown = 0
        for attempt in state['attempts']:
            marker = Path(attempt['directory']) / 'resource-abort.json'
            if marker.exists():
                sample = json.loads(marker.read_text())
                if sample['pressure_level'] != 1:
                    cooldown = max(cooldown, epoch(sample['at']) + 1800)
        state['limits'] = {'stop_at': deadline.timestamp(), 'stop_at_local': args.stop_at,
                           'abort_baseline': sum(a['status'] == 'requeued' for a in state['attempts']),
                           'additional_abort_limit': args.max_additional_aborts, 'cooldown_until': cooldown}
    limits = state['limits']
    assert limits['stop_at'] == deadline.timestamp()
    assert limits['additional_abort_limit'] == args.max_additional_aborts
    state.setdefault('wrapper_runs', []).append({
        'commit': commit, 'app_tree': subprocess.check_output(
            ['git', 'rev-parse', 'HEAD:EchoNode'], cwd=REPO, text=True).strip(),
        'files_sha256': {name: hashlib.sha256((Path(__file__).parent / name).read_bytes()).hexdigest()
                         for name in ('run_matched_warmth.py', 'matched_warmth_policy.py')}})
    save(state_path, state)

    def event(kind, **fields):
        row = dict(at=datetime.datetime.now(datetime.timezone.utc).isoformat(), event=kind, **fields)
        with (root / 'supervisor.jsonl').open('a') as stream:
            stream.write(json.dumps(row) + '\n')
        print(json.dumps(row), flush=True)

    def status():
        try:
            row = json.loads(subprocess.check_output([str(args.status_helper.resolve())], text=True, timeout=10))
            idle = subprocess.check_output(['ioreg', '-r', '-c', 'IOHIDSystem', '-d', '1'], text=True, timeout=10)
            row['hid_idle_seconds'] = hid_idle_seconds(idle)
            return row
        except (subprocess.SubprocessError, ValueError) as error:
            return {'pressure': 0, 'load': [999], 'ac': False, 'error': str(error)}

    def stop_if_limited():
        reason = limit_reason(limits, time.time(), state['attempts'])
        if reason:
            state['outcome'] = 'stopped'
            state['stop_reason'] = reason
            save(state_path, state)
            event('stopped', reason=reason, limits=limits)
        return reason is not None

    for index, slot in enumerate(state['slots']):
        while not slot['pair']:
            gate = QuietWindow()
            while True:
                if stop_if_limited():
                    return
                current = status()
                now = time.time()
                ready = gate.observe(now, current)
                available = not LOCK.exists() and not NEXT.exists()
                event('waiting', slot=index + 1, status=current, quiet_since=gate.started,
                      bench_available=available, cooldown_until=limits['cooldown_until'])
                if available and may_start(current, ready, now, limits, state['attempts']):
                    break
                time.sleep(max(0, min(120, limits['stop_at'] - time.time())))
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
                    previous_status = current
                    while process.poll() is None:
                        current = status()
                        resources.write(json.dumps(current) + '\n')
                        resources.flush()
                        now = time.time()
                        sample = None
                        if abort_file.exists():
                            try:
                                sample = json.loads(abort_file.read_text())
                            except ValueError:
                                sample = {'pressure_level': 0, 'load_average': [0]}
                        causes = abort_reasons(current, previous_status, now - previous, sample)
                        if now >= limits['stop_at']:
                            causes.append('deadline')
                        if causes or abort_file.exists():
                            reason = {'status': current, 'sampler_abort': abort_file.exists(),
                                      'sampling_gap': now - previous, 'causes': causes,
                                      'sampler_pressure': sample.get('pressure_level') if sample else None}
                            apply_backoff(limits, now, causes)
                            break
                        previous = now
                        previous_status = current
                        time.sleep(max(0, min(5, limits['stop_at'] - time.time())))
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
                if reason is None and abort_file.exists():
                    try:
                        sample = json.loads(abort_file.read_text())
                    except ValueError:
                        sample = {'pressure_level': 0, 'load_average': [0]}
                    causes = abort_reasons(current, sampler=sample)
                    reason = {'status': current, 'sampler_abort': True, 'causes': causes,
                              'sampler_pressure': sample.get('pressure_level')}
                    apply_backoff(limits, time.time(), causes)
                attempt['status'] = 'requeued'
                attempt['reason'] = str(error)
                attempt['abort'] = reason
            except BaseException:
                if process is not None and process.poll() is None:
                    os.killpg(process.pid, signal.SIGTERM)
                    process.wait(timeout=60)
                raise
            save(state_path, state)
            event('end', **attempt, paired=bool(slot['pair']))
    state['outcome'] = 'complete'
    save(state_path, state)
    event('all_pairs_complete', pairs=[s['pair'] for s in state['slots']])


if __name__ == '__main__':
    main()
