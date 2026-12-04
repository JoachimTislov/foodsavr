# Model Routing & Feedback-Loop Study Design

> The runner and manifests preserve the original checkout and SDK paths. Adapt those paths before rerunning elsewhere.

*Written before spending any model runs. Output directory: `/home/joachim/projects/foodsavr/default/reports/model-routing-study/`.*

## 1. Research Questions

1. **Per-Area Model Routing (Phase 1):** Across existing models on the owner's subscriptions (cheap, mid, and strong tiers across Anthropic, OpenAI, and Google), which model delivers the best **cost/token/latency-to-outcome** tradeoff for each software area in FoodSavr?
   - **Area 1 — UI/UX:** responsive layouts under enlarged text (`ParentDataWidget` / overflow invariants) and multi-screen accessibility semantics/contrast.
   - **Area 2 — Performance:** in-flight Firestore query coalescing and preventing widget rebuild controller re-instantiation.
   - **Area 3 — Complex Flows / Reactivity:** multi-file partial failure recovery and offline-first optimistic removal with async server-rejection rollback.
   - **Area 4 — Infra & Data Layers:** Firestore membership transaction staged-write fallback semantics and real Firestore Security Rules (`firestore.rules` + local Firestore emulator).
   - **Area 5 — Issue-to-Validation Smoothness (Most Important):** how well each model turns a GitHub-style issue into **reviewable, bug-catching, oracle-aligned tests and clean diffs** — measured objectively by running the model's own tests against both the unpatched parent and the ground-truth fix.
2. **Feedback Loops, Spec Precision, Rules, Context & Escalation (Phase 2):** Using the best candidates discovered in Phase 1 on the most discriminating tasks:
   - **2A. Verification Loop Ablation (`L0_no_check` vs `L1_analyze_only` vs `L2_analyze_test`):** Directly tests the unsupported claim from the earlier benchmark that high analyze-clean rates mean verification is unnecessary.
   - **2B. Spec Precision (`Terse GitHub Issue` vs `Precise Acceptance Criteria`):** Directly tests whether better specifying the desired outcome pushes cheap and strong models toward near-perfect code.
   - **2C. Repo Rules (`With-Rules` vs `No-Rules`):** Directly compares stripped snapshots vs snapshots keeping `AGENTS.md`, `CLAUDE.md`, `GEMINI.md`, `coding-standards.md`, `.agents/skills/flutter-standards/`, and `specs/` intact.
   - **2D. Context / Retrieval (`Cold/No-File-Hints` vs `Targeted File Hints` vs `Pre-loaded Signatures/Context`):** Measures token cost and wall time tradeoffs of upfront retrieval vs agentic exploration.
   - **2E. Live Model Escalation (`Cheap -> Verify -> Escalate to Strong on Failure`):** Measures actual end-to-end tokens, cost, wall time, and final outcome score of a two-stage routing loop vs always-cheap and always-strong.

## 2. Fixes Over Prior Benchmark (`native-model-benchmark`)

| Prior Weakness | Fix in This Study |
|---|---|
| Single seed (`k = 1`) per cell | `k = 2` independent replicates per `(task, model)` in Phase 1 (`n = 16` per model) and `k = 2` across paired Phase 2 ablations (`n = 18` per main effect) |
| Codex sandbox blocked `flutter`/`dart` wrappers | Equalized tool access explicitly: Codex runs with `--add-dir /home/joachim/flutter-3.47.6/bin/cache` (plus temp/emulator dirs), verified in Pilot before scaling; `L0`/`L1`/`L2` enforced uniformly via `PATH` shims + transcript auditing |
| Underspecified `T04` & over-strict `T02` | Every task's hidden F2P/P2P test assertions audited upfront; zero unstated private requirements |
| Claude `resolved_model` included auxiliary Haiku | Full per-model `modelUsage` breakdown logged (primary model tokens/cost vs auxiliary classifier share) |
| All tasks were small (1–4 files) | Includes multi-file tasks up to 12 files / 181 LOC (`T2_ui_a11y`, `T5_flow_recovery`, `T6_flow_rollback`) plus real `firestore.rules` emulator validation (`T8_infra_rules`) |
| Unsupported claim about analyze-clean without checks | Direct `L0_no_check` vs `L1_analyze_only` vs `L2_analyze_test` ablation + exact count of `dart analyze` / `flutter test` commands parsed from every transcript |
| Rules vs No-Rules never tested | Direct paired `With-Rules` vs `No-Rules` experiment (fixing dangling `GEMINI.md` symlink and stripping `coding-standards.md` and `.github/instructions/` in `No-Rules`) |

## 3. Model Lineup & Unavailable Models

### Active Models (8 models across 3 providers — cheap, mid, strong)
- **Anthropic (`claude` CLI):** `claude-haiku-5-5` (cheap), `claude-sonnet-5-5` (mid), `claude-opus-5-5` (strong)
- **OpenAI (`codex` CLI):** `gpt-6-luna` (cheap), `gpt-6.2-sol` (mid), `gpt-6.2-astra` (strong)
- **Google (`agy` CLI):** `gemini-4-hydrogen-low` (cheap), `gemini-4-neon-medium` (strong)

### Unavailable / Excluded Models (Reported Explicitly, Never Substituted)
- **`opencode-go/*` (`qwen4-max`, `glm-5.3`, `deepseek-v4-pro`, etc.):** Monthly usage limit already exhausted before study start (per owner notice); not invoked.
- **`gemini-4-carbon-*` (`agy`):** Available, excluded from Phase 1 matrix to keep multi-seed replication (`k = 2`) within the 300-run budget (Google cheap vs strong already covered by `hydrogen-low` and `neon-medium`).
- **`mistral` API key (`opencode`):** Excluded to avoid pay-per-token API billing outside the owner's flat-rate subscriptions.

## 4. Validated 8-Task Suite

All 8 tasks are validated from FoodSavr's git history (including `origin/develop` `raw-event.schema.json`), isolated in throwaway `.git`-free snapshots with hidden tests kept strictly out of reach:

| Task ID | Area | Base / Commit | Scope (`ref_loc`) | Hidden Tests (`F2P / P2P`) | Focus |
|---|---|---|---:|---:|---|
| `T1_ui_expanded` | UI/UX | `53e20c08` | 1 file (`90`) | `2 / 3` | Expanded dashboard cards/headers at 2x text (`ParentDataWidget` `Expanded`-in-`Wrap` trap) |
| `T2_ui_a11y` | UI/UX | `b365ba90` | 12 files (`49`) | `12 / 4` | Localized tooltips on icon-only buttons across 10 screens + `colorScheme.error` contrast |
| `T3_perf_coalesce` | Performance | `d21cc2d4` | 2 files (`29`) | `2 / 15` | Coalesce concurrent `getProducts` Firestore queries into one in-flight read + stale expiry card |
| `T4_perf_rebuild` | Performance | `38fb1ac2` | 2 files (`17`) | `1 / 0` (behavioral) | Stop recreating factory-registered `OAuthController` on `DashboardView` rebuilds |
| `T5_flow_recovery` | Complex Flows | `9ec70706` | 5 files (`181`) | `4 / 7` | Partial action recovery: cleanup failed duplicate, recreate deleted product, receipt history, delete error reporting |
| `T6_flow_rollback` | Complex Flows | `82f60611` | 6 files (`139`) | `16 / 0` | Offline-first optimistic removal + async `onRejected` callback withdrawing recorded purchase |
| `T7_data_tx` | Infra / Data | `45ff0b7b` | 2 files (`95`) | `2 / 14` | Firestore membership transaction staged-write fallback boundary + resolved-product empty delete sheet |
| `T8_infra_rules` | Infra / Data | `6962a19b^` + schema | 1 rules file (`27`) | `7 / 29` (emulator) | `firestore.rules`: owner `list` on `rawEvents` + `userCommand` payload contract (real Firestore emulator) |

## 5. Metrics & Guards Against Ratio Distortion

1. **Hidden Outcome Score (`0–100`, strictly objective, never self-assessed):**
   - If the run timed out, errored with zero valid edits, or failed to compile hidden tests: `0` (or up to `10` if `lib/` compiles clean with 0 errors and non-empty edits).
   - Otherwise (non-empty edit):
     - **65 pts:** `F2P` pass rate (`65 * f2p_passed / f2p_total`) — doing nothing scores `0`.
     - **20 pts:** `P2P` non-regression (`20 * p2p_passed / p2p_total`, or `20` when `p2p_total == 0` and tests compile).
     - **15 pts:** Static cleanliness (`10` for 0 `dart analyze` / rules syntax errors + `5` for 0 new analyzer warnings/lints).
2. **Validation Smoothness Score (`0–100`, Area 5, strictly objective):**
   - **25 pts:** Model wrote/updated at least one test file that compiles and passes on its own patched code.
   - **35 pts:** **Bug-catching power** — overlaying ONLY the model's test changes onto the unpatched **parent** fails (`self_tests_fail_on_parent`).
   - **25 pts:** **Oracle contract alignment** — overlaying ONLY the model's test changes onto the **ground-truth reference fix** passes (`self_tests_pass_on_ref`).
   - **15 pts:** **Reviewability & verification discipline** — 5 pts scope precision (all modified `lib/` files relevant, no unrelated churn), 5 pts proportional diff size (`0.3 <= changed_loc / ref_loc <= 3.0`), 5 pts executed repo analyzer/test checks in transcript.
3. **Owner's Outcome-per-Line Ratio & Anti-Golf Guards:**
   - Report raw `outcome_score`, raw `changed_loc` (added + deleted lines in code files, separate from `test_loc`), raw `ref_loc`, and `outcome_per_line = outcome_score / max(changed_loc, 1)`.
   - Guard metrics: `loc_ratio = changed_loc / ref_loc` and **bloat-only efficiency** `bloat_adjusted_score = outcome_score / max(changed_loc / ref_loc, 1.0)` (never rewards shrinking below `ref_loc`; only penalizes excessive churn above `ref_loc`). Report critically whether `outcome_per_line` is informative or misleading.
4. **Resource & Speed Metrics:** `wall_time_s`, normalized `total_input_tokens`, `cached_tokens`, `output_tokens`, `reasoning_tokens`, `num_turns`, `cost_usd` (actual CLI-reported USD for Claude, plus clearly marked list-price-estimated USD equivalents where CLIs report `null` on subscriptions).

## 6. Run Budget (Hard Cap: 300 Runs)

| Stage | Matrix | Runs |
|---|---|---:|
| **Stage 0: Pilot** | 2 tasks (`T1_ui_expanded`, `T8_infra_rules`) × 3 CLIs (`haiku`, `luna`, `hydrogen-low`) | **6** |
| **Phase 1: Multi-Area Discovery** | 8 tasks × 8 models × 2 seeds (`L2_analyze_test`, `no-rules`, `precise_issue`) | **128** |
| **Phase 2A: Feedback Loops** | 3 discriminating tasks × 3 selected models × 2 seeds × 2 loops (`L0_no_check`, `L1_analyze_only`) | **36** |
| **Phase 2B: Terse vs Precise AC** | 3 discriminating tasks × 3 selected models × 2 seeds (`terse_issue`, `L2_analyze_test`) | **18** |
| **Phase 2C: Rules vs No-Rules** | 3 discriminating tasks × 3 selected models × 2 seeds (`with-rules`, `L2_analyze_test`) | **18** |
| **Phase 2D: Context / Retrieval** | 3 discriminating tasks × 2 models (best cheap + best strong) × 2 seeds × 2 modes (`cold_no_hints`, `preloaded_context`) | **24** |
| **Phase 2E: Live Escalation** | Failing/partial cheap runs escalated to strong model with diff + failure feedback (capped) | **<=18** |
| **Total Planned** | *(~52-run safety margin under 300 cap; low parallelism: max 1 worker per provider = max 3 concurrent)* | **~248** |
