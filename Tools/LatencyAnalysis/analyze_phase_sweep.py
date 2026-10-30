#!/usr/bin/env python3
"""Fixed-offset refresh experiment. VM fall times are proxies, not SDK completion."""
import argparse
import json
import re
import statistics
from pathlib import Path

from analyze_model_warmth import epoch, memory_values, stats


OFFSETS = (2, 5, 10, 20, 30, 40, 60)


def parse_trials(text):
    trials = {}
    hint_loads = None
    last_response = None
    refreshes = 1
    for line in text.splitlines():
        at, _, message = line.partition(' ')
        fields = dict(re.findall(r'(\w+)=([^ ]+)', message))
        if 'phase_refreshes' in fields:
            refreshes = int(fields['phase_refreshes'])
        if 'phase_conditioning' in fields:
            label = fields['phase_conditioning']
            trials.setdefault(label, {'label': label}).setdefault('conditioning', []).append(
                {'at': at, 'refresh_loads': hint_loads, **fields})
            continue
        loads = re.search(r'(?:hint_loads|load)=\[([^]]+)\]', message)
        if 'hint_loads' in fields and loads:
            hint_loads = [float(value) for value in loads[1].split(',')]
        if 'phase_response' in fields:
            last_response = at
        for event in ('phase_wait', 'phase_refresh', 'phase_recording', 'phase_recording_hints', 'phase_demand', 'phase_result'):
            if event not in fields:
                continue
            label = fields[event]
            trial = trials.setdefault(label, {'label': label})
            if event in trial:
                raise ValueError(f'Duplicate {event}: {label}')
            trial[event] = {'at': at, **fields}
            if event == 'phase_refresh':
                trial['refresh_loads'] = hint_loads
                trial['previous_response_at'] = last_response
                trial['refreshes'] = refreshes
            if event == 'phase_demand' and loads:
                trial['demand_loads'] = [float(value) for value in loads[1].split(',')]
    complete, incomplete = [], []
    for trial in trials.values():
        if not all(event in trial for event in ('phase_wait', 'phase_refresh', 'phase_demand', 'phase_result')):
            incomplete.append(trial)
            continue
        demand = trial['phase_demand']
        offset = int(demand['target_offset'])
        actual = float(demand['actual_offset'])
        if offset not in OFFSETS or not offset <= actual < offset + 0.5:
            raise ValueError('Demand missed fixed phase')
        if demand['pressure_normal'] != 'true':
            raise ValueError('Non-normal pressure during demand')
        conditioning = trial.get('conditioning', [])
        if len(conditioning) != trial['refreshes'] - 1:
            raise ValueError('Missing conditioning refreshes')
        times = [epoch(row['refresh_at']) for row in conditioning] + [epoch(trial['phase_refresh']['refresh_at'])]
        if any(not 44 <= b - a <= 52 for a, b in zip(times, times[1:])):
            raise ValueError('Missing cadence coverage during conditioning')
        trial.update(offset_seconds=offset, actual_offset_seconds=actual,
                     seconds=float(trial['phase_result']['seconds']))
        if trial['refresh_loads'] and trial.get('demand_loads'):
            trial['load_below_3'] = trial['refresh_loads'][0] < 3 and trial['demand_loads'][0] < 3
        if trial.get('previous_response_at'):
            trial['quiet_before_refresh_seconds'] = epoch(trial['phase_refresh']['refresh_at']) - epoch(trial['previous_response_at'])
        complete.append(trial)
    return complete, incomplete


def fall_time(samples, baseline, rise=256, fall=128, consecutive=3):
    """First sustained return after an observed rise; None means right censored."""
    onset = None
    low = []
    for at, value in samples:
        if onset is None:
            if value >= baseline + rise:
                onset = at
            continue
        if value <= baseline + fall:
            low.append(at)
            if len(low) == consecutive:
                return onset, low[0], at
        else:
            low = []
    return onset, None, None


def memory_window(trial, rows):
    refresh = epoch(trial['phase_refresh']['refresh_at'])
    demand = epoch(trial['phase_demand']['at'])
    if 'phase_recording' in trial:
        demand = min(demand, epoch(trial['phase_recording']['at']))
    before = [(at, values) for at, values in rows if refresh - 12 <= at < refresh - 2]
    after = [(at - refresh, values) for at, values in rows if refresh <= at < demand]
    if len(before) < 5 or not after:
        raise ValueError('Missing pre-refresh baseline or phase memory samples')
    baseline = statistics.median(values['system_wired_mib'] for _, values in before)
    wired = [(at, values['system_wired_mib']) for at, values in after]
    onset, fell, confirmed = fall_time(wired, baseline)
    footprint = [(at, values['model_account_footprint_mib']) for at, values in after
                 if 'model_account_footprint_mib' in values]
    footprint_before = [values['model_account_footprint_mib'] for _, values in before
                        if 'model_account_footprint_mib' in values]
    footprint_baseline = statistics.median(footprint_before) if footprint_before else None
    footprint_fall = fall_time(footprint, footprint_baseline, rise=64, fall=32, consecutive=2) if footprint_baseline is not None else (None, None, None)
    return {
        'baseline_wired_mib': baseline,
        'peak_wired_mib': max(value for _, value in wired),
        'wired_rise_mib': max(value for _, value in wired) - baseline,
        'rise_onset_seconds': onset,
        'wired_return_seconds': fell,
        'return_confirmed_seconds': confirmed,
        'right_censored': fell is None,
        'observed_until_seconds': wired[-1][0],
        'wired_samples': wired,
        'footprint_samples': footprint,
        'baseline_footprint_mib': footprint_baseline,
        'footprint_return_seconds': footprint_fall[1],
        'footprint_return_confirmed_seconds': footprint_fall[2],
        'compressor_mib': stats([values['system_compressor_mib'] for _, values in after]),
    }


def analyze(directories, require_complete=True):
    trials, incomplete, sources = [], [], []
    for directory in directories:
        log = (directory / 'probe.log').read_text()
        complete, partial = parse_trials(log)
        raw_memory = [json.loads(line) for line in (directory / 'memory.jsonl').read_text().splitlines()]
        rows = [(epoch(row['at']), memory_values(row)) for row in raw_memory]
        for trial in complete:
            lower, upper = epoch(trial['phase_wait']['at']), epoch(trial['phase_result']['at'])
            trial['pressure_levels'] = sorted({row['pressure_level'] for row in raw_memory if lower <= epoch(row['at']) <= upper})
            trial['memory'] = memory_window(trial, rows)
            conditioning = trial.get('conditioning', [])
            following = conditioning[1:] + [trial['phase_refresh']]
            trial['conditioning_memory'] = [
                {'refresh_at': hint['refresh_at'],
                 **memory_window({'phase_refresh': hint, 'phase_demand': {'at': next_hint['refresh_at']}}, rows)}
                for hint, next_hint in zip(conditioning, following)]
            trial['source'] = directory.name
        trials.extend(complete)
        incomplete.extend({'source': directory.name, **trial} for trial in partial)
        columns = ['system_wired_mib', 'system_compressor_mib', 'model_account_footprint_mib']
        sources.append({'directory': directory.name, 'probe_log': log,
                        'timeline_columns': ['epoch'] + columns,
                        'timeline': [[at] + [values.get(key) for key in columns] for at, values in rows],
                        'pressure_levels': sorted({row['pressure_level'] for row in raw_memory})})
    labels = [trial['label'] for trial in trials]
    if len(set(labels)) != len(labels):
        raise ValueError('Duplicate completed trial labels across runs')
    if len({'phase_recording' in trial for trial in trials}) > 1:
        raise ValueError('Analyze raw and recording-prewarm experiments separately')
    if len({trial['refreshes'] for trial in trials}) > 1:
        raise ValueError('Analyze conditioning depths separately')
    summary = {}
    low_load_summary = {}
    eligible = [trial for trial in trials if trial['pressure_levels'] == [1]]
    for offset in OFFSETS:
        values = [trial['seconds'] for trial in eligible if trial['offset_seconds'] == offset]
        if require_complete and len(values) < 3:
            raise ValueError(f'Incomplete offset {offset}: n={len(values)}')
        if values:
            summary[str(offset)] = stats(values)
        low_load = [trial['seconds'] for trial in eligible if trial['offset_seconds'] == offset and trial.get('load_below_3')]
        if low_load:
            low_load_summary[str(offset)] = stats(low_load)
    return {'latency_seconds': summary, 'low_load_latency_seconds': low_load_summary,
            'recording_prewarm': any('phase_recording' in trial for trial in trials),
            'excluded_for_pressure': [trial['label'] for trial in trials if trial['pressure_levels'] != [1]],
            'trials': trials, 'incomplete_trials': incomplete,
            'sources': sources,
            'method': 'Global wired rise >=256 MiB, return <= baseline+128 MiB for 3 samples. '
                      'Censored at foreground demand. Footprint uses fresh top snapshots only. '
                      'Latency summaries exclude windows with non-normal sampled pressure; their trials remain in the data. '
                      'These are memory correlations, not internal service work completion or proof of eviction.'}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('directories', nargs='+', type=Path)
    parser.add_argument('--partial', action='store_true')
    parser.add_argument('--output', type=Path)
    args = parser.parse_args()
    result = json.dumps(analyze(args.directories, not args.partial), indent=2) + '\n'
    if args.output:
        args.output.write_text(result)
    else:
        print(result)


if __name__ == '__main__':
    main()
