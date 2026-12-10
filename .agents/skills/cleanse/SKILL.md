---
name: cleanse
description: Remove bad tests, stale context, outdated or misaligned docs, and noisy text that weakens repo coherence. Use when the user asks to cleanse, prune noise, delete bad tests, scrub outdated comments/docs, or runs /cleanse.
metadata:
  audience: agent
---

# Cleanse

Raise the coherence of the repo by deleting or rewriting material that misleads, duplicates truth, or adds noise. Prefer deletion over soft rewrites when the content has no remaining job.

## Targets

Hunt these classes (scope to the path or PR the user named; otherwise the current change set, then adjacent files):

1. **Bad tests** — assert nothing useful; test implementation details; duplicate coverage; flake-prone; contradict current product behavior; lock in wrong APIs; exist only as scaffolding leftovers.
2. **Stale context** — comments, TODOs, FIXMEs, and narrative that describe a past design, removed flag, or abandoned plan.
3. **Outdated docs** — READMEs, ADRs-as-current, skill notes, or guides that disagree with code, CI, or the default branch.
4. **Misaligned text** — names, examples, or copy that point at the wrong module, domain term, or workflow.
5. **Noise** — filler comments restating the next line; chatbot residue; speculative "might need later" blocks; unused fixtures/fixtures-of-fixtures; dead feature flags in prose.

## Workflow

1. **Bound the pass.** Use the user's scope if given. Else: `git status` + `git diff` against the merge base. Expand only when a hit clearly depends on a neighbor file.
2. **Inventory before delete.** List candidate files/regions with a one-line reason each (class from Targets). Do not bulk-delete without that list in the reply when the pass is broad.
3. **Verify against source of truth.** For each candidate, check live code, tests that still pass intent, and canonical docs. If uncertain, keep and flag — do not invent a replacement story.
4. **Act.**
   - Delete the file or region when it has no remaining job.
   - Rewrite only when the slot still needs a true, short statement (e.g. a public API doc line).
   - For bad tests: remove or replace with a minimal test that asserts current, valuable behavior — never "fix" by weakening asserts.
5. **Prove the pass.** Run the narrowest relevant test/lint command. Report what was removed and what was kept deliberately.

## Hard rules

- One home per fact: if two places disagree, fix or delete the non-authoritative one; do not paper over with more prose.
- Do not expand scope into drive-by refactors, renames, or formatting.
- Do not commit unless the user asks.
- Never delete secrets-handling, security tests, or license headers as "noise."
- When the user points at a specific smell ("this test", "this README"), fix that class everywhere in the bounded scope, not only the instance.

## Output

End with a short ledger:

- Removed: …
- Rewrote: …
- Kept (why): …
- Verification: command + result
