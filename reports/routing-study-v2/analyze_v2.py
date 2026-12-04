#!/usr/bin/env python3
"""Statistical analysis and pre-registered stopping-rule evaluator for routing-study-v2.

Computes strictly matched paired task-level effects with:
- Paired t 95% CI across tasks (df = M - 1)
- Task-cluster bootstrap 95% CI (10,000 resamples, fixed seed=42)
- Matched-pair bootstrap 95% CI (10,000 resamples, fixed seed=42)
- Stopping-rule verdict against pre-registered equivalence margins
  (±5.0 pp pass rate, ±3.0 pts outcome score).
"""

import collections
import glob
import json
import math
import os
import random
import statistics

STUDY_DIR = "/home/joachim/projects/foodsavr/default/reports/routing-study-v2"

# Exact two-sided 95% t critical values for df = 1..30
T_CRIT_95 = {
    1: 12.706, 2: 4.303, 3: 3.182, 4: 2.776, 5: 2.571,
    6: 2.447, 7: 2.365, 8: 2.306, 9: 2.262, 10: 2.228,
    11: 2.201, 12: 2.179, 13: 2.160, 14: 2.145, 15: 2.131,
    16: 2.120, 17: 2.110, 18: 2.101, 19: 2.093, 20: 2.086,
    25: 2.060, 30: 2.042,
}


def t_crit(df):
    if df <= 0:
        return float("inf")
    if df in T_CRIT_95:
        return T_CRIT_95[df]
    return 1.96 if df > 30 else 2.06


def load_rows(paths):
    rows = []
    for p in paths:
        if not os.path.exists(p):
            continue
        with open(p) as f:
            for line in f:
                line = line.strip()
                if line:
                    r = json.loads(line)
                    r["_src"] = os.path.basename(p)
                    rows.append(r)
    return rows


def bootstrap_ci(vals, n_boot=10000, seed=42):
    if not vals:
        return (0.0, 0.0, 0.0)
    rng = random.Random(seed)
    n = len(vals)
    mean_v = sum(vals) / n
    if n == 1:
        return (mean_v, mean_v, mean_v)
    boots = []
    for _ in range(n_boot):
        s = 0.0
        for _ in range(n):
            s += vals[rng.randrange(n)]
        boots.append(s / n)
    boots.sort()
    lo = boots[int(0.025 * n_boot)]
    hi = boots[int(0.975 * n_boot)]
    return (mean_v, lo, hi)


def paired_task_stats(pairs, metric_fn, scale=1.0, margin=5.0):
    """pairs: list of (task_id, row_A, row_B). Computes paired task-level diffs & CIs."""
    by_task = collections.defaultdict(list)
    pair_diffs = []
    for tid, a, b in pairs:
        d = (metric_fn(a) - metric_fn(b)) * scale
        by_task[tid].append(d)
        pair_diffs.append(d)

    tasks = sorted(by_task.keys())
    M = len(tasks)
    task_diffs = [sum(by_task[t]) / len(by_task[t]) for t in tasks]
    mean_a = sum(metric_fn(a) * scale for _, a, _ in pairs) / max(len(pairs), 1)
    mean_b = sum(metric_fn(b) * scale for _, _, b in pairs) / max(len(pairs), 1)

    if M == 0:
        return None

    mean_d = sum(task_diffs) / M
    if M >= 2:
        sd = statistics.stdev(task_diffs)
        se = sd / math.sqrt(M)
        tc = t_crit(M - 1)
        t_lo, t_hi = mean_d - tc * se, mean_d + tc * se
    else:
        t_lo, t_hi = mean_d, mean_d

    _, b_lo, b_hi = bootstrap_ci(task_diffs, n_boot=10000, seed=42)
    _, pb_lo, pb_hi = bootstrap_ci(pair_diffs, n_boot=10000, seed=42)

    # Stopping rule evaluated on task-level bootstrap CI (conservative, respects task clustering)
    if b_lo > 0 and t_lo > 0:
        verdict = "ESTABLISHED (+)"
    elif b_hi < 0 and t_hi < 0:
        verdict = "ESTABLISHED (-)"
    elif b_lo > 0 or b_hi < 0:
        verdict = "BOOT_SIG_T_BORDER"
    elif b_lo >= -margin and b_hi <= margin and t_lo >= -margin and t_hi <= margin:
        verdict = "EQUIVALENT (null)"
    else:
        verdict = "UNRESOLVED"

    return {
        "n_pairs": len(pairs),
        "m_tasks": M,
        "mean_a": mean_a,
        "mean_b": mean_b,
        "diff": mean_d,
        "t_ci": (t_lo, t_hi),
        "task_boot_ci": (b_lo, b_hi),
        "pair_boot_ci": (pb_lo, pb_hi),
        "task_diffs": dict(zip(tasks, [round(x, 2) for x in task_diffs])),
        "verdict": verdict,
    }


def fmt_stat(label, st_pass, st_score):
    if not st_pass:
        return f"  {label}: NO MATCHED PAIRS"
    return (
        f"  {label:42s} | N={st_pass['n_pairs']:3d} (M={st_pass['m_tasks']}) | "
        f"Pass: {st_pass['mean_a']:5.1f}% vs {st_pass['mean_b']:5.1f}% "
        f"(Δ={st_pass['diff']:+6.1f}pp, boot95=[{st_pass['task_boot_ci'][0]:+6.1f},{st_pass['task_boot_ci'][1]:+6.1f}], "
        f"t95=[{st_pass['t_ci'][0]:+6.1f},{st_pass['t_ci'][1]:+6.1f}]) [{st_pass['verdict']}] | "
        f"Score: {st_score['mean_a']:5.1f} vs {st_score['mean_b']:5.1f} "
        f"(Δ={st_score['diff']:+5.1f}, boot95=[{st_score['task_boot_ci'][0]:+5.1f},{st_score['task_boot_ci'][1]:+5.1f}]) [{st_score['verdict']}]"
    )


def analyze_factorial(rows):
    valid = [r for r in rows if r.get("status") in ("completed", "timeout")]
    # Index by (task_id, provider, tier, loop_mode, prompt_mode, seed)
    idx = {}
    for r in valid:
        k = (r["task_id"], r["provider"], r["tier"], r["loop_mode"], r["prompt_mode"], r["seed"])
        idx[k] = r

    print(f"\n=== FACTORIAL SUMMARY ({len(valid)} completed/timeout runs, {len(idx)} unique cells) ===")

    def pass_fn(r):
        return 1.0 if r.get("pass_all") else 0.0

    def score_fn(r):
        return float(r.get("outcome_score") or 0.0)

    comparisons = []

    # 1. Spec: clear vs terse (all matched)
    p = []
    for (tid, prov, tier, loop, prompt, seed), r in idx.items():
        if prompt == "clear" and (tid, prov, tier, loop, "terse", seed) in idx:
            p.append((tid, r, idx[(tid, prov, tier, loop, "terse", seed)]))
    comparisons.append(("Spec: clear - terse (all loops)", p))

    # 1b. Spec inside L2
    p = [(tid, a, b) for tid, a, b in p if a["loop_mode"] == "L2_analyze_test"]
    comparisons.append(("Spec: clear - terse (L2 only)", p))

    # 2. Loop: L2 vs L1, L2 vs L0, L1 vs L0 (all matched)
    for la, lb in [("L2_analyze_test", "L1_analyze_only"), ("L2_analyze_test", "L0_no_check"), ("L1_analyze_only", "L0_no_check")]:
        p = []
        for (tid, prov, tier, loop, prompt, seed), r in idx.items():
            if loop == la and (tid, prov, tier, lb, prompt, seed) in idx:
                p.append((tid, r, idx[(tid, prov, tier, lb, prompt, seed)]))
        comparisons.append((f"Loop: {la[:2]} - {lb[:2]} (all specs)", p))
        pc = [(tid, a, b) for tid, a, b in p if a["prompt_mode"] == "clear"]
        comparisons.append((f"Loop: {la[:2]} - {lb[:2]} (clear only)", pc))

    # 3. Tier: strong vs cheap (all matched)
    p = []
    for (tid, prov, tier, loop, prompt, seed), r in idx.items():
        if tier == "strong" and (tid, prov, "cheap", loop, prompt, seed) in idx:
            p.append((tid, r, idx[(tid, prov, "cheap", loop, prompt, seed)]))
    comparisons.append(("Tier: strong - cheap (all cells)", p))
    p_cl2 = [(tid, a, b) for tid, a, b in p if a["loop_mode"] == "L2_analyze_test" and a["prompt_mode"] == "clear"]
    comparisons.append(("Tier: strong - cheap (clear+L2)", p_cl2))

    # 4. Head-to-head hypothesis tests
    for label, a_cfg, b_cfg in [
        ("H2H: (cheap+clear+L2) - (strong+terse+L2)", ("cheap", "L2_analyze_test", "clear"), ("strong", "L2_analyze_test", "terse")),
        ("H2H: (cheap+clear+L2) - (strong+clear+L0)", ("cheap", "L2_analyze_test", "clear"), ("strong", "L0_no_check", "clear")),
        ("H2H: (cheap+clear+L2) - (strong+clear+L1)", ("cheap", "L2_analyze_test", "clear"), ("strong", "L1_analyze_only", "clear")),
        ("H2H: (cheap+clear+L2) - (strong+terse+L0)", ("cheap", "L2_analyze_test", "clear"), ("strong", "L0_no_check", "terse")),
    ]:
        p = []
        for (tid, prov, tier, loop, prompt, seed), r in idx.items():
            if (tier, loop, prompt) == a_cfg:
                kb = (tid, prov, b_cfg[0], b_cfg[1], b_cfg[2], seed)
                if kb in idx:
                    p.append((tid, r, idx[kb]))
        comparisons.append((label, p))

    for label, pairs in comparisons:
        st_p = paired_task_stats(pairs, pass_fn, scale=100.0, margin=5.0)
        st_s = paired_task_stats(pairs, score_fn, scale=1.0, margin=3.0)
        print(fmt_stat(label, st_p, st_s))

    # Per-task pass rate summary in clear + L2 to check ceiling
    print("\n=== PER-TASK PASS RATE (clear + L2) ===")
    by_t = collections.defaultdict(list)
    for r in valid:
        if r["loop_mode"] == "L2_analyze_test" and r["prompt_mode"] == "clear":
            by_t[r["task_id"]].append(r)
    for tid in sorted(by_t):
        rs = by_t[tid]
        ps = sum(1 for x in rs if x["pass_all"])
        sc = sum(x["outcome_score"] for x in rs) / len(rs)
        print(f"  {tid:18s}: {ps:2d}/{len(rs):2d} ({100*ps/len(rs):5.1f}%) | avg_score={sc:5.1f}")


def main():
    fact_files = sorted(glob.glob(os.path.join(STUDY_DIR, "factorial_*.jsonl")))
    if not fact_files:
        fact_files = sorted(glob.glob(os.path.join(STUDY_DIR, "*.jsonl")))
    rows = load_rows(fact_files)
    analyze_factorial(rows)


if __name__ == "__main__":
    main()
