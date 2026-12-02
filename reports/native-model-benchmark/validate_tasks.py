#!/usr/bin/env python3
import concurrent.futures
import json
import os
import shutil
import subprocess
import tempfile
import threading
import time

REPO = "/home/joachim/.t3/worktrees/default/t3-3a346b9f-b0f950973fedae02"
FLUTTER = "/home/joachim/flutter-3.47.6/bin/flutter"
DART = "/home/joachim/flutter-3.47.6/bin/dart"
CACHE_DIR = "/tmp/native-bench-cache"
OUT_JSON = "/home/joachim/projects/foodsavr/default/reports/native-model-benchmark/validated_tasks.json"

CANDIDATES = [
    "c1c03edb",  # fix(router): tie modal underlay listeners to the router's lifetime
    "0bcf5ac8",  # fix(landing): collapse hidden install banner and cap its width
    "1442c089",  # fix(landing): pin install banner to bottom of welcome page
    "8035756e",  # fix(auth): widen App Check match and skip more user errors
    "118aa746",  # fix(camera): avoid web retry trap and relax facingMode constraint
    "366ea85c",  # fix(seeding): seed global products into the collection the app reads
    "71671082",  # fix(offline): drop unresolvable queued lookups on replay errors
    "d17ba3d8",  # fix(l10n): normalize restored category filters to match migrated products
    "b8bcb958",  # fix(settings): fallback to profile title on empty or whitespace displayName
    "aa242efd",  # fix(integrations): drop legacy token adoption and purge only on transitions
    "f26d7150",  # fix(collections): resolve the delete sheet count from the fresh source
    "162bc573",  # fix(collections): prune a dangling ID only if it is still missing at commit
    "45ff0b7b",  # fix(collections): never fall back once a membership transaction has staged writes
    "5d2e15d3",  # fix(collections): offer retry when the list refresh fails
    "f336f1a7",  # fix(ui): let a picked expiry replace the category suggestion
    "3b81244b",  # fix(ui): keep a removed expiry suggestion removed
    "d21cc2d4",  # fix(dashboard): share the product fetch and flag stale upcoming cards
    "9500dc87",  # fix(dashboard): let cards and section headers adapt to narrow, large text
    "53e20c08",  # fix(dashboard): accommodate enlarged text on expanded layouts
    "659245ce",  # feat(expiry): parse Norwegian hints and month-year dates
    "1276a2da",  # fix(receipt): keep ingesting when the receipt record is unavailable
    "c0f5d84c",  # fix(preferences): preserve pending cache per account
    "4c2431b2",  # fix(settings): keep an unsynced preference change over later backend loads
    "859453c9",  # feat(release): implement deleteAccount
    "228425dd",  # fix(startup): tolerate an empty or missing assets/.env
]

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
    for rel in STRIP_PATHS:
        target = os.path.join(dest, rel)
        if os.path.isdir(target):
            shutil.rmtree(target)
        elif os.path.exists(target):
            os.remove(target)
    os.makedirs(os.path.join(dest, "assets"), exist_ok=True)
    with open(os.path.join(dest, "assets", ".env"), "w") as f:
        f.write("CI_TEST=1\n")

def overlay_paths(ref, paths, dest):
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

def count_analyze_errors(output):
    errs = []
    for line in output.splitlines():
        s = line.strip()
        if s.startswith("error - ") or " • error • " in s:
            errs.append(s)
    return errs

def validate_one(short_sha):
    t0 = time.time()
    full_sha = git_out(["rev-parse", short_sha])
    parent_sha = git_out(["rev-parse", f"{full_sha}^"])
    subject = git_out(["show", "-s", "--format=%s", full_sha])
    changed = git_out(["diff-tree", "--no-commit-id", "--name-only", "-r", full_sha]).splitlines()
    lib_files = [p for p in changed if p.startswith("lib/")]
    test_paths = [p for p in changed if p.startswith("test/")]
    test_files = [p for p in test_paths if p.endswith("_test.dart")]

    res = {
        "short": short_sha,
        "sha": full_sha,
        "parent": parent_sha,
        "subject": subject,
        "lib_files": lib_files,
        "test_paths": test_paths,
        "test_files": test_files,
        "valid": False,
        "parent_test_compiles": False,
        "parent_test_fails": False,
        "commit_test_passes": False,
        "parent_lib_errors": -1,
        "commit_lib_errors": -1,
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
            cwd=cache_path, stdin=subprocess.DEVNULL, capture_output=True, text=True, timeout=240
        )
        if br.returncode != 0:
            res["notes"] = f"build_runner failed: {br.stderr[-300:] or br.stdout[-300:]}"
            shutil.rmtree(cache_path, ignore_errors=True)
            return res

        # 1. Baseline analyze on parent lib/
        an_base = subprocess.run([DART, "analyze", "lib"], cwd=cache_path, stdin=subprocess.DEVNULL, capture_output=True, text=True, timeout=120)
        base_errs = count_analyze_errors(an_base.stdout + "\n" + an_base.stderr)
        res["parent_lib_errors"] = len(base_errs)

        # Now copy cache_path to temp dir for overlay testing (keep cache_path pristine!)
        with tempfile.TemporaryDirectory(prefix=f"val_{short_sha}_") as d:
            work = os.path.join(d, "work")
            shutil.copytree(cache_path, work, symlinks=True)

            # 2. Overlay commit's test/ files onto parent
            overlay_paths(full_sha, test_paths, work)

            # Check if hidden tests compile cleanly against parent (no unstated new symbols!)
            an_test_parent = subprocess.run([DART, "analyze"] + test_paths, cwd=work, stdin=subprocess.DEVNULL, capture_output=True, text=True, timeout=120)
            test_parent_errs = count_analyze_errors(an_test_parent.stdout + "\n" + an_test_parent.stderr)
            res["parent_test_compiles"] = (len(test_parent_errs) == 0)
            if test_parent_errs:
                res["parent_test_compile_errors"] = test_parent_errs[:3]

            # 3. Run hidden tests on parent (must FAIL)
            with FLUTTER_LOCK:
                t_parent = subprocess.run([FLUTTER, "test", "--no-pub"] + test_files, cwd=work, stdin=subprocess.DEVNULL, capture_output=True, text=True, timeout=180)
            res["parent_test_fails"] = (t_parent.returncode != 0)

            # 4. Overlay commit's lib/ files
            overlay_paths(full_sha, lib_files, work)

            # Analyze commit lib/ + test/
            an_commit = subprocess.run([DART, "analyze", "lib"] + test_paths, cwd=work, stdin=subprocess.DEVNULL, capture_output=True, text=True, timeout=120)
            commit_errs = count_analyze_errors(an_commit.stdout + "\n" + an_commit.stderr)
            res["commit_lib_errors"] = len(commit_errs)

            # 5. Run hidden tests on commit (must PASS)
            with FLUTTER_LOCK:
                t_commit = subprocess.run([FLUTTER, "test", "--no-pub"] + test_files, cwd=work, stdin=subprocess.DEVNULL, capture_output=True, text=True, timeout=180)
            res["commit_test_passes"] = (t_commit.returncode == 0)
            if not res["commit_test_passes"]:
                res["notes"] = (t_commit.stdout[-400:] + t_commit.stderr[-200:]).strip()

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
    with concurrent.futures.ThreadPoolExecutor(max_workers=4) as ex:
        futs = [ex.submit(validate_one, s) for s in CANDIDATES]
        for f in futs:
            r = f.result()
            results.append(r)
            status = "VALID" if r["valid"] else "INVALID"
            comp = "no-new-sym" if r["parent_test_compiles"] else "NEW-SYM"
            print(f"[{status:7s}] [{comp:10s}] {r['short']} ({r.get('elapsed_s',0):4.1f}s) par_err={r['parent_lib_errors']} fail@par={r['parent_test_fails']} pass@com={r['commit_test_passes']} | {r['subject']}", flush=True)
            if not r["valid"] and r["notes"]:
                print(f"    note: {r['notes'][:220]}", flush=True)
    with open(OUT_JSON, "w") as f:
        json.dump(results, f, indent=2)
    valid_no_sym = [r for r in results if r["valid"] and r["parent_test_compiles"]]
    valid_all = [r for r in results if r["valid"]]
    print(f"\nSummary: {len(valid_all)}/{len(results)} valid total; {len(valid_no_sym)} valid with zero new-symbol coupling.")

if __name__ == "__main__":
    main()
