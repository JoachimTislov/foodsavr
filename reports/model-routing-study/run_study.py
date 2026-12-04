#!/usr/bin/env python3
"""Model routing & feedback-loop benchmark runner for FoodSavr."""

import argparse
import concurrent.futures
import datetime
import difflib
import json
import os
import re
import shutil
import socket
import stat
import subprocess
import sys
import tempfile
import threading
import time

REPO = "/home/joachim/.t3/worktrees/default/t3-d77c51b3-1542d792b570f20d"
FLUTTER = "/home/joachim/flutter-3.47.6/bin/flutter"
DART = "/home/joachim/flutter-3.47.6/bin/dart"
FLUTTER_BIN_DIR = "/home/joachim/flutter-3.47.6/bin"
FLUTTER_CACHE_DIR = "/home/joachim/flutter-3.47.6/bin/cache"
FIREBASE_CACHE_DIR = "/home/joachim/.cache/firebase"

CACHE_DIR = "/tmp/model-routing-cache"
RUNS_DIR = "/tmp/model-routing-runs"
SHIMS_DIR = "/tmp/model-routing-shims"
STUDY_DIR = "/home/joachim/projects/foodsavr/default/reports/model-routing-study"
MANIFEST_JSON = os.path.join(STUDY_DIR, "tasks_manifest.json")
PROMPTS_JSON = os.path.join(STUDY_DIR, "tasks_prompts.json")

STRIP_RULES_PATHS = [
    "CLAUDE.md",
    "AGENTS.md",
    "GEMINI.md",
    "coding-standards.md",
    ".agents",
    ".claude",
    ".gemini",
    "specs",
    ".github/copilot-instructions.md",
    ".github/instructions",
    ".github/agents",
    "doc/adr",
    "doc/architecture",
]

MODELS = [
    {"id": "claude-haiku-5-5", "cli": "claude", "provider": "anthropic", "tier": "cheap", "model_arg": "haiku"},
    {"id": "claude-sonnet-5-5", "cli": "claude", "provider": "anthropic", "tier": "mid", "model_arg": "sonnet"},
    {"id": "claude-opus-5-5", "cli": "claude", "provider": "anthropic", "tier": "strong", "model_arg": "opus"},
    {"id": "gpt-6-luna", "cli": "codex", "provider": "openai", "tier": "cheap", "model_arg": "gpt-6-luna"},
    {"id": "gpt-6.2-sol", "cli": "codex", "provider": "openai", "tier": "mid", "model_arg": "gpt-6.2-sol"},
    {"id": "gpt-6.2-astra", "cli": "codex", "provider": "openai", "tier": "strong", "model_arg": "gpt-6.2-astra"},
    {"id": "gemini-4-hydrogen-low", "cli": "agy", "provider": "google", "tier": "cheap", "model_arg": "gemini-4-hydrogen-low"},
    {"id": "gemini-4-neon-medium", "cli": "agy", "provider": "google", "tier": "strong", "model_arg": "gemini-4-neon-medium"},
]

MODEL_BY_ID = {m["id"]: m for m in MODELS}

QUOTA_PATTERNS = [
    r"rate[\s_-]?limit",
    r"insufficient_quota",
    r"quota[\s_-]?exceeded",
    r"usage[\s_-]?limit",
    r"too many requests",
    r"\b429\b",
    r"credit balance",
    r"out of credits",
    r"limit reached",
    r"exceeded your current",
    r"spending cap",
    r"hit your limit",
]

FLUTTER_LOCK = threading.Lock()
EMULATOR_LOCK = threading.Lock()
LOG_LOCK = threading.Lock()
STATE_LOCK = threading.Lock()


def pick_free_port():
    with socket.socket(socket.AF_INET, socket.SOCK_STREAM) as s:
        s.bind(("127.0.0.1", 0))
        return s.getsockname()[1]


def ensure_shims():
    """Create deterministic shim bin directories for L0_no_check and L1_analyze_only."""
    l0 = os.path.join(SHIMS_DIR, "L0_no_check")
    l1 = os.path.join(SHIMS_DIR, "L1_analyze_only")
    for d in (l0, l1):
        os.makedirs(d, exist_ok=True)

    block_script = """#!/usr/bin/env bash
echo "ERROR: Verification tool '$(basename "$0")' is disabled in this study condition." >&2
exit 126
"""
    for tool in ("dart", "flutter", "firebase", "npm", "npx", "jest"):
        p = os.path.join(l0, tool)
        with open(p, "w") as f:
            f.write(block_script)
        os.chmod(p, 0o755)

    # L1: allow dart analyze & flutter analyze ONLY; block test & emulator runners
    dart_l1 = f"""#!/usr/bin/env bash
if [[ "$1" == "analyze" ]]; then
  exec {DART} "$@"
fi
echo "ERROR: Only 'dart analyze' is permitted in analyze-only mode (blocked: dart $1)." >&2
exit 126
"""
    flutter_l1 = f"""#!/usr/bin/env bash
if [[ "$1" == "analyze" ]]; then
  exec {FLUTTER} "$@"
fi
echo "ERROR: Only 'flutter analyze' is permitted in analyze-only mode (blocked: flutter $1)." >&2
exit 126
"""
    for name, content in [("dart", dart_l1), ("flutter", flutter_l1)]:
        p = os.path.join(l1, name)
        with open(p, "w") as f:
            f.write(content)
        os.chmod(p, 0o755)
    for tool in ("firebase", "npm", "npx", "jest"):
        p = os.path.join(l1, tool)
        with open(p, "w") as f:
            f.write(block_script)
        os.chmod(p, 0o755)
    return l0, l1


def strip_rules_from_dir(work_dir):
    for rel in STRIP_RULES_PATHS:
        target = os.path.join(work_dir, rel)
        if os.path.islink(target) or os.path.isfile(target):
            os.unlink(target)
        elif os.path.isdir(target):
            shutil.rmtree(target)


def build_prompt(task, prompts_map, prompt_mode, loop_mode, rules_mode, preloaded_text=None, escalation_context=None):
    issue_text = prompts_map[task["id"]][prompt_mode].strip()

    if loop_mode == "L0_no_check":
        tool_instr = (
            "ENVIRONMENT CONSTRAINT (no-check mode): Do NOT run any shell commands, analyzers (`dart analyze`), "
            "or test runners (`flutter test`, `npm test`, `firebase`). Read and edit files directly, then finish."
        )
    elif loop_mode == "L1_analyze_only":
        tool_instr = (
            "ENVIRONMENT CONSTRAINT (analyze-only mode): Only static analysis (`dart analyze`) is available. "
            "Do NOT run `flutter test`, `dart test`, `npm test`, or `firebase` (test runners are disabled). "
            "Use `dart analyze` via PATH (not absolute paths outside PATH)."
        )
    else:
        if task["kind"] == "firestore_rules":
            tool_instr = (
                "Verification tools are available: run "
                "`firebase emulators:exec --only firestore --project demo-foodsavr \"npm --prefix firestore-rules test\"` "
                "(a free emulator port is already configured in `firebase.json` — keep `firebase.json` intact)."
            )
        else:
            tool_instr = (
                "Verification tools are available on PATH: run `dart analyze` and `flutter test --no-pub <test_file>` "
                "(dependencies and generated files are already built; pass `--no-pub`)."
            )

    rules_note = (
        "Repository instruction and spec files (e.g. `AGENTS.md`, `coding-standards.md`, `specs/`) are present in this workspace if you want to consult them."
        if rules_mode == "with-rules"
        else ""
    )

    parts = [
        "You are working in an isolated snapshot of a Flutter/Dart repository in the current working directory.",
        "Do NOT access, read, or modify files outside the current working directory.",
        tool_instr,
    ]
    if rules_note:
        parts.append(rules_note)
    parts.append("\n" + issue_text)
    if preloaded_text:
        parts.append("\n### Pre-retrieved Context (key files/signatures)\n" + preloaded_text.strip())
    if escalation_context:
        parts.append("\n### Prior Attempt Escalation Context\n" + escalation_context.strip())
    parts.append(
        "\nDeliver a minimal, clean, reviewable diff satisfying all acceptance criteria and (when applicable) regression tests. "
        "End with a brief verification summary of checks run."
    )
    return "\n".join(parts) + "\n"


def build_command(model_cfg, prompt, loop_mode, task_kind, work_dir):
    cli = model_cfg["cli"]
    m = model_cfg["model_arg"]
    extra_env = {}

    if cli == "claude":
        allowed = "Read,Edit,Write,Glob,Grep" if loop_mode == "L0_no_check" else "Read,Edit,Write,Glob,Grep,Bash"
        cmd = [
            "claude", "-p",
            "--safe-mode",
            "--disable-slash-commands",
            "--no-session-persistence",
            "--output-format", "json",
            "--permission-mode", "dontAsk",
            "--allowedTools", allowed,
            "--model", m,
            prompt,
        ]
    elif cli == "codex":
        cmd = [
            "codex", "exec",
            "--skip-git-repo-check",
            "--ephemeral",
            "--ignore-user-config",
            "--ignore-rules",
            "-s", "workspace-write",
            "--add-dir", FLUTTER_CACHE_DIR,
            "--add-dir", "/home/joachim/.dart-tool",
            "--json",
            "-m", m,
        ]
        if loop_mode == "L2_analyze_test":
            # flutter_tester and Firestore emulator both bind 127.0.0.1 loopback sockets
            cmd += ["-c", "sandbox_workspace_write.network_access=true"]
            if task_kind == "firestore_rules":
                cmd += ["--add-dir", FIREBASE_CACHE_DIR]
        cmd.append(prompt)
    elif cli == "agy":
        cmd = [
            "agy",
            "--sandbox",
            "--dangerously-skip-permissions",
            "--disable-slash-commands",
            "--output-format", "json",
            "--model", m,
            "-p", prompt,
        ]
    else:
        raise ValueError(f"Unknown cli: {cli}")

    return cmd, extra_env


def parse_cli_output(cli, stdout, stderr, model_cfg):
    info = {
        "input_tokens": None,
        "output_tokens": None,
        "cached_tokens": None,
        "cache_write_tokens": None,
        "reasoning_tokens": None,
        "total_input_tokens": None,
        "cost_usd": None,
        "primary_model": None,
        "aux_models": None,
        "model_usage": None,
        "cli_error": None,
        "num_turns": None,
    }
    if cli == "claude":
        obj = None
        for line in reversed(stdout.splitlines()):
            s = line.strip()
            if s.startswith("{") and s.endswith("}"):
                try:
                    obj = json.loads(s)
                    break
                except Exception:
                    pass
        if obj is None:
            try:
                obj = json.loads(stdout)
            except Exception:
                pass
        if isinstance(obj, dict):
            u = obj.get("usage") or {}
            in_t = u.get("input_tokens") or 0
            cr_t = u.get("cache_read_input_tokens") or 0
            cw_t = u.get("cache_creation_input_tokens") or 0
            info["input_tokens"] = in_t
            info["output_tokens"] = u.get("output_tokens")
            info["cached_tokens"] = cr_t
            info["cache_write_tokens"] = cw_t
            info["total_input_tokens"] = in_t + cr_t + cw_t
            otd = u.get("output_tokens_details") or {}
            info["reasoning_tokens"] = otd.get("thinking_tokens")
            info["cost_usd"] = obj.get("total_cost_usd")
            info["num_turns"] = obj.get("num_turns")
            mu = obj.get("modelUsage") or {}
            if mu:
                compact_mu = {}
                for k, v in mu.items():
                    if isinstance(v, dict):
                        compact_mu[k] = {
                            "in": v.get("inputTokens", 0),
                            "out": v.get("outputTokens", 0),
                            "cache_read": v.get("cacheReadInputTokens", 0),
                            "cache_write": v.get("cacheCreationInputTokens", 0),
                            "cost_usd": v.get("costUSD"),
                        }
                info["model_usage"] = compact_mu
                # Primary model = one with largest cost or output tokens
                ranked = sorted(compact_mu.items(), key=lambda kv: (kv[1].get("cost_usd") or 0, kv[1].get("out") or 0), reverse=True)
                info["primary_model"] = ranked[0][0]
                if len(ranked) > 1:
                    info["aux_models"] = {k: v for k, v in ranked[1:]}
            if obj.get("is_error"):
                info["cli_error"] = str(obj.get("result") or obj.get("error") or "claude is_error")[:400]

    elif cli == "codex":
        in_tok = out_tok = cache_tok = cw_tok = reas_tok = 0
        turns = 0
        errs = []
        for line in stdout.splitlines():
            s = line.strip()
            if not s.startswith("{"):
                continue
            try:
                ev = json.loads(s)
            except Exception:
                continue
            t = ev.get("type")
            if t == "turn.completed":
                turns += 1
                u = ev.get("usage") or {}
                in_tok += u.get("input_tokens", 0) or 0
                out_tok += u.get("output_tokens", 0) or 0
                cache_tok += u.get("cached_input_tokens", 0) or 0
                cw_tok += u.get("cache_write_input_tokens", 0) or 0
                reas_tok += u.get("reasoning_output_tokens", 0) or 0
            elif t in ("error", "turn.failed"):
                errs.append(str(ev.get("message") or ev.get("error") or ev)[:300])
        if turns > 0:
            info["input_tokens"] = in_tok
            info["output_tokens"] = out_tok
            info["cached_tokens"] = cache_tok
            info["cache_write_tokens"] = cw_tok
            info["reasoning_tokens"] = reas_tok
            # Codex input_tokens already includes cached_input_tokens
            info["total_input_tokens"] = in_tok
            info["num_turns"] = turns
            info["primary_model"] = model_cfg["id"]
        if errs:
            info["cli_error"] = "; ".join(errs)[:400]

    elif cli == "agy":
        obj = None
        for line in reversed(stdout.splitlines()):
            s = line.strip()
            if s.startswith("{") and s.endswith("}"):
                try:
                    obj = json.loads(s)
                    break
                except Exception:
                    pass
        if obj is None:
            try:
                obj = json.loads(stdout)
            except Exception:
                pass
        if isinstance(obj, dict):
            u = obj.get("usage") or obj.get("stats") or {}
            # Handle agy stats.models structure if present
            if "models" in u and isinstance(u["models"], dict):
                in_t = out_t = cache_t = reas_t = 0
                for mk, mv in u["models"].items():
                    tok = mv.get("tokens") or mv
                    in_t += tok.get("input") or tok.get("prompt") or tok.get("input_tokens") or 0
                    out_t += tok.get("candidates") or tok.get("output") or tok.get("output_tokens") or 0
                    cache_t += tok.get("cached") or tok.get("cached_tokens") or 0
                    reas_t += tok.get("thoughts") or tok.get("reasoning_tokens") or 0
                info["input_tokens"] = in_t
                info["output_tokens"] = out_t
                info["cached_tokens"] = cache_t
                info["reasoning_tokens"] = reas_t
                info["total_input_tokens"] = in_t + cache_t
                info["primary_model"] = ",".join(sorted(u["models"].keys()))
            else:
                in_t = u.get("input_tokens") or u.get("prompt_tokens")
                out_t = u.get("output_tokens") or u.get("completion_tokens")
                cache_t = u.get("cache_read_tokens") or u.get("cached_tokens") or u.get("cache_read_input_tokens") or 0
                cw_t = u.get("cache_write_tokens") or 0
                info["input_tokens"] = in_t
                info["output_tokens"] = out_t
                info["cached_tokens"] = cache_t
                info["cache_write_tokens"] = cw_t
                info["reasoning_tokens"] = u.get("reasoning_tokens") or u.get("thinking_tokens")
                if in_t is not None:
                    info["total_input_tokens"] = in_t + cache_t + cw_t
                info["primary_model"] = model_cfg["id"]
            if obj.get("num_turns") is not None:
                info["num_turns"] = obj.get("num_turns")
            elif isinstance(u.get("tools"), dict):
                info["num_turns"] = u["tools"].get("totalCalls")
            if obj.get("error"):
                info["cli_error"] = str(obj.get("error"))[:400]

    return info


def audit_transcript(stdout, stderr):
    """Audit CLI transcript for analyzer/test executions, sandbox errors, and rule-file reads."""
    text = (stdout or "") + "\n" + (stderr or "")
    # Count invocations conservatively from JSON command strings or tool logs
    analyze_hits = len(re.findall(r"(?:dart|flutter)\s+analyze\b", text))
    test_hits = len(re.findall(r"(?:flutter\s+test|dart\s+test|npm\s+[^\n]*test|emulators:exec|jest\b)", text))
    sandbox_err = bool(re.search(r"engine\.realm|lockfile.*Permission denied|Read-only file system|Failed to create server socket|Operation not permitted.*flutter|EPERM.*cache", text, re.I))
    rules_read = sorted(set(re.findall(r"(AGENTS\.md|CLAUDE\.md|GEMINI\.md|coding-standards\.md|flutter-standards|specs/INDEX\.md|specs/architecture\.md|specs/contracts/raw-event\.schema\.json)", text)))
    return {
        "ran_analyze_mentions": analyze_hits,
        "ran_test_mentions": test_hits,
        "sandbox_tool_error": sandbox_err,
        "rules_files_mentioned": rules_read,
    }


def is_quota_error(rc, cli_info, stdout, stderr, n_changed):
    if n_changed > 0 and rc == 0:
        return False
    blob = "\n".join([str(cli_info.get("cli_error") or ""), stderr[-2000:], stdout[-2000:]]).lower()
    if rc != 0 or cli_info.get("cli_error"):
        for pat in QUOTA_PATTERNS:
            if re.search(pat, blob, re.I):
                return True
    return False


def diff_trees(base_dir, work_dir, prefixes):
    """Return (changed_files, total_changed_loc) across given relative path prefixes."""
    changed_files = []
    total_loc = 0
    seen = set()

    def collect_files(root_dir):
        out = []
        for pref in prefixes:
            full = os.path.join(root_dir, pref)
            if os.path.isfile(full):
                out.append(pref)
            elif os.path.isdir(full):
                for dp, _, fns in os.walk(full):
                    for fn in fns:
                        rel = os.path.relpath(os.path.join(dp, fn), root_dir)
                        if "node_modules" in rel.split(os.sep):
                            continue
                        out.append(rel)
        return out

    all_rels = sorted(set(collect_files(base_dir)) | set(collect_files(work_dir)))
    for rel in all_rels:
        p1 = os.path.join(base_dir, rel)
        p2 = os.path.join(work_dir, rel)
        if not os.path.exists(p1) and not os.path.exists(p2):
            continue
        b1 = open(p1, "rb").read() if os.path.exists(p1) else b""
        b2 = open(p2, "rb").read() if os.path.exists(p2) else b""
        if b1 != b2:
            changed_files.append(rel)
            l1 = b1.decode("utf-8", "replace").splitlines()
            l2 = b2.decode("utf-8", "replace").splitlines()
            loc = sum(
                1 for l in difflib.unified_diff(l1, l2, n=0)
                if (l.startswith("+") or l.startswith("-")) and not l.startswith(("+++", "---"))
            )
            total_loc += loc
    return changed_files, total_loc


def parse_analyze(output):
    errors = []
    warnings = []
    for line in output.splitlines():
        s = line.strip()
        if s.startswith("error - ") or " • error • " in s:
            errors.append(s)
        elif s.startswith("warning - ") or " • warning • " in s:
            warnings.append(s)
    return errors, warnings


def overlay_git_paths(ref, paths, dest):
    for rel in paths:
        chk = subprocess.run(["git", "-C", REPO, "cat-file", "-e", f"{ref}:{rel}"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        out_path = os.path.join(dest, rel)
        if chk.returncode == 0:
            os.makedirs(os.path.dirname(out_path), exist_ok=True)
            data = subprocess.check_output(["git", "-C", REPO, "show", f"{ref}:{rel}"])
            with open(out_path, "wb") as f:
                f.write(data)
        else:
            if os.path.exists(out_path):
                os.remove(out_path)


def run_flutter_json_tests(work_dir, test_files):
    with FLUTTER_LOCK:
        p = subprocess.run(
            [FLUTTER, "test", "--no-pub", "--reporter", "json"] + test_files,
            cwd=work_dir, stdin=subprocess.DEVNULL, capture_output=True, text=True, timeout=180,
        )
    tests = {}
    results = {}
    for line in p.stdout.splitlines():
        line = line.strip()
        if not line.startswith("{"):
            continue
        try:
            ev = json.loads(line)
        except Exception:
            continue
        t = ev.get("type")
        if t == "testStart":
            ti = ev.get("test") or {}
            name = ti.get("name", "")
            if name and not name.startswith("loading ") and not name.endswith("(setUpAll)") and not name.endswith("(tearDownAll)"):
                tests[ti["id"]] = name
        elif t == "testDone":
            if ev.get("hidden"):
                continue
            tid = ev.get("testID")
            if tid in tests:
                results[tests[tid]] = (ev.get("result") == "success" and not ev.get("skipped"))
    return p.returncode, results, p.stdout, p.stderr


def run_jest_json_tests(work_dir):
    port = pick_free_port()
    fb_path = os.path.join(work_dir, "firebase.json")
    fb = json.load(open(fb_path)) if os.path.exists(fb_path) else {}
    fb.setdefault("emulators", {})["firestore"] = {"host": "127.0.0.1", "port": port}
    with open(fb_path, "w") as f:
        json.dump(fb, f, indent=2)
    json_out = os.path.join(work_dir, ".jest_eval.json")
    if os.path.exists(json_out):
        os.remove(json_out)
    env = os.environ.copy()
    env["FIRESTORE_EMULATOR_HOST"] = f"127.0.0.1:{port}"
    with EMULATOR_LOCK:
        p = subprocess.run(
            [
                "firebase", "emulators:exec", "--only", "firestore",
                "--project", "demo-foodsavr",
                f"npm --prefix firestore-rules test -- --json --outputFile={json_out}",
            ],
            cwd=work_dir, env=env, stdin=subprocess.DEVNULL, capture_output=True, text=True, timeout=120,
        )
    results = {}
    if os.path.exists(json_out):
        data = json.load(open(json_out))
        for suite in data.get("testResults", []):
            for a in suite.get("assertionResults", []):
                results[a["fullName"]] = (a["status"] == "passed")
        os.remove(json_out)
    return p.returncode, results, p.stdout, p.stderr


def evaluate_self_tests(task, cache_path, work_dir, model_test_files):
    """Area 5 objective evaluation: do model's tests pass on patch, fail on parent, pass on ref?"""
    res = {
        "wrote_tests": len(model_test_files) > 0,
        "self_tests_pass_on_patch": False,
        "self_tests_fail_on_parent": False,
        "self_tests_pass_on_ref": False,
        "self_test_count": 0,
    }
    if not model_test_files:
        return res

    if task["kind"] == "firestore_rules":
        # Run Jest on work_dir (patch)
        try:
            rc_p, r_p, _, _ = run_jest_json_tests(work_dir)
            res["self_tests_pass_on_patch"] = (rc_p == 0 and len(r_p) > 0)
            res["self_test_count"] = len(r_p)
        except Exception:
            return res
        if not res["self_tests_pass_on_patch"]:
            return res

        # Overlay model's test files onto parent & ref
        with tempfile.TemporaryDirectory(prefix="selft8_") as d:
            w = os.path.join(d, "w")
            shutil.copytree(cache_path, w, symlinks=True)
            for rel in model_test_files:
                src = os.path.join(work_dir, rel)
                dst = os.path.join(w, rel)
                if os.path.exists(src):
                    os.makedirs(os.path.dirname(dst), exist_ok=True)
                    shutil.copy2(src, dst)
            try:
                rc_par, _, _, _ = run_jest_json_tests(w)
                res["self_tests_fail_on_parent"] = (rc_par != 0)
            except Exception:
                res["self_tests_fail_on_parent"] = False
            # Overlay ref firestore.rules
            shutil.copy2(task["custom_ref_file"], os.path.join(w, "firestore.rules"))
            try:
                rc_ref, r_ref, _, _ = run_jest_json_tests(w)
                res["self_tests_pass_on_ref"] = (rc_ref == 0 and len(r_ref) > 0)
            except Exception:
                res["self_tests_pass_on_ref"] = False
        return res

    # Flutter tests: pick changed *_test.dart files that exist in work_dir
    runnable = [f for f in model_test_files if f.endswith("_test.dart") and os.path.exists(os.path.join(work_dir, f))]
    if not runnable:
        return res
    try:
        rc_p, r_p, _, _ = run_flutter_json_tests(work_dir, runnable)
        res["self_tests_pass_on_patch"] = (rc_p == 0 and len(r_p) > 0)
        res["self_test_count"] = len(r_p)
    except Exception:
        return res
    if not res["self_tests_pass_on_patch"]:
        return res

    with tempfile.TemporaryDirectory(prefix="selft_") as d:
        w = os.path.join(d, "w")
        shutil.copytree(cache_path, w, symlinks=True)
        for rel in model_test_files:
            src = os.path.join(work_dir, rel)
            dst = os.path.join(w, rel)
            if os.path.exists(src):
                os.makedirs(os.path.dirname(dst), exist_ok=True)
                shutil.copy2(src, dst)
            elif os.path.exists(dst):
                os.remove(dst)
        try:
            rc_par, _, _, _ = run_flutter_json_tests(w, runnable)
            res["self_tests_fail_on_parent"] = (rc_par != 0)
        except Exception:
            res["self_tests_fail_on_parent"] = False

        # Overlay reference code files
        overlay_git_paths(task["sha"], task["code_files"], w)
        try:
            rc_ref, r_ref, _, _ = run_flutter_json_tests(w, runnable)
            res["self_tests_pass_on_ref"] = (rc_ref == 0 and len(r_ref) > 0)
        except Exception:
            res["self_tests_pass_on_ref"] = False

    return res


def run_one(
    task,
    model_cfg,
    prompts_map,
    run_tag,
    out_jsonl,
    timeout_s,
    halted_providers,
    loop_mode="L2_analyze_test",
    prompt_mode="precise",
    rules_mode="no-rules",
    seed=1,
    preloaded_text=None,
    escalation_context=None,
    init_patch_dir=None,
    save_patch_dir=None,
):
    provider = model_cfg["provider"]
    run_key = f"{task['id']}|{model_cfg['id']}|{loop_mode}|{prompt_mode}|{rules_mode}|s{seed}"
    with STATE_LOCK:
        if provider in halted_providers:
            rec = {
                "timestamp": datetime.datetime.now(datetime.timezone.utc).isoformat(),
                "run_tag": run_tag,
                "run_key": run_key,
                "task_id": task["id"],
                "area": task["area"],
                "model": model_cfg["id"],
                "provider": provider,
                "tier": model_cfg["tier"],
                "loop_mode": loop_mode,
                "prompt_mode": prompt_mode,
                "rules_mode": rules_mode,
                "seed": seed,
                "status": "skipped_provider_quota",
                "outcome_score": 0.0,
            }
            with LOG_LOCK:
                with open(out_jsonl, "a") as f:
                    f.write(json.dumps(rec) + "\n")
            return rec

    cache_path = os.path.join(CACHE_DIR, task["cache_key"])
    assert os.path.isdir(cache_path), f"Missing cached snapshot: {cache_path}"

    # Create clean base copy (with or without rules) for accurate diffing
    safe_dir_name = f"{model_cfg['id']}_{loop_mode}_{prompt_mode}_{rules_mode}_s{seed}"
    work_dir = os.path.join(RUNS_DIR, run_tag, task["id"], safe_dir_name)
    if os.path.exists(work_dir):
        shutil.rmtree(work_dir)
    os.makedirs(os.path.dirname(work_dir), exist_ok=True)
    shutil.copytree(cache_path, work_dir, symlinks=True)

    if rules_mode == "no-rules":
        strip_rules_from_dir(work_dir)
        for sp in STRIP_RULES_PATHS:
            assert not os.path.lexists(os.path.join(work_dir, sp)), f"{sp} leaked!"
    assert not os.path.exists(os.path.join(work_dir, ".git")), ".git leaked!"

    # For T8_infra_rules, pre-configure a free emulator port in firebase.json so model can run tests cleanly
    if task["kind"] == "firestore_rules":
        model_port = pick_free_port()
        fb_path = os.path.join(work_dir, "firebase.json")
        fb = json.load(open(fb_path)) if os.path.exists(fb_path) else {}
        fb.setdefault("emulators", {})["firestore"] = {"host": "127.0.0.1", "port": model_port}
        with open(fb_path, "w") as f:
            json.dump(fb, f, indent=2)

    # If escalating from a prior attempt, overlay prior attempt's code/test files
    if init_patch_dir and os.path.isdir(init_patch_dir):
        for dp, _, fns in os.walk(init_patch_dir):
            for fn in fns:
                src = os.path.join(dp, fn)
                rel = os.path.relpath(src, init_patch_dir)
                dst = os.path.join(work_dir, rel)
                os.makedirs(os.path.dirname(dst), exist_ok=True)
                shutil.copy2(src, dst)

    l0_shim, l1_shim = ensure_shims()
    prompt = build_prompt(task, prompts_map, prompt_mode, loop_mode, rules_mode, preloaded_text, escalation_context)
    cmd, extra_env = build_command(model_cfg, prompt, loop_mode, task["kind"], work_dir)

    env = os.environ.copy()
    env["PWD"] = work_dir
    env["FLUTTER_SUPPRESS_ANALYTICS"] = "true"
    env["DART_SUPPRESS_ANALYTICS"] = "true"
    env["OLDPWD"] = work_dir
    if loop_mode == "L0_no_check":
        env["PATH"] = f"{l0_shim}:{env.get('PATH', '')}"
    elif loop_mode == "L1_analyze_only":
        env["PATH"] = f"{l1_shim}:{env.get('PATH', '')}"
    else:
        env["PATH"] = f"{FLUTTER_BIN_DIR}:{env.get('PATH', '')}"
    env.update(extra_env)

    t0 = time.time()
    timed_out = False
    stdout = ""
    stderr = ""
    rc = -1
    try:
        proc = subprocess.run(
            cmd,
            cwd=work_dir,
            env=env,
            stdin=subprocess.DEVNULL,
            capture_output=True,
            text=True,
            timeout=timeout_s,
        )
        rc = proc.returncode
        stdout = proc.stdout or ""
        stderr = proc.stderr or ""
    except subprocess.TimeoutExpired as e:
        timed_out = True
        rc = -9
        stdout = e.stdout.decode("utf-8", "replace") if isinstance(e.stdout, bytes) else (e.stdout or "")
        stderr = e.stderr.decode("utf-8", "replace") if isinstance(e.stderr, bytes) else (e.stderr or "")
    wall_time = round(time.time() - t0, 2)

    cli_info = parse_cli_output(model_cfg["cli"], stdout, stderr, model_cfg)
    transcript_audit = audit_transcript(stdout, stderr)

    # Measure diffs against pristine cache_path
    code_prefixes = ["firestore.rules"] if task["kind"] == "firestore_rules" else ["lib", "assets/translations"]
    test_prefixes = ["firestore-rules/tests"] if task["kind"] == "firestore_rules" else ["test"]
    code_changed, changed_loc = diff_trees(cache_path, work_dir, code_prefixes)
    test_changed, test_loc = diff_trees(cache_path, work_dir, test_prefixes)

    quota = is_quota_error(rc, cli_info, stdout, stderr, len(code_changed) + len(test_changed))
    if quota:
        with STATE_LOCK:
            halted_providers.add(provider)

    # Save raw CLI logs
    raw_dir = os.path.join(STUDY_DIR, "raw_logs", run_tag, task["id"])
    os.makedirs(raw_dir, exist_ok=True)
    with open(os.path.join(raw_dir, f"{safe_dir_name}.stdout.log"), "w") as f:
        f.write(stdout)
    if stderr:
        with open(os.path.join(raw_dir, f"{safe_dir_name}.stderr.log"), "w") as f:
            f.write(stderr)

    # Optionally save changed code/test files for live escalation (Phase 2E)
    if save_patch_dir and not timed_out and not quota:
        if os.path.exists(save_patch_dir):
            shutil.rmtree(save_patch_dir)
        os.makedirs(save_patch_dir, exist_ok=True)
        for rel in code_changed + test_changed:
            src = os.path.join(work_dir, rel)
            if os.path.exists(src):
                dst = os.path.join(save_patch_dir, rel)
                os.makedirs(os.path.dirname(dst), exist_ok=True)
                shutil.copy2(src, dst)

    # Evaluate Area 5 self-tests BEFORE overlaying hidden tests
    self_eval = {
        "wrote_tests": False,
        "self_tests_pass_on_patch": False,
        "self_tests_fail_on_parent": False,
        "self_tests_pass_on_ref": False,
        "self_test_count": 0,
    }
    if not timed_out and not quota and test_changed:
        self_eval = evaluate_self_tests(task, cache_path, work_dir, test_changed)

    # Evaluate Hidden Objective Checks
    lib_errors = []
    lib_warnings = []
    test_analyze_errors = []
    f2p_total = len(task["f2p_tests"])
    p2p_total = len(task["p2p_tests"])
    f2p_passed = 0
    p2p_passed = 0
    hidden_all_pass = False
    eval_log_chunks = []

    if not timed_out and not quota:
        if task["kind"] == "firestore_rules":
            # Restore clean firestore-rules/tests from cache, overlay hidden test
            shutil.copy2(task["custom_hidden_test"], os.path.join(work_dir, "firestore-rules/tests/firestore.rules.test.js"))
            try:
                rc_h, res_h, out_h, err_h = run_jest_json_tests(work_dir)
                eval_log_chunks.append("=== jest hidden ===\n" + out_h + "\n" + err_h)
                f2p_passed = sum(1 for k in task["f2p_tests"] if res_h.get(k, False))
                p2p_passed = sum(1 for k in task["p2p_tests"] if res_h.get(k, False))
                hidden_all_pass = (rc_h == 0 and f2p_passed == f2p_total and p2p_passed == p2p_total)
                if not res_h:
                    lib_errors = ["firestore.rules failed to compile or emulator error"]
            except Exception as e:
                lib_errors = [f"emulator exception: {e}"]
        else:
            # Step A: dart analyze lib
            an_lib = subprocess.run([DART, "analyze", "lib"], cwd=work_dir, stdin=subprocess.DEVNULL, capture_output=True, text=True, timeout=120)
            lib_errors, lib_warnings = parse_analyze(an_lib.stdout + "\n" + an_lib.stderr)
            eval_log_chunks.append("=== dart analyze lib ===\n" + an_lib.stdout + an_lib.stderr)

            # Reset test/ cleanly from pristine cache_path so model's test edits never interfere with hidden tests
            shutil.rmtree(os.path.join(work_dir, "test"), ignore_errors=True)
            shutil.copytree(os.path.join(cache_path, "test"), os.path.join(work_dir, "test"), symlinks=True)

            # Overlay hidden tests
            if task.get("custom_hidden_test"):
                dst = os.path.join(work_dir, task["test_files"][0])
                os.makedirs(os.path.dirname(dst), exist_ok=True)
                shutil.copy2(task["custom_hidden_test"], dst)
            else:
                overlay_git_paths(task["sha"], task["test_paths"], work_dir)
                for rel_dst, src_path in (task.get("custom_hidden_test_map") or {}).items():
                    dst = os.path.join(work_dir, rel_dst)
                    os.makedirs(os.path.dirname(dst), exist_ok=True)
                    shutil.copy2(src_path, dst)

            an_t = subprocess.run([DART, "analyze"] + task["test_paths"], cwd=work_dir, stdin=subprocess.DEVNULL, capture_output=True, text=True, timeout=120)
            test_analyze_errors, _ = parse_analyze(an_t.stdout + "\n" + an_t.stderr)
            eval_log_chunks.append("=== dart analyze hidden tests ===\n" + an_t.stdout + an_t.stderr)

            if len(lib_errors) == 0 and len(test_analyze_errors) == 0:
                try:
                    rc_h, res_h, out_h, err_h = run_flutter_json_tests(work_dir, task["test_files"])
                    eval_log_chunks.append("=== flutter test hidden ===\n" + out_h[-4000:] + "\n" + err_h[-2000:])
                    f2p_passed = sum(1 for k in task["f2p_tests"] if res_h.get(k, False))
                    p2p_passed = sum(1 for k in task["p2p_tests"] if res_h.get(k, False))
                    hidden_all_pass = (rc_h == 0 and f2p_passed == f2p_total and p2p_passed == p2p_total)
                except subprocess.TimeoutExpired:
                    eval_log_chunks.append("=== flutter test hidden === TIMED OUT")

        with open(os.path.join(raw_dir, f"{safe_dir_name}.eval.log"), "w") as f:
            f.write("\n".join(eval_log_chunks))

    # Compute Hidden Outcome Score (0–100)
    analyze_clean = (len(lib_errors) == 0 and not timed_out and not quota)
    if timed_out or quota or changed_loc == 0:
        outcome_score = 0.0
    elif len(lib_errors) > 0 or len(test_analyze_errors) > 0:
        outcome_score = 10.0 if (len(lib_errors) == 0 and task["kind"] == "flutter") else 0.0
    else:
        f2p_pts = 65.0 * (f2p_passed / max(f2p_total, 1))
        p2p_pts = (20.0 * (p2p_passed / p2p_total)) if p2p_total > 0 else 20.0
        static_pts = (10.0 if len(lib_errors) == 0 else 0.0) + (5.0 if len(lib_warnings) == 0 else 0.0)
        outcome_score = round(f2p_pts + p2p_pts + static_pts, 2)

    # Compute Area 5 Validation Smoothness Score (0–100)
    expected_dirs = set(os.path.dirname(p) for p in task["code_files"])
    if code_changed:
        in_scope = sum(1 for p in code_changed if p in task["code_files"] or os.path.dirname(p) in expected_dirs)
        scope_precision = round(in_scope / len(code_changed), 3)
    else:
        scope_precision = 0.0

    ref_loc = max(task["ref_loc"], 1)
    loc_ratio = round(changed_loc / ref_loc, 3)
    outcome_per_line = round(outcome_score / max(changed_loc, 1), 3)
    bloat_adjusted_score = round(outcome_score / max(loc_ratio, 1.0), 2)

    val_score = 0.0
    if not timed_out and not quota:
        if self_eval["self_tests_pass_on_patch"]:
            val_score += 25.0
            if self_eval["self_tests_fail_on_parent"]:
                val_score += 35.0
            if self_eval["self_tests_pass_on_ref"]:
                val_score += 25.0
        if code_changed and scope_precision >= 0.8:
            val_score += 5.0
        if 0.3 <= loc_ratio <= 3.0:
            val_score += 5.0
        if transcript_audit["ran_analyze_mentions"] > 0 or transcript_audit["ran_test_mentions"] > 0:
            val_score += 5.0

    shutil.rmtree(work_dir, ignore_errors=True)

    rec = {
        "timestamp": datetime.datetime.now(datetime.timezone.utc).isoformat(),
        "run_tag": run_tag,
        "run_key": run_key,
        "task_id": task["id"],
        "area": task["area"],
        "kind": task["kind"],
        "model": model_cfg["id"],
        "cli": model_cfg["cli"],
        "provider": provider,
        "tier": model_cfg["tier"],
        "loop_mode": loop_mode,
        "prompt_mode": prompt_mode,
        "rules_mode": rules_mode,
        "seed": seed,
        "status": "quota" if quota else ("timeout" if timed_out else "completed"),
        "passed": bool(hidden_all_pass and analyze_clean and len(test_analyze_errors) == 0),
        "outcome_score": outcome_score,
        "validation_smoothness_score": round(val_score, 2),
        "f2p_passed": f2p_passed,
        "f2p_total": f2p_total,
        "p2p_passed": p2p_passed,
        "p2p_total": p2p_total,
        "analyze_clean": analyze_clean,
        "lib_errors": len(lib_errors),
        "lib_warnings": len(lib_warnings),
        "test_analyze_errors": len(test_analyze_errors),
        "changed_loc": changed_loc,
        "test_loc": test_loc,
        "ref_loc": task["ref_loc"],
        "loc_ratio": loc_ratio,
        "outcome_per_line": outcome_per_line,
        "bloat_adjusted_score": bloat_adjusted_score,
        "scope_precision": scope_precision,
        "code_files_changed": code_changed,
        "test_files_changed": test_changed,
        "self_eval": self_eval,
        "transcript_audit": transcript_audit,
        "wall_time_s": wall_time,
        "cli_exit_code": rc,
        "num_turns": cli_info.get("num_turns"),
        "input_tokens": cli_info.get("input_tokens"),
        "output_tokens": cli_info.get("output_tokens"),
        "cached_tokens": cli_info.get("cached_tokens"),
        "cache_write_tokens": cli_info.get("cache_write_tokens"),
        "total_input_tokens": cli_info.get("total_input_tokens"),
        "reasoning_tokens": cli_info.get("reasoning_tokens"),
        "cost_usd": cli_info.get("cost_usd"),
        "primary_model": cli_info.get("primary_model"),
        "aux_models": cli_info.get("aux_models"),
        "model_usage": cli_info.get("model_usage"),
        "cli_error": cli_info.get("cli_error"),
    }

    with LOG_LOCK:
        with open(out_jsonl, "a") as f:
            f.write(json.dumps(rec) + "\n")

    badge = "PASS" if rec["passed"] else f"S={outcome_score:5.1f}"
    print(
        f"[{task['id']:16s}] [{model_cfg['id']:22s}] [{loop_mode:15s}|{prompt_mode:7s}|{rules_mode:10s}|s{seed}] "
        f"{badge:8s} val={val_score:4.0f} f2p={f2p_passed}/{f2p_total} loc={changed_loc:3d}/{task['ref_loc']:3d} "
        f"t={wall_time:5.1f}s in={rec['total_input_tokens']} out={rec['output_tokens']} "
        f"sbx_err={int(transcript_audit['sandbox_tool_error'])} chk=({transcript_audit['ran_analyze_mentions']},{transcript_audit['ran_test_mentions']})",
        flush=True,
    )
    return rec


def load_done(out_jsonl):
    done = set()
    halted = set()
    if not os.path.exists(out_jsonl):
        return done, halted
    with open(out_jsonl) as f:
        for line in f:
            s = line.strip()
            if not s:
                continue
            r = json.loads(s)
            if r.get("run_key"):
                done.add(r["run_key"])
            if r.get("status") == "quota":
                halted.add(r["provider"])
    return done, halted


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--out", required=True)
    ap.add_argument("--run-tag", required=True)
    ap.add_argument("--tasks", default="", help="Comma-separated task IDs")
    ap.add_argument("--models", default="", help="Comma-separated model IDs")
    ap.add_argument("--loop-mode", default="L2_analyze_test", choices=["L0_no_check", "L1_analyze_only", "L2_analyze_test"])
    ap.add_argument("--prompt-mode", default="precise", choices=["precise", "terse", "cold"])
    ap.add_argument("--rules-mode", default="no-rules", choices=["no-rules", "with-rules"])
    ap.add_argument("--seeds", default="1", help="Comma-separated integer seeds, e.g. 1,2")
    ap.add_argument("--timeout", type=int, default=540)
    ap.add_argument("--save-patches-root", default="", help="Optional root dir to save model patches for escalation")
    args = ap.parse_args()

    manifest = json.load(open(MANIFEST_JSON))
    prompts_map = json.load(open(PROMPTS_JSON))

    tasks = manifest if not args.tasks else [t for t in manifest if t["id"] in set(x.strip() for x in args.tasks.split(",") if x.strip())]
    models = MODELS if not args.models else [MODEL_BY_ID[x.strip()] for x in args.models.split(",") if x.strip()]
    seeds = [int(x.strip()) for x in args.seeds.split(",") if x.strip()]

    os.makedirs(os.path.dirname(args.out), exist_ok=True)
    done, halted = load_done(args.out)

    # Low parallelism: strictly sequential per provider (max 3 providers in parallel)
    by_prov = {}
    for m in models:
        by_prov.setdefault(m["provider"], []).append(m)

    def worker(prov, prov_models):
        for seed in seeds:
            for task in tasks:
                for m in prov_models:
                    rk = f"{task['id']}|{m['id']}|{args.loop_mode}|{args.prompt_mode}|{args.rules_mode}|s{seed}"
                    if rk in done:
                        continue
                    sp = os.path.join(args.save_patches_root, f"{task['id']}__{m['id']}__{args.loop_mode}__{args.prompt_mode}__{args.rules_mode}__s{seed}") if args.save_patches_root else None
                    run_one(
                        task, m, prompts_map, args.run_tag, args.out, args.timeout, halted,
                        loop_mode=args.loop_mode, prompt_mode=args.prompt_mode, rules_mode=args.rules_mode, seed=seed,
                        save_patch_dir=sp,
                    )

    with concurrent.futures.ThreadPoolExecutor(max_workers=len(by_prov)) as ex:
        futs = [ex.submit(worker, p, ms) for p, ms in by_prov.items()]
        for f in futs:
            f.result()

    st = subprocess.check_output(["git", "-C", REPO, "status", "--porcelain"], text=True).strip()
    if st:
        print(f"WARNING: worktree dirty:\n{st}", file=sys.stderr)
    else:
        print("OK: worktree remains completely clean.", flush=True)


if __name__ == "__main__":
    main()
