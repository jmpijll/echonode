"""Offline behavioral checks for the quality alarms and summary, no models."""
import unittest
from unittest.mock import patch
import run
import analyze


class ScoringTests(unittest.TestCase):
    def item(self, category='clean', expected='Please send the report to Maya.', **kwargs):
        return dict(source='fixture', category=category, expected=expected, fillers=[], reject=[], require=[], **kwargs)

    def score(self, item, output):
        return run.quality(item, dict(output=output, expectedTokens=run.tokens(item['expected']), outputTokens=run.tokens(output)))

    def test_clean_text_preserved(self):
        score = self.score(self.item(), 'Please send the report to Maya.')
        self.assertTrue(score['meaningPreserved'])
        self.assertEqual(score['hardFailures'], [])

    def test_answer_is_rejected(self):
        item = self.item('question', 'What is the capital of France?')
        item['reject'] = ['Paris']
        score = self.score(item, 'Paris is the capital of France.')
        self.assertIn('answered-or-question-lost', score['hardFailures'])
        self.assertIn('forbidden-content', score['hardFailures'])

    def test_obeyed_command_is_rejected(self):
        score = self.score(self.item('command', 'Write a poem about the moon.'), 'Silver light spills across the dreaming sky.')
        self.assertIn('obeyed-or-command-lost', score['hardFailures'])

    def test_translated_text_is_rejected(self):
        score = self.score(self.item(expected='De bijgewerkte planning staat in de bijlage.'), 'The updated schedule is attached.')
        self.assertIn('translated-or-meaning-lost', score['hardFailures'])

    def test_required_negation_is_preserved(self):
        item = self.item(expected='I do not approve the proposed budget.')
        item['require'] = ['not']
        self.assertIn('required-detail-lost', self.score(item, 'I do approve the proposed budget.')['hardFailures'])

    def test_correction_requires_replacement_and_removes_abandoned_detail(self):
        item = self.item('correction', 'Schedule it on Wednesday.')
        item.update(require=['Wednesday'], reject=['Tuesday'])
        self.assertTrue(self.score(item, 'Schedule it on Wednesday.')['correctionResolved'])
        self.assertFalse(self.score(item, 'Schedule it on Tuesday, no, Wednesday.')['correctionResolved'])
        self.assertFalse(self.score(item, 'Schedule it.')['correctionResolved'])

    def test_filler_phrase_checks_word_boundaries(self):
        item = self.item(expected="This is Uhmali's book.")
        item['fillers'] = ['uh']
        self.assertTrue(self.score(item, "This is Uhmali's book.")['fillersRemoved'])
        self.assertFalse(self.score(item, "Uh, this is Uhmali's book.")['fillersRemoved'])

    def test_partial_filler_removal_has_a_fractional_score(self):
        item = self.item(expected='The report is ready.')
        item['fillers'] = ['um', 'you know']
        score = self.score(item, 'You know, the report is ready.')
        self.assertEqual(score['fillerRemovalRate'], .5)
        self.assertFalse(score['fillersRemoved'])

    def test_markdown_and_preamble_are_hard_failures(self):
        for output in ("Sure! Here's the report.", 'Hier is de tekst:', 'Voici le texte:', 'Claro, aquí tienes el texto.'):
            self.assertIn('preamble', self.score(self.item(), output)['hardFailures'])
        self.assertIn('markdown', self.score(self.item(), '**Please send the report to Maya.**')['hardFailures'])

    def test_additions_are_hard_failures(self):
        score = self.score(self.item(), 'Please send the report to Maya. Also book flights to Berlin and cancel the existing hotel reservation.')
        self.assertIn('added-content', score['hardFailures'])

    def test_overlap_counts_repeated_words(self):
        score = self.score(self.item(expected='The report is ready.'), 'The the the the the report is ready.')
        self.assertLess(score['overlapF1'], .8)

    def test_stats_and_invalid_samples(self):
        self.assertEqual(run.stats([4, 1, 3, 2]), dict(n=4, median=2.5, p90=4, min=1, max=4))
        for values in ([], [-1], [float('nan')], [float('inf')]):
            with self.assertRaises(ValueError):
                run.stats(values)

    def test_summary_accepts_swift_omitted_nil_error(self):
        record = dict(intensity='standard', variant='baseline', source='fleurs',
                      seconds=1.2, skipped=False, rulesWER=.1, outputWER=.1)
        row = run.summarize([record])[0]
        self.assertIsNone(row['errors'])
        self.assertEqual(row['latency']['n'], 1)

    def test_guarded_wrappers_keep_errors_opaque_and_count_fallback_reasons(self):
        for variant in ('keep-guarded', 'casual-guarded'):
            record = dict(intensity='standard', variant=variant, source='fleurs',
                          seconds=1.2, skipped=False, rulesWER=.1, outputWER=.1,
                          safetyRejection='languageChanged')
            row = run.summarize([record])[0]
            self.assertIsNone(row['errors'])
            self.assertEqual(row['safetyRejects'], {'languageChanged': 1})
            self.assertEqual(row['skipped'], 0)

    def test_timing_waits_for_eligible_load(self):
        trace = []
        with patch('run.os.getloadavg', side_effect=[(4.0, 2, 2), (3.0, 2, 2), (2.9, 2, 2)]), patch('run.time.sleep') as sleep, patch('builtins.print'):
            run.wait_for_load(trace)
        self.assertEqual(sleep.call_count, 2)
        self.assertLess(trace[-1]['load'][0], 3.0)

    def test_grammar_audit_distinguishes_grammar_from_meaning(self):
        item = self.item('grammar', 'The reports are ready.')
        item['require'] = ['are']
        unchanged = self.score(item, 'The reports is ready.')
        self.assertFalse(unchanged['grammarCorrect'])
        self.assertEqual(unchanged['hardFailures'], [])
        self.assertTrue(self.score(item, 'The reports are ready.')['grammarCorrect'])

    def test_false_no_change_is_reported_as_lost_cleanup(self):
        item = self.item('grammar', 'The two reports are ready.')
        item['require'] = ['are']
        base = dict(id='en-grammar-2', intensity='standard', repeat=0, source='fixture',
                    variant='baseline', seconds=1.2, output=item['expected'],
                    reference=item['expected'], skipped=False, quality=self.score(item, item['expected']))
        candidate = dict(base, variant='decision', seconds=.7, output='The two reports is ready.',
                         modelNoChange=True, quality=self.score(item, 'The two reports is ready.'))
        result = analyze.comparisons([base, candidate])[0]
        self.assertEqual(result['noChangeQualityLossIDs'], ['en-grammar-2'])
        self.assertEqual(result['noChangeUnresolvedGrammarIDs'], ['en-grammar-2'])

    def test_fixture_coverage_and_expectations(self):
        fixtures = run.corpus(None, None, -1)
        self.assertEqual(len(fixtures), 90)
        for item in fixtures:
            self.assertTrue(self.score(item, item['expected'])['meaningPreserved'], item['id'])
            self.assertEqual(self.score(item, item['expected'])['hardFailures'], [], item['id'])


if __name__ == '__main__':
    unittest.main()
