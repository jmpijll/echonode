import unittest
import json
from pathlib import Path
import tempfile
import bench
import analyze


class BenchmarkTests(unittest.TestCase):
    def test_exact_app_snapshot(self):
        self.assertEqual(len(bench.verify_snapshot()), 14)

    def test_complete_cohorts(self):
        items = bench.fixtures()
        self.assertEqual(len(items), 123)
        self.assertEqual(sum(i['source'] == 'fixture' for i in items), 105)
        for language in ('en', 'nl'):
            for count in (5, 10, 20):
                blocks = [i for i in items if i.get('sentenceCount') == count and i['language'] == language]
                self.assertEqual(len(blocks), 3)
                for block in blocks:
                    self.assertEqual(len({u['id'] for u in block['units']}), count)
                    self.assertEqual(len(bench.re.findall(r'[.!?]+(?:\s|$)', block['text'])), count)

    def test_long_loss_detects_missing_middle_unit(self):
        item = dict(source='long', units=[dict(id='a', expected='Alice booked a train.'),
                                        dict(id='b', expected='Fatima cancelled the appointment.'),
                                        dict(id='c', expected='Tomorrow we will meet John.')])
        output = 'Alice booked a train. Tomorrow we will meet John.'
        self.assertEqual([u['id'] for u in bench.dropped_units(item, output)], ['b'])
        self.assertEqual(bench.dropped_units(item, ' '.join(u['expected'] for u in item['units'])), [])

    def test_aborted_warmup_is_not_a_measured_cohort(self):
        self.assertEqual(bench.summarize([dict(request=dict(backend='apple', tone='keepMyWords', warmup=True))]), [])

    def test_partial_and_probe_reports_do_not_inflate_quality(self):
        with tempfile.TemporaryDirectory() as directory:
            paths = []
            for index, (complete, limit) in enumerate([(False, None), (True, 1)]):
                report = dict(complete=complete, scope=dict(limit=limit), candidate='qwen3', records=[],
                              trace=[dict(pressure=1)], sampledPeakRSSBytes=100, summary=[])
                path = Path(directory) / f'{index}.json'
                path.write_text(json.dumps(report))
                paths.append(path)
            self.assertEqual(analyze.aggregate(paths)['summary'], [])

    @unittest.skipUnless(bench.sys.platform == 'darwin', 'Darwin process accounting')
    def test_process_accounting_reads_own_memory_without_task_ports(self):
        import memory
        import os
        usage = memory.snapshot(os.getpid())
        self.assertGreater(usage['rssBytes'], 0)
        self.assertGreater(usage['footprintBytes'], 0)
        with self.assertRaises(OSError):
            memory.snapshot(1_000_000_000)

    def test_short_quality_uses_existing_scorer(self):
        item = next(i for i in bench.fixtures() if i['category'] == 'grammar')
        result = dict(expectedTokens=bench.scoring.tokens(item['expected']),
                      outputTokens=bench.scoring.tokens(item['text']), output=item['text'])
        self.assertFalse(bench.scoring.quality(item, result)['grammarCorrect'])


if __name__ == '__main__':
    unittest.main()
