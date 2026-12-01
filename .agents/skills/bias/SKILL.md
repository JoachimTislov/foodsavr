---
name: bias
description: Keep a reviewer, evaluator, or subagent unbiased by sending it evidence and the question, never your conclusions. Use when dispatching a subagent to review, judge, evaluate, or verify, and when relaying feedback between parties.
metadata:
  audience: agent
  chain: "eval, feedback, pr-quality, onboard"
---

# Bias

A judge primed with the author's reading confirms it. The feedback loop then measures the author, not the work.

When you brief another party to judge work:

- **Send**: the artifact (diff, file, output, raw feedback), the yardstick and its source, and the question.
- **Withhold**: your verdict, your reasoning, what you expect them to find, and your confidence.
- **Frame neutrally**: "Does X meet criterion C?" rather than "Confirm X meets C."
- **Relay verbatim**: pass the owner's or user's words as quoted, not summarized; a summary is a reading.

When you receive a judgment, compare it with your own only after it is complete. Where they differ, the evidence decides; load `conflict` if it does not.

Direct communication beats relayed context: when the judge can read the source itself, point it at the source.
