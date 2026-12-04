#!/usr/bin/env python3
"""Phase 2D (Preloaded Context) and Phase 2E (Live Model Escalation) runner."""
import argparse
import concurrent.futures
import json
import os
import re
import shutil
import subprocess
import sys
import time

STUDY_DIR = "/home/joachim/projects/foodsavr/default/reports/model-routing-study"
sys.path.insert(0, STUDY_DIR)
import run_study as rs

SIG_RE = re.compile(
    r"^\s*(class |abstract class |enum |mixin |extension |typedef |"
    r"Future<|Stream<|void |bool |int |double |String |Widget |State<|static )"
)


def build_preloaded_context(task):
    cache_path = os.path.join(rs.CACHE_DIR, task["cache_key"])
    lines_out = []
    for rel in task["code_files"]:
        full = os.path.join(cache_path, rel)
        if not os.path.isfile(full):
            continue
        raw = open(full, errors="replace").read().splitlines()
        if rel.endswith(".json"):
            lines_out.append(f"- `{rel}` ({len(raw)} lines) — translation file")
            continue
        sigs = []
        for idx, line in enumerate(raw, 1):
            if SIG_RE.match(line):
                sigs.append(f"  L{idx}: {line.strip()[:110]}")
        lines_out.append(f"- `{rel}` ({len(raw)} lines):")
        lines_out.extend(sigs[:18])
        if len(lines_out) > 115:
            break
    return "\n".join(lines_out[:120])


def run_local_verifier(task, patch_dir):
    """Run strictly non-hidden local verifier (dart analyze + existing/model tests) on a cheap patch."""
    wdir = f"/tmp/esc_verify_{os.path.basename(patch_dir)}"
    if os.path.exists(wdir):
        shutil.rmtree(wdir)
    cache_path = os.path.join(rs.CACHE_DIR, task["cache_key"])
    shutil.copytree(cache_path, wdir, symlinks=True)
    changed = []
    for dp, _, fns in os.walk(patch_dir):
        for fn in fns:
            src = os.path.join(dp, fn)
            rel = os.path.relpath(src, patch_dir)
            dst = os.path.join(wdir, rel)
            os.makedirs(os.path.dirname(dst), exist_ok=True)
            shutil.copy2(src, dst)
            changed.append(rel)

    t0 = time.monotonic()
    ana = subprocess.run([rs.DART, "analyze", "lib", "test"], cwd=wdir, capture_output=True, text=True, timeout=120)
    ana_lines = [l for l in (ana.stdout + "\n" + ana.stderr).splitlines() if ("error -" in l or "warning -" in l)]

    test_files = sorted(f for f in changed if f.startswith("test/") and f.endswith("_test.dart"))
    test_rc = 0
    test_tail = ""
    if test_files:
        tr = subprocess.run([rs.FLUTTER, "test", "--no-pub"] + test_files, cwd=wdir, capture_output=True, text=True, timeout=180)
        test_rc = tr.returncode
        test_tail = "\n".join((tr.stdout + "\n" + tr.stderr).splitlines()[-25:])

    verifier_s = round(time.monotonic() - t0, 2)
    shutil.rmtree(wdir, ignore_errors=True)

    summary = [
        f"A cheaper model already applied an initial draft patch modifying {len(changed)} files: {', '.join(sorted(changed))}.",
        "Its patch is ALREADY present in your working directory. Review it carefully against ALL acceptance criteria, fix every bug/omission, and ensure both `dart analyze` and `flutter test --no-pub` pass cleanly.",
        f"\nLocal verifier result (ran in {verifier_s}s):",
        f"- `dart analyze lib test` exit={ana.returncode}, errors/warnings={len(ana_lines)}:",
    ]
    if ana_lines:
        summary.extend(["  " + l for l in ana_lines[:15]])
    else:
        summary.append("  (clean)")
    if test_files:
        summary.append(f"- `flutter test --no-pub {' '.join(test_files)}` exit={test_rc}:")
        summary.append("```\n" + test_tail + "\n```")
    else:
        summary.append("- No test files were modified/added by the cheap draft.")
    return "\n".join(summary), verifier_s, ana.returncode, test_rc


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--mode", required=True, choices=["preloaded", "escalation", "probe_escalation"])
    ap.add_argument("--out", required=True)
    ap.add_argument("--tasks", default="T2_ui_a11y,T5_flow_recovery,T7_data_tx")
    ap.add_argument("--models", default="claude-haiku-5-5,gemini-4-hydrogen-low")
    ap.add_argument("--seeds", default="1")
    ap.add_argument("--timeout", type=int, default=480)
    args = ap.parse_args()

    manifest = {t["id"]: t for t in json.load(open(rs.MANIFEST_JSON))}
    prompts_map = json.load(open(rs.PROMPTS_JSON))
    task_ids = [x.strip() for x in args.tasks.split(",") if x.strip()]
    model_ids = [x.strip() for x in args.models.split(",") if x.strip()]
    seeds = [int(x.strip()) for x in args.seeds.split(",") if x.strip()]

    if args.mode == "probe_escalation":
        cases = [
            ("T2_ui_a11y", "T2_ui_a11y__gemini-4-hydrogen-low__L0_no_check__precise__no-rules__s1"),
            ("T5_flow_recovery", "T5_flow_recovery__gemini-4-hydrogen-low__L0_no_check__precise__no-rules__s1"),
            ("T5_flow_recovery", "T5_flow_recovery__gemini-4-hydrogen-low__L1_analyze_only__precise__no-rules__s2"),
            ("T7_data_tx", "T7_data_tx__gemini-4-hydrogen-low__L0_no_check__precise__no-rules__s1"),
        ]
        for tid, pname in cases:
            pdir = f"/tmp/model-routing-patches/{pname}"
            if not os.path.isdir(pdir):
                print("MISSING:", pdir)
                continue
            ctx, vs, arc, trc = run_local_verifier(manifest[tid], pdir)
            print(f"=== {pname} (verify={vs}s ana_rc={arc} test_rc={trc}) ===")
            print(ctx[:700])
        return

    done, halted = rs.load_done(args.out)

    if args.mode == "preloaded":
        by_prov = {}
        for mid in model_ids:
            m = rs.MODEL_BY_ID[mid]
            by_prov.setdefault(m["provider"], []).append(m)

        def worker(prov, pmodels):
            for seed in seeds:
                for tid in task_ids:
                    task = manifest[tid]
                    preload = build_preloaded_context(task)
                    for m in pmodels:
                        rk = f"{tid}|{m['id']}|L2_analyze_test|precise|no-rules|s{seed}"
                        if rk in done:
                            continue
                        rec = rs.run_one(
                            task, m, prompts_map, "phase2d_preloaded", args.out, args.timeout, halted,
                            loop_mode="L2_analyze_test", prompt_mode="precise", rules_mode="no-rules",
                            seed=seed, preloaded_text=preload,
                        )

        with concurrent.futures.ThreadPoolExecutor(max_workers=max(1, len(by_prov))) as ex:
            for f in [ex.submit(worker, p, ms) for p, ms in by_prov.items()]:
                f.result()

    elif args.mode == "escalation":
        # Escalate real failing cheap L0_no_check drafts (plus L1 failing draft on T5) to strong models
        esc_specs = [
            ("T2_ui_a11y", "T2_ui_a11y__gemini-4-hydrogen-low__L0_no_check__precise__no-rules__s1", 1),
            ("T5_flow_recovery", "T5_flow_recovery__gemini-4-hydrogen-low__L0_no_check__precise__no-rules__s1", 1),
            ("T7_data_tx", "T7_data_tx__gemini-4-hydrogen-low__L0_no_check__precise__no-rules__s1", 1),
        ]
        esc_specs = [e for e in esc_specs if e[0] in task_ids]
        by_prov = {}
        for mid in model_ids:
            m = rs.MODEL_BY_ID[mid]
            by_prov.setdefault(m["provider"], []).append(m)

        # Precompute verifier context once per source patch
        verifiers = {}
        for tid, pname, _ in esc_specs:
            pdir = f"/tmp/model-routing-patches/{pname}"
            verifiers[pname] = run_local_verifier(manifest[tid], pdir)

        def worker(prov, pmodels):
            for tid, pname, seed in esc_specs:
                task = manifest[tid]
                pdir = f"/tmp/model-routing-patches/{pname}"
                ctx, vs, arc, trc = verifiers[pname]
                for m in pmodels:
                    rk = f"{tid}|{m['id']}|L2_analyze_test|precise|no-rules|s{seed}"
                    if rk in done:
                        continue
                    rs.run_one(
                        task, m, prompts_map, f"phase2e_esc_{pname}", args.out, args.timeout, halted,
                        loop_mode="L2_analyze_test", prompt_mode="precise", rules_mode="no-rules",
                        seed=seed, escalation_context=ctx, init_patch_dir=pdir,
                    )

        with concurrent.futures.ThreadPoolExecutor(max_workers=max(1, len(by_prov))) as ex:
            for f in [ex.submit(worker, p, ms) for p, ms in by_prov.items()]:
                f.result()


if __name__ == "__main__":
    main()
