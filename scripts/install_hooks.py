"""Install repository hooks without overwriting another hook configuration."""
from pathlib import Path
import argparse
import subprocess
import sys


def install(root, *, review_provider=None, review_issue=None, review_model=None, review_effort=None, review_timeout=None):
    def git(*args):
        return subprocess.run(['git', *args], cwd=root, capture_output=True, text=True)
    current = git('config', '--get', 'core.hooksPath').stdout.strip()
    if current and current != '.githooks':
        raise ValueError('A different core.hooksPath is configured; preserve it and reconcile the hook setup explicitly.')
    if not current:
        hooks = Path(git('rev-parse', '--git-path', 'hooks').stdout.strip())
        if not hooks.is_absolute():
            hooks = root / hooks
        if hooks.exists() and any(path.is_file() and not path.name.endswith('.sample') for path in hooks.iterdir()):
            raise ValueError('Existing local hooks were found; preserve them and reconcile the hook setup explicitly.')
    expected = ('pre-commit', 'pre-merge-commit', 'commit-msg', 'pre-push')
    if any(not (root / '.githooks' / name).is_file() for name in expected):
        raise ValueError('Run from the checkout containing all versioned .githooks files.')
    if any(not (root / 'scripts' / name).is_file() for name in ('ai_review.py', 'ai_review_providers.py', 'ai_review_files.py', 'review_monitor.py')):
        raise ValueError('The versioned AI review runner, provider adapters, read-only file tools and monitor must be present.')
    if review_provider is not None and review_provider not in ('off', 'codex', 'claude'):
        raise ValueError('Select off, codex or claude for AI review.')
    if review_issue is not None and (not isinstance(review_issue, int) or review_issue < 1):
        raise ValueError('Select a positive GitHub issue number.')
    if review_effort is not None and review_effort not in ('low', 'medium', 'high', 'xhigh', 'max'):
        raise ValueError('Select a supported effort level explicitly.')
    if review_timeout is not None and (type(review_timeout) is not int or not 1 <= review_timeout <= 600):
        raise ValueError('Select a review timeout from 1 to 600 seconds.')
    for name in expected:
        path = root / '.githooks' / name
        path.chmod(path.stat().st_mode | 0o111)
    configuration = [('harness.checkPython', Path(sys.executable).as_posix()), ('core.hooksPath', '.githooks')]
    if review_provider is not None:
        configuration.append(('harness.aiReviewProvider', review_provider))
    if review_issue is not None:
        configuration.append(('harness.aiReviewIssue', str(review_issue)))
    if review_model is not None:
        if not review_model.strip() or review_model.startswith('-'):
            raise ValueError('Select a nonempty model name for the selected CLI.')
        configuration.append(('harness.aiReviewModel', review_model.strip()))
    if review_effort is not None:
        configuration.append(('harness.aiReviewEffort', review_effort))
    if review_timeout is not None:
        configuration.append(('harness.aiReviewTimeout', str(review_timeout)))
    for key, value in configuration:
        result = git('config', '--local', key, value)
        if result.returncode:
            raise RuntimeError('Unable to save local Git hook configuration.')
    print('PASS: installed versioned hooks for this repository using ' + sys.executable)
    provider = git('config', '--get', 'harness.aiReviewProvider').stdout.strip() or 'off'
    print(('SKIPPED: AI review is off; select a CLI provider to enable it.' if provider == 'off'
           else 'AI review provider: ' + provider + '; configured reviews reject findings and incomplete results.'))


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--review-provider', choices=('off', 'codex', 'claude'), help='Preserve the current selection when omitted.')
    parser.add_argument('--review-issue', type=int, help='Issue for commits outside issue branches; issue branches infer their number.')
    parser.add_argument('--review-model', help='Explicit model for the selected CLI; preserve the current selection when omitted.')
    parser.add_argument('--review-effort', choices=('low', 'medium', 'high', 'xhigh', 'max'), help='Explicit CLI reasoning effort; preserve the current selection when omitted.')
    parser.add_argument('--review-timeout', type=int, help='Wall-time bound in seconds (1-600); preserve the current selection when omitted.')
    args = parser.parse_args()
    root = Path(__file__).resolve().parents[1]
    try:
        install(root, review_provider=args.review_provider, review_issue=args.review_issue, review_model=args.review_model, review_effort=args.review_effort, review_timeout=args.review_timeout)
    except (ValueError, RuntimeError) as error:
        print('FAIL:', error, file=sys.stderr)
        raise SystemExit(1)
