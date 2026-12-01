---
name: conflict
description: Resolve a disagreement between agents, or between an agent and a human, by agreeing on shared terms and facts before positions. Use when two parties disagree, review feedback contradicts the author, or two agents' outputs conflict.
metadata:
  audience: agent
  chain: "align, pr-resolve"
---

# Conflict

A disagreement is resolved by facts both sides accept, not by restating positions.

1. **Positions.** State each side's claim in one line, in its own words, and what each would change.
2. **Terms.** Find the words the two sides use differently. Fix each to one meaning, from `specs/` or the glossary when it defines it; otherwise write the meaning both sides accept.
3. **Facts.** List the facts each claim rests on. Mark each `verified` (with a rerunnable source: command output, file and line, spec, ADR), `unverified`, or `disputed`. Verify what you can; a claim resting on unverified data loses its weight until verified.
4. **Crux.** Name the one fact or value judgment the outcome turns on.
   - A fact: settle it with evidence, and the conflict ends.
   - A recorded decision: run `decision`.
   - A value judgment: it belongs to the owner. Present the crux with both sides' verified facts, in one message, and wait (headless: record it as a blocker).
5. **Record.** Write the agreed terms and outcome where the work lives (PR thread, issue, ADR proposal), so the conflict does not reopen.

Done when both sides accept the terms and the crux is settled or handed to the owner.
