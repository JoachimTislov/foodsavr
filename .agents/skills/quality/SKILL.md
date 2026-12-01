---
name: quality
description: Evaluate whether tests are valid, useful, and fit the domain. Use when auditing a test suite, reviewing new or changed tests, or when green tests may be hiding broken behavior.
metadata:
  audience: agent
  variant-of: eval
  chain: "pr-quality, tdd, diagnosing-bugs"
---

# Quality

Apply `eval` with this yardstick and evidence.

**Yardstick**, per test:

- **Valid**: it goes red when the behavior it names breaks. Check by mutating the code under test (flip a condition, drop a call) and running the single test; a test that stays green is invalid.
- **Useful**: it pins behavior a user or a contract depends on, through a public seam (`specs/qa-testing.md`, `flutter-standards`), not an implementation detail that a refactor would break.
- **Independent**: the expected value comes from a source other than the code (a known-good literal, a worked example, the spec). A test that recomputes the result the way the code does passes by construction.
- **Behavioral**: it observes through the seam, not by mocking internal collaborators, calling private members, or reading storage behind the interface; the tell is a test that breaks on a refactor that kept behavior.
- **Domain-fit**: its names and fixtures speak the domain's terms (`specs/`, `specs/glossary.md` when present), and the domain's core workflows pinned in `specs/qa-testing.md` stay covered.

**Evidence**: the mutation and its run, the seam the test calls, the spec line it protects.

Report invalid tests first; they give false confidence.
