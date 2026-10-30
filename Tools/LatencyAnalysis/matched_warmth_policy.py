"""Pure supervision rules, independent of macOS and real models."""
from __future__ import annotations

from dataclasses import dataclass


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
