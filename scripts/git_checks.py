"""Fast, read-only checks for staged content; no application imports or services."""
from pathlib import Path
import argparse
import ast
import json
import re
import subprocess
import sys
import tempfile

TEXT_SUFFIXES = {'.py', '.js', '.mjs', '.cjs', '.json', '.yml', '.yaml', '.md', '.txt', '.toml', '.ini', '.sh'}
HOOK_PATHS = tuple('.githooks/' + name for name in
                   ('pre-commit', 'pre-merge-commit', 'commit-msg', 'pre-push'))
SECRETS = [
    re.compile(rb'-----BEGIN (?:RSA |EC |OPENSSH |DSA )?PRIVATE KEY-----'),
    re.compile(rb'(?<![A-Za-z0-9_])(?:gh[pousr]_[A-Za-z0-9]{30,}|github_pat_[A-Za-z0-9_]{50,})'),
    re.compile(rb'(?<![A-Za-z0-9_])sk-(?:proj-|svcacct-)?[A-Za-z0-9_-]{24,}'),
    re.compile(rb'(?<![A-Z0-9])AKIA[A-Z0-9]{16}(?![A-Z0-9])'),
]


def git(*args, root=None, check=True, input=None):
    return subprocess.run(['git', *args], cwd=root, input=input, capture_output=True, check=check)


def root_path():
    return Path(git('rev-parse', '--show-toplevel').stdout.decode().strip())


def paths(root, all_files=False, tree=None):
    if tree:
        head = git('rev-parse', '--verify', 'HEAD', root=root, check=False)
        args = ('diff', '--name-only', '--diff-filter=ACMR', '-z', head.stdout.decode().strip(), tree, '--') if head.returncode == 0 else ('ls-tree', '-r', '--name-only', '-z', tree)
        return [name.decode('utf-8') for name in git(*args, root=root).stdout.split(b'\0') if name]
    args = ('ls-files', '-z') if all_files else ('diff', '--cached', '--name-only', '--diff-filter=ACMR', '-z')
    return [name.decode('utf-8') for name in git(*args, root=root).stdout.split(b'\0') if name]


def reject_json_constant(value):
    raise ValueError('Non-finite JSON constant')


def hook_mode_errors(root, tree=None):
    """Git records executable bits even when the current filesystem cannot check them."""
    args = ('ls-tree', '-r', '-z', tree, '--', *HOOK_PATHS) if tree else (
        'ls-files', '--stage', '-z', '--', *HOOK_PATHS)
    errors = []
    for row in git(*args, root=root).stdout.split(b'\0'):
        if not row:
            continue
        metadata, name = row.split(b'\t', 1)
        if metadata.split()[0] != b'100755':
            errors.append(json.dumps(name.decode('utf-8')) + ': versioned Git hook must use executable mode 100755; stage its executable bit.')
    return errors


def file_errors(name, payload):
    errors = []
    label = json.dumps(name, ensure_ascii=True)
    suffix = Path(name).suffix.lower()
    if suffix not in TEXT_SUFFIXES and b'\0' in payload[:8192]:
        return errors
    if any(pattern.search(payload) for pattern in SECRETS):
        return [label + ': possible credential/private key; value withheld']
    if suffix in TEXT_SUFFIXES and b'\0' in payload:
        return [label + ': expected UTF-8 text without NUL bytes']
    try:
        text = payload.decode('utf-8-sig')
    except UnicodeDecodeError:
        return [label + ': expected UTF-8 text'] if suffix in TEXT_SUFFIXES else []
    if re.search(r'(?m)^(?:<{7}|>{7})(?:[ \t].*)?\r?$', text):
        errors.append(label + ': unresolved conflict marker')
    try:
        if suffix == '.py':
            ast.parse(text, filename=name)
        elif suffix == '.json':
            json.loads(text, parse_constant=reject_json_constant)
        elif suffix in {'.js', '.mjs', '.cjs'}:
            with tempfile.TemporaryDirectory(prefix='harness-syntax-') as temporary:
                target = Path(temporary) / ('staged' + suffix)
                target.write_bytes(payload)
                result = subprocess.run(['node', '--check', str(target)], capture_output=True)
                if result.returncode:
                    # Node errors may echo source text; report the filename only.
                    errors.append(label + ': JavaScript syntax check failed; inspect locally')
    except (SyntaxError, ValueError) as error:
        location = getattr(error, 'lineno', None)
        errors.append(label + (':' + str(location) if location else '') + ': invalid ' + suffix.lstrip('.') + ' syntax')
    return errors


def content_check(root, all_files=False, tree=None):
    if tree and not re.fullmatch(r'[0-9a-f]{40,64}', tree):
        raise ValueError('Expected a captured Git tree object.')
    errors = hook_mode_errors(root, tree)
    selected = paths(root, all_files, tree)
    for name in selected:
        # Read the index, not an unstaged fix in the working directory.
        if all_files:
            path = root / name
            if not path.is_file():
                errors.append(json.dumps(name) + ': tracked file is missing')
                continue
            payload = path.read_bytes()
        else:
            payload = git('show', (tree or '') + ':' + name, root=root).stdout
        errors.extend(file_errors(name, payload))
    if not all_files:
        if tree:
            head = git('rev-parse', '--verify', 'HEAD', root=root, check=False)
            baseline = head.stdout.decode().strip() if head.returncode == 0 else git('hash-object', '-w', '-t', 'tree', '--stdin', root=root, input=b'').stdout.decode().strip()
            args = ('diff', '--check', baseline, tree, '--')
        else:
            args = ('diff', '--cached', '--check')
        result = git(*args, root=root, check=False)
        if result.returncode:
            # Do not echo the added source lines: they may contain a secret.
            errors.append('Staged diff has whitespace errors or conflict markers; inspect git diff --cached --check.')
    if errors:
        for error in errors:
            print('FAIL:', error, file=sys.stderr)
        return 1
    print('PASS: checked ' + str(len(selected)) + (' tracked' if all_files else ' staged') + ' files (syntax, conflict markers and credential patterns).')
    return 0


def message_check(root, filename):
    lines = Path(filename).read_text(encoding='utf-8-sig').splitlines()
    message = '\n'.join(line for line in lines if not line.startswith('#')).strip()
    subject = message.splitlines()[0] if message else ''
    merge_head = Path(git('rev-parse', '--git-path', 'MERGE_HEAD', root=root).stdout.decode().strip())
    if not merge_head.is_absolute():
        merge_head = root / merge_head
    ordinary_merge = merge_head.exists() and subject.startswith('Merge ')
    conventional = re.fullmatch(r'(?:feat|fix|refactor|perf|test|docs|chore|build|ci|revert)(?:\([^\r\n()]+\))?!?: .+', subject)
    if not conventional and not ordinary_merge:
        print('FAIL: use a type-prefixed commit subject, for example chore(workflow): validate staged changes.', file=sys.stderr)
        return 1
    branch = git('symbolic-ref', '--quiet', '--short', 'HEAD', root=root, check=False).stdout.decode().strip()
    match = re.match(r'issue/(\d+)(?:-|$)', branch)
    if match and not re.search(r'(?<!\w)#' + match[1] + r'\b', message):
        print('FAIL: reference #' + match[1] + ' in this issue-branch commit.', file=sys.stderr)
        return 1
    print('PASS: commit message format' + (' and issue reference.' if match else '.'))
    return 0


def push_check(root):
    updates = [line.split() for line in sys.stdin.read().splitlines() if line.strip()]
    outgoing = [row for row in updates if len(row) == 4 and set(row[1]) != {'0'} and row[2].startswith('refs/heads/')]
    if not outgoing:
        print('PASS: no outgoing branch commits to test.')
        return 0
    head = git('rev-parse', 'HEAD', root=root).stdout.decode().strip()
    current = [row for row in outgoing if row[1] == head]
    for row in outgoing:
        if row[1] != head:
            print('SKIPPED: local source tests for ' + row[0] + '; its commit is not checked out. CI must validate it.')
    if not current:
        return 0
    before = git('status', '--porcelain', '--untracked-files=no', root=root).stdout
    if before:
        print('FAIL: tracked edits would make pre-push tests differ from the outgoing commit. Commit your changes or use an isolated checkout; no files were stashed.', file=sys.stderr)
        return 1
    result = subprocess.run([sys.executable, str(root / 'scripts/check.py'), '--suite', 'source'], cwd=root)
    after = git('status', '--porcelain', '--untracked-files=no', root=root).stdout
    if after or git('rev-parse', 'HEAD', root=root).stdout.decode().strip() != head:
        print('FAIL: files or HEAD changed during pre-push validation. Recheck before pushing.', file=sys.stderr)
        return 1
    return result.returncode


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('stage', choices=('pre-commit', 'pre-merge-commit', 'commit-msg', 'pre-push', 'all'))
    parser.add_argument('message', nargs='?')
    parser.add_argument('--tree', help='Captured Git tree for staged checks.')
    args = parser.parse_args(); root = root_path()
    if args.tree and args.stage not in ('pre-commit', 'pre-merge-commit'):
        parser.error('--tree is only valid for staged checks')
    if args.stage == 'commit-msg':
        if not args.message:
            parser.error('commit-msg requires its message filename')
        return message_check(root, args.message)
    if args.stage == 'pre-push':
        return push_check(root)
    return content_check(root, all_files=args.stage == 'all', tree=args.tree)


if __name__ == '__main__':
    try:
        raise SystemExit(main())
    except (ValueError, OSError, subprocess.CalledProcessError) as error:
        print('FAIL: validation could not run (' + type(error).__name__ + '). Check Git, Node and the configured Python environment.', file=sys.stderr)
        raise SystemExit(1)
