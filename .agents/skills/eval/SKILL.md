---
name: eval
description: Evaluate an output against a yardstick taken from the specs or repo resources, criterion by criterion, with evidence. Use when asked to evaluate, grade, assess, or verify work, and as the base procedure for its variants.
metadata:
  audience: agent
---

# Eval

The base procedure. A variant names its **yardstick** and **evidence**; everything else is this procedure.

1. **Yardstick.** Take the criteria from the source that already defines them, in order: the issue or ticket's acceptance criteria, `specs/` (for testing, `specs/qa-testing.md`), `contracts/`, `schemas/`, `registries/`, ADRs, then the repo's standards skills. Quote each criterion with its source. A criterion you made up is a proposal, labelled as one, never a gate.
2. **Evidence.** For each criterion, gather what proves or refutes it: a command and its output, a test run, a file and line, a screenshot. Prefer evidence a reader can rerun.
3. **Judge.** Mark each criterion `pass`, `fail`, or `unknown` (evidence missing), with its evidence. When the evaluator also produced the work, load `bias` and dispatch the judging.
4. **Report.** One row per criterion: `criterion | source | verdict | evidence`. Then the overall verdict: `pass` only when every criterion passes.

Done when every criterion has a verdict and evidence, and no `unknown` is reported as `pass`.
