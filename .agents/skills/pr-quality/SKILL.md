---
name: pr-quality
description: Review a diff before merge on independent axes (standards, spec, tests, domain) in parallel subagents, reported side by side. Use to review a PR, a branch, work-in-progress changes, or the changes since a ref.
argument-hint: "PR number or fixed point (default: origin/develop)"
metadata:
  audience: agent
  chain: "pr-merge, implement"
---

# PR quality

Each axis runs in its own fresh subagent, briefed with `bias` (the diff, the yardstick, the question; never your reading), so one axis cannot mask another.

## 1. Pin the diff

The fixed point is what the invocation names (SHA, branch, tag, PR base); otherwise `origin/develop`, stated in the report. Resolve it (`git rev-parse`) and confirm `git diff <fixed>...HEAD` is non-empty before dispatching; note `git log <fixed>..HEAD --oneline`.

## 2. Find the yardsticks

- **Spec**: the issue the commits reference (fetch per [.agents/tracker.md](../../tracker.md)), else a path passed in, else the `specs/` domains the diff touches. None found: the Spec axis reports "no spec available".
- **Standards**: `AGENTS.md`, `CONTRIBUTING.md`, the ADRs governing the touched area, `flutter-standards` when the diff touches Dart, plus [SMELLS.md](SMELLS.md) pasted in full.

## 3. Dispatch the axes in parallel

| Axis | Brief | Under |
|---|---|---|
| Standards | every place the diff breaks a documented standard (cite file and rule), and any baseline smell (name it, quote the hunk); hard violations apart from judgement calls; only findings that improve correctness, safety, architecture, or future work | 400 words |
| Spec | requirements missing or partial; behavior not asked for; requirements implemented wrongly; quote the spec line for each | 400 words |
| Tests | the changed and added tests, run through `quality` | 300 words |
| Domain | the changed domain code, run through `domain` | 300 words |

Skip the Tests axis when the diff touches no test or tested code, and the Domain axis when it touches no domain logic; say so.

## 4. Report

One section per axis (`## Standards`, `## Spec`, `## Tests`, `## Domain`), verbatim or lightly cleaned; never merged or reranked across axes. Each finding is one tagged, anchored line with its fix:

```markdown
* **[BUG]** `lib/views/dashboard.dart:80` - Unawaited future races the refresh.
  * **[FIX]** `await Future.wait([expiringSoon, inventories]);`
```

Tags: `[BUG]`, `[SPEC]`, `[STANDARD]`, `[SMELL]`, `[TEST]`, `[DOMAIN]`, `[ARCH]`, `[PERF]`, `[SECURITY]`, `[FUTURE]`.

End with the count and worst finding per axis, then the verdict: `ready` when no axis has a hard violation, missing requirement, invalid test, or domain contradiction. Deliver where asked: the conversation, one PR review comment (`gh pr review <PR> --comment --body-file <file>`) when the run may write to GitHub, or the run result.
