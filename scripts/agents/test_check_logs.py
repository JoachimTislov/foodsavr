#!/usr/bin/env python3
"""Regression coverage for repository log format enforcement."""

import importlib.util
import json
import tempfile
import unittest
from pathlib import Path

spec = importlib.util.spec_from_file_location("check_logs", Path(__file__).with_name("check_logs.py"))
logs = importlib.util.module_from_spec(spec)
spec.loader.exec_module(logs)


class LogFormatTests(unittest.TestCase):
    def test_accepts_objects_with_escaped_multiline_text(self):
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / "ledger.jsonl"
            path.write_text(json.dumps({"event": "first\nsecond | café"}) + "\n{}\n", encoding="utf-8")
            logs.validate(path)
            path.write_text("")
            logs.validate(path)

    def test_rejects_invalid_records_with_location(self):
        for record in ('\n', '[]\n', 'null\n', '{}\nnot json\n', '{"count":NaN}\n', '{"count":Infinity}\n', '\ufeff{}\n'):
            with self.subTest(record=record), tempfile.TemporaryDirectory() as directory:
                path = Path(directory) / "events.jsonl"
                path.write_text(record, encoding="utf-8")
                with self.assertRaisesRegex(ValueError, 'events.jsonl:[12]:'):
                    logs.validate(path)

    def test_requires_final_newline(self):
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / "index.jsonl"
            path.write_text('{}')
            with self.assertRaisesRegex(ValueError, 'missing final newline'):
                logs.validate(path)

    def test_checks_all_jsonl_and_rejects_legacy_logs(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            (root / 'new.jsonl').write_text('false\n')
            errors = logs.check(root, [
                'new.jsonl', '.agents/ledger.md', 'log/new.log',
                'elsewhere/new.log', '.agents/sessions/index.md', '.agents/reviews/history.md',
            ])
            self.assertEqual(len(errors), 6)
            self.assertIn('record must be an object', errors[0])
            self.assertIn('must use .jsonl', errors[1])
            self.assertIn('must use .jsonl', errors[2])
            self.assertIn('must use .jsonl', errors[5])
            self.assertEqual(logs.check(root, ['docs/README.md']), [])


class BufferCapTests(unittest.TestCase):
    """ADR 0015: the ledger and session index form a bounded audit buffer of at most 50 records."""

    def _buffer(self, ledger_rows: int, session_rows: int, event_files: int = 0):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            ledger = root / '.agents/ledger.jsonl'
            ledger.parent.mkdir(parents=True)
            ledger.write_text(''.join(f'{{"n": {n}}}\n' for n in range(ledger_rows)), encoding='utf-8')
            index = root / '.agents/sessions/index.jsonl'
            index.parent.mkdir(parents=True, exist_ok=True)
            index.write_text(''.join(f'{{"n": {n}}}\n' for n in range(session_rows)), encoding='utf-8')
            if event_files:
                events = root / '.agents/events/sub'
                events.mkdir(parents=True)
                for n in range(event_files):
                    (events / f'2026-12-27T00-00-{n:02d}.jsonl').write_text('{}\n', encoding='utf-8')
            yield root

    def test_buffer_at_or_below_the_cap_passes(self):
        for root in self._buffer(20, 20):
            self.assertEqual(logs.buffer_count(root)[0], 40)
            self.assertEqual(logs.check_buffer(root), [])

    def test_buffer_above_the_cap_fails_with_the_counts(self):
        for root in self._buffer(30, 20, 1):
            self.assertEqual(logs.buffer_count(root)[0], 51)
            errors = logs.check_buffer(root)
            self.assertEqual(len(errors), 1)
            self.assertIn('exceeds 50 records (51', errors[0])
            self.assertIn('prune it to the cap (ADR 0015)', errors[0])

    def test_empty_buffer_passes(self):
        for root in self._buffer(0, 0):
            self.assertEqual(logs.buffer_count(root)[0], 0)
            self.assertEqual(logs.check_buffer(root), [])
            for rel in (logs.el.LEGACY_LEDGER_REL, logs.el.LEGACY_SESSIONS_REL):
                (root / rel).unlink()
            self.assertEqual(logs.buffer_count(root)[1], 'empty')


if __name__ == '__main__':
    unittest.main()
