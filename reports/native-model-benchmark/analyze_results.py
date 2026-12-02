#!/usr/bin/env python3
"""Merge per-provider benchmark JSONLs into canonical results.jsonl and compute summary metrics."""

import glob
import json
import os
import statistics
import sys
from collections import Counter, defaultdict

BASE = "/home/joachim/projects/foodsavr/default/reports/native-model-benchmark"
PROVIDER_FILES = [
    "results_anthropic.jsonl",
    "results_openai.jsonl",
    "results_google.jsonl",
    "results_opencode-go.jsonl",
]
MODEL_ORDER = [
    "claude-opus-5-5",
    "claude-haiku-5-5",
    "gpt-6.2-astra",
    "gpt-6-luna",
    "gemini-4-neon-medium",
    "gemini-4-hydrogen-low",
    "qwen4-max",
    "glm-5.3",
]


def total_input_tokens(rec):
    cli = rec.get("cli")
    inp = rec.get("input_tokens")
    if inp is None:
        return None
    cached = rec.get("cached_tokens") or 0
    cw = rec.get("cache_write_tokens") or 0
    if cli == "codex":
        # Codex usage.input_tokens already includes cached_input_tokens
        return inp
    # claude, agy, opencode report non-cached input separately from cached/cache_write
    return inp + cached + cw


def main():
    by_key = {}
    for fn in PROVIDER_FILES:
        path = os.path.join(BASE, fn)
        if not os.path.exists(path):
            continue
        with open(path) as f:
            for line in f:
                line = line.strip()
                if not line:
                    continue
                rec = json.loads(line)
                key = (rec["task_id"], rec["model"])
                by_key[key] = rec

    tasks_meta = json.load(open(os.path.join(BASE, "tasks.json")))
    task_order = [t["id"] for t in tasks_meta]
    task_rank = {tid: i for i, tid in enumerate(task_order)}
    model_rank = {m: i for i, m in enumerate(MODEL_ORDER)}

    records = sorted(
        by_key.values(),
        key=lambda r: (
            task_rank.get(r["task_id"], 999),
            model_rank.get(r["model"], 999),
        ),
    )

    out_path = os.path.join(BASE, "results.jsonl")
    with open(out_path, "w") as out:
        for r in records:
            r_out = dict(r)
            r_out["total_input_tokens"] = total_input_tokens(r)
            out.write(json.dumps(r_out) + "\n")

    print(f"Wrote {len(records)} canonical rows to {out_path}\n")

    # Verify codex/agy cached token invariants
    for cli in ("codex", "agy", "claude", "opencode"):
        cli_rows = [r for r in records if r["cli"] == cli and r.get("input_tokens") is not None]
        lt = sum(1 for r in cli_rows if (r.get("input_tokens") or 0) < (r.get("cached_tokens") or 0))
        print(f"Token sanity [{cli:8s}]: rows_with_usage={len(cli_rows)}, input < cached: {lt}")

    print("\n=== PER-MODEL SUMMARY (excluding quota-halted attempt from n) ===")
    header = (
        f"{'Model':22s} {'CLI':8s} {'Tier':6s} {'n':>3s} "
        f"{'Analyze':>9s} {'Tests':>9s} {'Pass':>12s} {'NoT04':>10s} "
        f"{'MedWall':>8s} {'TotWall':>8s} {'MedInTok':>10s} {'MedOutTok':>9s} "
        f"{'CostUSD':>8s} | Failures"
    )
    print(header)
    print("-" * len(header))

    summary_rows = []
    for m in MODEL_ORDER:
        m_all = [r for r in records if r["model"] == m]
        quota_rows = [r for r in m_all if r.get("failure_class") == "quota"]
        runs = [r for r in m_all if r.get("failure_class") != "quota"]
        n = len(runs)
        if n == 0:
            continue
        an_ok = sum(1 for r in runs if r.get("analyze_clean"))
        t_ok = sum(1 for r in runs if r.get("tests_passed"))
        p_ok = sum(1 for r in runs if r.get("passed"))
        no_t04 = [r for r in runs if r["task_id"] != "T04_118aa746"]
        p_no_t04 = sum(1 for r in no_t04 if r.get("passed"))

        walls = [r["wall_time_s"] for r in runs if r.get("wall_time_s") is not None]
        med_wall = statistics.median(walls) if walls else 0.0
        tot_wall = sum(walls)

        in_toks = [total_input_tokens(r) for r in runs if total_input_tokens(r) is not None]
        out_toks = [r["output_tokens"] for r in runs if r.get("output_tokens") is not None]
        med_in = int(statistics.median(in_toks)) if in_toks else None
        med_out = int(statistics.median(out_toks)) if out_toks else None
        tot_in = sum(in_toks) if in_toks else None
        tot_out = sum(out_toks) if out_toks else None

        costs = [r["cost_usd"] for r in runs if r.get("cost_usd") is not None]
        tot_cost = sum(costs) if costs else None

        fc = Counter(r["failure_class"] for r in runs if not r.get("passed"))
        if quota_rows:
            fc["quota_halt"] = len(quota_rows)

        cli = runs[0]["cli"]
        tier = runs[0]["tier"]
        cost_str = f"${tot_cost:6.3f}" if tot_cost is not None else "    n/a"
        med_in_str = f"{med_in:10,d}" if med_in is not None else "       n/a"
        med_out_str = f"{med_out:9,d}" if med_out is not None else "      n/a"
        fc_str = ", ".join(f"{k}:{v}" for k, v in sorted(fc.items())) or "none"

        print(
            f"{m:22s} {cli:8s} {tier:6s} {n:3d} "
            f"{an_ok:2d}/{n:<2d} ({100*an_ok/n:3.0f}%) "
            f"{t_ok:2d}/{n:<2d} "
            f"{p_ok:2d}/{n:<2d} ({100*p_ok/n:4.1f}%) "
            f"{p_no_t04:2d}/{len(no_t04):<2d} "
            f"{med_wall:7.1f}s {tot_wall:7.0f}s "
            f"{med_in_str} {med_out_str} {cost_str} | {fc_str}"
        )
        summary_rows.append({
            "model": m,
            "cli": cli,
            "provider": runs[0]["provider"],
            "tier": tier,
            "n": n,
            "analyze_clean": an_ok,
            "tests_passed": t_ok,
            "passed": p_ok,
            "pass_rate": round(p_ok / n, 4),
            "passed_excl_t04": p_no_t04,
            "n_excl_t04": len(no_t04),
            "median_wall_s": round(med_wall, 1),
            "total_wall_s": round(tot_wall, 1),
            "median_total_input_tokens": med_in,
            "total_input_tokens": tot_in,
            "median_output_tokens": med_out,
            "total_output_tokens": tot_out,
            "total_cost_usd": round(tot_cost, 4) if tot_cost is not None else None,
            "failures": dict(fc),
        })

    # Overall totals across non-quota runs
    non_quota = [r for r in records if r.get("failure_class") != "quota"]
    non_timeout = [r for r in non_quota if r.get("failure_class") != "timeout"]
    print(f"\nTotal non-quota runs: {len(non_quota)} (+ {len(records)-len(non_quota)} quota halt)")
    print(f"Non-timeout analyze_clean: {sum(1 for r in non_timeout if r['analyze_clean'])}/{len(non_timeout)}")
    print(f"Overall failure classes (non-quota): {dict(Counter(r['failure_class'] for r in non_quota if not r['passed']))}")

    # Per-task matrix
    print("\n=== PER-TASK PASS MATRIX ===")
    short_models = [
        ("claude-opus-5-5", "opus"),
        ("claude-haiku-5-5", "haiku"),
        ("gpt-6.2-astra", "astra"),
        ("gpt-6-luna", "luna"),
        ("gemini-4-neon-medium", "neon"),
        ("gemini-4-hydrogen-low", "hydro"),
        ("qwen4-max", "qwen4"),
        ("glm-5.3", "glm53"),
    ]
    print(f"{'Task':14s} " + " ".join(f"{s:6s}" for _, s in short_models) + " | Pass/Att | Subject")
    sym_map = {
        None: "PASS",
        "wrong behaviour": "BEHAV",
        "type error": "TYPE",
        "unknown symbol": "SYMB",
        "timeout": "TIME",
        "quota": "QUOTA",
        "other": "OTHER",
    }
    for t in tasks_meta:
        tid = t["id"]
        cells = []
        p_cnt = 0
        a_cnt = 0
        for m, _ in short_models:
            r = by_key.get((tid, m))
            if r is None:
                cells.append("--")
            elif r.get("failure_class") == "quota":
                cells.append("QUOTA")
            else:
                a_cnt += 1
                if r.get("passed"):
                    p_cnt += 1
                    cells.append("PASS")
                else:
                    cells.append(sym_map.get(r.get("failure_class"), "FAIL"))
        print(f"{tid:14s} " + " ".join(f"{c:6s}" for c in cells) + f" | {p_cnt:2d}/{a_cnt:<2d}    | {t['subject'][:58]}")

    # Write summary JSON for charting
    with open(os.path.join(BASE, "summary.json"), "w") as sf:
        json.dump(summary_rows, sf, indent=2)


if __name__ == "__main__":
    main()
