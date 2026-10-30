"""Pure supervision rules, independent of macOS and real models."""
from __future__ import annotations

from dataclasses import dataclass
import re


def hid_idle_seconds(text):
    values = re.findall(r'"HIDIdleTime"\s*=\s*(\d+)', text)
    return min(int(value) for value in values) / 1_000_000_000 if values else None


def owner_is_away(status):
    idle = status.get('hid_idle_seconds')
    return idle is not None and idle >= 600


def abort_reasons(status, previous=None, gap=0, sampler=None):
    reasons = []
    if status['pressure'] != 1 or (sampler and sampler.get('pressure_level') != 1):
        reasons.append('pressure')
    if status['load'][0] >= 3 or (sampler and sampler.get('load_average', [999])[0] >= 3):
        reasons.append('load')
    if not status['ac']:
        reasons.append('power_source')
    if status.get('locked', False):
        reasons.append('lock')
    if not owner_is_away(status):
        reasons.append('owner_present_or_idle_unknown')
    elif previous and status['hid_idle_seconds'] + 1 < previous.get('hid_idle_seconds', 0):
        reasons.append('hid_idle_reset')
    if gap > 20:
        reasons.append('sleep_or_sampling_gap')
    return reasons


def limit_reason(limits, now, attempts):
    if now >= limits['stop_at']:
        return 'deadline'
    aborted = sum(attempt['status'] == 'requeued' for attempt in attempts)
    if aborted - limits['abort_baseline'] >= limits['additional_abort_limit']:
        return 'abort_limit'
    return None


def may_start(status, quiet_ready, now, limits, attempts):
    return (quiet_ready and healthy(status) and owner_is_away(status)
            and now >= limits['cooldown_until'] and limit_reason(limits, now, attempts) is None)


def apply_backoff(limits, now, reasons):
    if 'pressure' in reasons:
        limits['cooldown_until'] = max(limits['cooldown_until'], now + 1800)


def healthy(status):
    return (status['pressure'] == 1 and status['load'][0] < 3
            and status['ac'] and not status.get('locked', False))


@dataclass
class QuietWindow:
    required: float = 300
    maximum_gap: float = 150
    started: float | None = None
    previous: float | None = None

    def observe(self, now, status):
        gap = self.previous is not None and now - self.previous > self.maximum_gap
        self.previous = now
        if not healthy(status):
            self.started = None
            return False
        if self.started is None or gap:
            self.started = now
        return now - self.started >= self.required


def power_signature(probe):
    """AC changes are recorded, never rejected for Low Power Mode itself.

    Pair the same transition sequence and the same state at each primary cell.
    Mixed-state series remain valid, but may stay unpaired until a match exists.
    """
    states = probe['power_states']
    transitions = []
    for state in states:
        value = state['low_power_mode']
        if not transitions or transitions[-1] != value:
            transitions.append(value)
    cells = []
    for response in sorted((r for r in probe['responses'] if r['label'].startswith('idle_')),
                           key=lambda r: int(r['label'].split('_')[1])):
        preceding = [s for s in states if s['at'] <= response['at']]
        cells.append(preceding[-1]['low_power_mode'] if preceding else None)
    return [transitions, cells]


def matching_pair(runs):
    for off in runs:
        if off['mode'] != 'off':
            continue
        for on in runs:
            if on['mode'] == 'on' and on['power_signature'] == off['power_signature']:
                return {'off': off['directory'], 'on': on['directory'],
                        'power_signature': off['power_signature']}
    return None
