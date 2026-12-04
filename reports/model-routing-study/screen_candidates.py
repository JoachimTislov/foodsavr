#!/usr/bin/env python3
"""Screen candidate FoodSavr commits across UI/UX, Performance, Complex Flows, and Data/Infra."""

import concurrent.futures
import json
import os
import shutil
import subprocess
import tempfile
import threading
import time

REPO = "/home/joachim/.t3/worktrees/default/t3-d77c51b3-1542d792b570f20d"
FLUTTER = "/home/joachim/flutter-3.47.6/bin/flutter"
DART = "/home/joachim/flutter-3.47.6/bin/dart"
CACHE_DIR = "/tmp/model-routing-cache"
OUT_JSON = "/home/joachim/projects/foodsavr/default/reports/model-routing-study/screened_candidates.json"

CANDIDATES = [
    ("ui", "53e20c08"),      # dashboard expanded enlarged text (ParentDataWidget trap)
    ("ui", "9500dc87"),      # dashboard narrow 320dp 2x text cards & headers
    ("ui", "66b14ce2"),      # auth retryable errors for failed sign-ins (7 files, 208 LOC)
    ("ui", "b365ba90"),      # a11y label icon-only controls across 12 files
    ("perf", "d21cc2d4"),    # share in-flight product fetch + stale upcoming cards
    ("perf", "38fb1ac2"),    # keep one integrations controller per dashboard state (avoid rebuild recreation)
    ("perf", "c1c03edb"),    # tie modal underlay listeners to router lifetime (avoid listener leak)
    ("flow", "18a77353"),    # stock actions review: serialize, drop cache on rejection, refresh dashboard, dismissesEventId (9 files, 254 LOC)
    ("flow", "82f60611"),    # offline optimistic removal + async server rejection rollback (6 files, 139 LOC)
    ("flow", "9ec70706"),    # recover from partial item actions (5 files, 181 LOC)
    ("flow", "6adb3a35"),    # web OAuth popup timeout + cancel affordance + attempt tokens (8 files, 149 LOC)
    ("flow", "097cde97"),    # router not-found view, sign-in returnTo, legal modal underlay (10 files, 279 LOC)
    ("data", "45ff0b7b"),    # Firestore membership transaction staged-write fallback boundary
    ("data", "4f14bea8"),    # preserve shared products on collection deletion (8 files, 207 LOC)
    ("data", "c0716d3c"),    # DI inject data export section services (6 files, 93 LOC)
    ("data", "f26d7150"),    # resolve delete sheet count from fresh source
]

FLUTTER_LOCK = threading.Lock()


def git_out(args):
    return subprocess.check_output(["git", "-C", REPO] + args, text=True).strip()


def export_commit(ref, dest):
    p1 = subprocess.Popen(["git", "-C", REPO, "archive", ref], stdout=subprocess.PIPE)
    p2 = subprocess.Popen(["tar", "-x", "-C", dest], stdin=p1.stdout)
    p1.stdout.close()
    rc2 = p2.wait()
    rc1 = p1.wait()
    if rc1 != 0 or rc2 != 0:
        raise RuntimeError(f"git archive failed for {ref}: {rc1}, {rc2}")
    os.makedirs(os.path.join(dest, "assets"), exist_ok=True)
    with open(os.path.join(dest, "assets", ".env"), "w") as f:
        f.write("CI_TEST=1\n")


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


def count_analyze_errors(output):
    errs = []
    for line in output.splitlines():
        s = line.strip()
        if s.startswith("error - ") or " • error • " in s:
            errs.append(s)
    return errs


def parse_flutter_test_counts(output):
    # Look for final summary lines like "+12 -3:" or "All tests passed!"
    import re
    passed = 0
    failed = 0
    for line in output.splitlines():
        m = re.search(r"\+(\d+)(?:\s+~(\d+))?(?:\s+-(\d+))?:", line)
        if m:
            passed = int(m.group(1))
            failed = int(m.group(3) or 0)
    return passed, failed


def validate_one(area, short_sha):
    t0 = time.time()
    full_sha = git_out(["rev-parse", short_sha])
    parent_sha = git_out(["rev-parse", f"{full_sha}^"])
    subject = git_out(["show", "-s", "--format=%s", full_sha])
    changed = git_out(["diff-tree", "--no-commit-id", "--name-only", "-r", full_sha]).splitlines()
    code_files = [p for p in changed if p.startswith(("lib/", "assets/translations/"))]
    lib_files = [p for p in changed if p.startswith("lib/")]
    test_paths = [p for p in changed if p.startswith("test/")]
    test_files = [p for p in test_paths if p.endswith("_test.dart")]

    # Reference changed LOC across code_files
    numstat = git_out(["diff-tree", "--no-commit-id", "--numstat", "-r", full_sha]).splitlines()
    ref_loc = 0
    for l in numstat:
        parts = l.split("\t")
        if len(parts) == 3 and parts[2] in code_files and parts[0].isdigit() and parts[1].isdigit():
            ref_loc += int(parts[0]) + int(parts[1])

    res = {
        "area": area,
        "short": short_sha,
        "sha": full_sha,
        "parent": parent_sha,
        "subject": subject,
        "code_files": code_files,
        "lib_files": lib_files,
        "test_paths": test_paths,
        "test_files": test_files,
        "ref_loc": ref_loc,
        "valid": False,
        "parent_test_compiles": False,
        "parent_test_fails": False,
        "commit_test_passes": False,
        "parent_lib_errors": -1,
        "commit_lib_errors": -1,
        "parent_counts": None,
        "commit_counts": None,
        "notes": "",
    }

    cache_path = os.path.join(CACHE_DIR, short_sha)
    if os.path.exists(cache_path):
        shutil.rmtree(cache_path)
    os.makedirs(cache_path, exist_ok=True)

    try:
        export_commit(parent_sha, cache_path)
        with FLUTTER_LOCK:
            pub = subprocess.run([FLUTTER, "pub", "get", "--offline"], cwd=cache_path, stdin=subprocess.DEVNULL, capture_output=True, text=True, timeout=120)
            if pub.returncode != 0:
                pub = subprocess.run([FLUTTER, "pub", "get"], cwd=cache_path, stdin=subprocess.DEVNULL, capture_output=True, text=True, timeout=180)
                if pub.returncode != 0:
                    res["notes"] = f"pub get failed: {pub.stderr[:200]}"
                    shutil.rmtree(cache_path, ignore_errors=True)
                    return res

        br = subprocess.run(
            [DART, "run", "build_runner", "build", "--delete-conflicting-outputs"],
            cwd=cache_path, stdin=subprocess.DEVNULL, capture_output=True, text=True, timeout=240,
        )
        if br.returncode != 0:
            res["notes"] = f"build_runner failed: {(br.stderr or br.stdout)[-250:]}"
            shutil.rmtree(cache_path, ignore_errors=True)
            return res

        an_base = subprocess.run([DART, "analyze", "lib"], cwd=cache_path, stdin=subprocess.DEVNULL, capture_output=True, text=True, timeout=120)
        res["parent_lib_errors"] = len(count_analyze_errors(an_base.stdout + "\n" + an_base.stderr))

        with tempfile.TemporaryDirectory(prefix=f"scr_{short_sha}_") as d:
            work = os.path.join(d, "work")
            shutil.copytree(cache_path, work, symlinks=True)

            overlay_paths(full_sha, test_paths, work)
            an_tp = subprocess.run([DART, "analyze"] + test_paths, cwd=work, stdin=subprocess.DEVNULL, capture_output=True, text=True, timeout=120)
            tp_errs = count_analyze_errors(an_tp.stdout + "\n" + an_tp.stderr)
            res["parent_test_compiles"] = (len(tp_errs) == 0)
            if tp_errs:
                res["parent_test_compile_errors"] = tp_errs[:5]

            with FLUTTER_LOCK:
                t_par = subprocess.run([FLUTTER, "test", "--no-pub"] + test_files, cwd=work, stdin=subprocess.DEVNULL, capture_output=True, text=True, timeout=180)
            res["parent_test_fails"] = (t_par.returncode != 0)
            res["parent_counts"] = parse_flutter_test_counts(t_par.stdout + "\n" + t_par.stderr)

            overlay_paths(full_sha, code_files, work)
            # Re-run build_runner only if needed? Check analyze first
            an_com = subprocess.run([DART, "analyze", "lib"] + test_paths, cwd=work, stdin=subprocess.DEVNULL, capture_output=True, text=True, timeout=120)
            com_errs = count_analyze_errors(an_com.stdout + "\n" + an_com.stderr)
            res["commit_lib_errors"] = len(com_errs)
            if com_errs:
                res["commit_errors_sample"] = com_errs[:3]

            with FLUTTER_LOCK:
                t_com = subprocess.run([FLUTTER, "test", "--no-pub"] + test_files, cwd=work, stdin=subprocess.DEVNULL, capture_output=True, text=True, timeout=180)
            res["commit_test_passes"] = (t_com.returncode == 0)
            res["commit_counts"] = parse_flutter_test_counts(t_com.stdout + "\n" + t_com.stderr)
            if not res["commit_test_passes"]:
                res["notes"] = (t_com.stdout[-300:] + t_com.stderr[-200:]).strip()

            res["valid"] = (
                res["parent_lib_errors"] == 0
                and res["commit_lib_errors"] == 0
                and res["parent_test_fails"]
                and res["commit_test_passes"]
            )
            res["elapsed_s"] = round(time.time() - t0, 1)
    except Exception as e:
        res["notes"] = str(e)
    if not res["valid"]:
        shutil.rmtree(cache_path, ignore_errors=True)
    return res


def main():
    os.makedirs(CACHE_DIR, exist_ok=True)
    results = []
    with concurrent.futures.ThreadPoolExecutor(max_workers=3) as ex:
        futs = [ex.submit(validate_one, a, s) for a, s in CANDIDATES]
        for f in futs:
            r = f.result()
            results.append(r)
            st = "VALID" if r["valid"] else "INVALID"
            cp = "no-new-sym" if r["parent_test_compiles"] else "NEW-SYM"
            print(
                f"[{r['area']:4s}] [{st:7s}] [{cp:10s}] {r['short']} "
                f"files={len(r['code_files']):2d} loc={r['ref_loc']:3d} "
                f"par={r['parent_counts']} com={r['commit_counts']} | {r['subject']}",
                flush=True,
            )
            if not r["valid"] and r["notes"]:
                print(f"    note: {r['notes'][:220]}", flush=True)
            if r["valid"] and not r["parent_test_compiles"]:
                print(f"    new-sym: {r.get('parent_test_compile_errors', [])[:2]}", flush=True)
    with open(OUT_JSON, "w") as f:
        json.dump(results, f, indent=2)


if __name__ == "__main__":
    main()
