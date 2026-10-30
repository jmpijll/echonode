#!/usr/bin/env python3
"""Offline checks: worker discovery must not capture unrelated user processes."""
import unittest
from sample_model_memory import parse_processes, parse_top


class ModelMemoryTests(unittest.TestCase):
    def test_discovers_the_model_account_without_a_hardcoded_uid(self):
        rows = ["10 333 100 /usr/libexec/modelmanagerd", "11 333 200 /System/Worker",
                "12 501 999 /Applications/PrivateApp", "13 501 300 /System/TGOnDeviceInferenceProviderService"]
        result = parse_processes(rows, current_uid=501)
        self.assertEqual([row['pid'] for row in result], [10, 11, 13])
        self.assertEqual(result[1]['rss_bytes'], 200 * 1024)

    def test_top_footprint_and_compressed_memory_are_not_rss(self):
        result = parse_top('PID MEM CMPRS\n11 275M 247M\n12 1.5G 0B\n')
        self.assertEqual(result[0]['footprint_bytes'], 275 * 1024**2)
        self.assertEqual(result[0]['compressed_bytes'], 247 * 1024**2)
        self.assertEqual(result[1]['footprint_bytes'], 1.5 * 1024**3)

    def test_root_or_current_user_does_not_widen_collection_to_every_process(self):
        for uid in [0, 501]:
            rows = [f"10 {uid} 100 /usr/libexec/modelmanagerd", f"11 {uid} 999 /Unrelated"]
            self.assertEqual([row['pid'] for row in parse_processes(rows, 501)], [10])


if __name__ == '__main__':
    unittest.main()
