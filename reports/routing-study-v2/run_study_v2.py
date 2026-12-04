#!/usr/bin/env python3
"""Runner for routing-study-v2 (reuses & upgrades model-routing-study/run_study.py).

Key upgrades over v1:
- Global hard cap enforcement (--max-runs, default 400) across all v2 JSONL files.
- 600s (10 min) timeout per run.
- `claude` uses `--output-format stream-json --verbose` so partial turns are
  preserved even on timeout (no 0-byte timeout logs).
- Full failing test names + error snippets logged in .eval.log and JSONL.
- Saves every cheap-model patch for strictly matched end-to-end escalation
  (cheap-with-retry vs cheap-to-strong vs strong-only vs cheap-once).
- Strictly non-hidden local verification gate for escalation.
"""

import argparse
import concurrent.futures
import datetime
import glob
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
import threading
import time

sys.path.insert(0, "/home/joachim/projects/foodsavr/default/reports/model-routing-study")
import run_study as v1  # reuse battle-tested shims, diffing, quota detection, CLI parsers

STUDY_DIR = "/home/joachim/projects/foodsavr/default/reports/routing-study-v2"
MANIFEST_JSON = os.path.join(STUDY_DIR, "tasks_manifest.json")
PROMPTS_JSON = os.path.join(STUDY_DIR, "tasks_prompts.json")
RUNS_DIR = "/tmp/routing-v2-runs"
PATCHES_DIR = "/tmp/routing-v2-patches"
CACHE_DIR = "/tmp/model-routing-cache"
FLUTTER = v1.FLUTTER
DART = v1.DART

BUDGET_LOCK = threading.Lock()


def count_total_spent_runs():
    """Count all non-skipped model executions across all JSONL files in STUDY_DIR."""
    total = 0
    for path in glob.glob(os.path.join(STUDY_DIR, "*.jsonl")):
        if os.path.basename(path).startswith("gate_"): continue
        with open(path) as f:
            for line in f:
                line = line.strip()
                if not line:
                    continue
                try:
                    rec = json.loads(line)
                except Exception:
                    continue
                if rec.get("status") != "skipped_provider_quota":
                    total += 1
    return total


def build_prompt_v2(task, prompts_map, prompt_mode, loop_mode, escalation_context=None):
    issue_text = prompts_map[task["id"]][prompt_mode].strip()

    if loop_mode == "L0_no_check":
        tool_instr = (
            "ENVIRONMENT CONSTRAINT (no-check mode): Do NOT run any shell commands, analyzers (`dart analyze`), "
            "or test runners (`flutter test`, `dart test`). Read and edit files directly, then finish."
        )
    elif loop_mode == "L1_analyze_only":
        tool_instr = (
            "ENVIRONMENT CONSTRAINT (analyze-only mode): Only static analysis (`dart analyze`) is available. "
            "Do NOT run `flutter test` or `dart test` (test runners are disabled). "
            "Use `dart analyze` via PATH (not absolute paths outside PATH)."
        )
    else:
        tool_instr = (
            "Verification tools are available on PATH: run `dart analyze` and `flutter test --no-pub <test_file>` "
            "(dependencies and generated files are already built; pass `--no-pub`)."
        )

    parts = [
        "You are working in an isolated snapshot of a Flutter/Dart repository in the current working directory.",
        "Do NOT access, read, or modify files outside the current working directory.",
        tool_instr,
        "\n" + issue_text,
    ]
    if escalation_context:
        parts.append("\n### Prior Attempt & Local Verification Output\n" + escalation_context.strip())
    parts.append(
        "\nDeliver a minimal, clean, reviewable diff satisfying the requirements and include regression tests. "
        "End with a brief summary of checks run."
    )
    return "\n".join(parts) + "\n"


def build_command_v2(model_cfg, prompt, loop_mode, task_kind, work_dir):
    if model_cfg["cli"] == "claude":
        allowed = "Read,Edit,Write,Glob,Grep" if loop_mode == "L0_no_check" else "Read,Edit,Write,Glob,Grep,Bash"
        cmd = [
            "claude", "-p",
            "--safe-mode",
            "--disable-slash-commands",
            "--no-session-persistence",
            "--output-format", "stream-json",
            "--verbose",
            "--permission-mode", "dontAsk",
            "--allowedTools", allowed,
            "--model", model_cfg["model_arg"],
            prompt,
        ]
        return cmd, {}
    return v1.build_command(model_cfg, prompt, loop_mode, task_kind, work_dir)


def parse_cli_output_v2(cli, stdout, stderr, model_cfg):
    if cli == "claude":
        # In stream-json mode, locate the final `{"type":"result",...}` line
        result_line = None
        turns_seen = 0
        for line in stdout.splitlines():
            s = line.strip()
            if not s.startswith("{"):
                continue
            try:
                ev = json.loads(s)
            except Exception:
                continue
            if ev.get("type") == "assistant":
                turns_seen += 1
            elif ev.get("type") == "result":
                result_line = s
        if result_line is not None:
            return v1.parse_cli_output("claude", result_line, stderr, model_cfg)
        info = v1.parse_cli_output("claude", stdout, stderr, model_cfg)
        if info["num_turns"] is None and turns_seen > 0:
            info["num_turns"] = turns_seen
        return info
    return v1.parse_cli_output(cli, stdout, stderr, model_cfg)


def run_flutter_json_tests_detailed(work_dir, test_files):
    """Run flutter test --no-pub --reporter json and preserve ALL failure details."""
    with v1.FLUTTER_LOCK:
        p = subprocess.run(
            [FLUTTER, "test", "--no-pub", "--reporter", "json"] + test_files,
            cwd=work_dir, stdin=subprocess.DEVNULL, capture_output=True, text=True, timeout=240,
        )
    tests = {}
    results = {}
    prints = {}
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
        elif t == "print":
            tid = ev.get("testID")
            prints.setdefault(tid, []).append(ev.get("message", ""))
        elif t == "error":
            tid = ev.get("testID")
            prints.setdefault(tid, []).append("ERROR: " + (ev.get("error") or ""))
        elif t == "testDone":
            if ev.get("hidden"):
                continue
            tid = ev.get("testID")
            if tid in tests:
                results[tests[tid]] = (ev.get("result") == "success" and not ev.get("skipped"))
    failure_details = {}
    for tid, name in tests.items():
        if not results.get(name, False):
            failure_details[name] = "\n".join(prints.get(tid, []))[:1200]
    return p.returncode, results, failure_details, p.stdout, p.stderr


def run_local_verification_gate(task, patch_dir):
    """Strictly non-hidden local verification gate on a Pass-1 patch.

    Checks:
      1. Patch modified code files (changed_loc > 0) and wrote/modified at least one test file.
      2. `dart analyze lib test` returns 0 errors and 0 warnings.
      3. `flutter test --no-pub` passes on all model-changed *_test.dart files PLUS
         existing parent tests in the touched directories (strictly NO hidden tests!).
    """
    t0 = time.monotonic()
    cache_path = os.path.join(CACHE_DIR, task["cache_key"])
    with tempfile.TemporaryDirectory(prefix=f"gate_{task['id']}_") as d:
        w = os.path.join(d, "w")
        shutil.copytree(cache_path, w, symlinks=True)
        v1.strip_rules_from_dir(w)

        changed = []
        if patch_dir and os.path.isdir(patch_dir):
            for dp, _, fns in os.walk(patch_dir):
                for fn in fns:
                    src = os.path.join(dp, fn)
                    rel = os.path.relpath(src, patch_dir)
                    dst = os.path.join(w, rel)
                    os.makedirs(os.path.dirname(dst), exist_ok=True)
                    shutil.copy2(src, dst)
                    changed.append(rel)

        code_changed = [f for f in changed if f.startswith(("lib/", "assets/translations/"))]
        model_tests = sorted(f for f in changed if f.startswith("test/") and f.endswith("_test.dart"))

        # Identify existing parent tests directly corresponding to touched lib/ files (non-hidden!)
        existing_related_tests = set()
        for cf in code_changed:
            if cf.startswith("lib/") and cf.endswith(".dart"):
                base = os.path.splitext(os.path.basename(cf))[0]
                for dp, _, fns in os.walk(os.path.join(w, "test")):
                    for fn in fns:
                        if fn.endswith("_test.dart") and (base in fn or fn == f"{base}_test.dart"):
                            existing_related_tests.add(os.path.relpath(os.path.join(dp, fn), w))

        tests_to_run = sorted(set(model_tests) | existing_related_tests)

        ana = subprocess.run(
            [DART, "analyze", "lib", "test"],
            cwd=w, stdin=subprocess.DEVNULL, capture_output=True, text=True, timeout=120,
        )
        ana_errs, ana_warns = v1.parse_analyze(ana.stdout + "\n" + ana.stderr)

        test_rc = 0
        test_tail = ""
        if tests_to_run and len(ana_errs) == 0:
            with v1.FLUTTER_LOCK:
                tr = subprocess.run(
                    [FLUTTER, "test", "--no-pub"] + tests_to_run,
                    cwd=w, stdin=subprocess.DEVNULL, capture_output=True, text=True, timeout=240,
                )
            test_rc = tr.returncode
            test_tail = "\n".join((tr.stdout + "\n" + tr.stderr).splitlines()[-35:])

        gate_s = round(time.monotonic() - t0, 2)
        gate_passed = (
            len(code_changed) > 0
            and len(model_tests) > 0
            and len(ana_errs) == 0
            and len(ana_warns) == 0
            and test_rc == 0
        )

        reasons = []
        if len(code_changed) == 0:
            reasons.append("no_code_changes")
        if len(model_tests) == 0:
            reasons.append("no_tests_written")
        if len(ana_errs) > 0:
            reasons.append(f"analyze_errors:{len(ana_errs)}")
        if len(ana_warns) > 0:
            reasons.append(f"analyze_warnings:{len(ana_warns)}")
        if test_rc != 0:
            reasons.append("local_tests_failed")

        summary = [
            f"A prior attempt modified {len(changed)} files: {', '.join(sorted(changed)) or '(none)'}.",
            "Its edits are ALREADY present in your working directory. Review them carefully against all requirements, "
            "fix every bug, omission, warning, and failing test, and ensure `dart analyze` and `flutter test --no-pub` pass cleanly.",
            f"\nLocal verification gate result ({gate_s}s, failed checks: {', '.join(reasons) or 'none'}):",
            f"- `dart analyze lib test`: errors={len(ana_errs)}, warnings={len(ana_warns)}",
        ]
        for l in (ana_errs + ana_warns)[:20]:
            summary.append("  " + l)
        if tests_to_run:
            summary.append(f"- `flutter test --no-pub {' '.join(tests_to_run)}` exit={test_rc}:")
            if test_tail:
                summary.append("```\n" + test_tail + "\n```")
        else:
            summary.append("- No runnable tests were written or matched.")

        return {
            "gate_passed": gate_passed,
            "gate_time_s": gate_s,
            "gate_reasons": reasons,
            "ana_errors": len(ana_errs),
            "ana_warnings": len(ana_warns),
            "test_rc": test_rc,
            "tests_run": tests_to_run,
            "context_text": "\n".join(summary),
        }


def run_one_v2(
    task,
    model_cfg,
    prompts_map,
    run_tag,
    out_jsonl,
    timeout_s,
    halted_providers,
    max_runs,
    loop_mode="L2_analyze_test",
    prompt_mode="clear",
    seed=1,
    escalation_context=None,
    init_patch_dir=None,
    save_patch_dir=None,
    extra_meta=None,
):
    provider = model_cfg["provider"]
    run_key = f"{task['id']}|{model_cfg['id']}|{loop_mode}|{prompt_mode}|s{seed}|{run_tag}"

    with v1.STATE_LOCK:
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
                "rules_mode": "no-rules",
                "seed": seed,
                "status": "skipped_provider_quota",
                "outcome_score": 0.0,
                "pass_all": False,
            }
            if extra_meta:
                rec.update(extra_meta)
            with v1.LOG_LOCK:
                with open(out_jsonl, "a") as f:
                    f.write(json.dumps(rec) + "\n")
            return rec

    with BUDGET_LOCK:
        spent = count_total_spent_runs()
        if spent >= max_runs:
            raise RuntimeError(f"HARD CAP REACHED: {spent} >= {max_runs} model runs. Stopping cleanly.")

    cache_path = os.path.join(CACHE_DIR, task["cache_key"])
    assert os.path.isdir(cache_path), f"Missing cached snapshot: {cache_path}"

    safe_dir_name = f"{model_cfg['id']}_{loop_mode}_{prompt_mode}_s{seed}"
    work_dir = os.path.join(RUNS_DIR, run_tag, task["id"], safe_dir_name)
    if os.path.exists(work_dir):
        shutil.rmtree(work_dir)
    os.makedirs(os.path.dirname(work_dir), exist_ok=True)
    shutil.copytree(cache_path, work_dir, symlinks=True)
    v1.strip_rules_from_dir(work_dir)

    if init_patch_dir and os.path.isdir(init_patch_dir):
        for dp, _, fns in os.walk(init_patch_dir):
            for fn in fns:
                src = os.path.join(dp, fn)
                rel = os.path.relpath(src, init_patch_dir)
                dst = os.path.join(work_dir, rel)
                os.makedirs(os.path.dirname(dst), exist_ok=True)
                shutil.copy2(src, dst)

    l0_shim, l1_shim = v1.ensure_shims()
    prompt = build_prompt_v2(task, prompts_map, prompt_mode, loop_mode, escalation_context=escalation_context)
    cmd, extra_env = build_command_v2(model_cfg, prompt, loop_mode, task["kind"], work_dir)

    env = os.environ.copy()
    env["FLUTTER_SUPPRESS_ANALYTICS"] = "true"
    env["DART_SUPPRESS_ANALYTICS"] = "true"
    if loop_mode == "L0_no_check":
        env["PATH"] = f"{l0_shim}:{env.get('PATH', '')}"
    elif loop_mode == "L1_analyze_only":
        env["PATH"] = f"{l1_shim}:{env.get('PATH', '')}"
    else:
        env["PATH"] = f"{v1.FLUTTER_BIN_DIR}:{env.get('PATH', '')}"
    env.update(extra_env)

    raw_dir = os.path.join(STUDY_DIR, "raw_logs", run_tag, task["id"])
    os.makedirs(raw_dir, exist_ok=True)
    stdout_path = os.path.join(raw_dir, f"{safe_dir_name}.stdout.log")
    stderr_path = os.path.join(raw_dir, f"{safe_dir_name}.stderr.log")

    t0 = time.time()
    timed_out = False
    rc = -1
    with open(stdout_path, "w") as out_f, open(stderr_path, "w") as err_f:
        proc = subprocess.Popen(
            cmd,
            cwd=work_dir,
            env=env,
            stdin=subprocess.DEVNULL,
            stdout=out_f,
            stderr=err_f,
        )
        try:
            rc = proc.wait(timeout=timeout_s)
        except subprocess.TimeoutExpired:
            timed_out = True
            proc.kill()
            proc.wait()
            rc = -9
    wall_time = round(time.time() - t0, 2)

    stdout = open(stdout_path, errors="replace").read()
    stderr = open(stderr_path, errors="replace").read()
    if not stderr:
        os.remove(stderr_path)

    cli_info = parse_cli_output_v2(model_cfg["cli"], stdout, stderr, model_cfg)
    transcript_audit = v1.audit_transcript(stdout, stderr)

    code_changed, changed_loc = v1.diff_trees(cache_path, work_dir, ["lib", "assets/translations"])
    test_changed, test_loc = v1.diff_trees(cache_path, work_dir, ["test"])

    quota = v1.is_quota_error(rc, cli_info, stdout, stderr, len(code_changed) + len(test_changed))
    if quota:
        with v1.STATE_LOCK:
            halted_providers.add(provider)

    # Save patch for cheap runs (or whenever requested) so matched escalation can reuse it!
    if save_patch_dir and not quota:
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
        self_eval = v1.evaluate_self_tests(task, cache_path, work_dir, test_changed)

    # Evaluate Hidden Behavioral Checks
    lib_errors = []
    lib_warnings = []
    test_analyze_errors = []
    f2p_total = len(task["f2p_tests"])
    p2p_total = len(task["p2p_tests"])
    f2p_passed = 0
    p2p_passed = 0
    failed_f2p = []
    failed_p2p = []
    hidden_all_pass = False
    eval_log_chunks = []

    if not timed_out and not quota:
        an_lib = subprocess.run(
            [DART, "analyze", "lib"],
            cwd=work_dir, stdin=subprocess.DEVNULL, capture_output=True, text=True, timeout=120,
        )
        lib_errors, lib_warnings = v1.parse_analyze(an_lib.stdout + "\n" + an_lib.stderr)
        eval_log_chunks.append("=== dart analyze lib ===\n" + an_lib.stdout + an_lib.stderr)

        # Reset test/ cleanly from pristine cache_path so model's test edits never interfere
        shutil.rmtree(os.path.join(work_dir, "test"), ignore_errors=True)
        shutil.copytree(os.path.join(cache_path, "test"), os.path.join(work_dir, "test"), symlinks=True)

        # Overlay hidden tests
        v1.overlay_git_paths(task["sha"], task["test_paths"], work_dir)
        for rel_dst, src_path in (task.get("custom_hidden_test_map") or {}).items():
            dst = os.path.join(work_dir, rel_dst)
            os.makedirs(os.path.dirname(dst), exist_ok=True)
            shutil.copy2(src_path, dst)

        an_t = subprocess.run(
            [DART, "analyze"] + task["test_paths"],
            cwd=work_dir, stdin=subprocess.DEVNULL, capture_output=True, text=True, timeout=120,
        )
        test_analyze_errors, _ = v1.parse_analyze(an_t.stdout + "\n" + an_t.stderr)
        eval_log_chunks.append("=== dart analyze hidden tests ===\n" + an_t.stdout + an_t.stderr)

        if len(lib_errors) == 0 and len(test_analyze_errors) == 0:
            try:
                rc_h, res_h, fail_det, out_h, err_h = run_flutter_json_tests_detailed(work_dir, task["test_files"])
                f2p_passed = sum(1 for k in task["f2p_tests"] if res_h.get(k, False))
                p2p_passed = sum(1 for k in task["p2p_tests"] if res_h.get(k, False))
                failed_f2p = [k for k in task["f2p_tests"] if not res_h.get(k, False)]
                failed_p2p = [k for k in task["p2p_tests"] if not res_h.get(k, False)]
                hidden_all_pass = (rc_h == 0 and f2p_passed == f2p_total and p2p_passed == p2p_total)
                eval_log_chunks.append(f"=== hidden summary: rc={rc_h} F2P={f2p_passed}/{f2p_total} P2P={p2p_passed}/{p2p_total} ===")
                for fn, det in fail_det.items():
                    eval_log_chunks.append(f"\n--- FAILED: {fn} ---\n{det}")
                if err_h:
                    eval_log_chunks.append("\n=== stderr ===\n" + err_h[-2000:])
            except subprocess.TimeoutExpired:
                eval_log_chunks.append("=== flutter test hidden === TIMED OUT")

        with open(os.path.join(raw_dir, f"{safe_dir_name}.eval.log"), "w") as f:
            f.write("\n".join(eval_log_chunks))

    # Hidden Outcome Score (0-100)
    if timed_out or quota or changed_loc == 0:
        outcome_score = 0.0
    elif len(lib_errors) > 0 or len(test_analyze_errors) > 0:
        outcome_score = 10.0 if len(lib_errors) == 0 else 0.0
    else:
        f2p_pts = 65.0 * (f2p_passed / max(f2p_total, 1))
        p2p_pts = (20.0 * (p2p_passed / p2p_total)) if p2p_total > 0 else 20.0
        static_pts = (10.0 if len(lib_errors) == 0 else 0.0) + (5.0 if len(lib_warnings) == 0 else 0.0)
        outcome_score = round(f2p_pts + p2p_pts + static_pts, 2)

    pass_all = bool(
        not timed_out
        and not quota
        and changed_loc > 0
        and len(lib_errors) == 0
        and len(test_analyze_errors) == 0
        and hidden_all_pass
    )

    ref_loc = max(task["ref_loc"], 1)
    loc_ratio = round(changed_loc / ref_loc, 3)

    status = "quota" if quota else ("timeout" if timed_out else "completed")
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
        "rules_mode": "no-rules",
        "seed": seed,
        "status": status,
        "rc": rc,
        "wall_time_s": wall_time,
        "pass_all": pass_all,
        "outcome_score": outcome_score,
        "f2p_passed": f2p_passed,
        "f2p_total": f2p_total,
        "p2p_passed": p2p_passed,
        "p2p_total": p2p_total,
        "failed_f2p": failed_f2p,
        "failed_p2p": failed_p2p,
        "lib_errors": len(lib_errors),
        "lib_warnings": len(lib_warnings),
        "test_analyze_errors": len(test_analyze_errors),
        "code_files_changed": code_changed,
        "test_files_changed": test_changed,
        "changed_loc": changed_loc,
        "test_loc": test_loc,
        "ref_loc": ref_loc,
        "loc_ratio": loc_ratio,
        "self_eval": self_eval,
        "transcript_audit": transcript_audit,
        "input_tokens": cli_info["input_tokens"],
        "output_tokens": cli_info["output_tokens"],
        "cached_tokens": cli_info["cached_tokens"],
        "cache_write_tokens": cli_info["cache_write_tokens"],
        "reasoning_tokens": cli_info["reasoning_tokens"],
        "total_input_tokens": cli_info["total_input_tokens"],
        "cost_usd": cli_info["cost_usd"],
        "primary_model": cli_info["primary_model"],
        "num_turns": cli_info["num_turns"],
        "cli_error": cli_info["cli_error"],
        "saved_patch_dir": save_patch_dir if (save_patch_dir and not quota) else None,
    }
    if extra_meta:
        rec.update(extra_meta)

    with v1.LOG_LOCK:
        with open(out_jsonl, "a") as f:
            f.write(json.dumps(rec) + "\n")

    # Clean up heavy work_dir immediately
    shutil.rmtree(work_dir, ignore_errors=True)

    tag_str = "PASS" if pass_all else status.upper()
    print(
        f"[{tag_str:7s}] {task['id']:17s} {model_cfg['id']:22s} {loop_mode:15s} {prompt_mode:5s} s{seed} "
        f"| sc={outcome_score:5.1f} f2p={f2p_passed}/{f2p_total} p2p={p2p_passed}/{p2p_total} "
        f"libE={len(lib_errors)} libW={len(lib_warnings)} selfP={self_eval['self_tests_pass_on_patch']} "
        f"| {wall_time:5.1f}s in={cli_info['total_input_tokens']} cost={cli_info['cost_usd']}",
        flush=True,
    )
    return rec


def load_done_v2(jsonl_path):
    done = set()
    halted = set()
    if os.path.exists(jsonl_path):
        with open(jsonl_path) as f:
            for line in f:
                line = line.strip()
                if not line:
                    continue
                r = json.loads(line)
                if r.get("status") in ("completed", "timeout"):
                    done.add(r["run_key"])
                elif r.get("status") == "quota":
                    halted.add(r["provider"])
    return done, halted


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--mode", required=True, choices=["factorial", "escalation"])
    ap.add_argument("--run-tag", required=True)
    ap.add_argument("--out", required=True)
    ap.add_argument("--tasks", default="all")
    ap.add_argument("--models", default="gemini-4-hydrogen-low,gemini-4-neon-medium,claude-haiku-5-5,claude-opus-5-5")
    ap.add_argument("--loops", default="L2_analyze_test")
    ap.add_argument("--prompts", default="clear")
    ap.add_argument("--seeds", default="1")
    ap.add_argument("--timeout", type=int, default=600)
    ap.add_argument("--max-runs", type=int, default=400)
    ap.add_argument("--ignore-prior-quota", action="store_true", help="Resume after quota reset")
    ap.add_argument("--batch-wall-limit", type=float, default=0.0)
    # Escalation-specific options
    ap.add_argument("--source-jsonl", default=None, help="JSONL containing cheap Pass-1 runs for escalation")
    ap.add_argument("--source-loop", default="L2_analyze_test", help="Which Pass-1 loop mode to gate & escalate")
    args = ap.parse_args()

    manifest = {t["id"]: t for t in json.load(open(MANIFEST_JSON))}
    prompts_map = json.load(open(PROMPTS_JSON))
    task_ids = list(manifest.keys()) if args.tasks == "all" else [x.strip() for x in args.tasks.split(",") if x.strip()]
    model_ids = [x.strip() for x in args.models.split(",") if x.strip()]
    loops = [x.strip() for x in args.loops.split(",") if x.strip()]
    prompts = [x.strip() for x in args.prompts.split(",") if x.strip()]
    seeds = [int(x.strip()) for x in args.seeds.split(",") if x.strip()]

    done, halted = load_done_v2(args.out)
    if args.ignore_prior_quota:
        halted = set()

    t_batch_start = time.time()

    if args.mode == "factorial":
        # Group models by provider: max 1 worker per provider (low parallelism!)
        by_prov = {}
        for mid in model_ids:
            m = v1.MODEL_BY_ID[mid]
            by_prov.setdefault(m["provider"], []).append(m)

        def worker(prov, pmodels):
            for seed in seeds:
                for loop_mode in loops:
                    for prompt_mode in prompts:
                        for tid in task_ids:
                            task = manifest[tid]
                            for m in pmodels:
                                rk = f"{tid}|{m['id']}|{loop_mode}|{prompt_mode}|s{seed}|{args.run_tag}"
                                if rk in done:
                                    continue
                                if args.batch_wall_limit > 0 and (time.time() - t_batch_start) >= args.batch_wall_limit:
                                    print(f"[BATCH-LIMIT] {prov} stopping after {time.time()-t_batch_start:.0f}s", flush=True)
                                    return
                                save_dir = None
                                if m["tier"] == "cheap" and prompt_mode == "clear":
                                    save_dir = os.path.join(
                                        PATCHES_DIR,
                                        f"{tid}__{m['id']}__{loop_mode}__{prompt_mode}__s{seed}",
                                    )
                                run_one_v2(
                                    task, m, prompts_map, args.run_tag, args.out,
                                    args.timeout, halted, args.max_runs,
                                    loop_mode=loop_mode, prompt_mode=prompt_mode,
                                    seed=seed, save_patch_dir=save_dir,
                                )

        with concurrent.futures.ThreadPoolExecutor(max_workers=max(1, len(by_prov))) as ex:
            futs = [ex.submit(worker, p, ms) for p, ms in by_prov.items()]
            for f in futs:
                f.result()

    elif args.mode == "escalation":
        # Read all cheap Pass-1 runs from --source-jsonl matching tasks/seeds/source-loop/clear
        assert args.source_jsonl and os.path.exists(args.source_jsonl)
        cheap_runs = []
        with open(args.source_jsonl) as f:
            for line in f:
                if not line.strip():
                    continue
                r = json.loads(line)
                if (
                    r.get("tier") == "cheap"
                    and r.get("loop_mode") == args.source_loop
                    and r.get("prompt_mode") == "clear"
                    and r.get("task_id") in task_ids
                    and r.get("seed") in seeds
                    and r.get("status") in ("completed", "timeout")
                ):
                    cheap_runs.append(r)

        # Deduplicate by (task_id, provider, seed), keeping latest completed/timeout
        by_key = {}
        for r in cheap_runs:
            by_key[(r["task_id"], r["provider"], r["seed"])] = r

        strong_for_prov = {
            "google": v1.MODEL_BY_ID["gemini-4-neon-medium"],
            "anthropic": v1.MODEL_BY_ID["claude-opus-5-5"],
            "openai": v1.MODEL_BY_ID["gpt-6.2-astra"],
        }

        # Precompute local verification gate for every matched Pass-1 run
        gate_cache_path = os.path.join(STUDY_DIR, f"gate_{args.run_tag}.jsonl")
        gates = {}
        if os.path.exists(gate_cache_path):
            for line in open(gate_cache_path):
                if line.strip():
                    g = json.loads(line)
                    gates[(g["task_id"], g["provider"], g["seed"])] = g

        for key, r in sorted(by_key.items()):
            if key in gates:
                continue
            tid, prov, seed = key
            pdir = r.get("saved_patch_dir")
            if r["status"] == "timeout" or not pdir or not os.path.isdir(pdir):
                g = {
                    "task_id": tid, "provider": prov, "seed": seed,
                    "source_model": r["model"], "source_loop": args.source_loop,
                    "gate_passed": False, "gate_time_s": 0.0,
                    "gate_reasons": ["pass1_timeout_or_no_patch"],
                    "ana_errors": 0, "ana_warnings": 0, "test_rc": -1,
                    "tests_run": [],
                    "context_text": "The prior cheap attempt timed out before finishing. Start cleanly and satisfy all requirements with passing `dart analyze` and `flutter test --no-pub`.",
                }
            else:
                g = run_local_verification_gate(manifest[tid], pdir)
                g.update({"task_id": tid, "provider": prov, "seed": seed, "source_model": r["model"], "source_loop": args.source_loop})
            gates[key] = g
            with open(gate_cache_path, "a") as gf:
                gf.write(json.dumps(g) + "\n")
            print(
                f"[GATE] {tid:17s} {prov:9s} s{seed} ({args.source_loop}) -> passed={g['gate_passed']} "
                f"({g['gate_time_s']}s) reasons={g['gate_reasons']}",
                flush=True,
            )

        # Group triggered jobs by provider (1 worker per provider)
        jobs_by_prov = {}
        for key, r in sorted(by_key.items()):
            g = gates[key]
            if g["gate_passed"]:
                continue
            tid, prov, seed = key
            jobs_by_prov.setdefault(prov, []).append((r, g))

        def esc_worker(prov, jobs):
            cheap_m = v1.MODEL_BY_ID["gemini-4-hydrogen-low" if prov == "google" else ("claude-haiku-5-5" if prov == "anthropic" else "gpt-6-luna")]
            strong_m = strong_for_prov[prov]
            for r, g in jobs:
                tid = r["task_id"]
                seed = r["seed"]
                task = manifest[tid]
                pdir = r.get("saved_patch_dir") if r["status"] != "timeout" else None
                for arm_name, target_m in [("cheap_retry", cheap_m), ("cheap_to_strong", strong_m)]:
                    arm_tag = f"{args.run_tag}_{arm_name}"
                    rk = f"{tid}|{target_m['id']}|L2_analyze_test|clear|s{seed}|{arm_tag}"
                    if rk in done:
                        continue
                    if args.batch_wall_limit > 0 and (time.time() - t_batch_start) >= args.batch_wall_limit:
                        print(f"[BATCH-LIMIT] {prov} stopping after {time.time()-t_batch_start:.0f}s", flush=True)
                        return
                    run_one_v2(
                        task, target_m, prompts_map, arm_tag, args.out,
                        args.timeout, halted, args.max_runs,
                        loop_mode="L2_analyze_test", prompt_mode="clear",
                        seed=seed, escalation_context=g["context_text"],
                        init_patch_dir=pdir,
                        extra_meta={
                            "escalation_arm": arm_name,
                            "source_loop": args.source_loop,
                            "source_model": r["model"],
                            "gate_time_s": g["gate_time_s"],
                            "gate_reasons": g["gate_reasons"],
                        },
                    )

        with concurrent.futures.ThreadPoolExecutor(max_workers=max(1, len(jobs_by_prov))) as ex:
            futs = [ex.submit(esc_worker, p, js) for p, js in jobs_by_prov.items()]
            for f in futs:
                f.result()


if __name__ == "__main__":
    main()
