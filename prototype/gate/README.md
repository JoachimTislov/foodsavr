# PROTOTYPE: report-only human/auto gate

Throwaway discovery for the question: can a deterministic classifier mark a
FoodSavr PR as auto-mergeable without changing the production merge line?

This directory is not wired into CI, `scripts/github/merge_gate.py`, or
`.agents/reviews/owner-merge.json`. Running it only prints a verdict.

```bash
python3 prototype/gate/project_inventory.py
python3 prototype/gate/classify_gate.py --merged 25
python3 prototype/gate/classify_gate.py --pr 847
```

Defaults used for discovery (not adopted):

- Path A modeled set: inventory internals only, then all seven domain internals
- Bug-fix churn cap: 80 non-test lines, 3 non-test files
- Path B: never fires; no signed IR exists on `develop`
- Red-to-green witness: approximated by "a test file changed"; CI does not
  yet replay the test diff on the base commit
