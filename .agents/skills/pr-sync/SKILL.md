---
name: pr-sync
description: Make sure the local branch and its remote PR are in sync, and report any drift.
disable-model-invocation: true
argument-hint: "PR number or branch (default: the current branch)"
metadata:
  audience: human
---

# PR sync

1. `git fetch origin` and resolve the PR (`gh pr view [<n>] --json number,headRefName,baseRefName,headRefOid,state`).
2. Compare local `HEAD`, `origin/<head>`, and the PR's `headRefOid`; count ahead and behind against `origin/<base>`.
3. Report one line per drift: unpushed commits, remote commits not local (a merge gate or another session may have rebased: see `AGENTS.md` Integration), behind base, dirty tree, PR closed or merged.
4. Fix only what is safe without asking: fast-forward a behind local branch; push unpushed commits on a branch this session owns. Rebasing onto base and force-pushing follow `AGENTS.md` (rebase, `--force-with-lease`, owner session only); ask before either when the session does not own the PR.

Done when local, remote, and PR head point at the same commit, or each remaining drift is reported with the command that fixes it.
