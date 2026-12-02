#!/usr/bin/env python3
"""Native-condition Flutter/Dart benchmark runner across local model CLIs."""

import argparse
import concurrent.futures
import datetime
import json
import os
import re
import shutil
import subprocess
import sys
import threading
import time

REPO = "/home/joachim/.t3/worktrees/default/t3-3a346b9f-b0f950973fedae02"
FLUTTER = "/home/joachim/flutter-3.47.6/bin/flutter"
DART = "/home/joachim/flutter-3.47.6/bin/dart"
FLUTTER_BIN_DIR = "/home/joachim/flutter-3.47.6/bin"
CACHE_DIR = "/tmp/native-bench-cache"
RUNS_DIR = "/tmp/native-bench-runs"
REPORT_DIR = "/home/joachim/projects/foodsavr/default/reports/native-model-benchmark"
TASKS_JSON = os.path.join(REPORT_DIR, "tasks.json")

STRIP_PATHS = [
    "CLAUDE.md",
    "AGENTS.md",
    "GEMINI.md",
    ".agents",
    ".claude",
    ".gemini",
    "specs",
    ".github/copilot-instructions.md",
]

MODELS = [
    {
        "id": "claude-opus-5-5",
        "cli": "claude",
        "provider": "anthropic",
        "tier": "strong",
        "model_arg": "opus",
    },
    {
        "id": "claude-haiku-5-5",
        "cli": "claude",
        "provider": "anthropic",
        "tier": "cheap",
        "model_arg": "haiku",
    },
    {
        "id": "gpt-6.2-astra",
        "cli": "codex",
        "provider": "openai",
        "tier": "strong",
        "model_arg": "gpt-6.2-astra",
    },
    {
        "id": "gpt-6-luna",
        "cli": "codex",
        "provider": "openai",
        "tier": "cheap",
        "model_arg": "gpt-6-luna",
    },
    {
        "id": "gemini-4-neon-medium",
        "cli": "agy",
        "provider": "google",
        "tier": "strong",
        "model_arg": "gemini-4-neon-medium",
    },
    {
        "id": "gemini-4-hydrogen-low",
        "cli": "agy",
        "provider": "google",
        "tier": "cheap",
        "model_arg": "gemini-4-hydrogen-low",
    },
    {
        "id": "qwen4-max",
        "cli": "opencode",
        "provider": "opencode-go",
        "tier": "strong",
        "model_arg": "opencode-go/qwen4-max",
    },
    {
        "id": "glm-5.3",
        "cli": "opencode",
        "provider": "opencode-go",
        "tier": "mid",
        "model_arg": "opencode-go/glm-5.3",
    },
]

PROMPT_TEMPLATE = """You are working in a Flutter/Dart repository snapshot in the current working directory.
Make the necessary code changes under `lib/` to satisfy the task below.
Do not access or modify files outside the current working directory.
If you run Flutter or Dart commands, use `/home/joachim/flutter-3.47.6/bin/flutter` and `/home/joachim/flutter-3.47.6/bin/dart` (pass `--no-pub` to `flutter test` / `flutter analyze`; dependencies and generated files are already built).

Task:
{task_prompt}
"""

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
LOG_LOCK = threading.Lock()
STATE_LOCK = threading.Lock()


def build_command(model_cfg, prompt):
    cli = model_cfg["cli"]
    m = model_cfg["model_arg"]
    extra_env = {}
    if cli == "claude":
        cmd = [
            "claude", "-p",
            "--safe-mode",
            "--disable-slash-commands",
            "--no-session-persistence",
            "--output-format", "json",
            "--permission-mode", "dontAsk",
            "--allowedTools", "Read,Edit,Write,Glob,Grep,Bash",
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
            "--json",
            "-m", m,
            prompt,
        ]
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
    elif cli == "opencode":
        cmd = [
            "opencode", "run",
            "--standalone",
            "--auto",
            "--archived",
            "--format", "json",
            "-m", m,
            prompt,
        ]
        extra_env["OPENCODE_CONFIG_CONTENT"] = '{"permission":{"external_directory":"deny"}}'
    else:
        raise ValueError(f"Unknown cli: {cli}")
    return cmd, extra_env


def parse_cli_output(cli, stdout, stderr):
    info = {
        "input_tokens": None,
        "output_tokens": None,
        "cached_tokens": None,
        "cache_write_tokens": None,
        "reasoning_tokens": None,
        "cost_usd": None,
        "resolved_model": None,
        "cli_error": None,
        "num_turns": None,
    }
    if cli == "claude":
        # Last JSON object in stdout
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
            info["input_tokens"] = u.get("input_tokens")
            info["output_tokens"] = u.get("output_tokens")
            info["cached_tokens"] = u.get("cache_read_input_tokens")
            info["cache_write_tokens"] = u.get("cache_creation_input_tokens")
            otd = u.get("output_tokens_details") or {}
            info["reasoning_tokens"] = otd.get("thinking_tokens")
            info["cost_usd"] = obj.get("total_cost_usd")
            info["num_turns"] = obj.get("num_turns")
            mu = obj.get("modelUsage") or {}
            if mu:
                info["resolved_model"] = ",".join(sorted(mu.keys()))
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
            info["num_turns"] = turns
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
        if isinstance(obj, dict):
            u = obj.get("usage") or {}
            info["input_tokens"] = u.get("input_tokens")
            info["output_tokens"] = u.get("output_tokens")
            info["cached_tokens"] = u.get("cache_read_tokens")
            info["reasoning_tokens"] = u.get("thinking_tokens")
            info["num_turns"] = obj.get("num_turns")
            if obj.get("status") != "SUCCESS":
                info["cli_error"] = str(obj.get("error") or obj.get("status"))[:400]

    elif cli == "opencode":
        in_tok = out_tok = cache_tok = cw_tok = reas_tok = 0
        cost = 0.0
        steps = 0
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
            if t == "step_finish":
                steps += 1
                part = ev.get("part") or {}
                cost += float(part.get("cost") or 0.0)
                tok = part.get("tokens") or {}
                in_tok += tok.get("input", 0) or 0
                out_tok += tok.get("output", 0) or 0
                reas_tok += tok.get("reasoning", 0) or 0
                c = tok.get("cache") or {}
                cache_tok += c.get("read", 0) or 0
                cw_tok += c.get("write", 0) or 0
            elif t == "error":
                errs.append(str(ev.get("error") or ev)[:300])
        if steps > 0:
            info["input_tokens"] = in_tok
            info["output_tokens"] = out_tok
            info["cached_tokens"] = cache_tok
            info["cache_write_tokens"] = cw_tok
            info["reasoning_tokens"] = reas_tok
            info["cost_usd"] = round(cost, 6)
            info["num_turns"] = steps
        if errs:
            info["cli_error"] = "; ".join(errs)[:400]

    return info


def is_quota_error(rc, cli_info, stdout, stderr, lib_changed):
    if rc == 0 and not cli_info.get("cli_error") and lib_changed > 0:
        return False
    haystack = "\n".join([
        str(cli_info.get("cli_error") or ""),
        stderr[-2000:] if stderr else "",
        stdout[-2000:] if (rc != 0 or cli_info.get("cli_error")) else "",
    ]).lower()
    for pat in QUOTA_PATTERNS:
        if re.search(pat, haystack):
            return True
    return False


def overlay_paths(ref, paths, dest):
    for rel in paths:
        chk = subprocess.run(
            ["git", "-C", REPO, "cat-file", "-e", f"{ref}:{rel}"],
            stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
        )
        out_path = os.path.join(dest, rel)
        if chk.returncode == 0:
            os.makedirs(os.path.dirname(out_path), exist_ok=True)
            data = subprocess.check_output(["git", "-C", REPO, "show", f"{ref}:{rel}"])
            with open(out_path, "wb") as f:
                f.write(data)
        else:
            if os.path.exists(out_path):
                os.remove(out_path)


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


def diff_lib_files(base_dir, work_dir):
    changed = []
    base_lib = os.path.join(base_dir, "lib")
    work_lib = os.path.join(work_dir, "lib")
    seen = set()
    for root_base, root_cur in [(base_lib, work_lib), (work_lib, base_lib)]:
        for dirpath, _, filenames in os.walk(root_base):
            for fn in filenames:
                rel = os.path.relpath(os.path.join(dirpath, fn), root_base)
                if rel in seen:
                    continue
                seen.add(rel)
                p1 = os.path.join(base_lib, rel)
                p2 = os.path.join(work_lib, rel)
                if not os.path.exists(p1) or not os.path.exists(p2):
                    changed.append("lib/" + rel)
                else:
                    with open(p1, "rb") as f1, open(p2, "rb") as f2:
                        if f1.read() != f2.read():
                            changed.append("lib/" + rel)
    return sorted(changed)


def classify_failure(timed_out, quota, cli_rc, cli_err, lib_changed, lib_errors, test_analyze_errors, tests_passed, test_out):
    if quota:
        return "quota", (cli_err or "provider quota/rate limit")[:250]
    if timed_out:
        return "timeout", "CLI exceeded timeout"
    if not lib_changed and not tests_passed:
        return "other", f"no edits made under lib/ (rc={cli_rc}; err={cli_err or 'none'})"[:250]

    all_errs_text = "\n".join(lib_errors + test_analyze_errors)
    if not tests_passed and test_out:
        # Check compiler errors in flutter test output too
        comp_lines = [l for l in test_out.splitlines() if "Error:" in l or "error -" in l]
        if comp_lines:
            all_errs_text += "\n" + "\n".join(comp_lines[:10])

    unknown_sym_markers = [
        "undefined_identifier", "undefined_method", "undefined_getter",
        "undefined_setter", "undefined_function", "undefined_class",
        "undefined_named_parameter", "non_existent_named_parameter",
        "uri_does_not_exist", "not_a_type", "undefined_enum_constant",
        "Error: Getter not found", "Error: Method not found",
        "Error: Setter not found", "Error: Couldn't find constructor",
        "Error: Type '", "not found in", "isn't defined for",
        "No named parameter with the name",
    ]
    type_err_markers = [
        "argument_type_not_assignable", "invalid_assignment",
        "return_of_invalid_type", "unchecked_use_of_nullable_value",
        "invalid_override", "missing_required_argument",
        "extra_positional_arguments", "not_enough_positional_arguments",
        "invalid_null_aware_operator", "const_with_non_const",
        "const_eval_throws_exception", "list_element_type_not_assignable",
        "map_value_type_not_assignable", "map_key_type_not_assignable",
        "can't be assigned to the parameter type",
        "can't be assigned to a variable of type",
        "can't be returned from",
        "isn't a valid override",
        "type 'Null' is not a subtype",
        "is not a subtype of type",
    ]

    if lib_errors or test_analyze_errors or (not tests_passed and "Failed to load" in test_out):
        if any(m in all_errs_text for m in unknown_sym_markers):
            first = (lib_errors + test_analyze_errors)[0] if (lib_errors or test_analyze_errors) else all_errs_text[:200]
            return "unknown symbol", first[:250]
        if any(m in all_errs_text for m in type_err_markers):
            first = (lib_errors + test_analyze_errors)[0] if (lib_errors or test_analyze_errors) else all_errs_text[:200]
            return "type error", first[:250]
        if lib_errors or test_analyze_errors:
            return "other", (lib_errors + test_analyze_errors)[0][:250]
        return "other", "test compilation/load error: " + all_errs_text[:200]

    if not tests_passed:
        if "is not a subtype of type" in test_out or "TypeError" in test_out:
            return "type error", "runtime TypeError in tests"
        # Extract failing test line
        fail_lines = [l.strip() for l in test_out.splitlines() if "[E]" in l or "Expected:" in l or "Actual:" in l or "RenderFlex overflowed" in l]
        detail = " | ".join(fail_lines[:3]) if fail_lines else test_out.strip().splitlines()[-1] if test_out.strip() else "test failed"
        return "wrong behaviour", detail[:250]

    return None, None


def run_one(task, model_cfg, run_tag, out_jsonl, timeout_s, halted_providers):
    provider = model_cfg["provider"]
    with STATE_LOCK:
        if provider in halted_providers:
            rec = {
                "timestamp": datetime.datetime.now(datetime.timezone.utc).isoformat(),
                "run_tag": run_tag,
                "task_id": task["id"],
                "commit": task["short"],
                "model": model_cfg["id"],
                "cli": model_cfg["cli"],
                "provider": provider,
                "tier": model_cfg["tier"],
                "status": "skipped_provider_quota",
                "passed": False,
                "analyze_clean": None,
                "tests_passed": False,
                "failure_class": "quota",
                "failure_detail": f"provider {provider} halted after earlier quota error",
            }
            with LOG_LOCK:
                with open(out_jsonl, "a") as f:
                    f.write(json.dumps(rec) + "\n")
            return rec

    cache_path = os.path.join(CACHE_DIR, task["short"])
    if not os.path.isdir(cache_path):
        raise RuntimeError(f"Missing cached snapshot: {cache_path}")

    work_dir = os.path.join(RUNS_DIR, run_tag, task["short"], model_cfg["id"])
    if os.path.exists(work_dir):
        shutil.rmtree(work_dir)
    os.makedirs(os.path.dirname(work_dir), exist_ok=True)
    shutil.copytree(cache_path, work_dir, symlinks=True)

    # Sanity check: ensure no .git and no stripped rule files exist
    assert not os.path.exists(os.path.join(work_dir, ".git")), ".git leaked into snapshot!"
    for sp in STRIP_PATHS:
        assert not os.path.exists(os.path.join(work_dir, sp)), f"{sp} leaked into snapshot!"

    full_prompt = PROMPT_TEMPLATE.format(task_prompt=task["prompt"].strip())
    cmd, extra_env = build_command(model_cfg, full_prompt)

    env = os.environ.copy()
    env["PWD"] = work_dir
    env["OLDPWD"] = work_dir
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
        stdout = (e.stdout.decode("utf-8", "replace") if isinstance(e.stdout, bytes) else (e.stdout or ""))
        stderr = (e.stderr.decode("utf-8", "replace") if isinstance(e.stderr, bytes) else (e.stderr or ""))
    wall_time = round(time.time() - t0, 2)

    cli_info = parse_cli_output(model_cfg["cli"], stdout, stderr)
    lib_changed = diff_lib_files(cache_path, work_dir)
    quota = is_quota_error(rc, cli_info, stdout, stderr, len(lib_changed))

    if quota:
        with STATE_LOCK:
            halted_providers.add(provider)

    # Save raw CLI trace for debugging/auditing
    raw_dir = os.path.join(REPORT_DIR, "raw_logs", run_tag, task["short"])
    os.makedirs(raw_dir, exist_ok=True)
    with open(os.path.join(raw_dir, f"{model_cfg['id']}.stdout.log"), "w") as f:
        f.write(stdout)
    if stderr:
        with open(os.path.join(raw_dir, f"{model_cfg['id']}.stderr.log"), "w") as f:
            f.write(stderr)

    # Step A: dart analyze lib (before overlaying hidden tests)
    lib_errors = []
    lib_warnings = []
    test_analyze_errors = []
    tests_passed = False
    test_out = ""
    test_timed_out = False

    if not timed_out and not quota:
        an_lib = subprocess.run(
            [DART, "analyze", "lib"],
            cwd=work_dir, stdin=subprocess.DEVNULL, capture_output=True, text=True, timeout=120,
        )
        lib_errors, lib_warnings = parse_analyze(an_lib.stdout + "\n" + an_lib.stderr)

        # Step B: overlay hidden tests from target commit & analyze + run flutter test
        overlay_paths(task["sha"], task["test_paths"], work_dir)

        an_tests = subprocess.run(
            [DART, "analyze"] + task["test_paths"],
            cwd=work_dir, stdin=subprocess.DEVNULL, capture_output=True, text=True, timeout=120,
        )
        test_analyze_errors, _ = parse_analyze(an_tests.stdout + "\n" + an_tests.stderr)

        try:
            with FLUTTER_LOCK:
                t_proc = subprocess.run(
                    [FLUTTER, "test", "--no-pub"] + task["test_files"],
                    cwd=work_dir, stdin=subprocess.DEVNULL, capture_output=True, text=True, timeout=180,
                )
            tests_passed = (t_proc.returncode == 0)
            test_out = (t_proc.stdout or "") + "\n" + (t_proc.stderr or "")
        except subprocess.TimeoutExpired:
            test_timed_out = True
            tests_passed = False
            test_out = "flutter test timed out after 180s"

        with open(os.path.join(raw_dir, f"{model_cfg['id']}.eval.log"), "w") as f:
            f.write("=== dart analyze lib ===\n" + an_lib.stdout + an_lib.stderr)
            f.write("\n=== dart analyze tests ===\n" + an_tests.stdout + an_tests.stderr)
            f.write("\n=== flutter test ===\n" + test_out)

    analyze_clean = (len(lib_errors) == 0) and not timed_out and not quota
    overall_pass = analyze_clean and tests_passed and (len(test_analyze_errors) == 0)

    failure_class, failure_detail = (None, None)
    if not overall_pass:
        failure_class, failure_detail = classify_failure(
            timed_out or test_timed_out,
            quota,
            rc,
            cli_info.get("cli_error"),
            lib_changed,
            lib_errors,
            test_analyze_errors,
            tests_passed,
            test_out,
        )

    # Clean up heavy snapshot copy after evaluation (keep disk lean)
    shutil.rmtree(work_dir, ignore_errors=True)

    rec = {
        "timestamp": datetime.datetime.now(datetime.timezone.utc).isoformat(),
        "run_tag": run_tag,
        "task_id": task["id"],
        "commit": task["short"],
        "subject": task["subject"],
        "model": model_cfg["id"],
        "cli": model_cfg["cli"],
        "provider": provider,
        "tier": model_cfg["tier"],
        "resolved_model": cli_info.get("resolved_model"),
        "status": "completed" if not timed_out and not quota else ("quota" if quota else "timeout"),
        "passed": overall_pass,
        "analyze_clean": analyze_clean,
        "analyze_lib_errors": len(lib_errors),
        "analyze_lib_warnings": len(lib_warnings),
        "analyze_test_errors": len(test_analyze_errors),
        "tests_passed": tests_passed,
        "failure_class": failure_class,
        "failure_detail": failure_detail,
        "wall_time_s": wall_time,
        "cli_exit_code": rc,
        "num_turns": cli_info.get("num_turns"),
        "input_tokens": cli_info.get("input_tokens"),
        "output_tokens": cli_info.get("output_tokens"),
        "cached_tokens": cli_info.get("cached_tokens"),
        "cache_write_tokens": cli_info.get("cache_write_tokens"),
        "reasoning_tokens": cli_info.get("reasoning_tokens"),
        "cost_usd": cli_info.get("cost_usd"),
        "lib_files_changed": lib_changed,
        "expected_lib_files": task["lib_files"],
    }

    with LOG_LOCK:
        with open(out_jsonl, "a") as f:
            f.write(json.dumps(rec) + "\n")

    badge = "PASS" if overall_pass else f"FAIL({failure_class})"
    print(
        f"[{task['id']:12s}] [{model_cfg['id']:22s}] {badge:22s} "
        f"an={int(analyze_clean)} test={int(tests_passed)} {wall_time:6.1f}s "
        f"in={rec['input_tokens']} out={rec['output_tokens']} cost={rec['cost_usd']}",
        flush=True,
    )
    if not overall_pass and failure_detail:
        print(f"    detail: {failure_detail[:180]}", flush=True)
    return rec


def load_completed(out_jsonl):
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
            done.add((r["task_id"], r["model"]))
            if r.get("failure_class") == "quota" and r.get("status") == "quota":
                halted.add(r["provider"])
    return done, halted


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--out", required=True, help="Output JSONL path")
    ap.add_argument("--run-tag", required=True, help="Tag like pilot or full")
    ap.add_argument("--tasks", default="", help="Comma-separated task IDs or commit shorts (empty=all)")
    ap.add_argument("--models", default="", help="Comma-separated model IDs (empty=all)")
    ap.add_argument("--timeout", type=int, default=560, help="Per-run CLI timeout in seconds")
    args = ap.parse_args()

    with open(TASKS_JSON) as f:
        all_tasks = json.load(f)

    if args.tasks:
        wanted = set(x.strip() for x in args.tasks.split(",") if x.strip())
        tasks = [t for t in all_tasks if t["id"] in wanted or t["short"] in wanted]
    else:
        tasks = all_tasks

    if args.models:
        wanted_m = set(x.strip() for x in args.models.split(",") if x.strip())
        models = [m for m in MODELS if m["id"] in wanted_m]
    else:
        models = MODELS

    os.makedirs(os.path.dirname(args.out), exist_ok=True)
    done, halted_providers = load_completed(args.out)

    # Group models by provider so each provider runs strictly sequentially (no concurrent hits on one subscription),
    # while the 4 distinct providers can run in parallel (4 workers max).
    by_provider = {}
    for m in models:
        by_provider.setdefault(m["provider"], []).append(m)

    def provider_worker(prov, prov_models):
        for task in tasks:
            for m in prov_models:
                if (task["id"], m["id"]) in done:
                    continue
                run_one(task, m, args.run_tag, args.out, args.timeout, halted_providers)

    with concurrent.futures.ThreadPoolExecutor(max_workers=len(by_provider)) as ex:
        futs = [ex.submit(provider_worker, prov, ms) for prov, ms in by_provider.items()]
        for f in futs:
            f.result()

    # Verify main checkout untouched
    st = subprocess.check_output(["git", "-C", REPO, "status", "--porcelain"], text=True).strip()
    if st:
        print(f"WARNING: main checkout status non-empty:\n{st}", file=sys.stderr)
    else:
        print("OK: main checkout remains clean.", flush=True)


if __name__ == "__main__":
    main()
