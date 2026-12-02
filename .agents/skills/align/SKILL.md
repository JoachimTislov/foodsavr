---
name: align
description: Align intent, goal, and expected outcome between agents or between an agent and the owner, in one short exchange. Use at the start of work, at a phase boundary, before an irreversible step, or whenever the work may have drifted from what was asked.
metadata:
  audience: agent
  chain: "feedback, pr-merge, implement, integration-flow"
---

# Align

Alignment is three lines both sides agree on:

- **Intent**: why the work exists, in the requester's words.
- **Goal**: what done looks like, as a checkable criterion.
- **Outcome**: the artifact that will exist (issue, PR, spec change, answer), and where.

1. Draft the three lines from what you have: the request, the issue, `scripts/agents/agentctl context "<topic>"` for prior sessions.
2. Mark anything inferred rather than stated. When the lines span several items, show them as a `card`.
3. Confirm:
   - **A2H** (owner present): show the three lines and ask only about the inferred parts, as one question. Silence on the stated parts is agreement.
   - **A2A** (another agent): send the three lines and ask it to restate the goal; a mismatch is the finding. Use `onboard` for the package; ownership and handoff between sessions follow [COORDINATION.md](COORDINATION.md).
   - **Headless**: take the issue's acceptance criteria as the goal and record the three lines in the run log.
4. **Owner-only steps**: when the work needs a skill written as `/name` or a label only the owner applies, ask for it in one line (the skill or label, and why) and continue independent work; never run it yourself.
5. Re-run at a phase boundary, or when new evidence moves the goal. When the two sides disagree, load `conflict`.

Done when the three lines are agreed or recorded, and every inferred part is confirmed or stated as an assumption.
