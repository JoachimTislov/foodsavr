import json, statistics
from collections import defaultdict

p = "/home/joachim/projects/foodsavr/default/reports/model-routing-study/phase1_results.jsonl"
rows = [json.loads(l) for l in open(p) if l.strip()]
print(f"Total rows in phase1_results.jsonl: {len(rows)}")

by_status = defaultdict(int)
for r in rows:
    by_status[r.get("status")] += 1
print("Status counts:", dict(by_status))

valid = [r for r in rows if r.get("status") in ("completed", "timeout")]
print(f"Valid evaluated runs (completed+timeout): {len(valid)}")

has_cost = defaultdict(list)
for r in valid:
    has_cost[r["provider"]].append(r.get("cost_usd"))
for prov, vals in has_cost.items():
    non_null = [v for v in vals if v is not None]
    print(f"  Provider {prov}: {len(non_null)}/{len(vals)} have native cost_usd")

aux = defaultdict(int)
for r in valid:
    if r["provider"] == "anthropic":
        aux[(r["model"], str(r.get("primary_model")), tuple(sorted(r.get("aux_models") or [])))] += 1
print("\nClaude primary/aux model breakdown:")
for k, v in sorted(aux.items()):
    print(f"  {k}: {v}")

def mean(xs):
    xs = [x for x in xs if x is not None]
    return sum(xs)/len(xs) if xs else None

def fmt(v, d=1):
    return "-" if v is None else f"{v:.{d}f}"

print("\n=== OVERALL BY MODEL (all valid runs) ===")
by_model = defaultdict(list)
for r in valid:
    by_model[r["model"]].append(r)

hdr = f"{'Model':24s} {'N':>3s} {'Pass%':>6s} {'Score':>6s} {'ValSm':>6s} {'LOC':>5s} {'LocR':>5s} {'O/L':>5s} {'BloatS':>6s} {'Time':>6s} {'InTok':>8s} {'OutTok':>7s} {'Cost$':>6s}"
print(hdr)
print("-"*len(hdr))
for m in sorted(by_model):
    rs = by_model[m]
    n = len(rs)
    pr = 100.0 * sum(1 for r in rs if r.get("passed")) / n
    print(f"{m:24s} {n:3d} {pr:6.1f} {fmt(mean([r['outcome_score'] for r in rs])):>6s} "
          f"{fmt(mean([r['validation_smoothness_score'] for r in rs])):>6s} "
          f"{fmt(mean([r['changed_loc'] for r in rs]),0):>5s} "
          f"{fmt(mean([r['loc_ratio'] for r in rs]),2):>5s} "
          f"{fmt(mean([r['outcome_per_line'] for r in rs]),2):>5s} "
          f"{fmt(mean([r['bloat_adjusted_score'] for r in rs])):>6s} "
          f"{fmt(mean([r['wall_time_s'] for r in rs])):>6s} "
          f"{fmt(mean([r['total_input_tokens'] for r in rs]),0):>8s} "
          f"{fmt(mean([r['output_tokens'] for r in rs]),0):>7s} "
          f"{fmt(mean([r['cost_usd'] for r in rs]),3):>6s}")

print("\n=== MATCHED SUBSET: ALL 8 TASKS SEED 1 (5 active models, N=8 each) ===")
s1 = [r for r in valid if r["seed"] == 1 and r["provider"] != "openai"]
print(hdr)
print("-"*len(hdr))
for m in sorted({r["model"] for r in s1}):
    rs = [r for r in s1 if r["model"] == m]
    n = len(rs)
    pr = 100.0 * sum(1 for r in rs if r.get("passed")) / n
    print(f"{m:24s} {n:3d} {pr:6.1f} {fmt(mean([r['outcome_score'] for r in rs])):>6s} "
          f"{fmt(mean([r['validation_smoothness_score'] for r in rs])):>6s} "
          f"{fmt(mean([r['changed_loc'] for r in rs]),0):>5s} "
          f"{fmt(mean([r['loc_ratio'] for r in rs]),2):>5s} "
          f"{fmt(mean([r['outcome_per_line'] for r in rs]),2):>5s} "
          f"{fmt(mean([r['bloat_adjusted_score'] for r in rs])):>6s} "
          f"{fmt(mean([r['wall_time_s'] for r in rs])):>6s} "
          f"{fmt(mean([r['total_input_tokens'] for r in rs]),0):>8s} "
          f"{fmt(mean([r['output_tokens'] for r in rs]),0):>7s} "
          f"{fmt(mean([r['cost_usd'] for r in rs]),3):>6s}")

print("\n=== MATCHED SUBSET: T1, T3, T4 SEED 1 (ALL 8 MODELS incl. Codex, N=3 each) ===")
codex_tasks = {"T1_ui_expanded", "T3_perf_coalesce", "T4_perf_rebuild"}
csub = [r for r in valid if r["seed"] == 1 and r["task_id"] in codex_tasks]
print(hdr)
print("-"*len(hdr))
for m in sorted({r["model"] for r in csub}):
    rs = [r for r in csub if r["model"] == m]
    n = len(rs)
    pr = 100.0 * sum(1 for r in rs if r.get("passed")) / n
    print(f"{m:24s} {n:3d} {pr:6.1f} {fmt(mean([r['outcome_score'] for r in rs])):>6s} "
          f"{fmt(mean([r['validation_smoothness_score'] for r in rs])):>6s} "
          f"{fmt(mean([r['changed_loc'] for r in rs]),0):>5s} "
          f"{fmt(mean([r['loc_ratio'] for r in rs]),2):>5s} "
          f"{fmt(mean([r['outcome_per_line'] for r in rs]),2):>5s} "
          f"{fmt(mean([r['bloat_adjusted_score'] for r in rs])):>6s} "
          f"{fmt(mean([r['wall_time_s'] for r in rs])):>6s} "
          f"{fmt(mean([r['total_input_tokens'] for r in rs]),0):>8s} "
          f"{fmt(mean([r['output_tokens'] for r in rs]),0):>7s} "
          f"{fmt(mean([r['cost_usd'] for r in rs]),3):>6s}")

print("\n=== BY TASK (all valid runs) ===")
by_task = defaultdict(list)
for r in valid:
    by_task[r["task_id"]].append(r)
for t in sorted(by_task):
    rs = by_task[t]
    n = len(rs)
    pr = 100.0 * sum(1 for r in rs if r.get("passed")) / n
    scores = [r["outcome_score"] for r in rs]
    vals = [r["validation_smoothness_score"] for r in rs]
    print(f"{t:18s} ({rs[0]['area']:13s}) N={n:2d} pass={pr:5.1f}% score={mean(scores):5.1f} (min={min(scores):5.1f}, max={max(scores):5.1f}) val={mean(vals):5.1f} time={mean([r['wall_time_s'] for r in rs]):5.1f}s")

print("\n=== BY AREA x MODEL ===")
by_am = defaultdict(list)
for r in valid:
    by_am[(r["area"], r["model"])].append(r)
for area in ["ui", "perf", "flow", "data"]:
    print(f"\n-- Area: {area} --")
    for m in sorted(by_model):
        rs = by_am.get((area, m), [])
        if not rs: continue
        pr = 100.0 * sum(1 for r in rs if r.get("passed")) / len(rs)
        print(f"  {m:24s} N={len(rs):2d} pass={pr:5.1f}% score={mean([r['outcome_score'] for r in rs]):5.1f} val={mean([r['validation_smoothness_score'] for r in rs]):5.1f} locR={fmt(mean([r['loc_ratio'] for r in rs]),2):>4s} t={mean([r['wall_time_s'] for r in rs]):5.1f}s cost={fmt(mean([r['cost_usd'] for r in rs]),3)}")
