import unittest

from matched_warmth_policy import (QuietWindow, abort_reasons, apply_backoff, healthy,
                                   hid_idle_seconds, limit_reason, matching_pair, may_start,
                                   power_signature)


def status(**changes):
    return dict({'load': [1, 1, 1], 'pressure': 1, 'ac': True,
                 'locked': False, 'low_power_mode': True, 'hid_idle_seconds': 600}, **changes)


class FakeClock:
    now = 0

    def advance(self, seconds):
        self.now += seconds


class MatchedWarmthPolicyTests(unittest.TestCase):
    def test_five_minutes_must_be_sustained_and_resume_after_sleep_resets(self):
        gate = QuietWindow()
        for now in (0, 60, 120, 180, 240):
            self.assertFalse(gate.observe(now, status()))
        self.assertTrue(gate.observe(300, status()))
        self.assertFalse(gate.observe(3600, status()))
        self.assertEqual(gate.started, 3600)

    def test_bad_sample_restarts_the_entire_quiet_period(self):
        for bad in (status(load=[3, 1, 1]), status(pressure=2),
                    status(ac=False), status(locked=True)):
            gate = QuietWindow()
            gate.observe(0, status())
            gate.observe(240, bad)
            self.assertFalse(gate.observe(300, status()))
            for now in (360, 420, 480, 540):
                self.assertFalse(gate.observe(now, status()))
            self.assertTrue(gate.observe(600, status()))

    def test_both_low_power_states_are_healthy_on_ac(self):
        self.assertTrue(healthy(status(low_power_mode=False)))
        self.assertTrue(healthy(status(low_power_mode=True)))
        self.assertFalse(healthy(status(ac=False, low_power_mode=False)))

    def test_pairs_match_power_history_and_primary_cell_states(self):
        off = {'mode': 'off', 'directory': 'off', 'power_signature': [[True], [True]*3]}
        on = {'mode': 'on', 'directory': 'on', 'power_signature': [[False], [False]*3]}
        self.assertIsNone(matching_pair([off, on]))
        on['power_signature'] = off['power_signature']
        self.assertEqual(matching_pair([off, on])['on'], 'on')

    def test_mixed_ac_state_is_valid_and_recorded_for_matching(self):
        probe = {'power_states': [
            {'at': '01', 'low_power_mode': True}, {'at': '03', 'low_power_mode': False}],
            'responses': [{'label': 'idle_120', 'at': '02'},
                          {'label': 'idle_300', 'at': '04'}, {'label': 'idle_600', 'at': '05'}]}
        self.assertEqual(power_signature(probe), [[True, False], [True, False, False]])

    def test_hid_counter_is_nanoseconds_and_unknown_fails_closed(self):
        self.assertEqual(hid_idle_seconds('"HIDIdleTime" = 600000000000'), 600)
        self.assertEqual(hid_idle_seconds('"HIDIdleTime" = 700000000000\n"HIDIdleTime" = 12000000000'), 12)
        self.assertIsNone(hid_idle_seconds('HIDIdleTime unavailable'))

    def limits(self):
        return {'stop_at': 10000, 'abort_baseline': 14,
                'additional_abort_limit': 12, 'cooldown_until': 0}

    def test_start_requires_ten_idle_minutes_in_addition_to_quiet_resources(self):
        limits = self.limits()
        for idle in (None, 0, 599.999):
            self.assertFalse(may_start(status(hid_idle_seconds=idle), True, 0, limits, []))
        self.assertTrue(may_start(status(), True, 0, limits, []))
        self.assertFalse(may_start(status(), False, 0, limits, []))
        self.assertFalse(may_start(status(pressure=2), True, 0, limits, []))
        self.assertFalse(may_start(status(load=[3, 1, 1]), True, 0, limits, []))

    def test_owner_return_aborts_even_if_reset_counter_still_exceeds_ten_minutes(self):
        previous = status(hid_idle_seconds=2000)
        self.assertIn('hid_idle_reset', abort_reasons(status(hid_idle_seconds=700), previous))
        self.assertIn('owner_present_or_idle_unknown', abort_reasons(status(hid_idle_seconds=1), previous))
        self.assertFalse(abort_reasons(status(hid_idle_seconds=2005), previous))
        self.assertFalse(abort_reasons(status(low_power_mode=False), status()))

    def test_pressure_abort_requires_thirty_minutes_even_after_restart(self):
        clock = FakeClock()
        limits = self.limits()
        causes = abort_reasons(status(), sampler={'pressure_level': 2, 'load_average': [1]})
        self.assertIn('pressure', causes)
        apply_backoff(limits, clock.now, causes)
        persisted = dict(limits)
        clock.advance(1799)
        self.assertFalse(may_start(status(), True, clock.now, persisted, []))
        clock.advance(1)
        self.assertTrue(may_start(status(), True, clock.now, persisted, []))
        apply_backoff(persisted, clock.now, ['load'])
        self.assertEqual(persisted['cooldown_until'], 1800)

    def test_twelve_additional_aborts_exclude_historical_aborts_and_completions(self):
        limits = self.limits()
        attempts = [{'status': 'requeued'} for _ in range(25)] + [{'status': 'complete'}]
        self.assertIsNone(limit_reason(limits, 0, attempts))
        attempts.append({'status': 'requeued'})
        self.assertEqual(limit_reason(limits, 0, attempts), 'abort_limit')
        self.assertFalse(may_start(status(), True, 0, limits, attempts))

    def test_deadline_stops_at_the_boundary_without_a_resource_failure(self):
        limits = self.limits()
        self.assertTrue(may_start(status(), True, 9999, limits, []))
        self.assertEqual(limit_reason(limits, 10000, []), 'deadline')
        self.assertFalse(may_start(status(), True, 10000, limits, []))


if __name__ == '__main__':
    unittest.main()
