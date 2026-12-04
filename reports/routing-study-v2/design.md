# Model Routing Study v2 — Pre-Registered Design & Stopping Rule

> The runner and manifests preserve the original checkout and SDK paths. Adapt those paths before rerunning elsewhere. Track the run cap externally if workers run concurrently or write outside the study directory.

*Written and frozen BEFORE running any study model calls.*

### Archive review notes

R5 had 10 analyzer errors on its parent revision. Its 16 cases were compile/API-gated and provide no parent runtime baseline. The OpenAI L0 treatment also restricted tool access. In that slice 25 of 32 L0 runs produced no code or test edits, so the L0 comparison includes both tool access and verification feedback.

Before a new study, distinguish analyzer invocation failures and skipped or unexecuted test cases from behavioral outcomes. Recalibrate stricter fixtures for receipt completion, collection routing and pending writes, and auth or legal-link behavior against both revisions. Match arm means and uncertainty intervals at the same task weighting, and specify which intervals determine stopping.

Resume records, saved patches, and cached gates need full treatment and source-draft identity. Check concurrent budget reservations before launch, keep quota-skipped cells retryable, and recover independently from timeouts and incomplete result records. Use an isolated evaluator for model-generated code.

## 1. Research Questions & Primary Hypothesis

**Primary hypothesis (to test, not to confirm):**
What the task states (**Spec quality**: `clear` vs `terse`) and what the model can verify (**Feedback loop**: `L2_analyze_test` vs `L1_analyze_only` vs `L0_no_check`) matter more for objective hidden pass rate and score than **Model tier** (`strong` vs `cheap`).

A null result or contrary result (e.g., strong tier beating cheap+clear+L2, or `L2` failing to beat `L1`) is an equally valid scientific answer.

**Core questions in strict priority order (fewer questions with matched samples > many thin cells):**
1. **Crossed 3-factor factorial on the same 8 tasks:** `Spec quality (terse, clear)` × `Feedback loop (L0_no_check, L1_analyze_only, L2_analyze_test)` × `Model tier (cheap, strong)` across 2 independent providers (Google `agy`, Anthropic `claude`; OpenAI `codex` & `opencode-go` probed for availability in Stage 0 and reported honestly if quota-blocked).
2. **Matched end-to-end Escalation vs Strong-Only vs Cheap-with-Retry:** On the exact same matched `(task, provider, seed)` set, measure actual end-to-end pass rate, outcome score, wall time, total tokens, and Anthropic native USD cost for four arms:
   - **Arm A (`cheap-once`)**: Pass 1 cheap model alone.
   - **Arm B (`cheap-with-retry`)**: Pass 1 cheap model → strictly non-hidden local verification gate → if gate fails, Pass 2 **same cheap model** (`L2_analyze_test`) given Pass 1's workspace + verifier output.
   - **Arm C (`cheap-to-strong`)**: Pass 1 cheap model → same local verification gate → if gate fails, Pass 2 **strong model** (same provider, `L2_analyze_test`) given Pass 1's workspace + verifier output.
   - **Arm D (`strong-only`)**: Pass 1 strong model from scratch (`L2_analyze_test`).
   Tested in BOTH realistic Pass-1 regimes:
   - **Regime 1 (`L2` cheap-first):** Pass 1 runs cheap under `L2_analyze_test` + `clear` (matched `N=32` across 8 tasks × 2 providers × 2 seeds).
   - **Regime 2 (`L0` fast-draft cheap-first):** Pass 1 runs cheap under `L0_no_check` + `clear` (matched `N=16` across 8 tasks × 2 providers × Seed 1).
3. **Area routing (exploratory only if samples allow):** Inspect tier/spec/loop effects across task areas (`ui`, `flow`, `data`, `auth_router`) with uncertainty intervals; explicitly label any underpowered area cell as inconclusive.

---

## 2. Fixes for All Four Known Flaws in v1 (`reports/model-routing-study/`)

1. **Zero prompt leakage & pure behavioral hidden tests:**
   - Every task's `terse` and `clear` prompts are rewritten from scratch using ONLY pre-fix problem statements and observable behavioral acceptance criteria (zero invented translation keys, zero exact new error copy, zero tooltip string literals, zero widget subclass prescriptions like `FilledButton`, zero leaked solution hints like "do not put `Expanded` inside `Wrap`").
   - Every hidden test is audited and rewritten where needed (`hidden_eval/`) so it asserts ONLY observable behavior, compiles cleanly against the unpatched parent commit, fails on the parent commit, and passes 100% on the reference commit.
   - Where an API hook or URL contract IS genuinely part of the pre-existing design contract (`void Function()? onRejected` in `R5_flow_rollback`, `returnTo` query parameter in `R8_router_auth`), it is stated identically in **BOTH** `terse` and `clear` prompts so zero prompt-variant asymmetry exists.
2. **Eliminating the ceiling effect:**
   - Dropped all v1 ceiling tasks (`T3_perf_coalesce` 100%, `T4_perf_rebuild` 92%, `T8_infra_rules` 90%).
   - Selected 8 genuinely hard, multi-file FoodSavr bugfixes (1–12 files, 49–279 ref LOC, mean 138 LOC) spanning UI/a11y/2×-text layout, shopping partial-failure recovery & async rollback, Firestore membership transactions, auth retry/App Check, and GoRouter auth/modal flows.
   - Verified non-ceiling discrimination in Stage 0 pilot before scaling.
3. **Strictly matched comparisons only:**
   - Every reported main effect, interaction, and escalation contrast uses strictly matched `(task, provider, seed)` sets — zero unmatched subsets or projections.
4. **Matched end-to-end escalation with cheap-with-retry baseline:**
   - Every triggered escalation is paired with a matched same-provider `cheap-with-retry` run from the exact same Pass-1 workspace and verifier output, and evaluated end-to-end against matched `strong-only` and `cheap-once` baselines.

---

## 3. Pre-Registered Stopping Rule & Statistical Analysis

- **Primary metrics:**
  1. **Hidden Pass Rate (`pass_all`, binary 0/1):** `status == 'completed'`, `lib_errors == 0`, `test_analyze_errors == 0`, 100% F2P passed, and 100% P2P passed.
  2. **Hidden Outcome Score (`outcome_score`, 0–100):** `65 * (f2p/f2p_total) + 20 * (p2p/p2p_total) + 10 * (lib_errors==0) + 5 * (lib_warnings==0)` (or `0` on timeout/empty edit; `10` if `lib` compiles clean but hidden tests fail to compile).
  3. **Self-Test Validity (`self_tests_pass_on_patch`, `self_tests_fail_on_parent`, `self_tests_pass_on_ref`)** and resource metrics (`wall_time_s`, normalized `total_input_tokens`, `output_tokens`, Anthropic native `cost_usd`).
- **Paired task-level uncertainty intervals (computed per main comparison):**
  - For any comparison `A vs B` on matched `(task, cell, seed)` pairs:
    1. Collapse to **task-level paired differences** `d_t = mean_A(t) − mean_B(t)` for each of the `M = 8` tasks.
    2. Compute the mean paired effect `d_bar`, **paired t 95% CI** (`df = M - 1 = 7`), AND **task-cluster bootstrap 95% CI** (10,000 resamples of tasks with replacement, plus matched-pair bootstrap CI as secondary reference).
- **Practical equivalence margin:** `±5.0 pp` on pass rate (`±3.0 pts` on outcome score).
- **Stopping rule:**
  - Evaluate after **Stage 1 (192 crossed factorial runs, Seed 1)** and after **Stage 2 (Escalation + Seed 2 replication batches)**:
    - A main comparison is **resolved as non-zero** if its 95% CI lies strictly on one side of `0` (`lo > 0` or `hi < 0`).
    - A main comparison is **resolved as practically equivalent (null)** if its 95% CI lies completely inside `[-5.0 pp, +5.0 pp]` (pass rate) / `[-3.0 pts, +3.0 pts]` (outcome score).
    - If any primary comparison (`clear vs terse`, `L2 vs L1`, `L2 vs L0`, `strong vs cheap`, `cheap+clear+L2 vs strong+terse+L2`, `cheap+clear+L2 vs strong+clear+L0`, or Escalation `C vs D` / `C vs B`) remains unresolved (95% CI straddles `0` AND extends outside the practical margin), collect additional matched seeds (Seed 2) until resolved OR the **400-run hard cap** is reached.
- **Integrity invariant:** Never drop, rerun, or edit tasks or hidden checks because a result is unwanted. Any change to a task or hidden test after pilot requires re-running all cells on that task.

---

## 4. Models, Providers & Budget Allocation (Hard Cap: 400 Model Runs)

- **Active 2×2 matrix (max 1 concurrent worker per provider = max 2 parallel):**
  - Google (`agy`): `gemini-4-hydrogen-low` (`cheap`), `gemini-4-neon-medium` (`strong`)
  - Anthropic (`claude`): `claude-haiku-5-5` (`cheap`), `claude-opus-5-5` (`strong`)
- **Provider availability probes (Stage 0):**
  - Probe OpenAI (`codex`: `gpt-6-luna`) and `opencode-go` once only if needed to confirm current quota status; report honestly if unavailable and never silently substitute.
- **Budget plan (<= 400 runs total):**
  - **Stage 0 (Pilot & Harness/Non-Ceiling Check):** `<= 10` runs (4 cheap+clear+L2 runs across distinct task archetypes + 1 OpenAI probe + 1 strong check; inspect every transcript, eval log, and diff before scaling).
  - **Stage 1 (Full Crossed Factorial, Seed 1):** `8 tasks × 2 specs (terse, clear) × 3 loops (L0, L1, L2) × 4 models = 192` runs (reusing any valid Stage 0 runs that match exact Stage 1 cells cleanly without altering tasks!).
  - **Stage 2 (Matched End-to-End Escalation — Regimes 1 & 2, plus Seed 2 clear+L2 baseline):**
    - Seed 2 `clear + L2` for 4 models × 8 tasks = `32` runs (doubles matched `cheap` vs `strong` `clear+L2` baseline to `N = 32`!).
    - Triggered Pass-2 runs (matched `cheap-with-retry` + `cheap-to-strong`) for both `L2` cheap-first (`N=32`) and `L0` cheap-first (`N=16`): `~30–60` runs depending on local-gate failure rate.
  - **Stage 3 (Adaptive Seed 2 Replication per Stopping Rule):** Up to `~96–128` additional matched runs targeting any primary comparison whose 95% CI has not yet met the stopping rule, stopping strictly at `<= 400` total model calls.

## Stage 0 Pilot Audit Record (Locked Before Stage 1)

- **Pilot runs spent (counted toward 400-run hard cap):** 3 completed runs (`R7_auth_retry` × `gemini-4-hydrogen-low`, `R7_auth_retry` × `claude-haiku-5-5`, `R2_ui_narrow_2x` × `gpt-6-luna`) + 1 quota rejection (`R8_router_auth` × `claude-haiku-5-5`, 0 tokens).
- **Pre-launch defects caught & fixed before locking suite:**
  1. `R7_auth_view_test.dart` line 235 asserted `find.byType(CircularProgressIndicator)` on `GuestSignInButton` while pending, even though parent `GuestSignInButton` had no spinner and disabled the button instead. Both `hydrogen-low` and `haiku` passed 19/19 widget tests once updated to accept either a spinner OR a disabled button while pending (validated: parent fails 4 F2P, true ref passes 19/19).
  2. `R7_auth_retry` prompts (`terse` and `clear`) updated symmetrically to state explicitly that unexpected sign-in failures (including rejected guest sign-ins) must be reported to `ErrorReporter` while App Check rejections are reported separately and user errors (`wrong-password`) remain unreported.
- **Provider availability at Stage 1 start (2026-12-03 08:30 Europe/Oslo):**
  - **Google (`agy`):** `gemini-4-hydrogen-low` (cheap), `gemini-4-neon-medium` (strong) — LIVE.
  - **OpenAI (`codex`):** `gpt-6-luna` (cheap), `gpt-6.2-astra` (strong) — LIVE.
  - **Anthropic (`claude`):** `claude-haiku-5-5` (cheap), `claude-opus-5-5` (strong) — 5-hour quota exhausted (resets 10:00 Europe/Oslo; will join as matched 3rd provider after reset).
  - **OpenCode Go (`opencode-go`):** Monthly quota exhausted — unavailable, reported and excluded without silent substitution.
- **Suite locked:** Zero edits to `tasks_manifest.json`, `hidden_eval/*`, or `tasks_prompts.json` permitted from Stage 1 onward.
