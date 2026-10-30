import unittest

from analyze_phase_sweep import fall_time, parse_trials


def log(offset=2, actual=2.01, pressure='true', complete=True):
    label = f'b1_offset_{offset}'
    prefix = '2026-10-30T10:00:00.000Z '
    lines = [f'phase_wait={label} target_offset={offset}',
             f'phase_refresh={label} refresh_at=2026-10-30T10:00:00.000Z',
             f'phase_demand={label} target_offset={offset} actual_offset={actual} pressure_normal={pressure}']
    if complete:
        lines.append(f'phase_result={label} target_offset={offset} actual_offset={actual} seconds=1.5')
    return '\n'.join(prefix + line for line in lines)


class PhaseSweepTests(unittest.TestCase):
    def test_completed_and_censored_trials_are_separate(self):
        complete, partial = parse_trials(log() + '\n' + log(5, 5.01, complete=False))
        self.assertEqual([trial['offset_seconds'] for trial in complete], [2])
        self.assertEqual(len(partial), 1)

    def test_demand_must_hit_phase_without_pressure(self):
        for sample in (log(actual=1.9), log(actual=2.6), log(pressure='false')):
            with self.assertRaises(ValueError):
                parse_trials(sample)

    def test_duplicate_event_fails(self):
        with self.assertRaises(ValueError):
            parse_trials(log() + '\n' + log())

    def test_missing_conditioning_cannot_look_like_retention(self):
        with self.assertRaises(ValueError):
            parse_trials('2026-10-30T09:00:00.000Z phase_refreshes=3\n' + log())

    def test_conditioning_cadence_must_be_continuous(self):
        prefix = ('2026-10-30T09:00:00.000Z phase_refreshes=3\n'
                  '2026-10-30T09:58:20.000Z phase_conditioning=b1_offset_2 index=1 refresh_at=2026-10-30T09:58:20.000Z\n'
                  '2026-10-30T09:59:10.000Z phase_conditioning=b1_offset_2 index=2 refresh_at=2026-10-30T09:59:10.000Z\n')
        complete, _ = parse_trials(prefix + log())
        self.assertEqual(complete[0]['refreshes'], 3)
        with self.assertRaises(ValueError):
            parse_trials(prefix.replace('09:58:20', '09:57:20') + log())

    def test_fall_requires_observed_rise_and_sustained_return(self):
        values = [(0, 1000), (1, 2500), (2, 1100), (3, 2000),
                  (4, 1080), (5, 1070), (6, 1060)]
        self.assertEqual(fall_time(values, 1000), (1, 4, 6))
        self.assertEqual(fall_time(values[:6], 1000), (1, None, None))
        self.assertEqual(fall_time([(0, 1000), (1, 1000)], 1000), (None, None, None))


if __name__ == '__main__':
    unittest.main()
