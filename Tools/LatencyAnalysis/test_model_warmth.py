#!/usr/bin/env python3
import unittest
from analyze_model_warmth import parse_probe, deadline_counts, memory_values, idle_memory_windows, hint_memory_windows, validate_retained_activity


class WarmthAnalysisTests(unittest.TestCase):
    def test_requested_hints_are_distinct_from_actual_sdk_calls(self):
        result = parse_probe('x study=polish\n'
                             'x recording_hints_issued=0\n'
                             'x response_begin=guarded age_seconds=5 prewarm_requested=true\n'
                             'x response=guarded seconds=1.5 chars=217\n'
                             'x recording_hints_issued=1\n'
                             'x response_begin=issued age_seconds=3 prewarm_requested=true\n'
                             'x response=issued seconds=4.1 chars=217\n'
                             'x response_begin=legacy age_seconds=3\n'
                             'x response=legacy seconds=4.1 chars=217')
        self.assertEqual([x.get('recording_hints_issued') for x in result['responses']], [0, 1, None])
        self.assertTrue(result['responses'][0]['prewarm_requested'])

    def test_matches_elapsed_response_with_actual_idle_age(self):
        result = parse_probe('2026-10-30T00:00:00Z study=polish pid=10\n'
                             '2026-10-30T00:00:00Z loads=[1, 2, 3] pressure_normal=true\n'
                             '2026-10-30T00:01:00Z response_begin=idle_60 age_seconds=60.1\n'
                             '2026-10-30T00:01:03Z response=idle_60 seconds=2.5 chars=217')
        self.assertEqual(result['responses'][0]['age_seconds'], 60.1)
        self.assertEqual(result['responses'][0]['seconds'], 2.5)
        self.assertTrue(result['responses'][0]['pressure_normal'])

    def test_records_production_opt_in(self):
        result = parse_probe('x low_power_mode=true power_source=AC_Power\n'
                             'x study=polish\nx keep_polish_ready=true\n'
                             'x hint_loads=[1.0, 2.0, 3.0]\nx hint_seconds=0.001\n'
                             'x response_begin=first age_seconds=0\n'
                             'x response=first seconds=1 chars=217')
        self.assertTrue(result['keep_polish_ready'])
        self.assertEqual(result['power_states'], [{'at': 'x', 'source': 'AC_Power', 'low_power_mode': True}])
        self.assertEqual(result['hints'][0]['load'], [1.0, 2.0, 3.0])

    def test_missing_end_or_generation_failure_cannot_look_fast(self):
        for text in ['x study=polish\nx response_begin=first age_seconds=0',
                     'x study=polish\nx failure=generation',
                     'x study=polish\nx keep_warm_ineligible loads=[4.0,3.0,2.0]',
                     'x study=polish\nx response=first seconds=0.001 chars=0']:
            with self.assertRaises(ValueError): parse_probe(text)

    def test_incomplete_idle_is_rejected_even_between_responses(self):
        probe = {'idles': [{'at': '2026-10-30T00:00:00Z', 'requested_seconds': 120}],
                 'responses': [{'label': 'seed_120', 'at': '2026-10-30T00:00:00Z'}]}
        with self.assertRaises(ValueError): idle_memory_windows(probe, [])

    def test_cpu_skip_between_episodes_is_retained_but_not_a_measured_cell(self):
        probe = {'keep_polish_ready': True, 'configuration': {'cadence': 45}, 'speaking_lead': 3,
                 'idles': [{'at': '2026-10-30T00:00:00Z', 'requested_seconds': 120}],
                 'responses': [{'label': 'idle_120', 'at': '2026-10-30T00:02:03Z'}],
                 'hints': [{'at': '2026-10-30T00:00:45Z'}, {'at': '2026-10-30T00:01:35Z'}],
                 'ineligible_hints': [{'at': '2026-10-30T00:03:00Z'}]}
        validate_retained_activity(probe)
        probe['ineligible_hints'][0]['at'] = '2026-10-30T00:01:00Z'
        with self.assertRaises(ValueError): validate_retained_activity(probe)

    def test_enabled_flag_cannot_hide_stopped_warming(self):
        probe = {'keep_polish_ready': True, 'configuration': {'cadence': 45}, 'speaking_lead': 3,
                 'idles': [{'at': '2026-10-30T00:00:00Z', 'requested_seconds': 120}],
                 'responses': [{'label': 'idle_120', 'at': '2026-10-30T00:02:03Z'}],
                 'hints': [{'at': '2026-10-30T00:00:45Z'}]}
        with self.assertRaises(ValueError): validate_retained_activity(probe)

    def test_quiet_memory_excludes_recording_prewarm_lead(self):
        probe = {'speaking_lead': 3,
                 'idles': [{'at': '2026-10-30T00:00:00Z', 'requested_seconds': 120}],
                 'responses': [{'label': 'idle_120', 'at': '2026-10-30T00:02:03Z'}]}
        rows = []
        for at, wired in [('00:01:59', 100), ('00:02:01', 200)]:
            rows.append({'at': f'2026-10-30T{at}Z', 'model_processes': [
                {'pid': 1, 'uid': 301, 'rss_bytes': 0, 'executable': '/usr/modelmanagerd'}],
                'vm_page_size': 16384, 'vm_pages': {'Pages wired down': wired*64,
                'Pages occupied by compressor': 0, 'Pages free': 0}, 'swap_used_bytes': 0})
        quiet = next(w for w in idle_memory_windows(probe, rows) if w['phase'] == 'quiet_idle')
        self.assertEqual(quiet['metrics']['system_wired_mib']['median'], 100)
        self.assertEqual(quiet['metrics']['system_wired_mib']['n'], 1)

    def test_exact_deadline_completion_is_on_time(self):
        result = deadline_counts([1, 2, 3], [2])
        self.assertEqual(result, {'2': {'late': 1, 'n': 3}})
        with self.assertRaises(ValueError): deadline_counts([float('nan')])

    def test_hint_memory_window_excludes_the_later_demand_response(self):
        probe = {'configuration': {'cadence': 45},
                 'idles': [{'at': '2026-10-30T00:00:00Z'}],
                 'responses': [{'label': 'idle_120', 'at': '2026-10-30T00:02:00Z'}],
                 'hints': [{'at': '2026-10-30T00:00:45Z'}, {'at': '2026-10-30T00:01:55Z'}]}
        rows = []
        for at, wired in [('00:00:37', 100), ('00:00:50', 150), ('00:02:00', 1000)]:
            rows.append({'at': f'2026-10-30T{at}Z', 'model_processes': [
                {'pid': 1, 'uid': 301, 'rss_bytes': 0, 'executable': '/usr/modelmanagerd'}],
                'vm_page_size': 16384, 'vm_pages': {'Pages wired down': wired*64,
                'Pages occupied by compressor': 0, 'Pages free': 0}, 'swap_used_bytes': 0})
        result = hint_memory_windows(probe, rows)
        self.assertEqual(len(result), 1)
        self.assertEqual(result[0]['wired_increase_mib'], 50)

    def test_missing_model_account_does_not_report_a_zero_memory_cost(self):
        with self.assertRaises(ValueError): memory_values({'model_processes': []})

    def test_account_rss_does_not_include_probe_or_other_users(self):
        row = {'model_processes': [
            {'pid': 1, 'uid': 301, 'rss_bytes': 1024**2, 'executable': '/usr/modelmanagerd'},
            {'pid': 2, 'uid': 301, 'rss_bytes': 4*1024**2, 'executable': '/usr/Inference'},
            {'pid': 3, 'uid': 501, 'rss_bytes': 100*1024**2, 'executable': '/tmp/EchoNode'}],
            'vm_page_size': 16384, 'vm_pages': {'Pages wired down': 64, 'Pages occupied by compressor': 0, 'Pages free': 0},
            'swap_used_bytes': 0}
        result = memory_values(row)
        self.assertEqual(result['model_account_rss_mib'], 5)
        self.assertEqual(result['largest_worker_rss_mib'], 4)
        self.assertEqual(result['system_wired_mib'], 1)
        row['top'] = {'age_seconds': 0, 'workers': [
            {'pid': 1, 'uid': 301, 'footprint_bytes': 6*1024**2, 'compressed_bytes': 2*1024**2},
            {'pid': 3, 'uid': 501, 'footprint_bytes': 99*1024**2, 'compressed_bytes': 0}]}
        self.assertEqual(memory_values(row)['model_account_footprint_mib'], 6)
        row['top']['age_seconds'] = 5
        self.assertNotIn('model_account_footprint_mib', memory_values(row))


if __name__ == '__main__':
    unittest.main()
