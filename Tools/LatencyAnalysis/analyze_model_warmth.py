#!/usr/bin/env python3
"""Summarize model-only response ages and worker RSS; never equate RSS with footprint."""
import argparse
import datetime
import json
import math
import re
import statistics
from pathlib import Path


def stats(values):
    if not values or any(not math.isfinite(x) or x < 0 for x in values):
        raise ValueError('Missing or invalid samples')
    return {'n': len(values), 'median': statistics.median(values), 'min': min(values), 'max': max(values)}


def parse_probe(text):
    responses = []
    hints = []
    ineligible_hints = []
    idles = []
    active = None
    role = None
    configuration = {}
    last_load = None
    last_pressure_normal = None
    hint_load = None
    input_chars = None
    launch_lead = None
    low_power_mode = None
    power_states = []
    keep_polish_ready = False
    reuse_hint = False
    speaking_lead = 0
    prewarm_recording = False
    recording_leads = []
    recording_hints_issued = None
    for line in text.splitlines():
        timestamp, _, message = line.partition(' ')
        if not message:
            continue
        if message.startswith('failure='):
            raise ValueError(message)
        if message.startswith('keep_warm_ineligible'):
            ineligible_hints.append({'at': timestamp, 'reason': message})
        fields = dict(re.findall(r'([a-z_]+)=([^ ]+)', message))
        if 'recording_hints_issued' in fields:
            recording_hints_issued = int(fields['recording_hints_issued'])
            if recording_hints_issued not in (0, 1):
                raise ValueError('Unexpected recording hint count')
        if message.startswith('loads='):
            last_load = [float(value) for value in message.partition('[')[2].partition(']')[0].split(',')]
        if 'pressure_normal' in fields:
            last_pressure_normal = fields['pressure_normal'] == 'true'
        if message.startswith('hint_loads='):
            hint_load = [float(value) for value in message.partition('[')[2].partition(']')[0].split(',')]
        if 'speaking_lead' in fields:
            speaking_lead = float(fields['speaking_lead'])
            prewarm_recording = fields['prewarm_recording'] == 'true'
        if 'recording_lead_seconds' in fields:
            recording_leads.append(float(fields['recording_lead_seconds']))
        if 'low_power_mode' in fields:
            low_power_mode = fields['low_power_mode'] == 'true'
        if 'power_source' in fields:
            power_states.append({'at': timestamp, 'source': fields['power_source'], 'low_power_mode': low_power_mode})
        if 'keep_polish_ready' in fields:
            keep_polish_ready = fields['keep_polish_ready'] == 'true'
        if 'reuse_hint' in fields:
            reuse_hint = fields['reuse_hint'] == 'true'
        if 'input_chars' in fields:
            input_chars = int(fields['input_chars'])
        if 'launch_lead_seconds' in fields:
            launch_lead = float(fields['launch_lead_seconds'])
        if 'study' in fields:
            role = fields['study']
        if 'cadence' in fields:
            configuration = {key: float(fields[key]) for key in ['cadence', 'active_seconds', 'trigger_lead']}
        if 'response_begin' in fields:
            if active is not None:
                raise ValueError('Overlapping responses')
            active = {'label': fields['response_begin'], 'at': timestamp, 'age_seconds': float(fields['age_seconds']), 'load': last_load, 'pressure_normal': last_pressure_normal, 'prewarm_requested': fields.get('prewarm_requested') == 'true' if 'prewarm_requested' in fields else None}
            if recording_hints_issued is not None:
                active['recording_hints_issued'] = recording_hints_issued
                recording_hints_issued = None
        if 'response' in fields:
            if active is None or active['label'] != fields['response']:
                raise ValueError('Response without matching start')
            active.update(seconds=float(fields['seconds']), chars=int(fields['chars']), ended_at=timestamp)
            stats([active['seconds'], active['age_seconds']])
            responses.append(active)
            active = None
        if 'hint_seconds' in fields:
            value = float(fields['hint_seconds']); stats([value])
            hints.append({'at': timestamp, 'seconds': value, 'load': hint_load})
        if 'idle_begin' in fields:
            idles.append({'at': timestamp, 'requested_seconds': float(fields['idle_begin'])})
    if active is not None or role is None or not responses:
        raise ValueError('Incomplete probe')
    return {'role': role, 'low_power_mode': low_power_mode, 'power_states': power_states, 'keep_polish_ready': keep_polish_ready, 'configuration': configuration, 'responses': responses, 'hints': hints, 'ineligible_hints': ineligible_hints, 'idles': idles, 'input_chars': input_chars, 'launch_lead_seconds': launch_lead, 'reuse_hint': reuse_hint, 'speaking_lead': speaking_lead, 'prewarm_recording': prewarm_recording, 'recording_leads': recording_leads}


def validate_retained_activity(probe):
    """Fail closed inside the requested episodes; retain between-episode skips."""
    if not probe.get('keep_polish_ready'):
        return
    maximum_gap = probe['configuration']['cadence'] + 5 + 2  # tolerance + timestamp rounding
    for idle in probe['idles']:
        start = epoch(idle['at'])
        response = next((x for x in probe['responses']
                         if x['label'] == f"idle_{int(idle['requested_seconds'])}" and epoch(x['at']) >= start), None)
        if response is None:
            raise ValueError('Incomplete retained-session episode')
        end = epoch(response['at']) - probe.get('speaking_lead', 0)
        if any(start <= epoch(x['at']) < end for x in probe.get('ineligible_hints', [])):
            raise ValueError('Ineligible refresh within measured idle window')
        times = [start] + [epoch(x['at']) for x in probe['hints'] if start <= epoch(x['at']) < end] + [end]
        if any(b-a > maximum_gap for a,b in zip(times,times[1:])):
            raise ValueError('Missing retained-session refresh coverage')


def memory_values(row):
    workers = row['model_processes']
    model_uids = {x['uid'] for x in workers if x['executable'].endswith('/modelmanagerd')}
    if not model_uids:
        raise ValueError('No separate model account was observed')
    account = [x for x in workers if x['uid'] in model_uids]
    probe_pids = {x['pid'] for x in workers if '/echonode-model-warmth.' in x['executable']}
    page_mib = row['vm_page_size'] / 1024**2
    values = {'model_account_rss_mib': sum(x['rss_bytes'] for x in account) / 1024**2,
            'largest_worker_rss_mib': max((x['rss_bytes'] for x in account), default=0) / 1024**2,
            'system_wired_mib': row['vm_pages']['Pages wired down'] * page_mib,
            'system_compressor_mib': row['vm_pages']['Pages occupied by compressor'] * page_mib,
            'system_free_mib': row['vm_pages']['Pages free'] * page_mib,
            'system_swap_used_mib': row['swap_used_bytes'] / 1024**2}
    top_snapshot = row.get('top', {})
    top = [x for x in top_snapshot.get('workers', []) if x['uid'] in model_uids] if top_snapshot.get('age_seconds', 0) < 1 else []
    if top_snapshot.get('age_seconds', 0) < 1:
        probe = [x for x in top_snapshot.get('workers', []) if x['pid'] in probe_pids]
        if probe:
            values['probe_footprint_mib'] = sum(x['footprint_bytes'] for x in probe) / 1024**2
    if top:
        values['model_account_footprint_mib'] = sum(x['footprint_bytes'] for x in top) / 1024**2
        values['model_account_compressed_mib'] = sum(x['compressed_bytes'] for x in top) / 1024**2
        values['largest_worker_footprint_mib'] = max(x['footprint_bytes'] for x in top) / 1024**2
    return values


def epoch(value):
    return datetime.datetime.fromisoformat(value.replace('Z', '+00:00')).timestamp()


def idle_memory_windows(probe, rows):
    windows = []
    for idle in probe['idles']:
        start = epoch(idle['at'])
        response = next((x for x in probe['responses'] if x['label'] == f"idle_{int(idle['requested_seconds'])}" and epoch(x['at']) >= start), None)
        if response is None:
            raise ValueError("Incomplete idle episode")
        end = epoch(response['at']) - probe.get('speaking_lead', 0)
        active_until = probe.get('configuration', {}).get('active_seconds', 0)
        for label, lower, upper in [('quiet_idle', start+15, end),
                                    ('active_idle', start+15, min(start+active_until,end)),
                                    ('after_activity', max(start+active_until+15,start+15),end),
                                    ('trigger_lead', max(start,end-probe.get('configuration',{}).get('trigger_lead',0)),end)]:
            samples = [memory_values(row) for row in rows if lower <= epoch(row['at']) < upper]
            if samples:
                windows.append({'gap_seconds': idle['requested_seconds'], 'phase': label,
                                'metrics': {key: stats([sample[key] for sample in samples if key in sample]) for key in sorted({key for sample in samples for key in sample})}})
    return windows


def hint_memory_windows(probe, rows):
    """Global VM correlation only; exclude demand responses and initial warmup."""
    if probe.get('configuration', {}).get('cadence', 0) <= 0:
        return []
    result = []
    for idle in probe['idles']:
        start = epoch(idle['at'])
        end = next(epoch(x['at']) for x in probe['responses'] if x['label'].startswith('idle_') and epoch(x['at']) >= start) - probe.get('speaking_lead', 0)
        for hint in probe['hints']:
            at = epoch(hint['at'])
            if not start+15 <= at <= end-15:
                continue
            before = [memory_values(row)['system_wired_mib'] for row in rows if at-12 <= epoch(row['at']) < at]
            after = [memory_values(row)['system_wired_mib'] for row in rows if at <= epoch(row['at']) <= at+15]
            if before and after:
                baseline = statistics.median(before)
                result.append({'at': hint['at'], 'before_wired_mib': baseline, 'peak_wired_mib': max(after),
                               'wired_increase_mib': max(0, max(after)-baseline)})
    return result


def deadline_counts(values, deadlines=(1, 1.5, 2, 3, 4, 5)):
    stats(values)
    return {str(deadline): {'late': sum(value > deadline for value in values), 'n': len(values)} for deadline in deadlines}


def analyze(directory):
    probe = parse_probe((directory / 'probe.log').read_text())
    validate_retained_activity(probe)
    memory = [json.loads(line) for line in (directory / 'memory.jsonl').read_text().splitlines()]
    if len(memory) < 3:
        raise ValueError('Missing memory sampling')
    samples = [memory_values(row) for row in memory]
    probe['memory_summary'] = {key: stats([row[key] for row in samples if key in row]) for key in sorted({key for row in samples for key in row})}
    probe['memory_baseline'] = {key: stats([row[key] for row in samples[:2] if key in row]) for key in samples[0]}
    probe['pressure_levels'] = sorted({row['pressure_level'] for row in memory})
    probe['warm_seconds'] = stats([x['seconds'] for x in probe['responses'] if 'warm' in x['label']])
    probe['model_only_deadlines'] = deadline_counts([x['seconds'] for x in probe['responses'] if 'warm' in x['label']])
    probe['idle_memory_windows'] = idle_memory_windows(probe, memory)
    probe['hint_memory_windows'] = hint_memory_windows(probe, memory)
    probe['source_directory'] = directory.name
    probe['rss_note'] = 'Account RSS is not deduplicated and is not charged footprint; system VM counters are global.'
    return probe


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('directories', nargs='+', type=Path)
    parser.add_argument('--output', type=Path)
    args = parser.parse_args()
    result = {path.name: analyze(path) for path in args.directories}
    encoded = json.dumps(result, indent=2) + '\n'
    if args.output:
        args.output.write_text(encoded)
    else:
        print(encoded)


if __name__ == '__main__':
    main()
