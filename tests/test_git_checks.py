"""Exercise the real Git index and installed hooks, including unstaged counterexamples."""
from pathlib import Path
import json
import os
import shutil
import subprocess
import sys
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]


class GitChecksTests(unittest.TestCase):
    def setUp(self):
        self.temporary = tempfile.TemporaryDirectory(prefix='harness-hook-test-')
        self.addCleanup(self.temporary.cleanup)
        self.root = Path(self.temporary.name)
        self.env = {key: value for key, value in os.environ.items() if not key.startswith('GIT_')}
        self.git('init', '-q')
        for key, value in [('user.name', 'Hook Test'), ('user.email', 'hook-test@example.invalid'), ('commit.gpgsign', 'false'), ('core.autocrlf', 'false')]:
            self.git('config', key, value)
        (self.root / 'scripts').mkdir()
        for name in ('git_checks.py', 'install_hooks.py', 'ai_review.py', 'ai_review_providers.py', 'ai_review_files.py', 'review_monitor.py'):
            shutil.copy2(ROOT / 'scripts' / name, self.root / 'scripts' / name)
        shutil.copytree(ROOT / '.githooks', self.root / '.githooks')
        (self.root / 'README.md').write_text('Fixture\n', encoding='utf-8')
        self.git('add', '.')
        hooks = ['.githooks/' + name for name in ('pre-commit', 'pre-merge-commit', 'commit-msg', 'pre-push')]
        self.assertEqual(self.git('update-index', '--chmod=+x', '--', *hooks).returncode, 0)
        result = self.git('commit', '-qm', 'chore: initial fixture')
        self.assertEqual(result.returncode, 0, result.stderr)

    def git(self, *args):
        return subprocess.run(['git', *args], cwd=self.root, env=self.env, capture_output=True, text=True, encoding='utf-8')

    def write_stage(self, name, value):
        (self.root / name).write_text(value, encoding='utf-8', newline='\n')
        self.git('add', '--', name)

    def check(self, stage='pre-commit', *args, input=None):
        return subprocess.run([sys.executable, str(self.root / 'scripts/git_checks.py'), stage, *args], cwd=self.root, env=self.env, input=input, capture_output=True, text=True, encoding='utf-8')

    def install(self):
        return subprocess.run([sys.executable, str(self.root / 'scripts/install_hooks.py')], cwd=self.root, env=self.env, capture_output=True, text=True, encoding='utf-8')

    def test_unstaged_fix_cannot_hide_broken_staged_python(self):
        self.write_stage('example.py', 'def broken(\n')
        (self.root / 'example.py').write_text('value = 1\n')
        result = self.check()
        self.assertNotEqual(result.returncode, 0)
        self.assertIn('example.py', result.stderr)

    def test_unstaged_breakage_does_not_change_a_valid_staged_snapshot(self):
        self.write_stage('example.py', 'value = 1\n')
        (self.root / 'example.py').write_text('def broken(\n')
        result = self.check()
        self.assertEqual(result.returncode, 0, result.stderr)

    def test_frozen_mechanical_tree_cannot_be_replaced_by_a_later_index_fix(self):
        self.write_stage('example.py', 'def broken(\n')
        frozen = self.git('write-tree').stdout.strip()
        self.write_stage('example.py', 'value = 1\n')
        result = self.check('pre-commit', '--tree', frozen)
        self.assertNotEqual(result.returncode, 0)
        self.assertIn('invalid py syntax', result.stderr)
        self.assertEqual(self.check().returncode, 0)

    def test_frozen_tree_checks_whitespace_before_the_first_commit(self):
        with tempfile.TemporaryDirectory(prefix='harness-unborn-hook-') as directory:
            root = Path(directory)
            def git(*args):
                return subprocess.run(['git', *args], cwd=root, env=self.env, capture_output=True, text=True)
            git('init', '-q')
            git('config', 'core.autocrlf', 'false')
            (root / 'example.py').write_text('value = 1  \n')
            git('add', '.')
            frozen = git('write-tree').stdout.strip()
            result = subprocess.run([sys.executable, str(self.root / 'scripts/git_checks.py'), 'pre-commit', '--tree', frozen],
                                    cwd=root, env=self.env, capture_output=True, text=True)
            self.assertNotEqual(result.returncode, 0)
            self.assertIn('whitespace', result.stderr)

    def test_known_text_null_bytes_and_utf16_are_rejected_from_the_index(self):
        for name, payload in [('example.py', b'value = 1\0broken'),
                              ('example.json', '{"value": 1}\n'.encode('utf-16')),
                              ('example.txt', b'valid prefix' + b' ' * 8192 + b'\0')]:
            with self.subTest(name=name):
                (self.root / name).write_bytes(payload)
                self.git('add', '--', name)
                result = self.check()
                self.assertNotEqual(result.returncode, 0)
                self.assertIn(name, result.stderr)
                self.assertIn('expected UTF-8 text without NUL bytes', result.stderr)
                self.git('reset', '-q', 'HEAD', '--', name)

    def test_binary_files_with_null_bytes_remain_allowed(self):
        (self.root / 'example.png').write_bytes(b'\x89PNG\r\n\x1a\n\0binary data')
        self.git('add', '--', 'example.png')
        result = self.check()
        self.assertEqual(result.returncode, 0, result.stderr)

    def test_credential_detection_never_echoes_the_value(self):
        credential = 'gh' + 'p_' + 'A' * 36
        self.write_stage('example.txt', credential + '\n')
        result = self.check()
        self.assertNotEqual(result.returncode, 0)
        self.assertNotIn(credential, result.stdout + result.stderr)
        self.assertIn('value withheld', result.stderr)

    def test_invalid_json_and_javascript_are_rejected(self):
        for name, value in [('example.json', '{"unfinished":\n'), ('example.js', 'function broken( {\n'), ('nonfinite.json', '{"value":NaN}\n')]:
            with self.subTest(name=name):
                self.write_stage(name, value)
                result = self.check()
                self.assertNotEqual(result.returncode, 0)
                self.assertIn(name, result.stderr)

    def test_conflict_markers_are_rejected_without_echoing_content(self):
        self.write_stage('conflict.md', '<' * 7 + ' branch\nPending content\n')
        result = self.check()
        self.assertNotEqual(result.returncode, 0)
        self.assertIn('unresolved conflict marker', result.stderr)
        self.assertNotIn('Pending content', result.stderr)

    def test_actual_precommit_hook_prevents_an_invalid_commit(self):
        self.assertEqual(self.install().returncode, 0)
        before = self.git('rev-parse', 'HEAD').stdout
        self.assertEqual(self.git('config', 'harness.aiReviewTimeout', 'invalid-timeout').returncode, 0)
        self.write_stage('example.py', 'def broken(\n')
        result = self.git('commit', '-m', 'fix: reject invalid syntax')
        self.assertNotEqual(result.returncode, 0)
        self.assertEqual(self.git('rev-parse', 'HEAD').stdout, before)
        self.assertIn('invalid py syntax', result.stderr)
        events = list((self.root / '.git/ai-review/monitor/events').glob('*.json'))
        self.assertEqual(len(events), 1)
        recorded = json.loads(events[0].read_text(encoding='utf-8'))
        self.assertEqual(recorded['outcome'], 'mechanical_rejected')
        self.assertFalse(recorded['provider_invoked'])
        self.assertEqual(recorded['failure_category'], 'mechanical_rejection')
        self.assertEqual(self.git('config', '--unset', 'harness.aiReviewTimeout').returncode, 0)
        self.write_stage('example.py', 'value = 1\n')
        accepted = self.git('commit', '-m', 'fix: accept mechanically valid content')
        self.assertEqual(accepted.returncode, 0, accepted.stderr)
        console = accepted.stdout + accepted.stderr  # Git forwards hook output to stderr.
        self.assertIn('PASS: checked', console)
        self.assertIn('AI REVIEW OFF', console)
        self.assertLess(console.index('PASS: checked'), console.index('AI REVIEW OFF'))

    def test_actual_hook_runs_one_ai_pass_then_reuses_agent_resolution(self):
        # Stub only the external issue/provider boundary in this disposable repo.
        shutil.copy2(ROOT / 'scripts/ai_review.py', self.root / 'scripts/ai_review_core.py')
        report = self.root / 'fixture-review.json'
        calls = self.root / 'fixture-review-calls.txt'
        clean = {'status': 'complete', 'summary': 'Fixture review.', 'findings': [], 'maintenance': [], 'gaps': []}
        finding = dict(clean, findings=[{'title': 'Selected value is incorrect', 'file': 'example.py', 'line': 1,
            'trigger': 'Read the selected value.', 'consequence': 'The caller gets the wrong value.',
            'recommendation': 'Use the accepted value.'}])
        report.write_text(json.dumps(finding), encoding='utf-8')
        wrapper = (
            'from pathlib import Path\nimport json\nimport ai_review_core as core\n'
            'core.fetch_issue = lambda root, number: {"number": number, "title": "Fixture", "body": "Use the accepted value.", "comments": []}\n'
            'core.providers.cli_version = lambda *args: "fixture 1"\n'
            'def invoke(*args, **kwargs):\n'
            '    calls = Path(' + repr(str(calls)) + ')\n'
            '    calls.write_text(str(int(calls.read_text()) + 1) if calls.exists() else "1")\n'
            '    return json.loads(Path(' + repr(str(report)) + ').read_text(encoding="utf-8"))\n'
            'core.providers.invoke = invoke\nraise SystemExit(core.main())\n')
        (self.root / 'scripts/ai_review.py').write_text(wrapper, encoding='utf-8')
        (self.root / 'config').mkdir()
        (self.root / 'config/ai-review.md').write_text('Review the selected value against the issue.\n')
        self.git('add', 'config/ai-review.md')
        self.assertEqual(self.git('commit', '-qm', 'chore: fixture review policy').returncode, 0)
        self.assertEqual(self.install().returncode, 0)
        self.git('remote', 'add', 'origin', 'https://github.com/example/harness-fixture.git')
        self.git('config', 'harness.aiReviewProvider', 'codex')
        self.git('config', 'harness.aiReviewIssue', '42')
        self.git('config', 'harness.aiReviewModel', 'fixture-model')
        self.git('config', 'harness.aiReviewEffort', 'high')
        self.git('config', 'harness.aiReviewExecutable', sys.executable)
        self.write_stage('example.py', 'def broken(\n')
        self.assertNotEqual(self.git('commit', '-m', 'fix: fixture').returncode, 0)
        self.assertFalse(calls.exists())
        self.write_stage('example.py', 'value = 2\n')
        before = self.git('rev-parse', 'HEAD').stdout
        rejected = self.git('commit', '-m', 'fix: fixture')
        self.assertNotEqual(rejected.returncode, 0)
        self.assertIn('Selected value is incorrect', rejected.stdout + rejected.stderr)
        self.assertEqual(self.git('rev-parse', 'HEAD').stdout, before)
        self.assertEqual(calls.read_text(), '1')
        self.assertNotEqual(self.git('commit', '-m', 'fix: fixture').returncode, 0)
        self.assertEqual(calls.read_text(), '1')
        self.write_stage('example.py', 'value = 3\n')
        resolution = self.root / 'fixture-resolution.json'
        prepared = subprocess.run([sys.executable, str(self.root / 'scripts/ai_review.py'), 'prepare-resolution', '--resolution', str(resolution)],
                                  cwd=self.root, env=self.env, capture_output=True, text=True, encoding='utf-8')
        self.assertEqual(prepared.returncode, 0, prepared.stderr + prepared.stdout)
        record = json.loads(resolution.read_text(encoding='utf-8'))
        record.update(summary='Use the accepted selected value.', context_changes='No material context changes.',
                      verification=['Confirmed the staged value and mechanical checks.'],
                      findings=[{'index': 0, 'disposition': 'fixed', 'rationale': 'The staged correction uses value 3.',
                                 'verification': 'Checked example.py in the corrected Git tree.'}])
        resolution.write_text(json.dumps(record), encoding='utf-8')
        retry = subprocess.run([sys.executable, str(self.root / 'scripts/ai_review.py'), 'retry', '--resolution', str(resolution)],
                               cwd=self.root, env=self.env, capture_output=True, text=True, encoding='utf-8')
        self.assertEqual(retry.returncode, 0, retry.stderr + retry.stdout)
        self.assertIn('RESOLVED BY CODING AGENT', retry.stdout)
        self.assertEqual(calls.read_text(), '1')
        accepted = self.git('commit', '-m', 'fix: fixture')
        self.assertEqual(accepted.returncode, 0, accepted.stderr + accepted.stdout)
        self.assertEqual(calls.read_text(), '1')
        summary = subprocess.run([sys.executable, str(self.root / 'scripts/review_monitor.py'),
                                  'summary', '--json'], cwd=self.root, env=self.env,
                                 capture_output=True, text=True, encoding='utf-8')
        self.assertEqual(summary.returncode, 0, summary.stderr)
        counts = json.loads(summary.stdout)
        self.assertEqual(counts['review_counts'],
                         {'attempted': 1, 'approved': 0, 'rejected': 1, 'incomplete': 0})
        self.assertEqual(counts['decision_counts']['mechanical_rejected'], 1)
        self.assertEqual(counts['decision_counts']['rejected'], 2)
        self.assertEqual(counts['decision_counts']['agent_resolved'], 2)
        self.assertEqual(counts['prepared_events'], 1)

    def test_actual_commit_message_hook_checks_convention_and_issue_reference(self):
        self.assertEqual(self.install().returncode, 0)
        self.git('switch', '-c', 'issue/12-hook-test')
        self.write_stage('example.py', 'value = 1\n')
        self.assertNotEqual(self.git('commit', '-m', 'misc changes').returncode, 0)
        self.assertNotEqual(self.git('commit', '-m', 'fix: example').returncode, 0)
        result = self.git('commit', '-m', 'fix: example', '-m', 'Refs: #12')
        self.assertEqual(result.returncode, 0, result.stderr)

    def test_installer_is_idempotent_and_preserves_other_configuration(self):
        self.assertEqual(self.install().returncode, 0)
        self.assertEqual(self.install().returncode, 0)
        self.git('config', 'core.hooksPath', 'other-hooks')
        result = self.install()
        self.assertNotEqual(result.returncode, 0)
        self.assertEqual(self.git('config', '--get', 'core.hooksPath').stdout.strip(), 'other-hooks')

    def test_template_tracks_executable_hooks_for_posix_clones(self):
        result = subprocess.run(['git', 'ls-files', '--stage', '-z', '--', '.githooks'],
                                cwd=ROOT, env=self.env, capture_output=True)
        self.assertEqual(result.returncode, 0, result.stderr)
        modes = {row.split(b'\t', 1)[1].decode('utf-8'): row.split()[0].decode('ascii')
                 for row in result.stdout.split(b'\0') if row}
        for name in ('pre-commit', 'pre-merge-commit', 'commit-msg', 'pre-push'):
            self.assertEqual(modes.get('.githooks/' + name), '100755')

    def test_nonexecutable_hook_mode_is_rejected_from_index_and_captured_tree(self):
        self.assertEqual(self.git('update-index', '--chmod=-x', '--', '.githooks/pre-push').returncode, 0)
        captured = self.git('write-tree').stdout.strip()
        rejected = self.check()
        self.assertNotEqual(rejected.returncode, 0)
        self.assertIn('executable mode 100755', rejected.stderr)
        self.assertEqual(self.git('update-index', '--chmod=+x', '--', '.githooks/pre-push').returncode, 0)
        self.assertEqual(self.check().returncode, 0)
        rejected = self.check('pre-commit', '--tree', captured)
        self.assertNotEqual(rejected.returncode, 0)
        self.assertIn('executable mode 100755', rejected.stderr)

    def test_clean_install_preserves_tracked_status_and_allows_pre_push_validation(self):
        (self.root / 'scripts/check.py').write_text("print('FIXTURE_SOURCE_CHECK_EXECUTED')\n", encoding='utf-8')
        self.assertEqual(self.git('add', '--', 'scripts/check.py').returncode, 0)
        committed = self.git('commit', '-qm', 'chore: add source-check fixture')
        self.assertEqual(committed.returncode, 0, committed.stderr)
        self.assertEqual(self.git('status', '--porcelain', '--untracked-files=no').stdout, '')
        self.assertEqual(self.install().returncode, 0)
        self.assertEqual(self.git('status', '--porcelain', '--untracked-files=no').stdout, '')
        head = self.git('rev-parse', 'HEAD').stdout.strip()
        result = self.check('pre-push', input='HEAD ' + head + ' refs/heads/main ' + '0' * 40 + '\n')
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn('FIXTURE_SOURCE_CHECK_EXECUTED', result.stdout)
        self.assertEqual(self.git('status', '--porcelain', '--untracked-files=no').stdout, '')

    def test_documented_review_setup_records_exact_model_effort_and_timeout(self):
        result = subprocess.run([sys.executable, str(self.root / 'scripts/install_hooks.py'),
                                 '--review-provider', 'claude', '--review-model', 'claude-opus-5-5',
                                 '--review-effort', 'xhigh', '--review-timeout', '600'],
                                cwd=self.root, env=self.env, capture_output=True, text=True)
        self.assertEqual(result.returncode, 0, result.stderr)
        for key, value in [('Provider', 'claude'), ('Model', 'claude-opus-5-5'), ('Effort', 'xhigh'), ('Timeout', '600')]:
            self.assertEqual(self.git('config', '--get', 'harness.aiReview' + key).stdout.strip(), value)

    def test_installer_preserves_existing_default_hooks(self):
        original = self.root / '.git/hooks/pre-commit'
        original.write_text('#!/bin/sh\nexit 0\n')
        self.assertNotEqual(self.install().returncode, 0)
        self.assertEqual(original.read_text(), '#!/bin/sh\nexit 0\n')
        self.assertNotEqual(self.git('config', '--get', 'core.hooksPath').returncode, 0)

    def test_dirty_working_tree_cannot_supply_pre_push_test_results(self):
        head = self.git('rev-parse', 'HEAD').stdout.strip()
        (self.root / 'README.md').write_text('Uncommitted change\n')
        for local in ('refs/heads/dev', 'HEAD'):
            with self.subTest(local_ref=local):
                result = self.check('pre-push', input=local + ' ' + head + ' refs/heads/dev ' + '0' * 40 + '\n')
                self.assertNotEqual(result.returncode, 0)
                self.assertIn('no files were stashed', result.stderr)
        self.assertEqual((self.root / 'README.md').read_text(), 'Uncommitted change\n')

    def test_non_checked_out_ref_is_explicitly_unverified_locally(self):
        result = self.check('pre-push', input='refs/heads/other ' + '1' * 40 + ' refs/heads/other ' + '0' * 40 + '\n')
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn('SKIPPED:', result.stdout)
        self.assertIn('CI must validate', result.stdout)


if __name__ == '__main__':
    unittest.main()
