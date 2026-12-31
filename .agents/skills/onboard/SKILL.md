---
name: onboard
description: Package intent, context, and alignment for another agent or a human in the smallest form that transfers it. Use when handing work off, briefing a subagent, onboarding a contributor, or ending a session that another will continue.
metadata:
  audience: agent
  chain: "align, implement, feedback, settle"
---

# Onboard

The package carries what the recipient cannot look up, and points at what it can.

```
Intent:   why this exists (one line, requester's words)
Goal:     done looks like ... (checkable)
State:    what is done, what is in flight, what is next
Decided:  decisions taken and their source (do not reopen)
Open:     questions only the owner or a fact can settle
Pointers: issue, PR, branch, files, commands (path:line)
```

- **Compress**: each line earns its place; restate nothing in `AGENTS.md`, `specs/`, or the tracker; point at it.
- **For an agent**: add the skills it should load and the completion criterion. When it will judge work, load `bias` first.
- **For a human**: lead with the goal and the next action they take, as a `card` when state or flow is involved; add the shortest command for any owner step.
- **For a later session**: write it to a file outside the repo (the OS temp dir or scratchpad) or to the PR or issue, name the skills the next agent should load. Arguments describe what the next session focuses on.
- **Settle the session you end**: packaging the handoff settles nothing by itself; `settle` audits and closes out the session (ADR 0015), and it invokes this skill when unfinished work needs a package.
- **Redact** secrets, credentials, and personal data in every package.

Done when the recipient could start without asking you anything.
