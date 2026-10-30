import unittest

from matched_warmth_policy import QuietWindow, healthy, matching_pair, power_signature


def status(**changes):
    return dict({'load': [1, 1, 1], 'pressure': 1, 'ac': True,
                 'locked': False, 'low_power_mode': True}, **changes)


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


if __name__ == '__main__':
    unittest.main()
