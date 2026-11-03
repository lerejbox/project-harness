"""Record and summarize local review workflow events without model calls or services."""
from datetime import datetime, timezone
from pathlib import Path
import argparse
import collections
import json
import math
import os
import re
import subprocess
import sys
import tempfile
import uuid


OUTCOMES = frozenset(('approved', 'rejected', 'incomplete', 'agent_resolved',
                      'mechanical_rejected', 'off', 'skipped', 'prepared'))
MAX_EVENT_BYTES = 4 * 1024 * 1024
TEXT_FIELDS = ('command', 'phase', 'review_id', 'issue_ref', 'head', 'tree', 'provider',
               'model', 'effort', 'reason', 'report_path', 'diagnostics_path', 'failure_category')
REVIEW_FIELDS = ('status', 'summary', 'findings', 'maintenance', 'gaps')
FINDING_FIELDS = ('title', 'file', 'line', 'trigger', 'consequence', 'recommendation')
MAINTENANCE_FIELDS = ('file', 'consequence', 'recommendation')
RESOLUTION_FIELDS = ('summary', 'context_changes', 'verification', 'findings')
DISPOSITION_FIELDS = ('index', 'disposition', 'rationale', 'verification')


def _utc(value=None):
    if value is None:
        value = datetime.now(timezone.utc)
    elif isinstance(value, (int, float)) and not isinstance(value, bool):
        if not math.isfinite(value):
            raise ValueError('The event timestamp must be finite.')
        value = datetime.fromtimestamp(value, timezone.utc)
    elif isinstance(value, str):
        value = datetime.fromisoformat(value.replace('Z', '+00:00'))
    if not isinstance(value, datetime) or value.tzinfo is None:
        raise ValueError('The event timestamp must include its timezone.')
    return value.astimezone(timezone.utc).isoformat(timespec='microseconds').replace('+00:00', 'Z')


def _duration(value):
    if value is None:
        return None
    if isinstance(value, bool) or not isinstance(value, (int, float)) or not math.isfinite(value) or value < 0:
        raise ValueError('Durations must be finite, nonnegative numbers.')
    return round(value, 6)


def _items(value, fields):
    if not isinstance(value, list):
        raise ValueError('Structured review items must be lists.')
    result = []
    for item in value:
        if not isinstance(item, dict):
            raise ValueError('Structured review items must be objects.')
        selected = {key: item[key] for key in fields if key in item}
        if any(not isinstance(part, (str, int)) or isinstance(part, bool) for part in selected.values()):
            raise ValueError('Structured review fields must contain text or integer locations.')
        result.append(selected)
    return result


def _strings(value):
    if not isinstance(value, list) or any(not isinstance(item, str) for item in value):
        raise ValueError('Structured evidence must be a list of strings.')
    return list(value)


def _review(value):
    if value is None:
        return None
    if not isinstance(value, dict):
        raise ValueError('The exposed review explanation must be an object.')
    result = {}
    for key in REVIEW_FIELDS:
        if key not in value:
            continue
        part = value[key]
        if key == 'findings':
            result[key] = _items(part, FINDING_FIELDS)
        elif key == 'maintenance':
            result[key] = _items(part, MAINTENANCE_FIELDS)
        elif key == 'gaps':
            result[key] = _strings(part)
        elif not isinstance(part, str):
            raise ValueError('The exposed review explanation must contain text.')
        else:
            result[key] = part
    return result


def _resolution(value):
    if value is None:
        return None
    if not isinstance(value, dict):
        raise ValueError('The agent resolution must be an object.')
    result = {}
    for key in RESOLUTION_FIELDS:
        if key not in value:
            continue
        part = value[key]
        if key == 'findings':
            result[key] = _items(part, DISPOSITION_FIELDS)
        elif key == 'verification':
            result[key] = _strings(part)
        elif not isinstance(part, str):
            raise ValueError('The agent resolution must contain text.')
        else:
            result[key] = part
    return result


def _event(value, *, existing=False):
    if (not isinstance(value, dict) or not isinstance(value.get('outcome'), str)
            or value['outcome'] not in OUTCOMES):
        raise ValueError('A supported review workflow outcome is required.')
    event_id = value.get('event_id') if existing else uuid.uuid4().hex
    if not isinstance(event_id, str) or not re.fullmatch(r'[0-9a-f]{32}', event_id):
        raise ValueError('The event identifier is invalid.')
    if existing and value.get('schema_version') != 1:
        raise ValueError('The event schema version is unsupported.')
    if existing and not isinstance(value.get('recorded_at'), str):
        raise ValueError('The recorded timestamp is missing or invalid.')
    result = {'schema_version': 1, 'event_id': event_id, 'outcome': value['outcome'],
              'recorded_at': _utc(value.get('recorded_at')),
              'started_at': _utc(value['started_at']) if value.get('started_at') is not None else None,
              'elapsed_seconds': _duration(value.get('elapsed_seconds')),
              'provider_seconds': _duration(value.get('provider_seconds'))}
    for field in TEXT_FIELDS:
        part = value.get(field)
        if part is not None and (not isinstance(part, (str, int)) or isinstance(part, bool)):
            raise ValueError('Event metadata must be text or an integer reference.')
        result[field] = str(part) if part is not None else None
    for field in ('provider_invoked', 'cached'):
        part = value.get(field, False)
        if type(part) is not bool:
            raise ValueError('Event invocation/cache flags must be booleans.')
        result[field] = part
    if result['provider_invoked'] and not result['review_id']:
        raise ValueError('A provider attempt requires a stable review_id.')
    result['review'] = _review(value.get('review'))
    result['resolution'] = _resolution(value.get('resolution'))
    return result


def append_event(folder, event):
    """Persist one immutable event; caller reports failures without changing its gate decision.

    Only accepted structured explanations/metadata are copied. Raw CLI output,
    prompts, arbitrary exception details and unrecognized fields are excluded.
    """
    event = _event(event)
    payload = (json.dumps(event, ensure_ascii=False, allow_nan=False, indent=2) + '\n').encode('utf-8')
    if len(payload) > MAX_EVENT_BYTES:
        raise ValueError('The monitoring event exceeds its bounded size.')
    folder = Path(folder) / 'events'
    folder.mkdir(parents=True, exist_ok=True)
    destination = folder / (event['event_id'] + '.json')
    if destination.exists():
        raise FileExistsError('The generated monitoring event identifier already exists.')
    temporary = None
    try:
        with tempfile.NamedTemporaryFile(dir=folder, prefix='.event-', delete=False) as stream:
            temporary = Path(stream.name)
            stream.write(payload)
        os.replace(temporary, destination)
    finally:
        if temporary is not None:
            temporary.unlink(missing_ok=True)
    return destination


def read_events(folder):
    """Return valid events and explicit exclusions; never silently call a partial log clean."""
    directory = Path(folder) / 'events'
    events, excluded, warnings = [], [], []
    if not directory.exists():
        return events, excluded, ['No monitoring event directory exists yet; no history is inferred.']
    try:
        paths = sorted(directory.iterdir())
    except OSError:
        return events, excluded, ['The monitoring event directory could not be read.']
    for path in paths:
        if path.name.startswith('.event-'):
            warnings.append('An unfinished event write is present: ' + path.name)
            continue
        if path.suffix != '.json':
            continue
        try:
            if path.is_symlink() or not path.is_file():
                raise ValueError('Event must be a regular file.')
            with path.open('rb') as stream:
                payload = stream.read(MAX_EVENT_BYTES + 1)
            if len(payload) > MAX_EVENT_BYTES:
                raise ValueError('Event exceeds its bounded size.')
            value = json.loads(payload, parse_constant=lambda _: (_ for _ in ()).throw(ValueError()))
            event = _event(value, existing=True)
            if path.stem != event['event_id'] or 'recorded_at' not in value:
                raise ValueError('Event filename/timestamp does not match its record.')
            events.append(event)
        except (OSError, ValueError, TypeError, OverflowError):
            excluded.append({'file': path.name, 'reason': 'Unreadable, invalid or unsupported monitoring event.'})
    events.sort(key=lambda value: (value['recorded_at'], value['event_id']))
    return events, excluded, warnings


def _timings(values):
    values = [value for value in values if value is not None]
    return {'samples': len(values), 'total_seconds': round(sum(values), 6),
            'mean_seconds': round(sum(values) / len(values), 6) if values else None,
            'min_seconds': min(values) if values else None, 'max_seconds': max(values) if values else None}


def _review_outcome(event):
    review = event['review']
    if isinstance(review, dict):
        if review.get('status') == 'incomplete':
            return 'incomplete'
        if review.get('status') == 'complete' and isinstance(review.get('findings'), list):
            return 'rejected' if review['findings'] else 'approved'
    # Generic emitters may provide an outcome without the optional exposed report.
    return event['outcome'] if event['outcome'] in ('approved', 'rejected') else 'incomplete'


def summarize(folder):
    """Count provider attempts separately from repeated gate decisions and agent resolutions."""
    events, excluded, warnings = read_events(folder)
    decisions = collections.Counter(event['outcome'] for event in events if event['outcome'] != 'prepared')
    review_counts = collections.Counter()
    seen_reviews = set()
    dispositions = collections.Counter()
    latest_resolutions = {}
    superseded_resolution_events = 0
    provider_times = []
    for event in events:
        resolution = event['resolution']
        if event['outcome'] == 'agent_resolved' and isinstance(resolution, dict):
            rows = resolution.get('findings', [])
            identity = (event['tree'], json.dumps(rows, sort_keys=True))
            previous = latest_resolutions.get(event['review_id'])
            if previous is None or previous['identity'] != identity:
                if previous is not None:
                    superseded_resolution_events += 1
                latest_resolutions[event['review_id']] = {'identity': identity, 'rows': rows}
        if not event['provider_invoked'] or event['review_id'] in seen_reviews:
            continue
        seen_reviews.add(event['review_id'])
        review_counts['attempted'] += 1
        review_counts[_review_outcome(event)] += 1
        provider_times.append(event['provider_seconds'])
    for resolution in latest_resolutions.values():
        by_index = {row['index']: row['disposition'] for row in resolution['rows']
                    if type(row.get('index')) is int and row.get('disposition') in ('fixed', 'not_applicable')}
        dispositions.update(by_index.values())
    collection_status = ('partial' if excluded or warnings and events else
                         'unavailable' if warnings and not events else 'complete' if events else 'empty')
    return {'schema_version': 1, 'folder': str(Path(folder).resolve()), 'collection_status': collection_status,
            'event_count': len(events), 'decision_counts': dict(sorted(decisions.items())),
            'review_counts': {key: review_counts[key] for key in ('attempted', 'approved', 'rejected', 'incomplete')},
            'disposition_counts': {'source': 'coding_agent_reported', 'resolutions': len(latest_resolutions),
                                   **{key: dispositions[key] for key in ('fixed', 'not_applicable')}},
            'superseded_resolution_events': superseded_resolution_events,
            'cached_events': sum(event['cached'] for event in events),
            'prepared_events': sum(event['outcome'] == 'prepared' for event in events),
            'timings': {'workflow': _timings([event['elapsed_seconds'] for event in events]),
                        'provider': _timings(provider_times)},
            'first_recorded_at': events[0]['recorded_at'] if events else None,
            'last_recorded_at': events[-1]['recorded_at'] if events else None,
            'excluded_files': excluded, 'warnings': warnings}


def _default_folder():
    result = subprocess.run(['git', 'rev-parse', '--git-path', 'ai-review/monitor'], capture_output=True, timeout=10)
    if result.returncode:
        raise ValueError('Run inside a Git repository or supply --folder PATH.')
    return Path(result.stdout.decode('utf-8').strip()).resolve()


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('command', choices=('summary', 'list', 'show', 'record'), nargs='?', default='summary')
    parser.add_argument('event_id', nargs='?', help='Identifier printed by list, for show.')
    parser.add_argument('--folder', type=Path, help='Monitoring folder; defaults to the current Git checkout.')
    parser.add_argument('--json', action='store_true', help='Print a structured summary (list/show are always JSON).')
    parser.add_argument('--limit', type=int, default=20, help='Most recent events to list (1..1000).')
    parser.add_argument('--input', help='record only: event JSON file, or - to read JSON from standard input.')
    args = parser.parse_args(argv)
    try:
        folder = args.folder if args.folder is not None else _default_folder()
        if not 1 <= args.limit <= 1000:
            raise ValueError('--limit must be between 1 and 1000.')
        if args.command == 'record':
            if not args.input:
                raise ValueError('record requires --input PATH or --input -.')
            if args.input == '-':
                payload = sys.stdin.buffer.read(MAX_EVENT_BYTES + 1)
            else:
                with Path(args.input).open('rb') as stream:
                    payload = stream.read(MAX_EVENT_BYTES + 1)
            if len(payload) > MAX_EVENT_BYTES:
                raise ValueError('The input event exceeds its bounded size.')
            value = json.loads(payload, parse_constant=lambda _: (_ for _ in ()).throw(ValueError()))
            destination = append_event(folder, value)
            print(json.dumps({'event_id': destination.stem, 'path': str(destination)}, ensure_ascii=True))
            return 0
        if args.input is not None:
            raise ValueError('--input is only supported for record.')
        if args.command == 'summary':
            summary = summarize(folder)
            if args.json:
                print(json.dumps(summary, ensure_ascii=True, indent=2))
            else:
                reviews = summary['review_counts']
                print('Review monitoring: ' + summary['collection_status'])
                print('Folder: ' + summary['folder'])
                print('Provider review attempts: {attempted}; approved: {approved}; rejected: {rejected}; incomplete: {incomplete}'.format(**reviews))
                print('Gate outcomes: ' + json.dumps(summary['decision_counts'], sort_keys=True))
                print('Agent-reported dispositions (not ground truth): ' + json.dumps(summary['disposition_counts'], sort_keys=True))
                print('Cached events: ' + str(summary['cached_events']) + '; unapproved templates: ' + str(summary['prepared_events']))
                print('Timings: ' + json.dumps(summary['timings'], sort_keys=True))
                for warning in summary['warnings']:
                    print('WARNING: ' + warning)
                if summary['excluded_files']:
                    print('WARNING: ' + str(len(summary['excluded_files'])) + ' invalid/unreadable event(s) excluded; use --json for filenames.')
            return 2 if summary['collection_status'] in ('partial', 'unavailable') else 0
        events, excluded, warnings = read_events(folder)
        if args.command == 'show':
            if not args.event_id or not re.fullmatch(r'[0-9a-f]{32}', args.event_id):
                raise ValueError('show requires a valid event identifier from list.')
            selected = next((event for event in events if event['event_id'] == args.event_id), None)
            if selected is None:
                raise ValueError('The requested monitoring event was not found or could not be read.')
            print(json.dumps(selected, ensure_ascii=True, indent=2))
        else:
            print(json.dumps({'events': events[-args.limit:][::-1], 'excluded_files': excluded,
                              'warnings': warnings}, ensure_ascii=True, indent=2))
        return 2 if excluded or warnings else 0
    except (OSError, ValueError, TypeError, OverflowError, UnicodeDecodeError, subprocess.SubprocessError):
        print('Monitoring data is unavailable or arguments are invalid; no complete counts are claimed.', file=sys.stderr)
        return 2


if __name__ == '__main__':
    raise SystemExit(main())
