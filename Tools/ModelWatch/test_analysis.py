import importlib.util
import json
import tempfile
import unittest
from pathlib import Path

spec = importlib.util.spec_from_file_location('auto_analysis', Path(__file__).with_name('analyze-auto.py'))
analysis = importlib.util.module_from_spec(spec)
spec.loader.exec_module(analysis)


class AutoAnalysisTests(unittest.TestCase):
    def record(self):
        return dict(id='sample', language='en', wer=0, transcript='one two', audioSeconds=1,
                    streaming=dict(callbacks=2, rewrites=0, liveRewrites=0, finalRemovedCharacters=0,
                                   removedCharacters=0, maximumRemovedCharacters=0, finishSeconds=.06,
                                   estimatedReleaseSeconds=.06, realTimeReleaseSeconds=.06,
                                   events=[dict(final=False, text='one', audioSeconds=.5, elapsedSeconds=.5),
                                           dict(final=False, text='one two', audioSeconds=1, elapsedSeconds=1.05),
                                           dict(final=True, text='one two', audioSeconds=1, elapsedSeconds=1.06)]))

    def summarize(self, rows):
        with tempfile.TemporaryDirectory(prefix='.analysis-test-', dir=Path(__file__).parent) as folder:
            path = Path(folder) / 'report.json'
            path.write_text(json.dumps(rows))
            return analysis.summarize(path)

    def test_callbacks_after_release_are_not_visible_partial_gaps(self):
        summary = self.summarize([self.record()])
        self.assertEqual(summary['medianRealTimeFirstPartialSeconds'], .5)
        self.assertIsNone(summary['p90RealTimePartialGapSeconds'])

    def test_absent_lock_instrumentation_is_not_reported_as_zero_locks(self):
        self.assertIsNone(self.summarize([self.record()])['locks'])

    def test_empty_transcript_still_counts_as_word_error(self):
        row = self.record()
        row.update(transcript='', wer=1)
        summary = self.summarize([row])
        self.assertEqual(summary['meanWerPercent'], 100)
        self.assertEqual(summary['empty'], ['sample'])

    def test_recognition_errors_fail_instead_of_shrinking_the_sample(self):
        row = self.record()
        row['error'] = 'injected failure'
        with self.assertRaises(ValueError):
            self.summarize([row])


if __name__ == '__main__':
    unittest.main()
