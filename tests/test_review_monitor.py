"""Monitor outcomes and timing without models, accounts or a mutable summary cache."""
from pathlib import Path
import contextlib
import concurrent.futures
import importlib.util
import io
import json
import os
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch


ROOT = Path(__file__).resolve().parents[1]
SPEC = importlib.util.spec_from_file_location('review_monitor_tests_module', ROOT / 'scripts/review_monitor.py')
monitor = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(monitor)


def event(outcome='rejected', **changes):
    value = {'outcome': outcome, 'command': 'run', 'phase': 'review',
             'started_at': 1793718000, 'elapsed_seconds': 20, 'provider_seconds': 15,
             'provider_invoked': True, 'review_id': 'review-1', 'issue_ref': 'https://example.invalid/issues/1',
             'provider': 'fixture', 'model': 'fixture-model', 'effort': 'high',
             'review': {'status': 'complete', 'summary': 'The selected value violates the accepted requirement.',
                        'findings': [{'title': 'Wrong selected value', 'file': 'selection.py', 'line': 2,
                                      'trigger': 'Select the second item.', 'consequence': 'The first item is returned.',
                                      'recommendation': 'Honor the requested index.'}],
                        'maintenance': [{'file': 'selection.py', 'consequence': 'A comment is misleading.',
                                         'recommendation': 'Update it alongside the fix.'}], 'gaps': []}}
    if outcome == 'approved':
        value['review'] = {'status': 'complete', 'summary': 'No actionable findings.',
                           'findings': [], 'maintenance': [], 'gaps': []}
    value.update(changes)
    return value


class ReviewMonitorTests(unittest.TestCase):
    def setUp(self):
        temporary = tempfile.TemporaryDirectory(prefix='review monitor tests ')
        self.addCleanup(temporary.cleanup)
        self.folder = Path(temporary.name) / 'monitor'

    def test_unique_immutable_event_copies_exposed_explanations_but_not_raw_transport(self):
        source = event(raw_output='must not be copied', api_key='must not be copied', prompt='must not be copied')
        source['review']['hidden_reasoning'] = 'must not be copied'
        first = monitor.append_event(self.folder, source)
        before = first.read_bytes()
        source['review']['summary'] = 'Changed source object after event recording.'
        second = monitor.append_event(self.folder, source)
        self.assertNotEqual(first, second)
        self.assertEqual(first.read_bytes(), before)
        record = json.loads(before)
        self.assertNotIn('must not be copied', before.decode())
        self.assertEqual(record['review']['findings'][0]['recommendation'], 'Honor the requested index.')
        self.assertEqual(record['started_at'], '2026-11-03T15:00:00.000000Z')
        self.assertTrue(record['recorded_at'].endswith('Z'))
        self.assertIsNotNone(record['review']['maintenance'])

    def test_model_reviews_and_gate_decisions_do_not_conflate_cache_templates_or_resolution(self):
        monitor.append_event(self.folder, event())
        monitor.append_event(self.folder, event(cached=True, provider_invoked=False, provider_seconds=None))
        monitor.append_event(self.folder, event('prepared', command='prepare-resolution', provider_invoked=False,
                                               provider_seconds=None, review=None))
        resolution = {'summary': 'Corrected the selected index.', 'context_changes': 'No accepted requirement change.',
                      'verification': ['Checked the second-item result.'],
                      'findings': [{'index': 0, 'disposition': 'fixed', 'rationale': 'Restored indexed lookup.',
                                    'verification': 'Second-item assertion passes.'}]}
        monitor.append_event(self.folder, event('agent_resolved', command='retry', provider_invoked=False,
                                               provider_seconds=None, resolution=resolution))
        monitor.append_event(self.folder, event('agent_resolved', cached=True, provider_invoked=False,
                                               provider_seconds=None, resolution=resolution))
        monitor.append_event(self.folder, event('approved', review_id='review-2', provider_seconds=8))
        monitor.append_event(self.folder, event('incomplete', review_id='review-3', provider_seconds=10,
                                               failure_category='timeout', review=None))
        monitor.append_event(self.folder, event('incomplete', review_id=None, provider_invoked=False,
                                               provider_seconds=None, reason='Subscription preflight failed.', review=None))
        monitor.append_event(self.folder, event('mechanical_rejected', phase='mechanical', provider_invoked=False,
                                               provider_seconds=None, review=None))
        monitor.append_event(self.folder, event('off', provider_invoked=False, provider_seconds=None, review=None))
        monitor.append_event(self.folder, event('skipped', provider_invoked=False, provider_seconds=None, review=None))
        summary = monitor.summarize(self.folder)
        self.assertEqual(summary['collection_status'], 'complete')
        self.assertEqual(summary['review_counts'], {'attempted': 3, 'approved': 1, 'rejected': 1, 'incomplete': 1})
        self.assertEqual(summary['decision_counts'], {'agent_resolved': 2, 'approved': 1, 'incomplete': 2,
                                                    'mechanical_rejected': 1, 'off': 1, 'rejected': 2, 'skipped': 1})
        self.assertEqual(summary['prepared_events'], 1)
        self.assertEqual(summary['cached_events'], 2)
        self.assertEqual(summary['timings']['provider']['total_seconds'], 33)
        self.assertEqual(summary['timings']['provider']['samples'], 3)
        self.assertEqual(summary['disposition_counts'], {'source': 'coding_agent_reported', 'resolutions': 1,
                                                        'fixed': 1, 'not_applicable': 0})
        events, _, _ = monitor.read_events(self.folder)
        resolved = next(row for row in events if row['command'] == 'retry')
        self.assertEqual(resolved['resolution'], resolution)

    def test_duplicate_review_identity_does_not_inflate_unique_review_count(self):
        monitor.append_event(self.folder, event())
        monitor.append_event(self.folder, event())
        summary = monitor.summarize(self.folder)
        self.assertEqual(summary['event_count'], 2)
        self.assertEqual(summary['review_counts']['attempted'], 1)
        self.assertEqual(summary['decision_counts']['rejected'], 2)
        self.assertEqual(summary['timings']['provider']['samples'], 1)

    def test_completed_model_report_is_separate_from_a_gate_input_race(self):
        monitor.append_event(self.folder, event('incomplete', reason='The staged tree changed during review.',
                                               review={'status': 'complete', 'summary': 'No actionable findings.',
                                                       'findings': [], 'maintenance': [], 'gaps': []}))
        monitor.append_event(self.folder, event('incomplete', review_id='review-with-findings',
                                               reason='Issue context changed after provider returned.'))
        summary = monitor.summarize(self.folder)
        self.assertEqual(summary['decision_counts'], {'incomplete': 2})
        self.assertEqual(summary['review_counts'], {'attempted': 2, 'approved': 1, 'rejected': 1, 'incomplete': 0})

    def test_dispositions_count_unique_accepted_resolutions_and_preserve_agent_provenance(self):
        dispositions = [{'index': 0, 'disposition': 'fixed', 'rationale': 'Corrected the implementation.',
                         'verification': 'Independent input counterexample passes.'},
                        {'index': 1, 'disposition': 'not_applicable', 'rationale': 'Issue explicitly permits it.',
                         'verification': 'Compared with the accepted requirement.'}]
        resolution = {'summary': 'Assessed both findings.', 'verification': ['Focused tests pass.'], 'findings': dispositions}
        source = event('agent_resolved', provider_invoked=False, provider_seconds=None, tree='corrected-tree',
                       resolution=resolution)
        monitor.append_event(self.folder, source)
        monitor.append_event(self.folder, dict(source, cached=True))
        monitor.append_event(self.folder, dict(source, outcome='prepared'))
        summary = monitor.summarize(self.folder)
        self.assertEqual(summary['disposition_counts'], {'source': 'coding_agent_reported', 'resolutions': 1,
                                                        'fixed': 1, 'not_applicable': 1})
        self.assertEqual(summary['review_counts']['attempted'], 0)

    def test_concurrent_appends_keep_each_event_without_shared_summary_writes(self):
        with concurrent.futures.ThreadPoolExecutor(max_workers=4) as executor:
            paths = list(executor.map(lambda index: monitor.append_event(
                self.folder, event('approved', review_id='review-' + str(index))), range(12)))
        self.assertEqual(len(set(paths)), 12)
        summary = monitor.summarize(self.folder)
        self.assertEqual(summary['collection_status'], 'complete')
        self.assertEqual(summary['event_count'], 12)
        self.assertEqual(summary['review_counts']['approved'], 12)

    def test_latest_resolution_per_review_replaces_dispositions_across_trees_without_cache_inflation(self):
        source = event('agent_resolved', provider_invoked=False, provider_seconds=None, tree='first-tree',
                       recorded_at='2026-11-04T01:00:00.000001Z',
                       resolution={'summary': 'Initially corrected the finding.',
                                   'findings': [{'index': 0, 'disposition': 'fixed', 'rationale': 'Changed implementation.',
                                                 'verification': 'Initial counterexample passes.'}]})
        first = monitor.append_event(self.folder, source)
        later = dict(source, tree='second-tree', recorded_at='2026-11-04T01:00:00.000002Z',
                     resolution={'summary': 'Clarified accepted intent and reassessed the finding.',
                                 'findings': [{'index': 0, 'disposition': 'not_applicable',
                                               'rationale': 'Accepted requirement permits the original behavior.',
                                               'verification': 'Checked the accepted issue clarification.'}]})
        monitor.append_event(self.folder, later)
        monitor.append_event(self.folder, dict(later, cached=True, recorded_at='2026-11-04T01:00:00.000003Z'))
        summary = monitor.summarize(self.folder)
        self.assertEqual(summary['disposition_counts'], {'source': 'coding_agent_reported', 'resolutions': 1,
                                                        'fixed': 0, 'not_applicable': 1})
        self.assertEqual(summary['superseded_resolution_events'], 1)
        self.assertEqual(summary['event_count'], 3)
        self.assertEqual(json.loads(first.read_text())['resolution']['findings'][0]['disposition'], 'fixed')

    def test_missing_and_corrupt_logs_are_reported_without_inventing_clean_history(self):
        missing = monitor.summarize(self.folder)
        self.assertEqual(missing['collection_status'], 'unavailable')
        self.assertTrue(missing['warnings'])
        good = monitor.append_event(self.folder, event())
        (good.parent / 'broken.json').write_text('{bad json')
        (good.parent / 'empty.json').write_text('{}')
        (good.parent / '.event-interrupted').write_text('partial temporary write')
        summary = monitor.summarize(self.folder)
        self.assertEqual(summary['collection_status'], 'partial')
        self.assertEqual(summary['review_counts']['attempted'], 1)
        self.assertEqual(len(summary['excluded_files']), 2)
        self.assertTrue(summary['warnings'])
        output = io.StringIO()
        with contextlib.redirect_stdout(output):
            code = monitor.main(['summary', '--json', '--folder', str(self.folder)])
        self.assertEqual(code, 2)
        self.assertEqual(json.loads(output.getvalue())['collection_status'], 'partial')
        # A timestamp removed or replaced with null must not be filled with today's date.
        data = json.loads(good.read_text())
        data['recorded_at'] = None
        good.write_text(json.dumps(data))
        self.assertEqual(monitor.summarize(self.folder)['event_count'], 0)

    def test_unreadable_event_directory_is_an_explicit_collection_failure(self):
        monitor.append_event(self.folder, event())
        with patch.object(Path, 'iterdir', side_effect=PermissionError()):
            result = monitor.summarize(self.folder)
        self.assertEqual(result['collection_status'], 'unavailable')
        self.assertTrue(result['warnings'])

    def test_nonfinite_durations_invalid_timestamps_and_missing_review_identity_are_rejected(self):
        for changes in ({'elapsed_seconds': float('nan')}, {'provider_seconds': -1},
                        {'started_at': '2026-11-04T12:00:00'}, {'review_id': None}, {'cached': 'true'}):
            with self.subTest(changes=changes), self.assertRaises(ValueError):
                monitor.append_event(self.folder, event(**changes))

    def test_atomic_write_failure_leaves_existing_events_intact_and_raises_for_caller_warning(self):
        first = monitor.append_event(self.folder, event())
        before = first.read_bytes()
        with patch.object(monitor.os, 'replace', side_effect=OSError('fixture write failure')):
            with self.assertRaises(OSError):
                monitor.append_event(self.folder, event('approved', review_id='next'))
        self.assertEqual(first.read_bytes(), before)
        self.assertEqual(list(first.parent.glob('*.json')), [first])
        self.assertEqual(list(first.parent.glob('.event-*')), [])

    def test_list_and_show_preserve_report_details_and_reject_traversal(self):
        path = monitor.append_event(self.folder, event())
        output = io.StringIO()
        with contextlib.redirect_stdout(output):
            self.assertEqual(monitor.main(['list', '--folder', str(self.folder)]), 0)
        self.assertEqual(json.loads(output.getvalue())['events'][0]['event_id'], path.stem)
        output = io.StringIO()
        with contextlib.redirect_stdout(output):
            self.assertEqual(monitor.main(['show', path.stem, '--folder', str(self.folder)]), 0)
        self.assertEqual(json.loads(output.getvalue())['review']['findings'][0]['file'], 'selection.py')
        with contextlib.redirect_stderr(io.StringIO()):
            self.assertEqual(monitor.main(['show', '../../outside', '--folder', str(self.folder)]), 2)

    def test_default_git_folder_resolves_correctly_from_a_repository_subdirectory(self):
        repository = self.folder.parent / 'repository with spaces'
        repository.mkdir()
        environment = {key: value for key, value in os.environ.items() if not key.startswith('GIT_')}
        initialized = subprocess.run(['git', 'init', '-q'], cwd=repository, env=environment, capture_output=True)
        self.assertEqual(initialized.returncode, 0)
        target = repository / '.git/ai-review/monitor'
        monitor.append_event(target, event())
        nested = repository / 'nested/child'
        nested.mkdir(parents=True)
        result = subprocess.run([sys.executable, str(ROOT / 'scripts/review_monitor.py'), 'summary', '--json'],
                                cwd=nested, env=environment, capture_output=True, text=True, encoding='utf-8')
        self.assertEqual(result.returncode, 0, result.stderr + result.stdout)
        summary = json.loads(result.stdout)
        self.assertEqual(Path(summary['folder']).resolve(), target.resolve())
        self.assertEqual(summary['event_count'], 1)

    def test_generic_cli_records_json_file_or_stdin_and_summarizes_outside_git(self):
        outside = self.folder.parent / 'outside git'
        outside.mkdir()
        target = outside / 'private review logs'
        source = outside / 'event.json'
        payload = event('approved', review_id='external-review', raw_output='excluded private transport')
        source.write_text(json.dumps(payload), encoding='utf-8')
        environment = {key: value for key, value in os.environ.items() if not key.startswith('GIT_')}

        def cli(*args, input=None):
            return subprocess.run([sys.executable, str(ROOT / 'scripts/review_monitor.py'), *args,
                                   '--folder', str(target)], cwd=outside, env=environment,
                                  input=input, capture_output=True, text=True, encoding='utf-8')

        recorded = cli('record', '--input', str(source))
        self.assertEqual(recorded.returncode, 0, recorded.stderr)
        identity = json.loads(recorded.stdout)['event_id']
        shown = cli('show', identity)
        self.assertEqual(shown.returncode, 0, shown.stderr)
        self.assertEqual(json.loads(shown.stdout)['review']['summary'], 'No actionable findings.')
        self.assertNotIn('excluded private transport', shown.stdout)
        payload.update(outcome='mechanical_rejected', provider_invoked=False, provider_seconds=None,
                       review_id=None, phase='mechanical', review=None)
        streamed = cli('record', '--input', '-', input=json.dumps(payload))
        self.assertEqual(streamed.returncode, 0, streamed.stderr)
        summarized = cli('summary', '--json')
        self.assertEqual(summarized.returncode, 0, summarized.stderr)
        counts = json.loads(summarized.stdout)
        self.assertEqual(counts['event_count'], 2)
        self.assertEqual(counts['review_counts']['approved'], 1)
        self.assertEqual(counts['decision_counts'], {'approved': 1, 'mechanical_rejected': 1})
        invalid = cli('record', '--input', '-', input='{"outcome":"invented"}')
        self.assertEqual(invalid.returncode, 2)
        self.assertEqual(json.loads(cli('summary', '--json').stdout)['event_count'], 2)

    def test_malformed_cli_outcome_and_out_of_range_timestamps_fail_with_controlled_diagnostics(self):
        for malformed in ({'outcome': []}, {'outcome': {}}, {'outcome': 'approved', 'started_at': 1e100},
                          {'outcome': 'approved', 'started_at': 10 ** 1000}):
            with self.subTest(malformed=malformed):
                result = subprocess.run([sys.executable, str(ROOT / 'scripts/review_monitor.py'), 'record',
                                         '--input', '-', '--folder', str(self.folder)],
                                        input=json.dumps(malformed), capture_output=True, text=True, encoding='utf-8')
                self.assertEqual(result.returncode, 2)
                self.assertIn('Monitoring data is unavailable or arguments are invalid', result.stderr)
                self.assertNotIn('Traceback', result.stderr)
                self.assertEqual(result.stdout, '')
                self.assertFalse((self.folder / 'events').exists())


if __name__ == '__main__':
    unittest.main()
