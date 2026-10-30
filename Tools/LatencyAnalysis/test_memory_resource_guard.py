import json
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch

import sample_model_memory as sampler


class MemoryResourceGuardTests(unittest.TestCase):
    def run_sample(self, pressure, load):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            stop = root / 'stop'
            abort = root / 'abort'
            row = {'pressure_level': pressure, 'load_average': [load, 1, 1]}
            argv = ['sample', '--output', str(root / 'memory'), '--stop-file', str(stop),
                    '--abort-file', str(abort)]
            with patch('sys.argv', argv), patch.object(sampler, 'snapshot', return_value=row), \
                    patch.object(sampler.time, 'sleep', side_effect=lambda _: stop.touch()):
                sampler.main()
            self.assertEqual(json.loads((root / 'memory').read_text()), row)
            return json.loads(abort.read_text()) if abort.exists() else None

    def test_any_pressure_warning_or_load_limit_marks_the_attempt(self):
        for pressure, load in ((2, 1), (4, 1), (0, 1), (1, 3), (1, 14.8)):
            self.assertIsNotNone(self.run_sample(pressure, load))

    def test_healthy_sample_keeps_the_attempt_eligible(self):
        self.assertIsNone(self.run_sample(1, 2.99))


if __name__ == '__main__':
    unittest.main()
