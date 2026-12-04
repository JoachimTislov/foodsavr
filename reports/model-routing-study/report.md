# FoodSavr Model Routing & Feedback-Loop Study

**Date:** 2026-12-03
**Repo:** FoodSavr (Flutter/Dart + Firebase Firestore Rules)
**Study Directory:** `/home/joachim/projects/foodsavr/default/reports/model-routing-study/`
**Total Model Invocations:** **148 CLI calls** (6 pilot + 7 discarded Codex sandbox-fix debug runs + 85 Phase 1 + 50 Phase 2; well under the ~300-run cap). Zero commits, zero pushes, clean worktree verified after every run.

---

## Archive review notes

The archived prompts, graders, and results describe the runs as executed. The rebuild probe reused a constant subtree, so it did not reliably force dashboard rebuilds. The T7 fixture did not fully establish pre-commit timing and queued-write behavior. The cold recovery prompt also varied requirements, which limits attribution to preloaded context alone.

Before a fresh study, recalibrate regenerated fixtures against both revisions, distinguish evaluator errors and skipped cases from behavioral failures, and credit verification from observed tool calls. Preserve complete patches and scope resume keys to the full run identity. Run model-generated code and tests in an isolated evaluator. A Git worktree separates files but does not isolate processes.

## 1. Executive Summary & Concrete Recommendations

### Headline Findings
1. **Spec precision and test execution beat model size.** On the 3 hardest discriminating tasks (`T2_ui_a11y`, `T5_flow_recovery`, `T7_data_tx`), cheap `gemini-4-hydrogen-low` with **precise acceptance criteria** scored **92.8** (66.7% pass, 199.7s), crushing strong `gemini-4-neon-medium` with **terse issues** at **71.1** (33.3% pass, 413.6s).
2. **Analyze-clean does NOT replace tests.** Under `L1_analyze_only` (`N=9`), **9/9 (100%)** runs passed `dart analyze` with zero errors/warnings—yet **4/9 (44.4%) still failed hidden functional tests** and **7/9 (77.8%) left their own newly-written tests failing at runtime** (`Validation Smoothness = 33.9` vs `94.4` in `L2_analyze_test`). This directly refutes the prior benchmark's unsupported claim that analyze-clean rates remove the need for verification.
3. **Cheap workhorses handle 75% of real FoodSavr tasks at ~1/14th the Anthropic cost.** In Phase 1 matched 8-task Seed 1 (`N=8`/model), `claude-haiku-5-5` (**$0.043/task**, 75% pass, 95.9 score, 90.0 validation smoothness) and `gemini-4-hydrogen-low` (75% pass, 96.8 score, 86.2 val, 144.0s, 559K input tokens) matched or beat mid-tier `claude-sonnet-5-5` ($0.348/task, 75% pass, 87.0 score due to 1 timeout) and trailed `claude-opus-5-5` ($0.567/task, 87.5% pass, 97.3 score) by one net pass each.
4. **Preloading target file signatures cuts cold-search waste.** Across matched 3-way triples (`N=5`), adding lightweight pre-extracted base signatures (`preloaded`) improved pass rate (**60% → 80%**), outcome score (**89.2 → 95.7**), wall time (**230.1s → 196.5s**, -15%), input tokens (**1.26M → 0.90M**, -29%), and `claude-haiku-5-5` cost (**$0.0507 → $0.0408**, -20%).
5. **Live escalation (`cheap draft -> local verifier -> strong fix`) consistently shrinks strong-model token burn (-26% to -48%).** Escalating real failing `L0` drafts to `claude-opus-5-5` or `gemini-4-neon-medium` turned 4/4 failing drafts into 100.0 passes while cutting strong-model input tokens by **-25.5% to -47.6%** and output tokens by **-14.8% to -36.6%** (saving 17.6% Opus USD cost and 33% total wall time on `T5_flow_recovery`).
6. **Raw `outcome_per_line` is NOT informative across tasks or partial patches.** Its correlation with actual `outcome_score` is weak (`r = +0.211`), while its correlation with `1 / changed_loc` is overwhelming (`r = +0.926`, and `r = +0.791` with `1 / ref_loc`). Failing partial patches repeatedly beat clean passes on the same task. Use **`outcome_score` + `loc_ratio (changed_loc / ref_loc)` + `bloat_adjusted_score`** instead.

### Recommended Routing Matrix (Per Area)

| Area | Primary (Default) Model | Escalation Model | Why (from Phase 1 + Phase 2 evidence) |
|---|---|---|---|
| **1. UI / UX** (layout + guideline audits) | `gemini-4-hydrogen-low` or `claude-haiku-5-5` (simple UI) | `claude-sonnet-5-5` or `gemini-4-neon-medium` (guideline/a11y sweeps) | Simple UI (`T1`) passes on cheap models (`100%` hydrogen-low, `100%` astra/sol). Broad accessibility/guideline audits (`T2`) were only passed 12/12 by `sonnet` (2/2) & `neon-medium` (2/2), which wrote and ran real Flutter guideline tests (`SettingsView` null-user bug) where `haiku`, `opus`, `hydrogen-low`, and `luna` all stopped at 8/12. |
| **2. Performance** (coalescing, rebuild isolation) | `gemini-4-hydrogen-low` or `claude-haiku-5-5` (**$0.021/task**) | `claude-opus-5-5` (rarely needed; 100% cheap pass rate) | Both cheap models scored **100.0 (4/4)** with **93.8–100.0** validation smoothness and tight diffs (`loc_ratio` 1.12–1.34). `gpt-6.2-astra` was fastest (65.2s, 100%) on the 2 perf tasks before Codex hit quota. Avoid `gpt-6-luna` (35.0 on `T4`). |
| **3. Complex Flows / Reactivity** (multi-file state & rollback) | `claude-haiku-5-5` (**$0.034/task**, 100% pass, N=3) or `gemini-4-hydrogen-low` | `claude-opus-5-5` (100% pass, N=2) | `haiku` passed 100% of `T5` (2/2) and `T6` (1/1, 16/16 F2P) with `val=91.7` and tight diffs (`loc_ratio=0.95`). On `T6` (16-case rollback state machine), `hydrogen-low`, `sonnet`, and `neon-medium` all missed 1 subtle edge case (15/16, 95.9) while `haiku` and `opus` passed 16/16. |
| **4. Infra & Data Layers** (repositories, transactions, Firestore rules) | `gemini-4-hydrogen-low` (100% pass, N=4, `val=100`, 135s) | `claude-opus-5-5` (100% pass, N=3, `val=100`, 91s) | `hydrogen-low` achieved **4/4 passes (100.0, val=100, loc_ratio=0.63)** across `T7` (tx fallback) and `T8` (Firestore emulator rules). Avoid `claude-sonnet-5-5` here: it hit the 480s timeout twice (`T7` s1, `T8` s2). |
| **5. Validation & Reviewability** (issue → tests + clean diff) | `claude-haiku-5-5` (`val=91.8`, `14/14` green bug-catching tests) or `gemini-4-hydrogen-low` (`val=89.1`, `1.00` scope precision, `13/16` pass on ref) | `claude-opus-5-5` (`val=93.5`, `13/13` green, `10/13` pass on ref) | Strongest reviewability requires **precise AC + `L2_analyze_test`**. `claude-sonnet-5-5` (`loc_ratio=1.41`, `pass_ref=4/14`) and `gemini-4-neon-medium` (`loc_ratio=1.39`, `pass_ref=8/16`) wrote more over-coupled tests and ~40% larger diffs. |

### Recommended Iteration Loop
1. **Triage / Spec Step (highest ROI):** Convert terse issues into **precise, testable acceptance criteria** naming observable behaviors, error keys/strings, and edge cases (+26.5 outcome points, +44.5 pp pass rate vs terse issues).
2. **Pre-retrieval Step:** Pre-inject the relevant file paths and base-commit symbol/method signatures (e.g., via `repowise` / AST index, ~100 lines). Cuts input tokens ~29%, wall time ~15%, and boosts cheap-model reliability (`haiku` `T7`: 67.5 cold → 88.6 file hints → 100.0 preloaded).
3. **Execution Loop (`L2_analyze_test` mandatory):** Run a **cheap workhorse** (`gemini-4-hydrogen-low` or `claude-haiku-5-5`) with **both `dart analyze` and targeted `flutter test --no-pub` / Firestore emulator tests enabled**. Never stop at `L0_no_check` or `L1_analyze_only`—both leave 67–78% of self-tests broken at runtime.
4. **Rules Policy:** Keep `CLAUDE.md` / repo rules enabled for Claude models (helped `haiku` pass `T7` and lowered Claude mean cost from `$0.385 → $0.343`), but keep rules concise for Gemini (`with-rules` added +27% input tokens on `hydrogen-low` with no score gain).
5. **Escalation Gate:** If the cheap model's local verification fails (or for broad UI guideline audits like `T2`), pass the **existing draft patch + exact `dart analyze` / `flutter test` failure output** to `claude-opus-5-5` (flows/data) or `gemini-4-neon-medium` / `claude-sonnet-5-5` (UI guidelines).

---

## 2. Study Design & Fixes Over Prior Benchmark

Full design rationale was written before spending runs in [`design.md`](design.md).

### Weaknesses Fixed From `reports/native-model-benchmark/`
- **Multi-seed replication:** 2 seeds per cell in Phase 1 (and 2 seeds on `hydrogen-low` in Phase 2A/2B) instead of `N=1`.
- **Equal tool access across providers:** Fixed all 3 Codex sandbox blockers (`--add-dir ~/flutter-3.47.6/bin/cache`, `--add-dir ~/.dart-tool` + telemetry suppression, and `-c sandbox_workspace_write.network_access=true` for `flutter_tester`/emulator loopback sockets). Audited transcripts verified `0` sandbox blocks on Claude/Gemini and `1` non-fatal hit across 10 Codex runs (10/10 Codex runs ran `dart analyze` and `flutter test`).
- **Real, larger multi-file tasks across all 4 technical areas + Area 5:** Mined from `origin/develop` (`f85fa95d`), spanning 17–181 ref LOC and 1–12 files, including a real local Firestore emulator security-rules task (`T8_infra_rules`). Replaced brittle symbol-coupled assertions with behavioral tests (`T4` rebuild-count widget test, `T7` staged-write no-fallback test).
- **Explicit verification control:** Enforced `L0_no_check`, `L1_analyze_only`, and `L2_analyze_test` via deterministic `PATH` shims + prompt constraints, separating model ability from verification-loop effect.
- **Claude `resolved_model` transparency:** Parsed `modelUsage` into `primary_model` vs `aux_models`. Confirmed `claude-sonnet-5-5` (12/12 completed) and `claude-opus-5-5` (13/13) always invoke a tiny auxiliary `claude-haiku-5-5` classifier call (~$0.0002), while primary work runs 100% on the requested model.
- **Rules vs No-Rules isolation:** Phase 1 stripped `AGENTS.md`, `CLAUDE.md`, `GEMINI.md`, `.claude/`, `.gemini/`, `.codex/`, `docs/coding-standards.md`, `specs/` (`no-rules`); Phase 2C restored them cleanly (`with-rules`).
- **Objective Area 5 metric (Validation Smoothness 0–100):** Evaluates model-written tests by running them (a) on the model's patch (+25), (b) overlaid on the unpatched parent commit to verify they fail and actually catch the bug (+35), and (c) overlaid on the hidden ground-truth reference commit to verify oracle alignment rather than implementation coupling (+25), plus scope precision (+5), diff proportionality (+5), and check execution (+5).

### Task Suite (8 Validated Real Commits)
| Task | Area | Commit | Files | Ref LOC | Hidden Tests (F2P / P2P) |
|---|---|---|---:|---:|---|
| `T1_ui_expanded` | UI/UX | `53e20c08` | 1 | 90 | 2 / 3 (`flutter test`) |
| `T2_ui_a11y` | UI/UX | `b365ba90` | 12 | 49 | 12 / 4 (`flutter test` guidelines) |
| `T3_perf_coalesce` | Performance | `d21cc2d4` | 2 | 29 | 2 / 15 (`flutter test`) |
| `T4_perf_rebuild` | Performance | `38fb1ac2` | 2 | 17 | 1 / 0 (custom behavioral rebuild test) |
| `T5_flow_recovery` | Complex Flows | `9ec70706` | 5 | 181 | 4 / 7 (`flutter test`) |
| `T6_flow_rollback` | Complex Flows | `82f60611` | 6 | 139 | 16 / 0 (`flutter test`) |
| `T7_data_tx` | Infra / Data | `45ff0b7b` | 2 | 95 | 2 / 14 (augmented staged-write test) |
| `T8_infra_rules` | Infra / Data | `6962a19b^` + schema | 1 | 27 | 7 / 29 (local Firestore emulator + Jest) |

### Unavailable Models & Quota Events (Recorded, Never Silently Substituted)
- **`opencode-go/*` (`qwen4-max`, `glm-5.3`, `deepseek-v4-pro`)**: Already at monthly quota limit before study start; 0 calls attempted.
- **`mistral` API / `gemini-4-carbon-*`**: Excluded (pay-per-token API / budget focus on primary cheap/mid/strong tiers).
- **OpenAI (`codex`) quota stop**: Hit ChatGPT usage limit on `2026-12-02T22:46Z` during `T2_ui_a11y` seed 1 (`gpt-6.2-sol`); `gpt-6.2-astra` skipped and OpenAI halted for the remainder of the study.
- **Anthropic (`claude`) quota stop**: Hit 5-hour limit on `2026-12-03T01:39Z` during `T5_flow_recovery` seed 2 (`claude-opus-5-5`, resets `03:20 Europe/Oslo`). Halted for the rest of Phase 1; resumed conservatively after reset for Phase 2C/2D/2E.
- **Google (`agy`) quota stop**: Hit individual rolling quota on `2026-12-03T04:01Z` during `T2_ui_a11y` `with-rules` seed 1 (`gemini-4-hydrogen-low`, resets in 51m9s). Halted immediately; resumed conservatively after reset (`05:52+`) for Phase 2D/2E.

---

## 3. Phase 1 Results: Model Discovery (`L2_analyze_test`, `precise`, `no-rules`)

### 3.1 Matched 8-Task Comparison (Seed 1, 5 Active Models, `N=8` each)
*Only Anthropic CLI emits native `cost_usd`; Google and OpenAI CLI outputs report tokens only (we do not fabricate USD pricing).*

| Model | N | Pass % | Outcome (0–100) | Val Smooth (0–100) | Avg LOC | LOC Ratio | Raw O/L | Bloat-Adj | Wall Time | Input Tok | Output Tok | Native Cost |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| `gemini-4-neon-medium` | 8 | **87.5%** | **99.5** | 86.9 | 112 | 1.45 | 1.80 | 71.4 | 252.4s | 1,041,969 | 17,826 | — |
| `claude-opus-5-5` | 8 | **87.5%** | 97.3 | **93.1** | 83 | 1.07 | 2.10 | 89.3 | 149.6s | 594,240 | 9,326 | $0.567 |
| `gemini-4-hydrogen-low` | 8 | 75.0% | 96.8 | 86.2 | **62** | **0.88** | **2.54** | **93.2** | **144.0s** | 559,017 | 10,064 | — |
| `claude-haiku-5-5` | 8 | 75.0% | 95.9 | 90.0 | 72 | 1.06 | 2.05 | 82.3 | 189.6s | 1,212,878 | 24,118 | **$0.043** |
| `claude-sonnet-5-5` | 8 | 75.0% | 87.0* | 73.1 | 96 | 1.31 | 1.84 | 68.8 | 206.0s | **466,454** | **8,433** | $0.348 |

*\*`claude-sonnet-5-5` timed out at 480s on `T7_data_tx` s1 (and `T8_infra_rules` s2), pulling its mean score down; on non-timeout runs it averaged 99.4.*

### 3.2 All Phase 1 Valid Runs (`N=83`) & Matched 3-Task Codex Subset (`T1, T3, T4` Seed 1, `N=3` each)
| Model | All-P1 N | All-P1 Pass% | All-P1 Score | All-P1 Val | All-P1 Time | Native Cost | `T1,T3,T4` s1 Pass% (N=3) | `T1,T3,T4` s1 Score | `T1,T3,T4` s1 Time |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| `gemini-4-neon-medium` | 16 | **87.5%** | **99.5** | 86.9 | 250.6s | — | 100% | 100.0 | 203.1s |
| `claude-opus-5-5` | 13 | 84.6% | 96.7 | **93.5** | 132.3s | $0.539 | 100% | 100.0 | 100.7s |
| `claude-sonnet-5-5` | 14 | 78.6% | 85.4 | 70.0 | 201.3s | $0.362 | 100% | 100.0 | 99.8s |
| `gemini-4-hydrogen-low` | 16 | 75.0% | 96.8 | 89.1 | 138.3s | — | 100% | 100.0 | 84.2s |
| `claude-haiku-5-5` | 14 | 71.4% | 95.6 | 91.8 | 167.7s | **$0.039** | 100% | 100.0 | 156.4s |
| `gpt-6.2-astra` *(quota)* | 3 | 100.0% | 100.0 | 90.0 | **72.9s** | — | **100%** | **100.0** | **72.9s** |
| `gpt-6.2-sol` *(quota)* | 3 | 100.0% | 100.0 | 81.7 | 85.5s | — | **100%** | **100.0** | 85.5s |
| `gpt-6-luna` *(quota)* | 4 | 25.0% | 76.7 | 71.2 | 100.3s | — | 33.3% | 76.1 | 96.2s |

### 3.3 Area 5 Breakdown: Validation Smoothness (`N=83` Phase 1 valid runs)
| Model | N | Val Smooth | Wrote Tests | Pass on Patch | Fail on Parent (Catches Bug) | Pass on Ground-Truth Ref (Un-coupled) | Scope Precision | Avg Test LOC |
|---|---:|---:|---:|---:|---:|---:|---:|---:|
| `claude-opus-5-5` | 13 | **93.5** | 13/13 | 13/13 | 13/13 | 10/13 (77%) | 0.92 | 102 |
| `claude-haiku-5-5` | 14 | 91.8 | 14/14 | 14/14 | 14/14 | 10/14 (71%) | 0.93 | 134 |
| `gpt-6.2-astra` | 3 | 90.0 | 3/3 | 3/3 | 3/3 | 2/3 (67%) | 0.78 | 31 |
| `gemini-4-hydrogen-low` | 16 | 89.1 | 16/16 | 15/16 | 14/16 | **13/16 (81%)** | **1.00** | 94 |
| `gemini-4-neon-medium` | 16 | 86.9 | 16/16 | 16/16 | 16/16 | 8/16 (50%) | 0.93 | 172 |
| `gpt-6.2-sol` | 3 | 81.7 | 3/3 | 3/3 | 3/3 | 1/3 (33%) | 0.78 | 52 |
| `gpt-6-luna` | 4 | 71.2 | 4/4 | 3/4 | 3/4 | 2/4 (50%) | 0.88 | 24 |
| `claude-sonnet-5-5` | 14 | 70.0 | 12/14 | 12/14 | 12/14 | 4/14 (29%) | 0.81 | 100 |

**Key Area 5 Insight:** `claude-sonnet-5-5` and `gemini-4-neon-medium` were the ONLY models to pass `T2_ui_a11y` 12/12 (4/4 runs across both seeds) because they wrote real screen-guideline widget tests that caught the unmentioned empty-username label defect in `SettingsView`! However, they also had lower `pass_on_ref` rates (29% and 50%) because their extra refactors/helper symbols coupled their tests to their own patch structure (`loc_ratio` 1.39–1.41). `gemini-4-hydrogen-low` (`scope=1.00`, `pass_ref=81%`) and `claude-opus-5-5` (`val=93.5`, `pass_ref=77%`) wrote the most reviewable, oracle-aligned tests.

---

## 4. Critique of `outcome_per_line` (Owner's Proposed Metric)

Across all completed Phase 1 runs with `changed_loc > 0` (`N=81`):
- **Pearson `r(outcome_per_line, outcome_score)` = `+0.211`** (weak—barely tracks correctness)
- **Pearson `r(outcome_per_line, 1 / changed_loc)` = `+0.926`** (overwhelmingly dominated by diff shortness)
- **Pearson `r(outcome_per_line, 1 / ref_loc)` = `+0.791`** (heavily confounded by task size: a 17-LOC task like `T4` yields `O/L ≈ 5.9` while a necessary 181-LOC fix like `T5` yields `O/L ≈ 0.6`, an artificial 10× gap!)
- **Pearson `r(bloat_adjusted_score, outcome_score)` = `+0.517`** (far better aligned with quality while still penalizing bloat)

**Direct Counterexamples From Our Data (Failing Patch Beating Passing Patch on the SAME Task):**
- **`T1_ui_expanded`:** Failing `claude-haiku-5-5` (`S=93.3`, 26 LOC) got **`O/L = 3.59`** vs passing `claude-sonnet-5-5` (`S=100.0`, 279 LOC, `O/L = 0.36`) — a **10× win for a broken patch**.
- **`T2_ui_a11y`:** Failing `claude-opus-5-5` (`S=78.3`, 8/12 F2P, 51 LOC) got **`O/L = 1.54`** vs passing `claude-sonnet-5-5` (`S=100.0`, 12/12 F2P, 124 LOC, `O/L = 0.81`).
- **`T6_flow_rollback`:** Failing `gemini-4-hydrogen-low` (`S=95.9`, 15/16 F2P, 128 LOC) got **`O/L = 0.75`** vs passing `claude-haiku-5-5` (`S=100.0`, 16/16 F2P, 173 LOC, `O/L = 0.58`).

**Verdict:** Raw `outcome_per_line` is **NOT informative** as a ranking metric—it rewards incomplete fixes and tiny tasks while penalizing necessary multi-file work. **Always report raw `outcome_score` and `changed_loc` separately**, paired with **`loc_ratio = changed_loc / ref_loc`** and **`bloat_adjusted_score = outcome_score / max(loc_ratio, 1.0)`**, which penalizes unnecessary bloat (`loc_ratio > 1`) without rewarding code golf or partial fixes.

---

## 5. Phase 2 Results: Feedback Loops, Spec Precision, Rules, Context & Escalation

Executed on the 3 most discriminating multi-file tasks across areas: `T2_ui_a11y` (UI), `T5_flow_recovery` (Flows), and `T7_data_tx` (Data/Transactions).

### 5.1 Experiment 2A: Feedback Loops (`L0_no_check` vs `L1_analyze_only` vs `L2_analyze_test`)
*Matched `N=9` per loop (`hydrogen-low` s1+s2, `neon-medium` s1 across `T2, T5, T7`; `precise`, `no-rules`).*

| Loop Mode | N | Pass % | Outcome | Val Smooth | Self-Tests Pass | `lib+test` Analyze Clean | Clean Yet Failed Hidden | Clean Yet Broken Self-Tests | Wall Time | Input Tok | Output Tok |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| `L0_no_check` | 9 | 55.6% | 87.5 | 32.8 | 3/9 (33%) | 6/9 (67%) | 4/6 | 4/6 | **142.1s** | **771K** | 17.4K |
| `L1_analyze_only` | 9 | 55.6% | 89.2 | 33.9 | 2/9 (22%) | **9/9 (100%)** | **4/9 (44%)** | **7/9 (78%)** | 177.7s | 773K | 16.0K |
| `L2_analyze_test` | 9 | **77.8%** | **95.2** | **94.4** | **9/9 (100%)** | **9/9 (100%)** | 2/9 (22%) | **0/9 (0%)** | 236.3s | 1,221K | 17.6K |

**Takeaway:** `L1_analyze_only` eliminates static warnings (6/9 → 9/9) at +35s wall time, **but produces ZERO improvement in pass rate (55.6%) and leaves 7/9 newly-written test suites failing at runtime!** Only `L2_analyze_test` unlocks both behavioral fixes (`neon-medium` on `T2`: 8/12 in `L0`/`L1` → **12/12 in `L2`**) and trustworthy tests (`val`: 33.9 → **94.4**).

### 5.2 Experiment 2B: Spec Precision (`terse` vs `precise` AC)
*Matched `N=9` per condition (`L2_analyze_test`, `no-rules`, same 9 task×model×seed cells).*

| Condition | N | Pass % | Outcome | Val Smooth | Self-Tests Pass on Ref | Wall Time | Input Tok | Output Tok |
|---|---:|---:|---:|---:|---:|---:|---:|---:|
| `terse` (typical brief GitHub issue) | 9 | 33.3% | 68.7 | 82.8 | 3/9 (33%) | 248.5s | 1,049K | 15.6K |
| `precise` (explicit AC & edge cases) | 9 | **77.8%** | **95.2** | **94.4** | **7/9 (78%)** | **236.3s** | 1,221K | 17.6K |

**Head-to-head — Better Spec vs Stronger Model (`T2, T5, T7` Seed 1, `N=3` each):**
- **Cheap (`gemini-4-hydrogen-low`) + `precise`:** **66.7% pass, 92.8 score, 100.0 val, 199.7s, 1.03M in**
- **Strong (`gemini-4-neon-medium`) + `terse`:** **33.3% pass, 71.1 score, 83.3 val, 413.6s, 1.75M in**
- **Strong (`gemini-4-neon-medium`) + `precise`:** **100.0% pass, 100.0 score, 83.3 val, 342.5s, 1.78M in**

**Takeaway:** On `T5_flow_recovery`, BOTH `hydrogen-low` (2/2 seeds) AND `neon-medium` scored **35.0 (0/4 F2P)** under `terse`—even with green self-tests—because without exact acceptance criteria they invented incompatible UX/recovery paths. Writing precise AC is the single highest-leverage intervention in the study: **faster than terse** (-12s avg) and **+44.5 pp higher pass rate**.

### 5.3 Experiment 2C: Rules vs No-Rules (`with-rules` vs `no-rules`)
*Matched `N=8` pairs across `claude-haiku-5-5` (T2, T5, T7), `claude-opus-5-5` (T2, T7), and `gemini-4-hydrogen-low` (T2 s2, T5 s1, T7 s1) under `L2_analyze_test` + `precise`.*

| Condition | N | Pass % | Outcome | Val Smooth | Avg LOC | Wall Time | Input Tok | Claude Native Cost (N=5) |
|---|---:|---:|---:|---:|---:|---:|---:|---:|
| `no-rules` | 8 | 50.0% | 90.4 | 100.0 | 74.5 | 221.5s | 1,380K | $0.3847 |
| `with-rules` | 8 | **62.5%** | **91.9** | 96.9 | 75.8 | **206.3s** | **1,334K** | **$0.3426 (-11%)** |

**Provider Split:**
- **Claude (`N=5`):** `with-rules` helped `claude-haiku-5-5` turn `T7_data_tx` from **88.6 → 100.0** (cutting time 323.5s → 245.5s and cost $0.0612 → $0.0443) and cut `claude-opus-5-5` `T7` cost **$0.813 → $0.630 (-23%)**.
- **Gemini (`N=3`):** `with-rules` produced identical outcomes on `T2, T5, T7` while **increasing** `hydrogen-low` input tokens by **+27%** (938K → 1,188K) and wall time on `T7` (115.9s → 180.6s).
- Neither provider fixed the `T2` `SettingsView` blind spot via rules alone.

### 5.4 Experiment 2D: Context / Retrieval (`cold` vs `precise` file hints vs `preloaded` signatures)
*Matched 3-way triples (`N=5`: `hydrogen-low` on `T2, T5, T7` + `haiku` on `T5, T7`; all `L2_analyze_test`, `no-rules`).*

| Context Mode | N | Pass % | Outcome | Val Smooth | Wall Time | Input Tok | Output Tok | Haiku Cost (N=2) |
|---|---:|---:|---:|---:|---:|---:|---:|---:|
| `cold` (AC only, no file paths) | 5 | 60.0% | 89.2 | 95.0 | 230.1s | 1,258K | 24.4K | $0.0507 |
| `precise` (AC + target file paths) | 5 | 60.0% | 93.4 | **100.0** | 220.2s | 1,317K | 22.8K | $0.0491 |
| `preloaded` (AC + file paths + base signatures) | 5 | **80.0%** | **95.7** | **100.0** | **196.5s** | **899K (-29%)** | **19.5K** | **$0.0408 (-20%)** |

**Takeaway:** `preloaded` (a lightweight ~100-line AST/symbol header extracted from the parent commit) was the best condition on every metric: fastest (**196.5s**), fewest tokens (**899K**, -29% vs `cold`, -32% vs `precise`), lowest Haiku cost (**$0.0408**), and lifted `claude-haiku-5-5` on `T7_data_tx` from **67.5 (`cold`) → 88.6 (`precise`) → 100.0 (`preloaded`)**.

### 5.5 Experiment 2E: Live Model Escalation (`cheap L0 draft -> local verifier -> strong model`)
*Took 4 real failing cheap `gemini-4-hydrogen-low` `L0_no_check` patches, ran a strictly non-hidden local verifier (`dart analyze lib test` + model's own `flutter test --no-pub`, taking 14.7–21.4s), and passed the working tree + failure output to the strong model under `L2_analyze_test`.*

| Task → Escalation Model | Cheap Draft (`L0`) | Verifier | Escalated Score & Time | Total Wall Time vs Solo Strong | Strong Input Tok vs Solo | Strong Output Tok vs Solo | Strong Native Cost vs Solo |
|---|---|---|---|---|---|---|---|
| `T5_flow_recovery` → `claude-opus-5-5` | 67.5 (64.7s) | 14.7s (54 err) | **100.0** (107.0s) | **186.3s vs 279.5s (-33%)** | **646K vs 1,232K (-47.6%)** | **9.5K vs 15.0K (-36.6%)** | **$0.765 vs $0.929 (-17.6%)** |
| `T7_data_tx` → `claude-opus-5-5` | 95.0 (37.7s) | 19.8s (42 err) | **100.0** (153.7s) | 211.2s vs 190.8s (+11%) | **669K vs 932K (-28.2%)** | **12.2K vs 14.5K (-16.3%)** | **$0.783 vs $0.813 (-3.8%)** |
| `T2_ui_a11y` → `gemini-4-neon-medium` | 78.3 (64.3s) | 21.4s (err+fail) | **100.0** (338.2s) | 423.9s vs 368.4s (+15%) | **1,669K vs 2,485K (-32.8%)** | **19.1K vs 22.4K (-14.8%)** | — |
| `T5_flow_recovery` → `gemini-4-neon-medium` | 67.5 (64.7s) | 14.7s (54 err) | **100.0** (307.0s) | 386.4s vs 358.3s (+8%) | **1,532K vs 2,055K (-25.5%)** | **17.3K vs 27.2K (-36.5%)** | — |

**Takeaway:** Across **4/4 live escalations**, starting from a cheap draft + local verifier output reached **100.0 (PASS)** while cutting strong-model input tokens by **26–48%** and diff bloat on `T5` (`neon-medium`: 248 LOC solo → **124 LOC escalated**). Under the illustrative workload assumption that cheap `L2` already passes ~75% of tasks outright (zero escalation needed) and only ~25% escalate, a **cheap-first + verify + escalate** pipeline would cut Anthropic USD spend by **about 60%** vs always-Opus (`~$0.043` on 75% of tasks + `~$0.78` on 25% ≈ **$0.23/task** vs **$0.57/task** always-Opus). This is a cost projection from the stated mix. The four escalations do not establish a portfolio-level pass rate.

---

## 6. What Is NOT Supported by the Data

1. **Codex (`gpt-6.2-astra`, `gpt-6.2-sol`, `gpt-6-luna`) on complex flows, data, or Firestore rules:** OpenAI hit its usage limit on `T2_ui_a11y` seed 1. `gpt-6.2-astra` looked very strong and fast on `T1, T3, T4` (3/3 pass, 72.9s, `val=90.0`), but we have **zero data** for Codex on `T5–T8` or Phase 2 and cannot recommend it for complex flows or data layers without further runs.
2. **Open-weight / `opencode-go` models (`qwen4-max`, `glm-5.3`, `deepseek-v4-pro`):** Unavailable due to pre-existing monthly quota exhaustion.
3. **Cross-provider USD cost comparisons:** Only Anthropic's `claude` CLI emits native `cost_usd`. Comparing Google or OpenAI in dollars would require unverified external price assumptions; we therefore compare across providers via **normalized token counts and wall time** only.
4. **Fine-grained rankings (<5–10 pts apart):** With `N=2` seeds in Phase 1 (and `N=1` on Claude `T6`/`T7` due to Anthropic's 5h quota stop) and `N=1–2` seeds in Phase 2, small score differences (e.g., `96.8` vs `95.6`, or `with-rules` 91.9 vs `no-rules` 90.4) are within run-to-run variance. Only large, replicated effects—`L2` vs `L0`/`L1` on self-test validity (+60.5 pts), `precise` vs `terse` (+26.5 pts / +44.5 pp pass), `preloaded` vs `cold` (-29% input tokens), and live escalation strong-token reduction (-26% to -48%)—are strongly supported.
5. **Why `claude-sonnet-5-5` timed out twice at 480s (`T7` s1, `T8` s2):** Both runs hung inside test/emulator execution loops; whether a longer timeout or prompt tweak eliminates this was not tested.

---

## 7. Reproducibility & Artifacts
All uncommitted scripts and raw data live in `/home/joachim/projects/foodsavr/default/reports/model-routing-study/`:
- `design.md` — pre-run study design
- `tasks_manifest.json`, `tasks_prompts.json`, `hidden_eval/` — validated tasks, 3 prompt modes, custom behavioral hidden tests
- `run_study.py`, `run_phase2_extra.py`, `analyze_phase1.py`, `analyze_all.py` — execution and analysis scripts
- `pilot_results.jsonl` (6 rows), `phase1_results.jsonl` (86 rows), `phase2_results.jsonl` (35 rows), `phase2c_rules_extra.jsonl` (1 row), `phase2d_context.jsonl` (10 rows), `phase2e_escalation.jsonl` (2 rows), `phase2e_escalation_google.jsonl` (2 rows)
