import contextlib
import io
import json
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

import hooks


class HooksTest(unittest.TestCase):
    def setUp(self):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.path = Path(directory.name) / 'settings.json'
        self.events = {'UserPromptSubmit': 'start', 'Stop': 'stop'}
        self.meters = '/fixture/.local/bin/meters'
        patcher = patch.object(hooks, 'METERS', Path(self.meters))
        patcher.start()
        self.addCleanup(patcher.stop)

    def edit(self, install):
        with contextlib.redirect_stdout(io.StringIO()):
            return hooks.edit(self.path, 'codex', self.events, install)

    def test_round_trip_and_idempotence(self):
        original = b'{"enabled":true, "hooks":{"Stop":[{"hooks":[{"command":"desk"}]}]}}\n'
        self.path.write_bytes(original)
        self.path.chmod(0o640)
        self.assertTrue(self.edit(True))
        data = json.loads(self.path.read_bytes())
        self.assertIs(data['enabled'], True)
        for event, action in self.events.items():
            self.assertEqual(data['hooks'][event][-1], {'hooks': [{
                'type': 'command', 'command': f'{self.meters} hook codex {action} >/dev/null 2>&1 || true',
                'timeout': 5,
            }]})
        self.assertEqual(data['hooks']['Stop'][0], {'hooks': [{'command': 'desk'}]})
        self.assertEqual(self.path.stat().st_mode & 0o777, 0o640)
        with patch.object(hooks.os, 'replace') as replace:
            self.assertTrue(self.edit(True))
            replace.assert_not_called()
        self.assertTrue(self.edit(False))
        self.assertEqual(self.path.read_bytes(), original)

    def test_keeps_siblings_and_group_keys(self):
        entry = {'type': 'command', 'command': hooks.command('codex', 'stop'), 'timeout': 5}
        sibling = {'type': 'command', 'command': hooks.command('codex', 'stop') + ' # custom'}
        other_plan = {'type': 'command', 'command': hooks.command('claude', 'stop')}
        other_event = {'type': 'command', 'command': hooks.command('codex', 'start')}
        group = {'matcher': 'fixture', 'hooks': [sibling, entry, other_plan, other_event]}
        self.path.write_text(json.dumps({'hooks': {'Stop': [group]}}))
        self.assertTrue(self.edit(True))
        self.assertEqual(json.loads(self.path.read_bytes())['hooks']['Stop'], [group])
        self.assertTrue(self.edit(False))
        group['hooks'].remove(entry)
        self.assertEqual(json.loads(self.path.read_bytes()), {'hooks': {'Stop': [group]}})

    def test_restores_explicitly_empty_hooks(self):
        for original in (b'{"hooks":{}}', b'{"hooks":{"Stop":[]}}'):
            with self.subTest(original=original):
                self.path.with_name('settings.json.before-meters').unlink(missing_ok=True)
                self.path.write_bytes(original)
                self.assertTrue(self.edit(True))
                self.assertTrue(self.edit(False))
                self.assertEqual(self.path.read_bytes(), original)

    def test_refuses_concurrent_edit(self):
        self.path.write_bytes(b'{}')
        changed = b'{"added":true}'
        read_bytes = Path.read_bytes

        def concurrent_edit(path):
            if path == self.path:
                path.write_bytes(changed)
            return read_bytes(path)

        with patch.object(Path, 'read_bytes', concurrent_edit), contextlib.redirect_stderr(io.StringIO()) as stderr:
            self.assertFalse(self.edit(True))
        self.assertIn('changed since it was read', stderr.getvalue())
        self.assertEqual(self.path.read_bytes(), changed)
        self.assertEqual(set(p.name for p in self.path.parent.iterdir()),
                         {'settings.json', 'settings.json.before-meters'})


if __name__ == '__main__':
    unittest.main()
