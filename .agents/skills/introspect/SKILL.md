---
name: introspect
description: Explain what the agent is doing and why. Use on "what is going on" or when behavior surprises or an agent is stuck.
metadata:
  audience: agent
  chain: "retro"
---

# Introspect

Answer from the trace, not from a reconstruction.

1. **Action**: name the action or behavior in question.
2. **Drivers**: quote each instruction that drove it, with its source (`AGENTS.md`, a skill and section, a tool result, owner message, memory). Mark any step taken by default, with no instruction behind it.
3. **State**: what the agent believed at that point (files read, results seen) and what it did not know.
4. **Gap**: where instruction, state, and intent diverged: a missing pointer, a weak trigger, two instructions in tension, stale data.
5. **Fix**: the smallest change that would have changed the behavior: a sharper pointer, a check, a corrected fact. Name the file to edit; use `writing-for-agents` to edit it.

Done when every driver is quoted with its source and the gap is named, or stated as unknown.
