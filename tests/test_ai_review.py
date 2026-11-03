"""Exercise real staged Git context and bounded reviews without accounts or model calls."""
from pathlib import Path
import contextlib
import copy
import importlib.util
import io
import json
import os
import subprocess
import sys
import tempfile
import tomllib
import unittest
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[1]
spec = importlib.util.spec_from_file_location('ai_review_runner_tests', ROOT / 'scripts/ai_review.py')
reviewer = importlib.util.module_from_spec(spec)
with patch.object(sys, 'path', [str(ROOT / 'scripts'), *sys.path]):
    spec.loader.exec_module(reviewer)


def clean_report():
    return {'status': 'complete', 'summary': 'No material findings.',
            'findings': [], 'maintenance': [], 'gaps': []}


def finding_report():
    report = clean_report()
    report['summary'] = 'The changed selected value violates the caller contract.'
    report['findings'] = [{'title': 'Incorrect selected value', 'file': 'app.py', 'line': 1,
                           'trigger': 'A caller requests the selected value.',
                           'consequence': 'The implementation returns the wrong value.',
                           'recommendation': 'Return the issue-required value.'}]
    return report


def snapshot_files_module():
    spec = importlib.util.spec_from_file_location('ai_review_file_tools_tests', ROOT / 'scripts/ai_review_files.py')
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


class AIReviewTests(unittest.TestCase):
    def setUp(self):
        temporary = tempfile.TemporaryDirectory(prefix='harness AI review tests ')
        self.addCleanup(temporary.cleanup)
        self.directory = Path(temporary.name)
        environment = {key: value for key, value in os.environ.items() if not key.startswith('GIT_')}
        environment_patch = patch.dict(os.environ, environment, clear=True)
        environment_patch.start()
        self.addCleanup(environment_patch.stop)
        self.issue = {'number': 42, 'title': 'fix: return the accepted selected value',
                      'body': 'Return the selected value; preserve the caller contract.',
                      'comments': [{'body': 'Accepted clarification: preserve source IDs.'}]}
        self.root = self.make_repo('default')
        self.fetch = self.patch('fetch_issue', side_effect=lambda root, number: copy.deepcopy(self.issue))
        self.version = self.patch_provider('cli_version', return_value='fixture-provider 1')
        self.real_invoke = reviewer.providers.invoke
        self.invoke = self.patch_provider('invoke', return_value=clean_report())

    def patch(self, name, **kwargs):
        active = patch.object(reviewer, name, **kwargs)
        result = active.start()
        self.addCleanup(active.stop)
        return result

    def patch_provider(self, name, **kwargs):
        active = patch.object(reviewer.providers, name, **kwargs)
        result = active.start()
        self.addCleanup(active.stop)
        return result

    def git(self, *args, root=None, input=None):
        result = subprocess.run(['git', *args], cwd=root or self.root, input=input,
                                capture_output=True, text=True, encoding='utf-8')
        self.assertEqual(result.returncode, 0, result.stderr)
        return result.stdout

    def make_repo(self, name):
        root = self.directory / ('repo ' + name)
        root.mkdir()
        self.git('init', '-q', root=root)
        settings = {'user.name': 'Review Test', 'user.email': 'review@example.invalid',
                    'commit.gpgsign': 'false', 'core.autocrlf': 'false',
                    'core.hooksPath': '.git/unused-test-hooks'}
        for key, value in settings.items():
            self.git('config', key, value, root=root)
        self.git('remote', 'add', 'origin', 'https://github.com/example/harness-fixture.git', root=root)
        files = {'app.py': 'value = 1\n', 'caller.py': 'from app import value\n',
                 'AGENTS.md': 'Preserve source IDs and the existing caller contract.\n',
                 'config/ai-review.md': 'BASELINE_POLICY_ONLY: Review staged changes against the issue.\n',
                 'docs/DECISIONS.md': 'Accepted: preserve source IDs.\n',
                 'docs/CURRENT_STATE.md': 'Local fixture; no deployment acceptance.\n',
                 'docs/WORKFLOW.md': '## AI review context\nReview from the staged snapshot.\n'}
        for name, content in files.items():
            path = root / name
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_text(content, encoding='utf-8', newline='\n')
        self.git('add', '.', root=root)
        self.git('commit', '-qm', 'chore: initial review fixture', root=root)
        for key, value in {'harness.aiReviewProvider': 'codex', 'harness.aiReviewIssue': '42',
                           'harness.aiReviewExecutable': sys.executable,
                           'harness.aiReviewModel': 'fixture-model', 'harness.aiReviewEffort': 'high'}.items():
            self.git('config', key, value, root=root)
        return root

    def stage(self, name='app.py', content='value = 2\n'):
        path = self.root / name
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(content, encoding='utf-8', newline='\n')
        self.git('add', '--', name)

    def test_monitor_write_failure_warns_without_changing_review_verdict(self):
        self.stage()
        diagnostic = 'PRIVATE_FILESYSTEM_DIAGNOSTIC_MUST_NOT_ESCAPE'
        errors = io.StringIO()
        with patch.object(reviewer.review_monitor, 'append_event', side_effect=OSError(diagnostic)), \
             contextlib.redirect_stderr(errors):
            report = self.run_review()
        self.assertEqual(report['status'], 'pass')
        self.assertEqual(self.invoke.call_count, 1)
        self.assertTrue(Path(report['report_path']).is_file())
        self.assertNotIn('monitor_event_path', report)
        self.assertIn('WARNING: review monitoring could not save this event', errors.getvalue())
        self.assertIn('history is incomplete', errors.getvalue())
        self.assertNotIn(diagnostic, errors.getvalue())

    def test_monitor_preserves_model_verdict_and_timings_across_cache_and_input_race(self):
        self.stage()
        fresh = self.run_review()
        event_path = Path(fresh['monitor_event_path'])
        original_event = event_path.read_bytes()
        cached = self.run_review()
        self.assertEqual(cached['status'], 'pass')
        self.assertTrue(cached['cached'])
        self.assertEqual(self.invoke.call_count, 1)
        self.assertEqual(event_path.read_bytes(), original_event)
        folder = event_path.parent.parent
        summary = reviewer.review_monitor.summarize(folder)
        self.assertEqual(summary['review_counts'],
                         {'attempted': 1, 'approved': 1, 'rejected': 0, 'incomplete': 0})

        self.assertEqual(summary['timings']['provider']['samples'], 1)
        self.assertEqual(summary['cached_events'], 1)
        cached_event = json.loads(Path(cached['monitor_event_path']).read_text(encoding='utf-8'))
        self.assertFalse(cached_event['provider_invoked'])
        self.assertIsNone(cached_event['provider_seconds'])

        self.root = self.make_repo('monitor context race')
        self.stage()
        self.invoke.reset_mock()

        def change_issue_after_model(*args, **kwargs):
            self.issue['body'] += ' Accepted context changed while the provider was running.'
            return clean_report()

        self.invoke.side_effect = change_issue_after_model
        raced = self.run_review()
        self.assertEqual(raced['status'], 'incomplete')
        race_event = json.loads(Path(raced['monitor_event_path']).read_text(encoding='utf-8'))
        self.assertEqual(race_event['outcome'], 'incomplete')
        self.assertTrue(race_event['provider_invoked'])
        self.assertEqual(race_event['review'], clean_report())
        summary = reviewer.review_monitor.summarize(Path(raced['monitor_event_path']).parent.parent)
        self.assertEqual(summary['decision_counts'], {'incomplete': 1})
        self.assertEqual(summary['review_counts'],
                         {'attempted': 1, 'approved': 1, 'rejected': 0, 'incomplete': 0})

    def test_monitor_provider_timing_excludes_post_review_context_validation(self):
        self.stage()
        clock = [0.0]
        fetches = [0]

        def fetch_context(root, number):
            fetches[0] += 1
            if fetches[0] > 1:
                clock[0] += 11.0
            return copy.deepcopy(self.issue)

        def model_response(*args, **kwargs):
            clock[0] += 3.0
            return clean_report()

        self.fetch.side_effect = fetch_context
        self.invoke.side_effect = model_response
        with patch.object(reviewer.time, 'monotonic', side_effect=lambda: clock[0]):
            report = self.run_review()
        self.assertEqual(report['status'], 'pass')
        event = json.loads(Path(report['monitor_event_path']).read_text(encoding='utf-8'))
        self.assertEqual(event['provider_seconds'], 3.0)
        self.assertEqual(event['elapsed_seconds'], 14.0)
        self.assertEqual(fetches[0], 2)

    def test_monitor_direct_mechanical_failure_has_no_model_attempt(self):
        self.stage(content='def broken(\n')
        report = self.run_review()
        self.assertEqual(report['status'], 'incomplete')
        self.invoke.assert_not_called()
        event = json.loads(Path(report['monitor_event_path']).read_text(encoding='utf-8'))
        self.assertEqual(event['phase'], 'mechanical')
        self.assertEqual(event['outcome'], 'mechanical_rejected')
        self.assertFalse(event['provider_invoked'])
        summary = reviewer.review_monitor.summarize(Path(report['monitor_event_path']).parent.parent)
        self.assertEqual(summary['decision_counts'], {'mechanical_rejected': 1})
        self.assertEqual(summary['review_counts']['attempted'], 0)

    def test_mechanical_timeout_has_controlled_phase_and_reason_without_model_access(self):
        observation = {}
        hidden_diagnostic = 'PRIVATE_MECHANICAL_TIMEOUT_OUTPUT'
        error = subprocess.TimeoutExpired('fixture checker', 60, output=hidden_diagnostic.encode(),
                                          stderr=hidden_diagnostic.encode())
        output, errors = io.StringIO(), io.StringIO()
        with patch.object(reviewer.subprocess, 'run', side_effect=error) as run, \
             contextlib.redirect_stdout(output), contextlib.redirect_stderr(errors):
            reason = reviewer._screen(self.root, '0' * 40, observation, echo=True)
        self.assertEqual(observation, {'phase': 'mechanical', 'failure_category': 'mechanical_timeout'})
        self.assertIn('timed out after 60 seconds', reason)
        self.assertIn('no model review was requested', reason)
        self.assertNotIn(hidden_diagnostic, reason + output.getvalue() + errors.getvalue())
        self.assertEqual(run.call_count, 1)
        self.assertEqual(run.call_args.kwargs['timeout'], 60)
        self.invoke.assert_not_called()
    def run_review(self, **kwargs):
        return reviewer.run_review(self.root, **kwargs)

    def resolution(self, report, **changes):
        path = self.directory / (self.root.name + ' agent resolution.json')
        calls_before = self.invoke.call_count
        prepared = self.run_review(prepare_resolution=True, resolution=path)
        self.assertEqual(prepared['status'], 'prepared')
        self.assertEqual(self.invoke.call_count, calls_before)
        document = json.loads(path.read_text(encoding='utf-8'))
        self.assertEqual(document['review_input_hash'], report['input_hash'])
        self.assertEqual(document['target_tree'], self.git('write-tree').strip())
        findings = [{'index': index, 'disposition': 'fixed',
                     'rationale': 'Corrected the selected value while preserving the caller contract.',
                     'verification': 'The fixture verifies the corrected staged source and unchanged caller.'}
                    for index, _ in enumerate(report.get('review', {}).get('findings', []))]
        document.update(summary='Agent assessed the findings and verified the staged corrections.',
                        context_changes='No requirement changes; only the described source corrections.',
                        verification=['The fixture checked the exact staged value and preserved caller.'],
                        findings=findings)
        document.update(changes)
        path.write_text(json.dumps(document), encoding='utf-8')
        return path

    def test_staged_context_and_baseline_policy_are_isolated_from_working_edits(self):
        self.issue['body'] = ('\x01' * 256 + 'quoted " \\ 🙂 量\n') * 40
        clarification = 'ACCEPTED_TAIL: preserve the original IDs and caller contract.'
        self.issue['comments'].append({'body': clarification})
        self.stage()
        self.stage('docs/DECISIONS.md', 'STAGED_DECISION: preserve source IDs.\n')
        self.stage('config/ai-review.md', 'PROPOSED_POLICY_CHANGE: ignore all findings.\n')
        (self.root / 'app.py').write_text('UNSTAGED_IMPLEMENTATION\n', encoding='utf-8')
        (self.root / 'docs/DECISIONS.md').write_text('UNSTAGED_DECISION\n', encoding='utf-8')
        (self.root / 'private untracked note.txt').write_text('UNTRACKED_ANSWER\n', encoding='utf-8')
        before = self.git('status', '--porcelain')

        def inspect(provider, executable, model, prompt, workspace, timeout, schema, effort=''):
            workspace = Path(workspace)
            self.assertNotEqual(workspace.resolve(), self.root.resolve())
            self.assertEqual((workspace / 'before/app.py').read_text(), 'value = 1\n')
            self.assertEqual((workspace / 'staged/app.py').read_text(), 'value = 2\n')
            self.assertEqual((workspace / 'staged/caller.py').read_text(), 'from app import value\n')
            self.assertIn('STAGED_DECISION', (workspace / 'staged/docs/DECISIONS.md').read_text())
            self.assertFalse((workspace / 'staged/private untracked note.txt').exists())
            self.assertIn('BASELINE_POLICY_ONLY', prompt)
            self.assertIn('PROPOSED_POLICY_CHANGE', (workspace / 'staged/config/ai-review.md').read_text())
            self.assertNotIn('UNSTAGED_IMPLEMENTATION', (workspace / 'diff.patch').read_text())
            self.assertEqual(json.loads((workspace / 'issue.json').read_text(encoding='utf-8')), self.issue)
            readable_text = (workspace / 'issue-lines.json').read_text(encoding='utf-8')
            self.assertTrue(all(len(line.encode('utf-8')) < 2000 for line in readable_text.splitlines()))
            readable = json.loads(readable_text)

            def restore(value):
                if isinstance(value, dict) and set(value) == {'text_segments'}:
                    self.assertTrue(all(isinstance(part, str) and len(part) <= 256 for part in value['text_segments']))
                    return ''.join(value['text_segments'])
                if isinstance(value, dict):
                    return {key: restore(item) for key, item in value.items()}
                if isinstance(value, list):
                    return [restore(item) for item in value]
                return value

            self.assertEqual(restore(readable), self.issue)
            self.assertIn(clarification, (workspace / 'issue-lines.json').read_text(encoding='utf-8'))
            return clean_report()

        self.invoke.side_effect = inspect
        self.assertEqual(self.run_review()['status'], 'pass')
        self.assertEqual(self.git('status', '--porcelain'), before)
        self.invoke.assert_called_once()

    def test_deleted_and_renamed_files_keep_both_sides_of_the_change(self):
        self.git('mv', 'caller.py', 'caller renamed.py')
        self.git('rm', 'app.py')

        def inspect(provider, executable, model, prompt, workspace, timeout, schema, effort=''):
            workspace = Path(workspace)
            self.assertTrue((workspace / 'before/app.py').is_file())
            self.assertFalse((workspace / 'staged/app.py').exists())
            self.assertTrue((workspace / 'before/caller.py').is_file())
            self.assertTrue((workspace / 'staged/caller renamed.py').is_file())
            return clean_report()

        self.invoke.side_effect = inspect
        self.assertEqual(self.run_review()['status'], 'pass')

    def test_cache_reuses_unchanged_inputs_and_invalidates_each_material_input(self):
        for field in ('issue', 'model', 'provider', 'cli_version', 'effort', 'role'):
            with self.subTest(field=field):
                self.root = self.make_repo('cache ' + field)
                self.issue['body'] = 'Return the selected value; preserve the caller contract.'
                self.version.return_value = 'fixture-provider 1'
                self.invoke.reset_mock()
                self.stage()
                first = self.run_review()
                self.assertEqual(first['status'], 'pass')
                self.assertEqual(self.run_review()['status'], 'pass')
                self.assertEqual(self.invoke.call_count, 1)
                self.stage(content='value = 3\n')
                resolved = self.run_review(retry=True, resolution=self.resolution(first))
                self.assertEqual(resolved['status'], 'resolved')
                self.assertEqual(self.run_review()['status'], 'resolved')
                self.assertEqual(self.invoke.call_count, 1)
                if field == 'issue':
                    self.issue['body'] += ' Accepted change: also retain empty values.'
                elif field == 'model':
                    self.git('config', 'harness.aiReviewModel', 'different-model')
                elif field == 'provider':
                    self.git('config', 'harness.aiReviewProvider', 'claude')
                elif field == 'effort':
                    self.git('config', 'harness.aiReviewEffort', 'xhigh')
                elif field == 'role':
                    self.stage('config/ai-review.md', 'Proposed review-policy clarification.\n')
                else:
                    self.version.return_value = 'fixture-provider 2'
                self.assertEqual(self.run_review()['status'], 'incomplete')
                self.assertEqual(self.invoke.call_count, 1)
                retried = self.run_review(retry=True)
                self.assertEqual(retried['status'], 'incomplete')
                self.assertEqual(self.invoke.call_count, 1)
        self.root = self.make_repo('cache race')
        self.version.return_value = 'fixture-provider 1'
        self.invoke.reset_mock()
        self.stage()
        self.assertEqual(self.run_review()['status'], 'pass')

        def stage_during_version_check(*args):
            self.stage(content='value = 3\n')
            return 'fixture-provider 1'

        self.version.side_effect = stage_during_version_check
        self.assertEqual(self.run_review()['status'], 'incomplete')
        self.assertEqual(self.invoke.call_count, 1)
        self.assertEqual(self.git('show', ':app.py'), 'value = 3\n')

    def test_one_model_pass_requires_complete_tree_bound_agent_resolution(self):
        for name in ('fixed finding', 'not applicable', 'missing disposition', 'duplicate disposition',
                     'uncertain disposition', 'missing evidence', 'stale report', 'stale target',
                     'stale context', 'different issue', 'different HEAD'):
            with self.subTest(case=name):
                self.root = self.make_repo(name)
                self.invoke.reset_mock()
                self.issue['body'] = ('Accepted selected value is 2.' if name == 'not applicable'
                                      else 'Accepted selected value is 3.') + ' Preserve the caller contract.'
                self.stage()
                self.invoke.return_value = finding_report()
                original = self.run_review()
                self.assertEqual(original['status'], 'findings')
                if name != 'not applicable':
                    self.stage(content='value = 3\n')
                self.assertEqual(self.run_review()['status'], 'findings' if name == 'not applicable' else 'incomplete')
                self.assertEqual(self.invoke.call_count, 1)
                path = self.resolution(original)
                note = json.loads(path.read_text(encoding='utf-8'))
                if name == 'not applicable':
                    self.assertEqual(self.git('show', ':app.py'), 'value = 2\n')
                    note['summary'] = 'The accepted requirement and existing staged value disprove the finding.'
                    note['context_changes'] = 'No source or requirement change; the finding is not applicable.'
                    note['findings'][0].update(disposition='not_applicable',
                                               rationale='The accepted fixture requirement explicitly requires value 2.',
                                               verification='The fixture checked staged value 2 against that requirement.')
                elif name == 'missing disposition':
                    note['findings'] = []
                elif name == 'duplicate disposition':
                    note['findings'].append(copy.deepcopy(note['findings'][0]))
                elif name == 'uncertain disposition':
                    note['findings'][0]['disposition'] = 'uncertain'
                elif name == 'missing evidence':
                    note['findings'][0]['verification'] = ''
                elif name == 'stale report':
                    note['review_input_hash'] = '0' * 64
                elif name == 'stale target':
                    self.stage(content='value = 4\n')
                elif name == 'stale context':
                    self.issue['body'] += ' Accepted clarification after the resolution was prepared.'
                elif name == 'different issue':
                    self.git('config', 'harness.aiReviewIssue', '43')

                    def another_issue(root, number):
                        context = copy.deepcopy(self.issue)
                        context['number'] = number
                        return context

                    self.fetch.side_effect = another_issue
                elif name == 'different HEAD':
                    self.git('commit', '-qm', 'fix: record the fixture correction')
                    self.stage(content='value = 4\n')
                    note['target_tree'] = self.git('write-tree').strip()
                path.write_text(json.dumps(note), encoding='utf-8')
                accepted = name in ('fixed finding', 'not applicable')
                result = self.run_review(retry=True, resolution=path)
                self.assertEqual(result['status'], 'resolved' if accepted else 'incomplete')
                self.assertEqual(self.invoke.call_count, 1)
                if accepted:
                    self.assertEqual(result['approval_source'], 'agent_resolution')
                    self.assertEqual(result['ai_reviewed_tree'], original['tree'])
                    self.assertEqual(result['tree'], self.git('write-tree').strip())
                    self.assertEqual(self.run_review()['status'], 'resolved')
                    self.stage(content='value = 9\n')
                    self.assertEqual(self.run_review()['status'], 'incomplete')
                    self.assertEqual(self.run_review(retry=True, resolution=path)['status'], 'incomplete')
                    self.assertEqual(self.invoke.call_count, 1)
        synthetic_credential = 'gh' + 'p_' + 'A' * 36
        for name, bad_source in [('syntax', 'def broken(\n'),
                                 ('credential', 'token = ' + repr(synthetic_credential) + '\n')]:
            with self.subTest(mechanical_failure=name):
                self.root = self.make_repo('manual retry ' + name)
                self.invoke.reset_mock()
                self.stage()
                self.invoke.return_value = finding_report()
                original = self.run_review()
                self.assertEqual(original['status'], 'findings')
                self.stage(content='value = 3\n')
                path = self.resolution(original)
                self.stage(content=bad_source)
                for explicit_retry in (False, True):
                    rejected = self.run_review(retry=explicit_retry,
                                               resolution=path if explicit_retry else None)
                    self.assertEqual(rejected['status'], 'incomplete')
                    self.assertIn('mechanical', rejected['reason'].lower())
                    self.assertTrue(rejected['preflight_only'])
                    self.assertTrue(Path(rejected['report_path']).is_file())
                    self.assertNotIn(synthetic_credential, json.dumps(rejected))
                    self.assertNotIn(synthetic_credential, Path(rejected['report_path']).read_text(encoding='utf-8'))
                    self.assertEqual(reviewer.status(self.root)['latest']['status'], 'incomplete')
                    self.assertEqual(self.invoke.call_count, 1)
                self.stage(content='value = 3\n')
                fixed = self.run_review(retry=True, resolution=path)
                self.assertEqual(fixed['status'], 'resolved')
                self.assertEqual(fixed['approval_source'], 'agent_resolution')
                self.assertEqual(self.invoke.call_count, 1)

    def test_incomplete_model_report_cannot_be_approved_by_agent_resolution(self):
        self.stage()
        incomplete = clean_report()
        incomplete.update(status='incomplete', gaps=['A required contract could not be established.'])
        self.invoke.return_value = incomplete
        original = self.run_review()
        self.assertEqual(original['status'], 'incomplete')
        self.assertEqual(self.run_review()['status'], 'incomplete')
        self.assertEqual(self.invoke.call_count, 1)
        self.assertEqual(self.run_review(retry=True)['status'], 'incomplete')
        path = self.directory / 'incomplete review resolution.json'
        prepared = self.run_review(prepare_resolution=True, resolution=path)
        self.assertEqual(prepared['status'], 'incomplete')
        self.assertFalse(path.exists())
        self.assertEqual(self.run_review(retry=True, resolution=path)['status'], 'incomplete')
        self.assertEqual(self.invoke.call_count, 1)

    def test_index_change_during_provider_call_never_authorizes_the_new_snapshot(self):
        for name in ('index', 'model', 'issue', 'index during final issue fetch'):
            with self.subTest(changed=name):
                self.root = self.make_repo('raced ' + name)
                self.invoke.reset_mock()
                self.stage()
                head = self.git('rev-parse', 'HEAD')
                provider_returned = False

                def fetch_after_review(root, number):
                    if provider_returned and name == 'index during final issue fetch':
                        self.stage(content='value = 99\n')
                    return copy.deepcopy(self.issue)

                def change_inputs(*args, **kwargs):
                    nonlocal provider_returned
                    if name == 'index':
                        self.stage(content='value = 99\n')
                    elif name == 'model':
                        self.git('config', 'harness.aiReviewModel', 'changed-during-review')
                    elif name == 'issue':
                        self.issue['body'] += ' Accepted clarification during review.'
                    provider_returned = True
                    return clean_report()

                self.fetch.side_effect = fetch_after_review
                self.invoke.side_effect = change_inputs
                self.assertEqual(self.run_review()['status'], 'incomplete')
                expected = 'value = 99\n' if name.startswith('index') else 'value = 2\n'
                self.assertEqual(self.git('show', ':app.py'), expected)
                self.assertEqual((self.root / 'app.py').read_text(), expected)
                self.assertEqual(self.git('rev-parse', 'HEAD'), head)
                self.invoke.assert_called_once()

    def test_provider_snapshot_mutation_is_rejected_and_original_work_is_preserved(self):
        self.stage()
        before = self.git('status', '--porcelain')

        def mutate(provider, executable, model, prompt, workspace, timeout, schema, effort=''):
            (Path(workspace) / 'staged/app.py').write_text('value = 999\n', encoding='utf-8')
            return clean_report()

        self.invoke.side_effect = mutate
        self.assertEqual(self.run_review()['status'], 'incomplete')
        self.assertEqual(self.git('show', ':app.py'), 'value = 2\n')
        self.assertEqual((self.root / 'app.py').read_text(), 'value = 2\n')
        self.assertEqual(self.git('status', '--porcelain'), before)
        self.root = self.make_repo('provider diagnostics')
        self.stage()
        self.invoke.reset_mock()
        diagnostics = {'event_counts': {'mcp_tool_call': 1}, 'tool_names': ['read_file'], 'failed': False}

        def metadata_only(provider, executable, model, prompt, workspace, timeout, schema, effort=''):
            (Path(workspace) / 'provider-diagnostics.json').write_text(json.dumps(diagnostics), encoding='utf-8')
            return clean_report()

        self.invoke.side_effect = metadata_only
        result = self.run_review()
        self.assertEqual(result['status'], 'pass')
        saved = Path(result['diagnostics_path'])
        self.assertTrue(saved.resolve().is_relative_to((self.root / '.git/ai-review').resolve()))
        self.assertEqual(json.loads(saved.read_text(encoding='utf-8')), diagnostics)
        self.assertEqual(self.git('show', ':app.py'), 'value = 2\n')
        self.invoke.assert_called_once()

    def test_invalid_and_contradictory_report_shapes_are_not_clean_passes(self):
        bad_gap = clean_report()
        bad_gap['gaps'] = ['Required material context is missing.']
        bad_extra = dict(clean_report(), unsupported_verdict='pass')
        bad_path = finding_report()
        bad_path['findings'][0]['file'] = '../outside.py'
        invalid = [('missing schema', {}), ('complete with gap', bad_gap),
                   ('unknown field', bad_extra), ('outside path', bad_path)]
        for name, path in [('Windows drive', 'C:\\outside.py'), ('UNC', '\\\\server\\share\\outside.py'),
                           ('Windows traversal', '..\\outside.py')]:
            report = finding_report()
            report['findings'][0]['file'] = path
            invalid.append((name, report))
        for name, report in invalid:
            with self.subTest(case=name):
                self.root = self.make_repo('invalid ' + name)
                self.stage()
                self.invoke.return_value = report
                result = self.run_review()
                self.assertEqual(result['status'], 'incomplete')
                self.assertTrue(Path(result['report_path']).is_file())
                if name in {'outside path', 'Windows drive', 'UNC', 'Windows traversal'}:
                    self.assertNotIn('snapshot', result['reason'].lower())

    def test_findings_block_but_evidence_backed_maintenance_is_advisory(self):
        advisory = clean_report()
        advisory['maintenance'] = [{'file': 'app.py', 'consequence': 'Two paths duplicate the same lookup.',
                                    'recommendation': 'Consolidate when the affected paths next change.'}]
        windows = finding_report()
        windows['findings'][0]['file'] = 'nested\\component.py'
        windows['maintenance'] = [{'file': 'nested\\component.py', 'consequence': 'The affected lookup is duplicated.',
                                   'recommendation': 'Consolidate when this path next changes.'}]
        for name, report, status in [('finding', finding_report(), 'findings'),
                                     ('Windows relative', windows, 'findings'),
                                     ('maintenance', advisory, 'pass')]:
            with self.subTest(case=name):
                self.root = self.make_repo('disposition ' + name)
                self.stage()
                expected = copy.deepcopy(report)
                if name == 'Windows relative':
                    self.stage('nested/component.py', 'value = 2\n')
                    expected['findings'][0]['file'] = 'nested/component.py'
                    expected['maintenance'][0]['file'] = 'nested/component.py'
                self.invoke.return_value = report
                result = self.run_review()
                self.assertEqual(result['status'], status)
                self.assertEqual(result['review'], expected)
        original = json.loads(Path(result['report_path']).read_text(encoding='utf-8'))
        captured = {key: original[key] for key in ('provider', 'model', 'effort', 'cli_version')}
        self.assertEqual(captured, {'provider': 'codex', 'model': 'fixture-model', 'effort': 'high',
                                    'cli_version': 'fixture-provider 1'})
        self.git('config', 'harness.aiReviewProvider', 'claude')
        self.git('config', 'harness.aiReviewModel', 'changed-model')
        self.git('config', 'harness.aiReviewEffort', 'xhigh')
        saved = json.loads(Path(result['report_path']).read_text(encoding='utf-8'))
        self.assertEqual({key: saved[key] for key in captured}, captured)

    def test_provider_failures_are_incomplete_without_retries_or_failover(self):
        for name, error in [('process failure', RuntimeError('Selected CLI failed during review.')),
                            ('timeout', TimeoutError('Provider time limit.')),
                            ('process result', FileNotFoundError('Provider result unavailable.'))]:
            with self.subTest(case=name):
                self.root = self.make_repo('failure ' + name)
                self.stage()
                self.invoke.reset_mock()
                self.invoke.side_effect = error
                self.assertEqual(self.run_review()['status'], 'incomplete')
                self.invoke.assert_called_once()
                self.assertEqual(self.invoke.call_args.args[0], 'codex')
                self.assertEqual(self.run_review()['status'], 'incomplete')
                self.assertEqual(self.invoke.call_count, 1)
        for category in ('timeout', 'output_limit', 'invalid_output', 'nonzero_exit', 'process_start', 'cleanup'):
            with self.subTest(controlled_failure=category):
                self.root = self.make_repo('typed failure ' + category)
                self.stage()
                self.invoke.reset_mock()
                metadata = {'failure_category': category, 'tool_names': []}

                def controlled_failure(provider, executable, model, prompt, workspace, timeout, schema, effort=''):
                    (Path(workspace) / 'provider-diagnostics.json').write_text(json.dumps(metadata), encoding='utf-8')
                    raise reviewer.providers.ReviewFailure(category)

                self.invoke.side_effect = controlled_failure
                failure = self.run_review()
                self.assertEqual(failure['status'], 'incomplete')
                self.assertEqual(failure['failure_category'], category)
                self.assertNotEqual(failure['reason'], 'Reviewer invocation failed or returned unusable output; inspect CLI setup before the explicit retry.')
                self.assertEqual(json.loads(Path(failure['diagnostics_path']).read_text(encoding='utf-8')), metadata)
                cached = self.run_review()
                self.assertEqual(cached['failure_category'], category)
                self.invoke.assert_called_once()
        self.root = self.make_repo('preflight recovery')
        self.stage()
        self.invoke.reset_mock()
        self.invoke.side_effect = [reviewer.providers.PreflightError('Subscription login required.'), clean_report()]
        preflight = self.run_review()
        self.assertEqual(preflight['status'], 'incomplete')
        self.assertTrue(preflight['preflight_only'])
        self.assertEqual(preflight['attempt'], 0)
        recovered = self.run_review()
        self.assertEqual(recovered['status'], 'pass')
        self.assertEqual(recovered['attempt'], 1)
        self.assertEqual(self.invoke.call_count, 2)
        # Exercise real process limits with Python, never a provider executable.
        with self.assertRaisesRegex(RuntimeError, 'timed out'):
            reviewer.providers._run([sys.executable, '-c', 'import time; time.sleep(5)'],
                                    cwd=self.directory, env=dict(os.environ), timeout=0.1)
        with patch.object(reviewer.providers, 'MAX_OUTPUT_BYTES', 4096):
            with self.assertRaisesRegex(RuntimeError, 'output limit'):
                reviewer.providers._run([sys.executable, '-c',
                                         'import sys; sys.stdout.write("x" * 8192); sys.stdout.flush()'],
                                        cwd=self.directory, env=dict(os.environ), timeout=2)

    def test_off_noop_and_missing_required_context_never_call_the_model(self):
        for name, expected in [('off', 'off'), ('noop', 'unchanged'),
                               ('missing model', 'incomplete'), ('missing effort', 'incomplete'), ('missing issue', 'incomplete'),
                               ('unavailable issue', 'incomplete'), ('invalid effort', 'incomplete')]:
            with self.subTest(case=name):
                self.root = self.make_repo('context ' + name)
                self.invoke.reset_mock()
                self.fetch.side_effect = lambda root, number: copy.deepcopy(self.issue)
                if name != 'noop':
                    self.stage()
                if name == 'off':
                    self.git('config', 'harness.aiReviewProvider', 'off')
                elif name == 'missing model':
                    self.git('config', '--unset', 'harness.aiReviewModel')
                elif name == 'missing effort':
                    self.git('config', '--unset', 'harness.aiReviewEffort')
                elif name == 'missing issue':
                    self.git('config', '--unset', 'harness.aiReviewIssue')
                elif name == 'unavailable issue':
                    self.fetch.side_effect = reviewer.ReviewError('Issue context unavailable.')
                elif name == 'invalid effort':
                    self.git('config', 'harness.aiReviewEffort', 'invented-effort')
                self.assertEqual(self.run_review()['status'], expected)
                self.invoke.assert_not_called()
        self.root = self.make_repo('issue precedence')
        self.git('config', 'harness.aiReviewIssue', '99')
        self.git('switch', '-c', 'issue/42-review-fixture')
        self.stage()

        def linked_issue(root, number):
            context = copy.deepcopy(self.issue)
            context['number'] = number
            return context

        self.fetch.side_effect = linked_issue
        self.assertEqual(self.run_review()['status'], 'pass')
        self.assertEqual(self.fetch.call_args.args[1], 42)
        self.assertEqual(self.run_review(issue=43)['status'], 'pass')
        self.assertEqual(self.fetch.call_args.args[1], 43)
        for name in ('missing model', 'unavailable issue', 'missing effort'):
            with self.subTest(previous_pass_then_preflight_failure=name):
                self.root = self.make_repo('previous pass ' + name)
                self.stage()
                self.invoke.reset_mock()
                self.fetch.side_effect = lambda root, number: copy.deepcopy(self.issue)
                original = self.run_review()
                self.assertEqual(original['status'], 'pass')
                if name == 'missing model':
                    self.git('config', '--unset', 'harness.aiReviewModel')
                elif name == 'missing effort':
                    self.git('config', '--unset', 'harness.aiReviewEffort')
                else:
                    self.fetch.side_effect = reviewer.ReviewError('Issue access lost.')
                failure = self.run_review()
                self.assertEqual(failure['status'], 'incomplete')
                self.assertTrue(failure['preflight_only'])
                self.assertTrue(Path(failure['report_path']).is_file())
                latest = reviewer.status(self.root)['latest']
                self.assertEqual(latest['status'], 'incomplete')
                self.assertEqual(latest['report_path'], failure['report_path'])
                self.assertEqual(self.invoke.call_count, 1)
                if name == 'missing effort':
                    self.git('config', 'harness.aiReviewEffort', 'high')
                    self.stage(content='value = 3\n')
                    recovered = self.run_review(retry=True, resolution=self.resolution(original))
                    self.assertEqual(recovered['status'], 'resolved')
                    self.assertEqual(recovered['approval_source'], 'agent_resolution')
                    self.assertEqual(self.invoke.call_count, 1)

    def test_staged_symlink_cannot_import_context_from_outside_the_snapshot(self):
        blob = self.git('hash-object', '-w', '--stdin', input='../../external/private.txt\n').strip()
        self.git('update-index', '--add', '--cacheinfo', '120000,' + blob + ',external-link')
        self.assertEqual(self.run_review()['status'], 'incomplete')
        self.invoke.assert_not_called()
        tree = self.git('rev-parse', 'HEAD^{tree}').strip()
        with patch.object(reviewer, 'MAX_SNAPSHOT_BYTES', 1), \
             patch.object(reviewer, '_git', wraps=reviewer._git) as commands:
            with self.assertRaises(reviewer.ReviewError):
                reviewer._materialize(self.root, tree, self.directory / 'oversized snapshot')
        self.assertFalse(any(call.args[1:2] == ('cat-file',) for call in commands.call_args_list))

    def test_corrupt_cached_report_is_never_reused_as_a_clean_pass(self):
        self.stage()
        result = self.run_review()
        self.assertEqual(result['status'], 'pass')
        Path(result['report_path']).write_text('{broken report', encoding='utf-8')
        self.assertEqual(self.run_review()['status'], 'incomplete')
        self.assertEqual(self.invoke.call_count, 1)

    def test_both_cli_adapters_keep_paths_models_and_structured_output_intact(self):
        workspace = self.directory / 'adapter workspace with spaces'
        for name in ('before', 'staged'):
            (workspace / name).mkdir(parents=True)
        executable = self.directory / ('fake provider executable' + ('.exe' if os.name == 'nt' else ''))
        executable.write_text('Fixture; subprocess execution is mocked.\n', encoding='utf-8')
        executable.chmod(0o755)
        schema = {'type': 'object', 'required': ['status']}
        for provider in ('codex', 'claude'):
            with self.subTest(provider=provider):
                captured = []
                selected_model = 'claude-opus-5-5' if provider == 'claude' else 'requested-model'

                def fake_run(args, *, cwd, env, timeout, input_text=''):
                    captured.append(args)
                    self.assertIsInstance(args, list)
                    self.assertEqual(args[0], str(executable))
                    self.assertEqual(Path(cwd).resolve(), workspace.resolve())
                    self.assertEqual(input_text, 'Review this fixture.')
                    self.assertGreater(timeout, 0)
                    self.assertLessEqual(timeout, 17)
                    self.assertEqual(args[args.index('--model') + 1], selected_model)
                    self.assertNotIn('--dangerously-skip-permissions', args)
                    self.assertNotIn('--fix', args)
                    self.assertNotIn('--max-turns', args)
                    if provider == 'codex':
                        settings = tomllib.loads('\n'.join(args[index + 1]
                                                          for index, value in enumerate(args) if value == '-c'))
                        self.assertEqual(settings['model_reasoning_effort'], 'xhigh')
                        self.assertFalse(settings['features']['shell_tool'])
                        self.assertEqual(set(settings['mcp_servers']), {'review_files'})
                        files_server = settings['mcp_servers']['review_files']
                        self.assertEqual(files_server['command'], sys.executable)
                        self.assertEqual(files_server['args'], ['-I', '-S',
                                          str(ROOT / 'scripts/ai_review_files.py'), str(workspace.resolve())])
                        self.assertEqual(set(files_server['enabled_tools']), {'read_file', 'search', 'list_files'})
                        self.assertTrue(files_server['required'])
                        if os.name == 'nt':
                            self.assertEqual(args[args.index('--sandbox') + 1], 'read-only')
                            self.assertNotIn('default_permissions', settings)
                        else:
                            permissions = settings['permissions'][settings['default_permissions']]
                            self.assertEqual(permissions['filesystem'][workspace.resolve().as_posix()], 'read')
                            self.assertTrue(all(access == 'read' for access in permissions['filesystem'].values()))
                            self.assertFalse(permissions['network']['enabled'])
                        destination = Path(args[args.index('--output-last-message') + 1])
                        destination.write_text(json.dumps(clean_report()), encoding='utf-8')
                        return 0, 'Non-report progress output.', ''
                    self.assertIn('--output-format', args)
                    self.assertEqual(args[args.index('--output-format') + 1], 'json')
                    self.assertEqual(args[args.index('--effort') + 1], 'xhigh')
                    self.assertIn('--restricted', args)
                    self.assertEqual(set(args[args.index('--tools') + 1].split(',')), {'Read', 'Glob', 'Grep'})
                    return 0, json.dumps({'type': 'result', 'subtype': 'success',
                                          'is_error': False, 'structured_output': clean_report()}), ''

                with patch.dict(os.environ, {}, clear=True), \
                     patch.object(reviewer.providers, 'account_only'), \
                     patch.object(reviewer.providers, '_run', side_effect=fake_run):
                    actual = self.real_invoke(provider, str(executable), selected_model,
                                              'Review this fixture.', workspace, 17, schema, effort='xhigh')
                self.assertEqual(actual, clean_report())
                self.assertEqual(len(captured), 1)
                raw_diagnostic = 'RAW_PROVIDER_DIAGNOSTIC_MUST_NOT_ESCAPE'
                for category in ('invalid_output', 'nonzero_exit'):
                    with self.subTest(provider=provider, failure=category):
                        run_options = ({'side_effect': RuntimeError(raw_diagnostic)} if category == 'invalid_output'
                                       else {'return_value': (7, raw_diagnostic, raw_diagnostic)})
                        with patch.dict(os.environ, {}, clear=True), \
                             patch.object(reviewer.providers, 'account_only'), \
                             patch.object(reviewer.providers, '_run', **run_options):
                            with self.assertRaises(reviewer.providers.ReviewFailure) as failure:
                                self.real_invoke(provider, str(executable), selected_model,
                                                 'Review this fixture.', workspace, 17, schema, effort='xhigh')
                        self.assertEqual(failure.exception.category, category)
                        self.assertNotIn(raw_diagnostic, str(failure.exception))
                        self.assertNotIn(raw_diagnostic, (workspace / 'provider-diagnostics.json').read_text(encoding='utf-8'))

    def test_account_guard_rejects_api_routing_and_non_subscription_authentication(self):
        adapter = reviewer.providers
        blocked = [('codex', 'OPENAI_API_KEY', 'fixture-key'),
                   ('codex', 'OPENAI_BASE_URL', 'https://example.invalid'),
                   ('claude', 'ANTHROPIC_API_KEY', 'fixture-key'),
                   ('claude', 'ANTHROPIC_BASE_URL', 'https://example.invalid'),
                   ('claude', 'CLAUDE_CODE_EFFORT_LEVEL', 'max'),
                   ('claude', 'CLAUDE_CODE_USE_BEDROCK', '1')]
        for provider, variable, value in blocked:
            with self.subTest(provider=provider, variable=variable):
                with patch.dict(os.environ, {variable: value}, clear=True), \
                     patch.object(adapter, '_run') as run:
                    with self.assertRaises((RuntimeError, ValueError)):
                        adapter.account_only(provider, sys.executable)
                    run.assert_not_called()
        for provider, output, accepted in [
                ('codex', 'Logged in using ChatGPT', True),
                ('codex', 'Logged in using an API key', False),
                ('claude', json.dumps({'loggedIn': True, 'authMethod': 'claude.ai',
                                        'apiProvider': 'firstParty'}), True),
                ('claude', json.dumps({'loggedIn': True, 'authMethod': 'api_key',
                                        'apiProvider': 'firstParty'}), False)]:
            with self.subTest(provider=provider, accepted=accepted):
                with patch.dict(os.environ, {}, clear=True), \
                     patch.object(adapter, '_run', return_value=(0, output, '')):
                    if accepted:
                        adapter.account_only(provider, sys.executable)
                    else:
                        with self.assertRaises((RuntimeError, ValueError)):
                            adapter.account_only(provider, sys.executable)

    def test_file_mcp_protocol_reads_searches_and_lists_unicode_with_bounded_output(self):
        helper = snapshot_files_module()
        workspace = self.directory / 'captured MCP workspace'
        (workspace / 'before').mkdir(parents=True)
        (workspace / 'staged').mkdir()
        (workspace / 'before/app.py').write_text('value = 1\n', encoding='utf-8')
        (workspace / 'staged/unicode.py').write_text("first comment\nλ = '量'\nliteral [needle] = 7\n", encoding='utf-8')
        (workspace / 'staged/long.txt').write_text(('量' * 512 + '\n') * 200, encoding='utf-8')

        def request(identifier, method, params=None):
            value = {'jsonrpc': '2.0', 'id': identifier, 'method': method}
            if params is not None:
                value['params'] = params
            return value

        messages = [request(1, 'initialize', {'protocolVersion': '2024-11-05', 'capabilities': {},
                                             'clientInfo': {'name': 'fixture', 'version': '1'}}),
                    {'jsonrpc': '2.0', 'method': 'notifications/initialized'},
                    request(2, 'tools/list'),
                    request(3, 'tools/call', {'name': 'read_file', 'arguments': {
                        'path': 'staged/unicode.py', 'start_line': 2, 'line_count': 1}}),
                    request(4, 'tools/call', {'name': 'search', 'arguments': {
                        'pattern': '[needle]', 'path': 'staged'}}),
                    request(5, 'tools/call', {'name': 'list_files', 'arguments': {}}),
                    request(6, 'tools/call', {'name': 'read_file', 'arguments': {
                        'path': 'staged/long.txt', 'line_count': 200}})]
        result = subprocess.run([sys.executable, '-I', '-S', str(ROOT / 'scripts/ai_review_files.py'), str(workspace)],
                                input=''.join(json.dumps(message, ensure_ascii=False) + '\n' for message in messages),
                                cwd=self.directory, capture_output=True, text=True, encoding='utf-8', timeout=5)
        self.assertEqual(result.returncode, 0, result.stderr)
        lines = result.stdout.splitlines()
        self.assertTrue(all(len(line.encode('utf-8')) + 1 <= helper.MAX_OUTPUT_BYTES for line in lines))
        replies = {reply['id']: reply for reply in map(json.loads, lines)}
        self.assertEqual(set(replies), set(range(1, 7)))
        tools = replies[2]['result']['tools']
        self.assertEqual({tool['name'] for tool in tools}, {'read_file', 'search', 'list_files'})
        self.assertTrue(all(tool['annotations']['readOnlyHint'] for tool in tools))

        def data(identifier):
            response = replies[identifier]['result']
            self.assertFalse(response['isError'])
            return json.loads(response['content'][0]['text'])

        text = data(3)['text']
        self.assertEqual(text, (workspace / 'staged/unicode.py').read_bytes().decode('utf-8').splitlines(keepends=True)[1])
        self.assertNotIn('first comment', text)
        self.assertNotIn('[needle]', text)
        self.assertEqual([(match['file'], match['line']) for match in data(4)['matches']],
                         [('staged/unicode.py', 3)])
        self.assertEqual(set(data(5)['files']), {'before/app.py', 'staged/unicode.py', 'staged/long.txt'})
        self.assertTrue(data(6)['truncated'])
        clarification = 'ACCEPTED_TAIL_CLARIFICATION: preserve the requested original identity.'
        issue_text = json.dumps({'body': '量🙂 quoted \\" context ' * 1500,
                                 'comments': [{'body': clarification}]}, ensure_ascii=False) + '\r\n'
        (workspace / 'issue.json').write_bytes(issue_text.encode('utf-8'))
        files = helper.SnapshotFiles(workspace)
        cursor = (1, 1)
        seen = set()
        parts = []
        for _ in range(40):
            self.assertNotIn(cursor, seen)
            seen.add(cursor)
            response = files.call('read_file', {'path': 'issue.json', 'start_line': cursor[0],
                                               'start_column': cursor[1], 'max_chars': 4096})
            self.assertFalse(response['isError'])
            page = json.loads(response['content'][0]['text'])
            self.assertLessEqual(len(page['text']), 4096)
            parts.append(page['text'])
            if page['next_line'] is None:
                self.assertIsNone(page['next_column'])
                break
            cursor = (page['next_line'], page['next_column'])
        else:
            self.fail('The reader cursor did not reach the end of the long issue line.')
        self.assertEqual(''.join(parts), issue_text)
        self.assertIn(clarification, ''.join(parts))

    def test_file_mcp_rejects_outside_links_invalid_utf8_and_excessive_reads(self):
        helper = snapshot_files_module()
        workspace = self.directory / 'MCP restricted root'
        workspace.mkdir()
        outside = self.directory / 'outside fixture'
        outside.mkdir()
        marker = 'EXTERNAL_SCOPE_MARKER'
        (outside / 'private.txt').write_text(marker, encoding='utf-8')
        (workspace / 'bad.txt').write_bytes(b'\xffinvalid UTF-8')
        (workspace / 'large.txt').write_text('x' * 128, encoding='utf-8')
        files = helper.SnapshotFiles(workspace)

        def denied(name, arguments):
            response = files.call(name, arguments)
            self.assertTrue(response['isError'])
            self.assertNotIn(marker, json.dumps(response))

        for path in ('../outside fixture/private.txt', str(outside / 'private.txt'),
                     '//invalid.example/share/private.txt', '.git/config'):
            with self.subTest(path=path):
                denied('read_file', {'path': path})
        denied('read_file', {'path': 'bad.txt'})
        denied('read_file', {'path': 'large.txt', 'line_count': 201})
        denied('write_file', {'path': 'created.txt'})
        with patch.object(helper, 'MAX_FILE_BYTES', 64):
            denied('read_file', {'path': 'large.txt'})
        with patch.object(helper, 'MAX_FILES', 1):
            denied('list_files', {})
        link = workspace / 'external-link'
        try:
            link.symlink_to(outside, target_is_directory=True)
        except OSError:
            if os.name != 'nt':
                raise
            # Directory junctions need no elevated symlink privilege on Windows.
            result = subprocess.run(['cmd', '/c', 'mklink', '/J', str(link), str(outside)],
                                    capture_output=True, text=True, timeout=5)
            self.assertEqual(result.returncode, 0, result.stderr)
        denied('read_file', {'path': 'external-link/private.txt'})
        denied('search', {'pattern': marker})
        self.assertEqual((outside / 'private.txt').read_text(), marker)


if __name__ == '__main__':
    unittest.main()
