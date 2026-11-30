#!/usr/bin/python3
"""hooks.py install|remove|status: Meters' turn hooks in Claude Code's, claude-glm's and Codex's settings.

The hooks run `meters hook <plan> start` when a prompt is submitted and `meters hook <plan> stop` when the turn
ends, so the app can list the turns in progress. Other hooks in these files are left as they are. Codex runs an
edited hooks.json only after it is trusted again in Codex's /hooks, the desk's Stop hook included.
"""
import json
import os
import stat
import sys
import tempfile
from pathlib import Path

HOME = Path.home()
METERS = HOME / '.local/bin/meters'
FILES = [  # file, plan, {event: action}
    (HOME / '.claude/settings.json', 'claude', {'UserPromptSubmit': 'start', 'Stop': 'stop', 'SessionEnd': 'stop'}),
    (HOME / '.claude-glm/home/settings.json', 'zai', {'UserPromptSubmit': 'start', 'Stop': 'stop', 'SessionEnd': 'stop'}),
    # codex also fires Interrupt, so an interrupted turn clears at once
    (HOME / '.codex/hooks.json', 'codex', {'UserPromptSubmit': 'start', 'Stop': 'stop', 'Interrupt': 'stop', 'SessionEnd': 'stop'}),
]


def command(plan, action):
    # stdout of a UserPromptSubmit hook reaches the model and exit status 2 blocks the prompt, so both are muted
    return f'{METERS} hook {plan} {action} >/dev/null 2>&1 || true'


def edit(path, plan, events, install):
    try:
        with path.open('rb') as source:
            original = source.read()
            mode = stat.S_IMODE(os.fstat(source.fileno()).st_mode)
    except FileNotFoundError:
        print(f'skip     {path} (missing)')
        return True
    original_data = json.loads(original)
    data = dict(original_data)
    hooks = dict(data.get('hooks', {}))
    backup = path.with_name(path.name + '.before-meters')
    previous = None
    previous_data = {}
    if not install:
        try:
            previous = backup.read_bytes()
            previous_data = json.loads(previous)
        except (FileNotFoundError, ValueError):
            previous = None
    previous_hooks = previous_data.get('hooks', {})
    for event, action in events.items():
        entry = {'type': 'command', 'command': command(plan, action), 'timeout': 5}
        groups = []
        found = False
        for group in hooks.get(event, []):
            entries = group.get('hooks', [])
            kept = []
            for hook in entries:
                if hook.get('command') != entry['command']:
                    kept.append(hook)
                elif install and not found:
                    kept.append(entry)
                    found = True
            if kept == entries:
                groups.append(group)
            elif kept:
                groups.append({**group, 'hooks': kept})
        if install and not found:
            groups.append({'hooks': [entry]})
        if groups:
            hooks[event] = groups
        elif hooks.get(event):
            if previous_hooks.get(event) == []:
                hooks[event] = []
            else:
                hooks.pop(event)
    had_empty_hooks = previous_data.get('hooks') == {} and bool(original_data.get('hooks'))
    if hooks or original_data.get('hooks') == {} or had_empty_hooks:
        data['hooks'] = hooks
    else:
        data.pop('hooks', None)
    if data == original_data:
        return True

    if previous is not None and data == previous_data:
        output = previous
    else:
        output = (json.dumps(data, indent=2, ensure_ascii=False) + '\n').encode('utf-8')

    fd, name = tempfile.mkstemp(dir=path.parent)
    temp = Path(name)
    try:
        with os.fdopen(fd, 'wb') as target:
            os.fchmod(target.fileno(), mode)
            target.write(output)
        if install:
            try:
                with backup.open('xb') as saved:
                    os.fchmod(saved.fileno(), mode)
                    saved.write(original)
            except FileExistsError:
                pass
        try:
            unchanged = path.read_bytes() == original
        except FileNotFoundError:
            unchanged = False
        if not unchanged:
            print(f'refuse   {path} (changed since it was read)', file=sys.stderr)
            return False
        os.replace(temp, path)
    finally:
        temp.unlink(missing_ok=True)
    print(f'{"install" if install else "remove "}  {path}')
    return True


def status():
    for path, plan, events in FILES:
        if not path.exists():
            print(f'missing  {path}')
            continue
        hooks = json.loads(path.read_text(encoding='utf-8')).get('hooks', {})
        found = [event for event, action in events.items()
                 if any(hook.get('command') == command(plan, action)
                        for group in hooks.get(event, []) for hook in group.get('hooks', []))]
        print(f'{len(found)}/{len(events)}      {path}  {" ".join(found)}')


if __name__ == '__main__':
    what = sys.argv[1] if len(sys.argv) > 1 else 'status'
    if what not in ('install', 'remove', 'status'):
        sys.exit(__doc__)
    if what == 'status':
        status()
    else:
        ok = True
        for path, plan, events in FILES:
            ok = edit(path, plan, events, what == 'install') and ok
        sys.exit(0 if ok else 1)
