---
name: skills-guide
description: Ask which skill or flow fits your situation. A router over this repository's skills.
disable-model-invocation: true
metadata:
  audience: human
---

# Skills guide

You state the input and the outcome you want; the agent picks the path from `AGENTS.md` and the agent skills, which chain into each other (the generated [catalog](../README.md) lists them, and its **Chains** graph shows who invokes whom). Read a skill's `SKILL.md` before stating what it does.

## Entry points

| You have | Say it, or invoke | Ends in |
|---|---|---|
| feedback (yours, users', logs, metrics) | `feedback` | issues, PRs, research, triage, discovery |
| an issue to build | `implement` | a PR |
| a PR to land | `pr-merge` | merged, or a named blocker |
| the queue to run, all of it or one label (`area/ui`) | `integration-flow [label]` | PRs merged, every issue given a verdict, a batch implemented, the `Integration flow` tracker updated |
| open PRs to sort out | `pr-integrate [label]` | a map of each PR's owner session, blockers, and next actor |
| the next batch to plan | `queue-planner [label]` (alias `/batch`) | a `queue:batch` issue with lanes and integration order |
| an idea to sharpen | `/grilling`, then `spec` | a decision in `specs/` |
| a bug to track, fix, and close escape gaps | `bug-fix` | bug issue, fix PR, and coverage/monitoring gap issue |
| a bug to diagnose in place | `diagnosing-bugs` | a fix with a regression test |
| a disagreement | `conflict` or `decision` | agreed terms, or one question to you |
| a work handoff | `onboard` | a package another agent or person can start from |
| a session to close out | `settle` | everything encoded, the session safe to delete |
| "what is going on" | `introspect` | the instructions and state behind an action |

## Ad hoc (yours to invoke)

- **Planning**: `/wayfinder` (a huge, foggy effort, charted as decision tickets), `/to-tickets` (a plan into tracer-bullet issues), `/improve-codebase-architecture` (deepening opportunities).
- **Session**: `/retro` (improve the agent environment), `/check-loop` (`./foodsavr check` until green), `/wait-what` (re-pitch the last message), `/compress-memory`, `/to-questionnaire` (questions for someone who holds the answer).
- **Local**: `/pr-sync` (local and remote in step), `/nvim` (open the context in Neovim).

At a phase boundary, [PHASE-BOUNDARIES.md](PHASE-BOUNDARIES.md) has the continue, clear, onboard, subagent, or compact tree.
