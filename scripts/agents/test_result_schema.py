#!/usr/bin/env python3
"""An executed run's result.json validates against .agents/workflows/result.schema.json (#742)."""
from __future__ import annotations

import argparse
import contextlib
from datetime import datetime, timedelta
import importlib.util
import io
import json
import math
from pathlib import Path
import subprocess
import sys
import tempfile
from typing import Any
import unittest
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[2]
SCHEMA = ROOT / ".agents/workflows/result.schema.json"
TYPES = {"object": dict, "array": list, "string": str, "boolean": bool, "null": type(None)}


def load_agentctl():
    spec = importlib.util.spec_from_file_location("agentctl_result_schema", ROOT / "scripts/agents/agentctl.py")
    module = importlib.util.module_from_spec(spec)
    sys.modules[spec.name] = module
    spec.loader.exec_module(module)
    return module


class Validator:
    """The Draft 2020-12 keywords these contracts use, with file-relative `$ref`; unknown keywords fail loudly."""

    KNOWN = {"$schema", "$defs", "$ref", "title", "description", "type", "enum", "const", "required", "properties",
             "additionalProperties", "items", "minimum", "maximum", "minLength", "format", "allOf", "if", "then"}

    def __init__(self, path: Path):
        self.documents: dict[Path, Any] = {}
        self.root = path.resolve()

    def document(self, path: Path) -> Any:
        if path not in self.documents:
            self.documents[path] = json.loads(path.read_text(encoding="utf-8"))
        return self.documents[path]

    def resolve(self, base: Path, ref: str) -> tuple[Path, Any]:
        target, _, pointer = ref.partition("#")
        path = (base.parent / target).resolve() if target else base
        node = self.document(path)
        for part in filter(None, pointer.split("/")):
            node = node[part.replace("~1", "/").replace("~0", "~")]
        return path, node

    def errors(self, value: Any) -> list[str]:
        found: list[str] = []
        self.check(value, self.document(self.root), self.root, "result", found)
        return found

    def is_type(self, value: Any, kind: str) -> bool:
        if kind == "integer":
            return type(value) is int
        if kind == "number":
            return type(value) in (int, float) and math.isfinite(value)
        return isinstance(value, TYPES[kind]) and not (kind != "boolean" and isinstance(value, bool))

    def check(self, value: Any, rules: Any, base: Path, at: str, found: list[str]) -> None:
        if unknown := set(rules) - self.KNOWN:
            raise AssertionError(f"{at}: validator does not implement {sorted(unknown)}")
        if "$ref" in rules:
            path, target = self.resolve(base, rules["$ref"])
            self.check(value, target, path, at, found)
        kinds = rules.get("type")
        if kinds is not None and not any(self.is_type(value, kind) for kind in ([kinds] if isinstance(kinds, str) else kinds)):
            found.append(f"{at}: expected {kinds}")
            return
        if "enum" in rules and value not in rules["enum"]:
            found.append(f"{at}: {value!r} not in enum")
        if "const" in rules and value != rules["const"]:
            found.append(f"{at}: expected {rules['const']!r}")
        if isinstance(value, (int, float)) and not isinstance(value, bool):
            if "minimum" in rules and value < rules["minimum"]:
                found.append(f"{at}: below {rules['minimum']}")
            if "maximum" in rules and value > rules["maximum"]:
                found.append(f"{at}: above {rules['maximum']}")
        if isinstance(value, str):
            if len(value) < rules.get("minLength", 0):
                found.append(f"{at}: too short")
            if rules.get("format") == "date-time":
                try:
                    if datetime.fromisoformat(value.replace("Z", "+00:00")).tzinfo is None:
                        found.append(f"{at}: date-time needs an offset")
                except ValueError:
                    found.append(f"{at}: not a date-time")
        if isinstance(value, dict):
            properties = rules.get("properties", {})
            found.extend(f"{at}.{name}: required" for name in rules.get("required", ()) if name not in value)
            for name, item in value.items():
                if name in properties:
                    self.check(item, properties[name], base, f"{at}.{name}", found)
                elif rules.get("additionalProperties") is False:
                    found.append(f"{at}.{name}: not allowed")
        if isinstance(value, list) and "items" in rules:
            for index, item in enumerate(value):
                self.check(item, rules["items"], base, f"{at}[{index}]", found)
        for rule in rules.get("allOf", ()):
            self.check(value, rule, base, at, found)
        if "if" in rules and self.probe(value, rules["if"], base) and "then" in rules:
            self.check(value, rules["then"], base, at, found)

    def probe(self, value: Any, rules: Any, base: Path) -> bool:
        found: list[str] = []
        self.check(value, rules, base, "if", found)
        return not found


def declared(schema: dict[str, Any], *path: str) -> dict[str, Any]:
    """The rule at a property path; `[]` steps into array items."""
    node = schema
    for part in path:
        node = node["items"] if part == "[]" else node["properties"][part]
    return node


class ResultSchemaTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.agentctl = load_agentctl()
        cls.schema = json.loads(SCHEMA.read_text(encoding="utf-8"))

    def execute(self) -> dict[str, Any]:
        """Run a codex-then-claude workflow where codex is 5h-exhausted, so every timing and quota field is written."""
        module, hu = self.agentctl, self.agentctl.hu
        reset = hu.iso_utc(hu.utc_now() + timedelta(hours=1))

        def snapshot(provider, used):
            return hu.HarnessUsageSnapshot(provider, "ok", (
                hu.UsageWindow("5h", "5h", used, window_duration_mins=300, resets_at=reset),), fetched_at=hu.iso_utc(hu.utc_now()))

        pre = {"codex": snapshot("codex", 99), "claude": snapshot("claude", 40)}
        workflow = {
            "schema_version": 1, "id": "schema-check", "objective": "exercise the result contract", "context": {},
            "steps": [{"id": "run", "role": "test", "prompt": "run", "providers": ["codex", "claude"],
                       "acceptance": ["command passes"], "acceptance_commands": ["true"]}],
            "limits": {"max_attempts": 1, "timeout_seconds": 5},
            "permissions": {"filesystem": "read-only", "network": "none", "git": "read-only", "github": "none"},
        }

        def run(command, **kwargs):
            stdout = json.dumps({"type": "result", "session_id": "schema-claude", "result": "done"}) if command[0] == "claude" else ""
            return subprocess.CompletedProcess(command, 0, stdout=stdout, stderr="")

        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            (root / "workflow.json").write_text(json.dumps(workflow), encoding="utf-8")
            output = io.StringIO()
            with patch.object(module, "available_providers", side_effect=lambda names, specs: names), \
                    patch.object(module, "provider_is_safe", return_value=True), \
                    patch.object(module.hu, "probe_all",
                                 side_effect=lambda providers, **kw: pre if "cache_dir" in kw else {"claude": snapshot("claude", 46)}), \
                    patch.object(module, "resolve_workflow_context", return_value=""), \
                    patch.object(module, "provider_command", side_effect=lambda name, *_, **__: ([name], None)), \
                    patch.object(module, "INDEX", root / "sessions.jsonl"), \
                    patch.object(module.subprocess, "run", side_effect=run), \
                    contextlib.redirect_stdout(output):
                status = module.workflow_run(argparse.Namespace(
                    path=str(root / "workflow.json"), provider="auto", execute=True,
                    database=str(root / "knowledge.sqlite3")))
            self.assertEqual(status, 0)
            run_id = json.loads(output.getvalue())["run_id"]
            return json.loads((root / "runs" / run_id / "result.json").read_text(encoding="utf-8"))

    def test_executed_result_validates_and_carries_every_timing_and_quota_field(self):
        result = self.execute()
        self.assertEqual(Validator(SCHEMA).errors(result), [])
        step = result["steps"][0]
        attempt = step["attempts"][-1]
        self.assertTrue({"wall_clock_ms", "active_compute_ms", "operations", "quota_events"} <= set(result))
        self.assertIn("duration_ms", step)
        self.assertTrue({"duration_ms", "acceptance_duration_ms"} <= set(attempt))
        self.assertIn("duration_ms", step["acceptance_results"][0])
        self.assertEqual({event["event_type"] for event in result["quota_events"]},
                         {"snapshot_pre", "snapshot_post", "rerouted"})
        self.assertTrue(any("delta_percent" in event for event in result["quota_events"]))

    def test_schema_declares_each_timing_and_quota_field_with_its_type(self):
        number = {"type": "number", "minimum": 0}
        for path in (("wall_clock_ms",), ("active_compute_ms",), ("steps", "[]", "duration_ms"),
                     ("steps", "[]", "attempts", "[]", "duration_ms"),
                     ("steps", "[]", "attempts", "[]", "acceptance_duration_ms"),
                     ("steps", "[]", "acceptance_results", "[]", "duration_ms")):
            with self.subTest(path=path):
                rule = declared(self.schema, *path)
                if "$ref" in rule:
                    _, rule = Validator(SCHEMA).resolve(SCHEMA.resolve(), rule["$ref"])
                self.assertLessEqual(number.items(), rule.items())
        validator = Validator(SCHEMA)
        for name in ("operations", "quota_events"):
            with self.subTest(name):
                _, rule = validator.resolve(SCHEMA.resolve(), declared(self.schema, name)["$ref"])
                items = rule["items"]
                self.assertEqual(rule["type"], "array")
                self.assertFalse(items["additionalProperties"])
        _, quota = validator.resolve(SCHEMA.resolve(), declared(self.schema, "quota_events")["$ref"])
        self.assertTrue({"snapshot_pre", "snapshot_post", "exhausted", "rerouted"}
                        <= set(validator.resolve(SCHEMA.resolve(), "../telemetry/record.schema.json#/$defs/quota_event_type")[1]["enum"]))
        self.assertIn("delta_percent", quota["items"]["properties"])

    def test_schema_rejects_invalid_timing_and_quota_values(self):
        result = self.execute()
        validator = Validator(SCHEMA)
        for label, change in (
            ("wall_clock_ms", lambda value: value.update(wall_clock_ms=-1)),
            ("operations", lambda value: value["operations"].append({"operation": "nap", "duration_ms": 1,
                                                                     "count": 1, "failure_count": 0})),
            ("quota_events", lambda value: value["quota_events"][0].update(delta_percent=101)),
            ("steps", lambda value: value["steps"][0]["attempts"][0].update(acceptance_duration_ms="1")),
        ):
            with self.subTest(label):
                broken = json.loads(json.dumps(result))
                change(broken)
                self.assertTrue(any(error.startswith(f"result.{label}") for error in validator.errors(broken)),
                                validator.errors(broken))


if __name__ == "__main__":
    unittest.main()
