import tempfile
from pathlib import Path
import unittest

import analyze


class ReplayAnalysisTests(unittest.TestCase):
    def test_wer_matches_harness_case_punctuation_and_diacritics(self):
        self.assertEqual(analyze.wer('De café fiets', 'de café, fiets.'), 0)
        self.assertAlmostEqual(analyze.wer('de café fiets', 'de cafe fiets'), 1 / 3)
        self.assertEqual(analyze.wer('one two', 'two'), .5)

    def test_keeps_first_warm_and_idle_distinct(self):
        with tempfile.TemporaryDirectory() as root:
            path = Path(root) / 'clip.log'
            rows = []
            for phase in ['first', 'warm', 'idle', 'warm']:
                rows.append(f'pipeline_started_at=now phase={phase}\npipeline_{phase}_seconds=2\n'
                            'background_polish_requests=5\npolish_requests=3\nraw_transcript=hello\ndelivered_transcript=hello\n' +
                            ''.join(f'stage={stage} seconds=.1\n' for stage in analyze.STAGES))
            path.write_text(''.join(rows))
            records = analyze.records(path)
            self.assertEqual([r['phase'] for r in records], ['first', 'warm', 'idle', 'warm'])
            self.assertEqual(records[2]['polish_requests'], 3)
            self.assertEqual(records[2]['background_polish_requests'], 5)

    def test_incomplete_measurement_fails(self):
        with tempfile.TemporaryDirectory() as root:
            path = Path(root) / 'clip.log'
            path.write_text('pipeline_started_at=now phase=idle\n')
            with self.assertRaises(AssertionError):
                analyze.records(path)


if __name__ == '__main__':
    unittest.main()
