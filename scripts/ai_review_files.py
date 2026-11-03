"""Small stdio MCP server exposing only bounded reads of one captured workspace."""
from pathlib import Path
import argparse
import bisect
import json
import stat
import sys


MAX_REQUEST_BYTES = 128 * 1024
MAX_OUTPUT_BYTES = 64 * 1024
MAX_FILES = 3000
MAX_FILE_BYTES = 64 * 1024 * 1024
TOOLS = [
    {'name': 'read_file', 'description': 'Read exact UTF-8 snapshot text with starting line/column metadata. Follow next_line/next_column to continue, including within long lines; both are null at EOF. Columns count Unicode characters, not bytes. Use relative paths such as issue.json or staged/scripts/example.py; absolute paths are denied.',
     'inputSchema': {'type': 'object', 'additionalProperties': False, 'required': ['path'],
                     'properties': {'path': {'type': 'string'},
                                    'start_line': {'type': 'integer', 'minimum': 1},
                                    'start_column': {'type': 'integer', 'minimum': 1},
                                    'line_count': {'type': 'integer', 'minimum': 1, 'maximum': 200},
                                    'max_chars': {'type': 'integer', 'minimum': 1, 'maximum': 12000}}}},
    {'name': 'search', 'description': 'Search snapshot text for a literal string; no regex or commands.',
     'inputSchema': {'type': 'object', 'additionalProperties': False, 'required': ['pattern'],
                     'properties': {'pattern': {'type': 'string', 'minLength': 1, 'maxLength': 200},
                                    'path': {'type': 'string'}}}},
    {'name': 'list_files', 'description': 'List captured files under a relative snapshot path.',
     'inputSchema': {'type': 'object', 'additionalProperties': False,
                     'properties': {'path': {'type': 'string'}}}},
]
for _tool in TOOLS:
    _tool['annotations'] = {'readOnlyHint': True, 'destructiveHint': False,
                            'idempotentHint': True, 'openWorldHint': False}


def _json(value):
    return json.dumps(value, ensure_ascii=False, separators=(',', ':'), allow_nan=False)


def _link(path):
    return path.is_symlink() or (hasattr(path, 'is_junction') and path.is_junction())


def _tool_result(data, error=False):
    return {'content': [{'type': 'text', 'text': _json(data)}], 'isError': error}


def _result(data, error=False):
    """Keep the complete encoded tool result bounded, marking shortened output."""
    while True:
        result = _tool_result(data, error)
        if len(_json(result).encode('utf-8')) <= MAX_OUTPUT_BYTES - 1024:
            return result
        data['truncated'] = True
        if isinstance(data.get('text'), str) and data['text']:
            data['text'] = data['text'][:len(data['text']) * 3 // 4]
        elif data.get('files'):
            data['files'] = data['files'][:len(data['files']) // 2]
        elif data.get('matches'):
            data['matches'] = data['matches'][:len(data['matches']) // 2]
        else:
            return {'content': [{'type': 'text', 'text': 'Output limit reached; narrow the request.'}], 'isError': True}


class SnapshotFiles:
    def __init__(self, root):
        source = Path(root)
        if _link(source) or not source.is_dir():
            raise ValueError('A real captured workspace directory is required.')
        self.root = source.resolve(strict=True)

    def _path(self, name, *, allow_root=False):
        # Reject unsafe spellings before resolve/stat can touch an outside/UNC path.
        if not isinstance(name, str) or len(name) > 4096:
            raise ValueError('Use a relative snapshot path.')
        if allow_root and name in ('', '.'):
            return self.root
        if (not name or name.startswith('/') or '\\' in name or ':' in name
                or any(ord(char) < 32 for char in name)
                or any(part in ('', '.', '..') or part.lower() == '.git' or part.endswith((' ', '.'))
                       for part in name.split('/'))):
            raise ValueError('Only relative paths inside the captured workspace are allowed.')
        candidate = self.root
        for part in name.split('/'):
            candidate = candidate / part
            if _link(candidate):
                raise ValueError('Snapshot symlinks and junctions are not readable.')
        resolved = candidate.resolve(strict=True)
        if not resolved.is_relative_to(self.root):
            raise ValueError('The requested path is outside the captured workspace.')
        if not (resolved.is_dir() or stat.S_ISREG(resolved.stat().st_mode)):
            raise ValueError('Only ordinary captured files and directories are readable.')
        return resolved

    def _files(self, base):
        if base.is_file():
            return [base]
        files = []
        folders = [base]
        while folders:
            folder = folders.pop()
            for path in sorted(folder.iterdir()):
                # Check every traversed entry, not only the path supplied by the model.
                path = self._path(path.relative_to(self.root).as_posix())
                if path.is_dir():
                    folders.append(path)
                else:
                    files.append(path)
                    if len(files) > MAX_FILES:
                        raise ValueError('The requested scope exceeds the captured file limit.')
        return sorted(files)

    def _text(self, path):
        if not path.is_file():
            raise ValueError('Select an ordinary UTF-8 snapshot file.')
        with path.open('rb') as stream:
            payload = stream.read(MAX_FILE_BYTES + 1)
        if len(payload) > MAX_FILE_BYTES:
            raise ValueError('The requested file exceeds the captured read limit.')
        return payload.decode('utf-8')

    def _read(self, path, arguments):
        start = arguments.get('start_line', 1)
        column = arguments.get('start_column', 1)
        count = arguments.get('line_count', 100)
        maximum = arguments.get('max_chars', 12000)
        if (type(start) is not int or start < 1 or type(column) is not int or column < 1
                or type(count) is not int or not 1 <= count <= 200
                or type(maximum) is not int or not 1 <= maximum <= 12000):
            raise ValueError('Use positive line/column positions, line_count <= 200 and max_chars <= 12000.')
        source = self._text(path)
        lines = source.splitlines(keepends=True)
        offsets = [0]
        for line in lines:
            offsets.append(offsets[-1] + len(line))
        if start > len(lines):
            if column != 1:
                raise ValueError('The requested column is outside the selected line.')
            offset = len(source)
            available = 0
        else:
            if column > len(lines[start - 1]) + 1:
                raise ValueError('The requested column is outside the selected line.')
            offset = offsets[start - 1] + column - 1
            available = min(maximum, offsets[min(len(lines), start - 1 + count)] - offset)

        def page(length):
            end = offset + length
            following = bisect.bisect_right(offsets, end) - 1 if end < len(source) else None
            return {'path': path.relative_to(self.root).as_posix(), 'start_line': start,
                    'start_column': column, 'total_lines': len(lines), 'text': source[offset:end],
                    'next_line': following + 1 if following is not None else None,
                    'next_column': end - offsets[following] + 1 if following is not None else None,
                    'truncated': end < len(source)}

        # Compute the cursor from the actual returned prefix, including any
        # further shortening needed for escaped JSON or multibyte Unicode.
        low, high = 0, available
        while low < high:
            middle = (low + high + 1) // 2
            if len(_json(_tool_result(page(middle))).encode('utf-8')) <= MAX_OUTPUT_BYTES - 1024:
                low = middle
            else:
                high = middle - 1
        if available and not low:
            raise ValueError('The output limit cannot represent this read; narrow the path.')
        return _result(page(low))

    def call(self, name, arguments):
        try:
            if not isinstance(arguments, dict):
                raise ValueError('Tool arguments must be an object.')
            allowed = {'read_file': {'path', 'start_line', 'start_column', 'line_count', 'max_chars'},
                       'search': {'path', 'pattern'}, 'list_files': {'path'}}
            if name not in allowed or set(arguments) - allowed[name]:
                raise ValueError('Unknown tool or arguments.')
            path = self._path(arguments.get('path', '.'), allow_root=name != 'read_file')
            if name == 'read_file':
                return self._read(path, arguments)
            files = self._files(path)
            if name == 'list_files':
                return _result({'files': [file.relative_to(self.root).as_posix() for file in files],
                                'truncated': False})
            pattern = arguments.get('pattern')
            if not isinstance(pattern, str) or not 1 <= len(pattern) <= 200:
                raise ValueError('Use a nonempty literal search string of at most 200 characters.')
            matches = []
            skipped = 0
            for file in files:
                try:
                    lines = self._text(file).splitlines()
                except UnicodeError:
                    skipped += 1
                    continue
                for number, line in enumerate(lines, 1):
                    offset = line.find(pattern)
                    while offset >= 0:
                        matches.append({'file': file.relative_to(self.root).as_posix(), 'line': number,
                                        'column': offset + 1,
                                        'text': line[max(0, offset - 80):offset + len(pattern) + 80]})
                        if len(matches) >= 200:
                            return _result({'matches': matches, 'skipped_binary_files': skipped, 'truncated': True})
                        offset = line.find(pattern, offset + len(pattern))
            return _result({'matches': matches, 'skipped_binary_files': skipped, 'truncated': False})
        except UnicodeError:
            return _result({'error': 'The requested file is not valid UTF-8 text.'}, error=True)
        except ValueError as error:
            # These validation messages contain no supplied path or source text.
            return _result({'error': str(error)}, error=True)
        except (OSError, TypeError):
            # Never echo an untrusted path, file content or OS diagnostic on errors.
            return _result({'error': 'Request denied or invalid for this captured workspace.'}, error=True)


def handle(request, files):
    if not isinstance(request, dict):
        return {'jsonrpc': '2.0', 'id': None, 'error': {'code': -32600, 'message': 'Invalid request'}}
    identifier = request.get('id')
    if (request.get('jsonrpc') != '2.0' or type(identifier) not in (str, int, type(None))
            or (isinstance(identifier, str) and len(identifier) > 128)):
        return {'jsonrpc': '2.0', 'id': None, 'error': {'code': -32600, 'message': 'Invalid request'}}
    method = request.get('method')
    if identifier is None:
        return None  # Notifications, including notifications/initialized.
    params = request.get('params') or {}
    if not isinstance(params, dict):
        return {'jsonrpc': '2.0', 'id': identifier, 'error': {'code': -32602, 'message': 'Invalid params'}}
    if method == 'initialize':
        version = params.get('protocolVersion')
        result = {'protocolVersion': version if version in ('2024-11-05', '2025-03-26', '2025-06-18') else '2024-11-05',
                  'capabilities': {'tools': {}}, 'serverInfo': {'name': 'harness-review-files', 'version': '1.0'}}
    elif method == 'ping':
        result = {}
    elif method == 'tools/list':
        result = {'tools': TOOLS}
    elif method == 'tools/call':
        result = files.call(params.get('name'), params.get('arguments', {}))
    else:
        return {'jsonrpc': '2.0', 'id': identifier, 'error': {'code': -32601, 'message': 'Method not found'}}
    return {'jsonrpc': '2.0', 'id': identifier, 'result': result}


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('workspace')
    args = parser.parse_args(argv)
    files = SnapshotFiles(args.workspace)
    while True:
        raw = sys.stdin.buffer.readline(MAX_REQUEST_BYTES + 1)
        if not raw:
            return 0
        if len(raw) > MAX_REQUEST_BYTES:
            response = {'jsonrpc': '2.0', 'id': None, 'error': {'code': -32600, 'message': 'Request size limit exceeded'}}
            sys.stdout.buffer.write(_json(response).encode('utf-8') + b'\n')
            sys.stdout.buffer.flush()
            return 1
        try:
            response = handle(json.loads(raw), files)
        except (ValueError, TypeError, AttributeError):
            response = {'jsonrpc': '2.0', 'id': None, 'error': {'code': -32700, 'message': 'Invalid JSON request'}}
        if response is not None:
            encoded = _json(response).encode('utf-8')
            if len(encoded) > MAX_OUTPUT_BYTES:
                encoded = _json({'jsonrpc': '2.0', 'id': response.get('id'),
                                 'error': {'code': -32603, 'message': 'Output size limit exceeded'}}).encode('utf-8')
            sys.stdout.buffer.write(encoded + b'\n')
            sys.stdout.buffer.flush()


if __name__ == '__main__':
    raise SystemExit(main())
