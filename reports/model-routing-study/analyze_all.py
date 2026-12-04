#!/usr/bin/env python3
"""Comprehensive analysis of the FoodSavr Model Routing & Feedback-Loop Study."""
import json
import math
import os
import statistics
from collections import defaultdict

BASE = "/home/joachim/projects/foodsavr/default/reports/model-routing-study"


def load_jsonl(name):
    p = os.path.join(BASE, name)
    if not os.path.exists(p):
        return []
    return [json.loads(l) for l in open(p) if l.strip()]


def mean(xs):
    xs = [x for x in xs if x is not None]
    return sum(xs) / len(xs) if xs else None


def med(xs):
    xs = [x for x in xs if x is not None]
    return statistics.median(xs) if xs else None


def fmt(v, d=1):
    return "-" if v is None else f"{v:.{d}f}"


def pearson(xs, ys):
    pairs = [(x, y) for x, y in zip(xs, ys) if x is not None and y is not None]
    if len(pairs) < 3:
        return None
    mx = sum(x for x, _ in pairs) / len(pairs)
    my = sum(y for _, y in pairs) / len(pairs)
    num = sum((x - mx) * (y - my) for x, y in pairs)
    dx = math.sqrt(sum((x - mx) ** 2 for x, _ in pairs))
    dy = math.sqrt(sum((y - my) ** 2 for _, y in pairs))
    return num / (dx * dy) if dx > 0 and dy > 0 else 0.0


def main():
    pilot = load_jsonl("pilot_results.jsonl")
    p1 = load_jsonl("phase1_results.jsonl")
    p2 = load_jsonl("phase2_results.jsonl")
    p2c_extra = load_jsonl("phase2c_rules_extra.jsonl")
    p2d = load_jsonl("phase2d_context.jsonl")
    p2e_ant = load_jsonl("phase2e_escalation.jsonl")
    p2e_goo = load_jsonl("phase2e_escalation_google.jsonl")

    all_files = {
        "pilot_results.jsonl": pilot,
        "phase1_results.jsonl": p1,
        "phase2_results.jsonl": p2,
        "phase2c_rules_extra.jsonl": p2c_extra,
        "phase2d_context.jsonl": p2d,
        "phase2e_escalation.jsonl": p2e_ant,
        "phase2e_escalation_google.jsonl": p2e_goo,
    }

    print("=== 1. RUN INVENTORY ===")
    total_rows = 0
    total_invocations = 0
    quota_events = []
    timeouts = []
    for fname, rows in all_files.items():
        inv = sum(1 for r in rows if r.get("status") != "skipped_provider_quota")
        val = sum(1 for r in rows if r.get("status") in ("completed", "timeout"))
        total_rows += len(rows)
        total_invocations += inv
        print(f"  {fname:34s}: rows={len(rows):3d}  invocations={inv:3d}  valid={val:3d}")
        for r in rows:
            if r.get("status") == "quota":
                quota_events.append((fname, r["timestamp"], r["provider"], r["model"], r["task_id"], r.get("cli_error")))
            if r.get("status") == "timeout":
                timeouts.append((fname, r["model"], r["task_id"], r["seed"], r.get("changed_loc")))
    print(f"  TOTAL logged rows={total_rows}, logged invocations={total_invocations} (+7 discarded Codex sandbox-fix debug runs = {total_invocations + 7} total CLI calls, cap ~300)")
    print("\n  Quota events:")
    for q in quota_events:
        print(f"    {q[1][:19]} | {q[2]:10s} | {q[3]:22s} | {q[4]:16s} | {str(q[5])[:90]}")
    print("\n  Timeouts (480s):")
    for t in timeouts:
        print(f"    {t}")

    # Phase 1 valid runs
    p1_valid = [r for r in p1 if r.get("status") in ("completed", "timeout")]
    print(f"\n=== 2. PHASE 1 SUMMARY (N={len(p1_valid)} valid runs) ===")

    # Check Anthropic implicit pricing from native cost_usd
    print("\n  Anthropic native cost_usd summary:")
    for m in ["claude-haiku-5-5", "claude-sonnet-5-5", "claude-opus-5-5"]:
        rs = [r for r in p1_valid if r["model"] == m and r.get("cost_usd") is not None]
        if rs:
            print(f"    {m:20s}: N={len(rs):2d} mean_cost=${mean([r['cost_usd'] for r in rs]):.4f} med=${med([r['cost_usd'] for r in rs]):.4f} sum=${sum(r['cost_usd'] for r in rs):.3f}")

    # Matched 8-task seed 1 (5 Claude+Gemini models)
    print("\n  Matched 8-task Seed 1 (5 models, N=8 each):")
    s1 = [r for r in p1_valid if r["seed"] == 1 and r["provider"] != "openai"]
    hdr = f"  {'Model':22s} {'N':>2s} {'Pass%':>6s} {'Score':>6s} {'ValSm':>6s} {'LOC':>5s} {'LocR':>5s} {'O/L':>5s} {'BloatS':>6s} {'Time':>6s} {'InTok':>8s} {'OutTok':>7s} {'Cost$':>6s}"
    print(hdr)
    for m in sorted({r["model"] for r in s1}):
        rs = [r for r in s1 if r["model"] == m]
        pr = 100.0 * sum(1 for r in rs if r.get("passed")) / len(rs)
        print(f"  {m:22s} {len(rs):2d} {pr:6.1f} {fmt(mean([r['outcome_score'] for r in rs])):>6s} "
              f"{fmt(mean([r['validation_smoothness_score'] for r in rs])):>6s} "
              f"{fmt(mean([r['changed_loc'] for r in rs]),0):>5s} "
              f"{fmt(mean([r['loc_ratio'] for r in rs]),2):>5s} "
              f"{fmt(mean([r['outcome_per_line'] for r in rs]),2):>5s} "
              f"{fmt(mean([r['bloat_adjusted_score'] for r in rs])):>6s} "
              f"{fmt(mean([r['wall_time_s'] for r in rs])):>6s} "
              f"{fmt(mean([r['total_input_tokens'] for r in rs]),0):>8s} "
              f"{fmt(mean([r['output_tokens'] for r in rs]),0):>7s} "
              f"{fmt(mean([r['cost_usd'] for r in rs]),3):>6s}")

    # All Phase 1 valid runs by model
    print("\n  All Phase 1 valid runs by model:")
    print(hdr)
    for m in sorted({r["model"] for r in p1_valid}):
        rs = [r for r in p1_valid if r["model"] == m]
        pr = 100.0 * sum(1 for r in rs if r.get("passed")) / len(rs)
        print(f"  {m:22s} {len(rs):2d} {pr:6.1f} {fmt(mean([r['outcome_score'] for r in rs])):>6s} "
              f"{fmt(mean([r['validation_smoothness_score'] for r in rs])):>6s} "
              f"{fmt(mean([r['changed_loc'] for r in rs]),0):>5s} "
              f"{fmt(mean([r['loc_ratio'] for r in rs]),2):>5s} "
              f"{fmt(mean([r['outcome_per_line'] for r in rs]),2):>5s} "
              f"{fmt(mean([r['bloat_adjusted_score'] for r in rs])):>6s} "
              f"{fmt(mean([r['wall_time_s'] for r in rs])):>6s} "
              f"{fmt(mean([r['total_input_tokens'] for r in rs]),0):>8s} "
              f"{fmt(mean([r['output_tokens'] for r in rs]),0):>7s} "
              f"{fmt(mean([r['cost_usd'] for r in rs]),3):>6s}")

    # Area 5 breakdown across Phase 1
    print("\n=== 3. AREA 5: VALIDATION SMOOTHNESS BREAKDOWN (Phase 1 valid runs) ===")
    for m in sorted({r["model"] for r in p1_valid}):
        rs = [r for r in p1_valid if r["model"] == m]
        n = len(rs)
        wt = sum(1 for r in rs if (r.get("self_eval") or {}).get("wrote_tests"))
        pp = sum(1 for r in rs if (r.get("self_eval") or {}).get("self_tests_pass_on_patch"))
        fp = sum(1 for r in rs if (r.get("self_eval") or {}).get("self_tests_fail_on_parent"))
        pr = sum(1 for r in rs if (r.get("self_eval") or {}).get("self_tests_pass_on_ref"))
        sc = mean([r.get("scope_precision") for r in rs])
        tloc = mean([r.get("test_loc") for r in rs])
        print(f"  {m:22s} N={n:2d} val={mean([r['validation_smoothness_score'] for r in rs]):5.1f} | wrote={wt}/{n} pass_patch={pp}/{n} fail_parent={fp}/{n} pass_ref={pr}/{n} scope={fmt(sc,2)} testLOC={fmt(tloc,0)}")

    # Outcome-per-line critique
    print("\n=== 4. OUTCOME-PER-LINE RATIO CRITIQUE (Phase 1 completed runs with loc>0) ===")
    nz = [r for r in p1_valid if (r.get("changed_loc") or 0) > 0]
    r_opl_score = pearson([r["outcome_per_line"] for r in nz], [r["outcome_score"] for r in nz])
    r_opl_invloc = pearson([r["outcome_per_line"] for r in nz], [1.0 / r["changed_loc"] for r in nz])
    r_opl_refloc = pearson([r["outcome_per_line"] for r in nz], [1.0 / r["ref_loc"] for r in nz])
    r_bloat_score = pearson([r["bloat_adjusted_score"] for r in nz], [r["outcome_score"] for r in nz])
    print(f"  Pearson r(outcome_per_line, outcome_score)   = {r_opl_score:+.3f}")
    print(f"  Pearson r(outcome_per_line, 1/changed_loc)   = {r_opl_invloc:+.3f}")
    print(f"  Pearson r(outcome_per_line, 1/ref_loc)       = {r_opl_refloc:+.3f}")
    print(f"  Pearson r(bloat_adjusted, outcome_score)     = {r_bloat_score:+.3f}")
    print("  Top 5 highest outcome_per_line runs:")
    for r in sorted(nz, key=lambda x: x["outcome_per_line"], reverse=True)[:5]:
        print(f"    {r['task_id']:16s} {r['model']:22s} S={r['outcome_score']:5.1f} loc={r['changed_loc']:3d}/{r['ref_loc']:3d} O/L={r['outcome_per_line']:5.2f} bloatS={r['bloat_adjusted_score']:5.1f}")
    print("  Failing/partial runs with HIGHER outcome_per_line than passing runs on SAME task:")
    for tid in sorted({r["task_id"] for r in nz}):
        trs = [r for r in nz if r["task_id"] == tid]
        fails = [r for r in trs if not r["passed"]]
        passes = [r for r in trs if r["passed"]]
        if fails and passes:
            best_fail = max(fails, key=lambda x: x["outcome_per_line"])
            worst_pass = min(passes, key=lambda x: x["outcome_per_line"])
            if best_fail["outcome_per_line"] > worst_pass["outcome_per_line"]:
                print(f"    {tid}: FAIL {best_fail['model']} (S={best_fail['outcome_score']:.1f}, loc={best_fail['changed_loc']}, O/L={best_fail['outcome_per_line']:.2f}) > PASS {worst_pass['model']} (S={worst_pass['outcome_score']:.1f}, loc={worst_pass['changed_loc']}, O/L={worst_pass['outcome_per_line']:.2f})")

    # Helper to look up matched Phase 1 baseline (L2_analyze_test | precise | no-rules)
    p1_idx = {}
    for r in p1_valid:
        p1_idx[(r["task_id"], r["model"], r["seed"])] = r

    # Phase 2A: Feedback Loops
    print("\n=== 5. PHASE 2A: FEEDBACK LOOPS (Matched T2, T5, T7; hydrogen-low s1+s2, neon-medium s1; N=9 per loop) ===")
    p2a_keys = [
        (tid, m, s)
        for tid in ["T2_ui_a11y", "T5_flow_recovery", "T7_data_tx"]
        for (m, s) in [("gemini-4-hydrogen-low", 1), ("gemini-4-hydrogen-low", 2), ("gemini-4-neon-medium", 1)]
    ]
    for lm in ["L0_no_check", "L1_analyze_only", "L2_analyze_test"]:
        if lm == "L2_analyze_test":
            rs = [p1_idx[k] for k in p2a_keys if k in p1_idx]
        else:
            idx = {(r["task_id"], r["model"], r["seed"]): r for r in p2 if r["loop_mode"] == lm and r["prompt_mode"] == "precise" and r["rules_mode"] == "no-rules" and r["status"] == "completed"}
            rs = [idx[k] for k in p2a_keys if k in idx]
        n = len(rs)
        pr = 100.0 * sum(1 for r in rs if r["passed"]) / n
        ana_clean = sum(1 for r in rs if r["analyze_clean"])
        ana_clean_fail = sum(1 for r in rs if r["analyze_clean"] and not r["passed"])
        ana_clean_bad_self = sum(1 for r in rs if r["analyze_clean"] and not (r.get("self_eval") or {}).get("self_tests_pass_on_patch"))
        self_pass = sum(1 for r in rs if (r.get("self_eval") or {}).get("self_tests_pass_on_patch"))
        print(f"  {lm:16s} N={n} pass={pr:5.1f}% score={mean([r['outcome_score'] for r in rs]):5.1f} val={mean([r['validation_smoothness_score'] for r in rs]):5.1f} "
              f"selfPass={self_pass}/{n} anaClean={ana_clean}/{n} (clean&fail={ana_clean_fail}, clean&brokenSelf={ana_clean_bad_self}) "
              f"t={mean([r['wall_time_s'] for r in rs]):5.1f}s inTok={mean([r['total_input_tokens'] for r in rs]):8.0f} outTok={mean([r['output_tokens'] for r in rs]):6.0f}")

    # Phase 2B: Spec Precision (terse vs precise)
    print("\n=== 6. PHASE 2B: SPEC PRECISION (terse vs precise; Matched N=9 each) ===")
    terse_idx = {(r["task_id"], r["model"], r["seed"]): r for r in p2 if r["prompt_mode"] == "terse" and r["status"] == "completed"}
    for label, rs in [
        ("terse  (L2, no-rules)", [terse_idx[k] for k in p2a_keys if k in terse_idx]),
        ("precise(L2, no-rules)", [p1_idx[k] for k in p2a_keys if k in p1_idx]),
    ]:
        n = len(rs)
        pr = 100.0 * sum(1 for r in rs if r["passed"]) / n
        ref_ok = sum(1 for r in rs if (r.get("self_eval") or {}).get("self_tests_pass_on_ref"))
        print(f"  {label:22s} N={n} pass={pr:5.1f}% score={mean([r['outcome_score'] for r in rs]):5.1f} val={mean([r['validation_smoothness_score'] for r in rs]):5.1f} "
              f"passRef={ref_ok}/{n} t={mean([r['wall_time_s'] for r in rs]):5.1f}s inTok={mean([r['total_input_tokens'] for r in rs]):8.0f} outTok={mean([r['output_tokens'] for r in rs]):6.0f}")
    print("  Spec vs Model Size check (T2, T5, T7 s1):")
    for label, pairs in [
        ("CHEAP (hydrogen-low) + PRECISE", [p1_idx[(t, "gemini-4-hydrogen-low", 1)] for t in ["T2_ui_a11y", "T5_flow_recovery", "T7_data_tx"]]),
        ("STRONG (neon-medium) + TERSE  ", [terse_idx[(t, "gemini-4-neon-medium", 1)] for t in ["T2_ui_a11y", "T5_flow_recovery", "T7_data_tx"]]),
        ("STRONG (neon-medium) + PRECISE", [p1_idx[(t, "gemini-4-neon-medium", 1)] for t in ["T2_ui_a11y", "T5_flow_recovery", "T7_data_tx"]]),
    ]:
        pr = 100.0 * sum(1 for r in pairs if r["passed"]) / len(pairs)
        print(f"    {label}: pass={pr:5.1f}% score={mean([r['outcome_score'] for r in pairs]):5.1f} val={mean([r['validation_smoothness_score'] for r in pairs]):5.1f} t={mean([r['wall_time_s'] for r in pairs]):5.1f}s inTok={mean([r['total_input_tokens'] for r in pairs]):8.0f}")

    # Phase 2C: Rules vs No-Rules
    print("\n=== 7. PHASE 2C: RULES VS NO-RULES ===")
    wr_rows = [r for r in (p2 + p2c_extra) if r["rules_mode"] == "with-rules" and r["status"] == "completed"]
    nr_matched = []
    wr_matched = []
    for r in wr_rows:
        base = p1_idx.get((r["task_id"], r["model"], r["seed"]))
        if base:
            wr_matched.append(r)
            nr_matched.append(base)
    print(f"  Matched pairs: N={len(wr_matched)}")
    for label, rs in [("no-rules  ", nr_matched), ("with-rules", wr_matched)]:
        pr = 100.0 * sum(1 for r in rs if r["passed"]) / len(rs)
        costs = [r["cost_usd"] for r in rs if r.get("cost_usd") is not None]
        print(f"  {label}: N={len(rs)} pass={pr:5.1f}% score={mean([r['outcome_score'] for r in rs]):5.1f} val={mean([r['validation_smoothness_score'] for r in rs]):5.1f} "
              f"loc={mean([r['changed_loc'] for r in rs]):5.1f} t={mean([r['wall_time_s'] for r in rs]):5.1f}s "
              f"inTok={mean([r['total_input_tokens'] for r in rs]):8.0f} outTok={mean([r['output_tokens'] for r in rs]):6.0f} claude_cost=${mean(costs):.4f}")
    for nr, wr in zip(nr_matched, wr_matched):
        print(f"    {wr['task_id']:16s} {wr['model']:22s} s{wr['seed']} | NR: S={nr['outcome_score']:5.1f} t={nr['wall_time_s']:5.1f}s in={nr['total_input_tokens']:7d} cost={fmt(nr.get('cost_usd'),4):>6s} | WR: S={wr['outcome_score']:5.1f} t={wr['wall_time_s']:5.1f}s in={wr['total_input_tokens']:7d} cost={fmt(wr.get('cost_usd'),4):>6s}")

    # Phase 2D: Context / Retrieval (cold vs precise vs preloaded)
    print("\n=== 8. PHASE 2D: CONTEXT / RETRIEVAL (cold vs precise vs preloaded) ===")
    cold_idx = {(r["task_id"], r["model"], r["seed"]): r for r in p2d if r["run_tag"] == "phase2d_cold" and r["status"] == "completed"}
    pre_idx = {(r["task_id"], r["model"], r["seed"]): r for r in p2d if r["run_tag"] == "phase2d_preloaded" and r["status"] == "completed"}
    ctx_keys = sorted(set(cold_idx) & set(pre_idx) & set(p1_idx))
    print(f"  Matched 3-way triples: N={len(ctx_keys)} ({ctx_keys})")
    for label, src in [("cold     (no hints)", cold_idx), ("precise  (file hints)", p1_idx), ("preloaded(hints+sigs)", pre_idx)]:
        rs = [src[k] for k in ctx_keys]
        pr = 100.0 * sum(1 for r in rs if r["passed"]) / len(rs)
        costs = [r["cost_usd"] for r in rs if r.get("cost_usd") is not None]
        cstr = f"${mean(costs):.4f}" if costs else "-"
        print(f"  {label:22s}: N={len(rs)} pass={pr:5.1f}% score={mean([r['outcome_score'] for r in rs]):5.1f} val={mean([r['validation_smoothness_score'] for r in rs]):5.1f} "
              f"t={mean([r['wall_time_s'] for r in rs]):5.1f}s inTok={mean([r['total_input_tokens'] for r in rs]):8.0f} outTok={mean([r['output_tokens'] for r in rs]):6.0f} haiku_cost={cstr}")
    for k in ctx_keys:
        c, p, pr = cold_idx[k], p1_idx[k], pre_idx[k]
        print(f"    {k[0]:16s} {k[1]:22s} | cold: S={c['outcome_score']:5.1f} t={c['wall_time_s']:5.1f}s in={c['total_input_tokens']:7d} | precise: S={p['outcome_score']:5.1f} t={p['wall_time_s']:5.1f}s in={p['total_input_tokens']:7d} | preload: S={pr['outcome_score']:5.1f} t={pr['wall_time_s']:5.1f}s in={pr['total_input_tokens']:7d}")

    # Phase 2E: Live Escalation
    print("\n=== 9. PHASE 2E: LIVE MODEL ESCALATION (cheap L0 -> local verifier -> strong) ===")
    l0_idx = {(r["task_id"], r["model"], r["seed"]): r for r in p2 if r["loop_mode"] == "L0_no_check" and r["status"] == "completed"}
    verifier_times = {"T2_ui_a11y": 21.4, "T5_flow_recovery": 14.7, "T7_data_tx": 19.8}
    for r in p2e_ant + p2e_goo:
        tid = r["task_id"]
        strong = r["model"]
        cheap = l0_idx[(tid, "gemini-4-hydrogen-low", 1)]
        solo = p1_idx[(tid, strong, 1)]
        vt = verifier_times[tid]
        tot_t = cheap["wall_time_s"] + vt + r["wall_time_s"]
        in_delta = 100.0 * (r["total_input_tokens"] - solo["total_input_tokens"]) / solo["total_input_tokens"]
        out_delta = 100.0 * (r["output_tokens"] - solo["output_tokens"]) / solo["output_tokens"]
        cost_str = ""
        if r.get("cost_usd") is not None and solo.get("cost_usd") is not None:
            cd = 100.0 * (r["cost_usd"] - solo["cost_usd"]) / solo["cost_usd"]
            cost_str = f" strongCost=${r['cost_usd']:.3f} vs solo=${solo['cost_usd']:.3f} ({cd:+.1f}%)"
        print(f"  {tid:16s} -> {strong:20s}: cheap S={cheap['outcome_score']:5.1f} ({cheap['wall_time_s']:4.1f}s) + ver({vt:4.1f}s) + esc S={r['outcome_score']:5.1f} ({r['wall_time_s']:5.1f}s) => totT={tot_t:5.1f}s vs solo={solo['wall_time_s']:5.1f}s | strongIn={r['total_input_tokens']:,} vs {solo['total_input_tokens']:,} ({in_delta:+.1f}%) strongOut={r['output_tokens']:,} vs {solo['output_tokens']:,} ({out_delta:+.1f}%){cost_str}")


if __name__ == "__main__":
    main()
