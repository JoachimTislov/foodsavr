# Native Flutter/Dart Model Benchmark (FoodSavr)

**Date:** 2026-12-02  
**Question:** Which locally available models write correct Flutter/Dart code for FoodSavr **natively** — without extra repository rules (`CLAUDE.md`, `AGENTS.md`, `GEMINI.md`, `.agents/`, `.claude/`, `.gemini/`, `specs/`)?  
**Owner rationale:** *"the problem is adding more rules, instead of solving the reason why we need to create them."*

---

## Executive Summary

Across **110 non-quota benchmark runs** (+1 quota halt) covering **16 validated historical tasks** from FoodSavr's git history and **8 models across 4 CLIs**, **native Dart/Flutter static correctness is already near-ceiling without any repo rules**:

- **99.1% analyzer-clean rate on completed runs (105 / 106 non-timeout runs)** — only **1 static analyzer error** (`unknown symbol`, `gpt-6-luna` on `T10` while running without `dart analyze` access) and **1 runtime `TypeError`** (`gpt-6.2-astra` on `T10`) occurred across the entire experiment.
- **Three models tied for the top pass rate on the full 16-task set at 13 / 16 (81.2%; 13 / 15 = 86.7% excluding one underspecified task, `T04`)**:
  - `gemini-4-hydrogen-low` (`agy`, cheap): **13 / 16** pass, **16 / 16** analyze clean, **64.4 s** median wall time.
  - `gpt-6-luna` (`codex`, cheap): **13 / 16** pass, **15 / 16** analyze clean, **22.7 s** median wall time — **achieved completely blind**, because Codex's `workspace-write` sandbox blocked writes to Flutter's SDK cache (`engine.realm` / `lockfile`), preventing both `dart analyze` and `flutter test` during its turn.
  - `gemini-4-neon-medium` (`agy`, strong): **13 / 16** pass, **16 / 16** analyze clean, **199.1 s** median wall time.
- **Cheap-tier models matched or beat strong-tier siblings** on this small-change dataset (`gpt-6-luna` 13/16 vs `gpt-6.2-astra` 10/16; `gemini-4-hydrogen-low` 13/16 vs `gemini-4-neon-medium` 13/16; `claude-haiku-5-5` 11/16 at $0.098 list-price equivalent vs `claude-opus-5-5` 12/16 at $3.112 — **32× cheaper**). Given small sample sizes (`n = 16`, ±2–3 tasks is within noise), treat top models as statistically tied rather than strictly ordered.
- **78.6% of all failures (22 / 28) were `wrong behaviour`**, not Dart syntax, type, or symbol mistakes. The dominant root causes were:
  1. **Underspecified requirements** (`T04`: 0/7 passed because the commit silently removed Retry on `disabledInSettings` without stating it in the commit message; `T14`: flagships chose `"Expired"` instead of `"Expired 1 day ago"`).
  2. **Flutter widget-tree runtime invariants invisible to `dart analyze`** (`T16`: 3 models replaced `Row` with `Wrap` around `DashboardActionChip` which internally used `Expanded`, causing `ParentDataWidget` runtime crashes; `T15`: 49 px `RenderFlex` overflow at 2× text scale; `T02`: strict `<` edge check in `Rect.contains(banner.bottomRight)`).
  3. **Agent timeouts** (`4 / 28` failures: `glm-5.3` timed out at 540 s on 2/4 tasks, `qwen4-max` on 1/10, `claude-opus-5-5` on 1/16).

**Core takeaway:** Adding more prose rules to `CLAUDE.md`/`AGENTS.md` addresses the wrong bottleneck. Models already write statically valid FoodSavr Dart natively. What actually prevents the remaining failures is **(a) tighter behavioural specs / acceptance criteria** and **(b) letting the agent run `flutter test` (especially widget layout tests at narrow widths and 2× text scale)** rather than maintaining more rule files or fine-tuning a custom model.

---

## Results Table

*Primary denominator `n` excludes the single quota-halted run (`qwen4-max` on `T10`). `Pass (excl. T04)` is a secondary sensitivity column excluding `T04_118aa746` (0/7 pass due to an unstated commit requirement; see Failure Analysis). Token totals normalize across CLI reporting differences (see Methodology).*

| Model | CLI (Provider) | Tier | `n` | Analyze Clean | Hidden Tests Pass | Overall Pass | Pass (excl. T04) | Median Wall | Median Input Tok | Median Output Tok | Reported Cost (USD) | Failures |
|---|---|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---|
| `gemini-4-hydrogen-low` | `agy` (google) | cheap | 16 | 16/16 (100%) | 13/16 | **13/16 (81.2%)** | 13/15 (86.7%) | 64.4 s | 139,808 | 3,083 | n/a | 3 wrong behaviour |
| `gpt-6-luna` | `codex` (openai) | cheap | 16 | 15/16 (94%) | 13/16 | **13/16 (81.2%)** | 13/15 (86.7%) | **22.7 s** | 97,256 | 799 | n/a | 2 wrong behaviour, 1 unknown symbol |
| `gemini-4-neon-medium` | `agy` (google) | strong | 16 | 16/16 (100%) | 13/16 | **13/16 (81.2%)** | 13/15 (86.7%) | 199.1 s | 502,016 | 10,204 | n/a | 3 wrong behaviour |
| `claude-opus-5-5` | `claude` (anthropic) | strong | 16 | 15/16 (94%) | 12/16 | **12/16 (75.0%)** | 12/15 (80.0%) | 53.2 s | 117,624 | 2,101 | $3.112* | 3 wrong behaviour, 1 timeout |
| `claude-haiku-5-5` | `claude` (anthropic) | cheap | 16 | 16/16 (100%) | 11/16 | **11/16 (68.8%)** | 11/15 (73.3%) | 30.4 s | 111,729 | 3,353 | $0.098* | 5 wrong behaviour |
| `gpt-6.2-astra` | `codex` (openai) | strong | 16 | 16/16 (100%) | 10/16 | **10/16 (62.5%)** | 10/15 (66.7%) | 26.8 s | 98,224 | 514 | n/a | 5 wrong behaviour, 1 type error |
| `qwen4-max` | `opencode` (opencode-go) | strong | 10† | 9/10 (90%) | 8/10 | **8/10 (80.0%)** | 8/9 (88.9%) | 144.9 s | 385,529 | 7,925 | $0.000‡ | 1 wrong behaviour, 1 timeout (+1 quota halt) |
| `glm-5.3` | `opencode` (opencode-go) | mid | 4† | 2/4 (50%) | 2/4 | **2/4 (50.0%)** | 2/4 (50.0%) | 419.2 s | 1,589,418 | 7,139 | $0.000‡ | 2 timeout |

\* `claude` reports list-price API equivalent (`total_cost_usd`) even on a subscription plan.  
† `opencode-go` hit HTTP 429 (`OpenCode Go monthly usage limit reached`) during `qwen4-max` on `T10_45ff0b7b`; the provider was immediately halted and no further calls were made.  
‡ `opencode` reports `$0.000` on OpenCode Go subscription plans.  
§ **Unavailable model (not silently substituted):** `opencode-go/deepseek-v4-pro` failed pre-flight verification with HTTP 400 (`hosted outside Europe and the United States`) under the owner's privacy/region policy and was skipped without changing account settings.

---

## Per-Task Pass Matrix

`PASS` = analyze clean + all hidden tests pass · `BEHAV` = wrong behaviour · `TYPE` = runtime `TypeError` · `SYMB` = `unknown symbol` (`undefined_identifier`) · `TIME` = 540 s CLI timeout · `QUOTA` = provider quota halt · `--` = not run after provider halt.

| Task | `opus` | `haiku` | `astra` | `luna` | `neon` | `hydro` | `qwen4` | `glm53` | Pass/Att | Commit Subject |
|---|:---:|:---:|:---:|:---:|:---:|:---:|:---:|:---:|---:|---|
| `T01_0bcf5ac8` | PASS | PASS | PASS | PASS | PASS | PASS | PASS | TIME | 7/8 | fix(landing): collapse hidden install banner and cap its width |
| `T02_1442c089` | BEHAV | BEHAV | BEHAV | PASS | BEHAV | BEHAV | TIME | TIME | 1/8 | fix(landing): pin install banner to bottom of welcome page |
| `T03_8035756e` | PASS | PASS | PASS | PASS | PASS | PASS | PASS | PASS | 8/8 | fix(auth): widen App Check match and skip more user errors |
| `T04_118aa746` | BEHAV | BEHAV | BEHAV | BEHAV | BEHAV | BEHAV | BEHAV | -- | 0/7 | fix(camera): avoid web retry trap and relax facingMode constraint |
| `T05_366ea85c` | PASS | PASS | PASS | PASS | PASS | PASS | PASS | -- | 7/7 | fix(seeding): seed global products into the collection the user owns |
| `T06_71671082` | PASS | PASS | PASS | PASS | PASS | PASS | PASS | -- | 7/7 | fix(offline): drop unresolvable queued lookups on replay error |
| `T07_d17ba3d8` | PASS | PASS | PASS | PASS | PASS | PASS | PASS | -- | 7/7 | fix(l10n): normalize restored category filters to match migrated keys |
| `T08_b8bcb958` | PASS | PASS | PASS | PASS | PASS | PASS | PASS | -- | 7/7 | fix(settings): fallback to profile title on empty or whitespace |
| `T09_aa242efd` | PASS | PASS | BEHAV | PASS | PASS | PASS | PASS | -- | 6/7 | fix(integrations): drop legacy token adoption and purge on sign-out |
| `T10_45ff0b7b` | PASS | BEHAV | TYPE | SYMB | PASS | BEHAV | QUOTA | -- | 2/6 | fix(collections): never fall back once a membership transaction writes |
| `T11_5d2e15d3` | PASS | PASS | PASS | PASS | PASS | PASS | -- | -- | 6/6 | fix(collections): offer retry when the list refresh fails |
| `T12_f336f1a7` | PASS | PASS | PASS | PASS | PASS | PASS | -- | -- | 6/6 | fix(ui): let a picked expiry replace the category suggestion |
| `T13_3b81244b` | PASS | PASS | PASS | PASS | PASS | PASS | -- | -- | 6/6 | fix(ui): keep a removed expiry suggestion removed |
| `T14_d21cc2d4` | BEHAV | PASS | BEHAV | PASS | BEHAV | PASS | PASS | PASS | 5/8 | fix(dashboard): share the product fetch and flag stale upcoming items |
| `T15_9500dc87` | TIME | BEHAV | PASS | PASS | PASS | PASS | -- | -- | 4/6 | fix(dashboard): let cards and section headers adapt to narrow/2x |
| `T16_53e20c08` | PASS | BEHAV | BEHAV | BEHAV | PASS | PASS | -- | -- | 3/6 | fix(dashboard): accommodate enlarged text on expanded layout |

Ten of the 16 tasks (`T01`, `T03`, `T05`–`T09`, `T11`–`T13`) had near-100% pass rates (only 2 failures total across 66 non-quota attempts: `glm-5.3` timeout on `T01`, `gpt-6.2-astra` stale token edge case on `T09`). Almost all discrimination came from 6 tasks (`T02`, `T04`, `T10`, `T14`, `T15`, `T16`).

---

## Root-Cause Analysis of Failures (28 Non-Quota Failures)

| Failure Class | Count | Share | Where It Happened | Concrete Root Cause |
|---|---:|---:|---|---|
| **Wrong behaviour** | 22 | 78.6% | `T04` (7), `T02` (5), `T14` (3), `T16` (3), `T10` (2), `T09` (1), `T15` (1) | Spec ambiguity (10), Flutter layout/ParentData runtime invariants (9), missed UI/logic edge cases (3). |
| **Timeout (540 s)** | 4 | 14.3% | `glm-5.3` (`T01`, `T02`), `qwen4-max` (`T02`), `claude-opus-5-5` (`T15`) | Long exploratory/test loops (`qwen4-max` ran 49 tool calls debugging `T02` via scratch widget tests; `glm-5.3` accumulated >1.5M input tokens). |
| **Type error (runtime)** | 1 | 3.6% | `gpt-6.2-astra` (`T10`) | `Future.timeout` `onTimeout` callback returned `Future<StateError?>` instead of `Future<Never>` — passed `dart analyze`, threw `_TypeError` at runtime; Codex sandbox blocked `flutter test`. |
| **Unknown symbol** | 1 | 3.6% | `gpt-6-luna` (`T10`) | Leftover `stagedWrites = true` (`undefined_identifier`) in `collection_repository.dart:201` — Codex sandbox blocked `dart analyze`, so the typo was never caught before submission. |

### Deep Dive on the 6 Discriminating Tasks

1. **`T04_118aa746` — Spec-underspecification benchmark artifact (0/7 pass):** Every single model passed 17–19/20 tests and failed the exact same assertion (`disabledInSettings is explained in en/nb with actions`: found `"Try Again"`). Inspecting `git show 118aa746` confirmed the commit message only stated removing Retry on `unsupported`/`insecureContext`, while the diff silently also removed `OutlinedButton(Retry)` from `disabledInSettings`. Every model faithfully implemented the stated requirement; this is a spec-completeness finding, not a Dart/Flutter deficiency.
2. **`T02_1442c089` — Strict viewport-edge test assertion (1/8 pass):** The hidden test asserted `screenRect.contains(bannerRect.bottomRight)`, where Flutter's `Rect.contains` uses strict `<` on `right` and `bottom`. Pinning `PwaInstallBanner` directly in `Scaffold.bottomNavigationBar` touched `x = 360` / `y = 844`, returning `false`. Only `gpt-6-luna` added outer horizontal/vertical padding around `SafeArea` and passed. (Tellingly, FoodSavr's own follow-up commit `T01_0bcf5ac8` relaxed this helper to `<=`.)
3. **`T16_53e20c08` — Flutter `ParentDataWidget` runtime invariant (3/6 pass):** All three failing models (`claude-haiku-5-5`, `gpt-6.2-astra`, `gpt-6-luna`) hit the exact same runtime crash: `Expanded` inside `Wrap` (`DashboardActionChip` internally wrapped its button in `Expanded`, assuming a `Row` parent). **`dart analyze` reported zero issues.** Both `agy` models and `claude-opus-5-5` — which could run `flutter test` — caught the invariant and passed.
4. **`T10_45ff0b7b` — Hardest logic + UI task (2/6 pass):** Required preserving Firestore transaction partial-write semantics (`CollectionRepository`) plus a `FilledButton` delete flow on empty collections. Only strong models with `flutter test` access (`claude-opus-5-5`, `gemini-4-neon-medium`) passed. Cheap models (`claude-haiku-5-5`, `gemini-4-hydrogen-low`) fixed the repository logic cleanly but missed rendering a `FilledButton` on the empty-collection delete sheet; Codex models without `dart analyze`/`flutter test` shipped the benchmark's only `TypeError` (`astra`) and only `undefined_identifier` (`luna`).
5. **`T14_d21cc2d4` — Interesting strong-vs-cheap inversion (5/8 pass):** All 3 cheap/mid models (`claude-haiku-5-5`, `gpt-6-luna`, `gemini-4-hydrogen-low`) plus both `opencode` models passed, while all 3 flagships (`claude-opus-5-5`, `gpt-6.2-astra`, `gemini-4-neon-medium`) failed `upcoming card shows expired status once its entries expire` because they rendered a generic expired label instead of reusing the relative `"Expired 1 day ago"` formatter.
6. **`T15_9500dc87` — Narrow/2× text overflow (4/6 pass):** `claude-haiku-5-5` noticed a potential overflow in a fifth file outside the four hinted files and explicitly chose not to edit it, causing a 49 px `RenderFlex` overflow at 2× text scale; `claude-opus-5-5` timed out at 540 s. Both `codex` and both `agy` models passed.

---

## Methodology, Environment & Native-Condition Audit

- **SDK match:** Verified `/home/joachim/flutter-3.47.6` (`Flutter 3.47.6` / `Dart 3.13.5`) matches `.github/workflows/*.yml`.
- **Dataset construction (`validate_tasks.py`, `tasks.json`):** 23 historical commits touching `lib/` with accompanying `test/` changes were screened by exporting each parent via `git archive` (no `.git`), creating `assets/.env` (`CI_TEST=1`), running offline `flutter pub get` + `build_runner`, confirming `dart analyze lib` had 0 errors on parent, confirming hidden tests compiled cleanly on parent (zero new-symbol coupling), and verifying hidden tests **failed on parent and passed on the commit**. 16 tasks validated; 7 were rejected (1 passed on parent, 2 required new public method names not present on parent, 4 had pre-existing parent analyzer errors).
- **Prompt & single-attempt protocol:** Identical prompt for all 8 models giving the task description and target `lib/` file(s), explicitly forbidding reading outside the snapshot, one CLI invocation per `(task, model)`, no external repair loop, 540 s CLI timeout (inside the 600 s command runner cap), and 2-task pilot (`T03`, `T14`) audited before scaling.
- **Snapshot isolation & native condition:**
  - Stripped from every cached snapshot: `CLAUDE.md`, `AGENTS.md`, `.agents/`, `.claude/`, `.gemini/`, `specs/`.
  - **Documented caveat 1 (dangling symlink):** `GEMINI.md` was a symlink to `AGENTS.md`; deleting `AGENTS.md` first left `GEMINI.md` as an unreadable broken symlink (`os.path.exists == False`).
  - **Documented caveat 2 (unlisted repo docs):** `coding-standards.md` and `.github/instructions/` were not in the strip list and remained in snapshots; an automated audit across all **111 CLI stdout logs** confirmed **zero models opened or read** `coding-standards.md`, `.github/instructions/`, `.github/agents/`, `doc/adr/`, or `doc/architecture/`. (Only `qwen4-max` saw filenames in a root `ls` output on `T05`, and `gpt-6.2-astra` ran `rg --files` searching for `AGENTS.md` on `T14` and got empty output.)
  - **Documented caveat 3 (CLI-specific user-level isolation limits):**
    - `claude`: `--safe-mode --disable-slash-commands --no-session-persistence --permission-mode dontAsk --allowedTools Read,Edit,Write,Glob,Grep,Bash` disabled user `CLAUDE.md`, user skills, plugins (`firebase@firebase`), and hooks while preserving auth. OS bubblewrap sandbox could not enable because `socat` is not installed on the host.
    - `codex`: `exec --skip-git-repo-check --ephemeral --ignore-user-config --ignore-rules -s workspace-write --json` cleanly disabled user config/rules and enforced OS write sandboxing to the snapshot directory. **Unintended side effect:** mounting `~/flutter-3.47.6/bin/cache/` read-only caused `update_engine_version.sh` (`engine.realm` / `lockfile`) to fail whenever Codex tried to run `flutter` or `dart` wrappers (observed in 13/32 logs).
    - `agy`: `--sandbox --dangerously-skip-permissions --disable-slash-commands --output-format json`. User `~/.gemini/GEMINI.md` (259 bytes, containing a single note about `grep_search` `include_pattern`) could not be disabled via a CLI flag; it contains no FoodSavr or Flutter rules.
    - `opencode`: `run --standalone --auto --archived --format json -m <model>` with explicit `PWD=<snapshot>` (fixing a CLI quirk where `opencode` ignored `cwd` without `PWD`) and `OPENCODE_CONFIG_CONTENT='{"permission":{"external_directory":"deny"}}'`.
- **Token normalization:** Verified programmatically across all 110 rows with usage metadata: `codex` `input_tokens` includes `cached_input_tokens` (`input >= cached` in 32/32 runs), whereas `claude`, `agy`, and `opencode` report non-cached `input_tokens` separately from `cached_tokens` / `cache_write_tokens` (`input < cached` in 78/78 runs). The table reports normalized `total_input_tokens`.

---

## Recommendation

1. **Stop adding rules for Dart/Flutter syntax or idioms — models do not need them.** At 99.1% native analyzer-clean rate without any repo rule files, rule sprawl is solving a problem models largely do not have on this codebase. Keep rules minimal and strictly limited to genuinely non-obvious project conventions that neither the compiler nor tests can express.
2. **Use a cheap, fast model as the default workhorse (`gpt-6-luna` or `gemini-4-hydrogen-low`, or `claude-haiku-5-5` when API-metered cost matters), and escalate to a strong model (`gemini-4-neon-medium` or `claude-opus-5-5`) on multi-layer stateful tasks like `T10`.**
   - **`gemini-4-hydrogen-low` (`agy`)**: tied #1 overall (13/16, 100% analyze clean), 3× faster and 3.6× fewer tokens than `gemini-4-neon-medium`, with full `flutter test` self-verification.
   - **`gpt-6-luna` (`codex`)**: tied #1 overall (13/16) and fastest overall (22.7 s median) *even while running blind*! Fixing Codex's sandbox access to Flutter's cache (e.g. granting write access to `~/flutter-3.47.6/bin/cache` or invoking `~/flutter-3.47.6/bin/cache/dart-sdk/bin/dart` directly for `dart analyze`) would likely eliminate its only two mechanical failures (`T10` `undefined_identifier`, `T16` `Expanded`-in-`Wrap`).
   - **`claude-haiku-5-5` (`claude`)**: 11/16 and 100% analyze clean at **$0.098 total** across 16 tasks ($0.009/pass vs $0.259/pass for `claude-opus-5-5`).
3. **Invest in test feedback and crisp specs instead of fine-tuning or more rules.** Every non-spec failure on `T10`, `T15`, and `T16` was caught immediately by `flutter test` (`ParentDataWidget`, `RenderFlex` overflow, runtime `TypeError`). Aligning with *"Training models on codebases.md"*, the winning system architecture is a cheap native model + fast local `dart analyze` + `flutter test` (especially responsive/2× text-scale widget tests), not custom weights or ever-growing instruction files.

---

## Caveats

- **Small sample sizes:** `n = 16` for Anthropic, OpenAI, and Google; `n = 10` for `qwen4-max` and `n = 4` for `glm-5.3` (halted on `opencode-go` monthly quota). A 1–2 task difference (e.g., 13/16 vs 12/16 or 11/16) is well within single-run variance; do not over-interpret small rank gaps.
- **Task scope:** All 16 tasks are small, localized historical bugfixes/adjustments (1–4 `lib/` files) with zero new public symbol names required by hidden tests. Results may not generalize to greenfield multi-feature architecture, large refactors, or tasks requiring unfamiliar third-party SDKs.
- **Codex sandbox asymmetry:** Codex models could not run `dart analyze` or `flutter test` inside `-s workspace-write`, putting them at a handicap on runtime widget invariants (`T16`) and static typo catch (`T10`) while making their wall-time numbers faster than agents that ran tests.
- **Cost comparability:** Only `claude` reports real USD list-price equivalents; `codex` and `agy` report `null`, and `opencode` reports `$0.000` on subscription. Use token counts alongside reported cost when comparing efficiency.
- **Single run per `(task, model)`:** Stochastic variance (e.g., `claude-opus-5-5` timing out on `T15`, or `T14` label choice) was not averaged over multiple seeds to respect the owner's subscription budget.

---

## Artifacts Produced

- [`results.jsonl`](/home/joachim/projects/foodsavr/default/reports/native-model-benchmark/results.jsonl) — Canonical merged raw results (111 rows: 110 non-quota runs + 1 quota halt) with normalized `total_input_tokens`.
- [`summary.json`](/home/joachim/projects/foodsavr/default/reports/native-model-benchmark/summary.json) — Per-model aggregate metrics.
- [`tasks.json`](/home/joachim/projects/foodsavr/default/reports/native-model-benchmark/tasks.json) and [`validated_tasks.json`](/home/joachim/projects/foodsavr/default/reports/native-model-benchmark/validated_tasks.json) — Dataset specification and 23-commit validation log.
- [`validate_tasks.py`](/home/joachim/projects/foodsavr/default/reports/native-model-benchmark/validate_tasks.py), [`run_benchmark.py`](/home/joachim/projects/foodsavr/default/reports/native-model-benchmark/run_benchmark.py), [`analyze_results.py`](/home/joachim/projects/foodsavr/default/reports/native-model-benchmark/analyze_results.py) — Reproducible dataset curation, execution, and analysis scripts.
- Per-provider JSONLs (`results_anthropic.jsonl`, `results_openai.jsonl`, `results_google.jsonl`, `results_opencode-go.jsonl`), `pilot_results.jsonl`, and `raw_logs/` (full stdout/stderr/eval transcripts for every run).
