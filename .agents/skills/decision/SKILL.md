---
name: decision
description: Reconcile a requested change with the decision record before editing, so a request based on stale or wrong data cannot undo a valid decision. Use before resolving review comments, fixing findings, or applying a change request, and when a request may contradict an earlier decision.
metadata:
  audience: agent
  chain: "pr-resolve, feedback, conflict, spec, domain"
---

# Decision

Run once per request, before the edit. It decides whether the edit may happen at all.

## Sources of record

Read in order; stop when the area is settled. Within a source, the newest entry wins.

1. **ADRs** in `specs/decisions/` and the `specs/` domain they govern (a superseding ADR names what it replaces).
2. **Convention tests and checks**: a test or CI check that pins a rule is a decision in force, written as code.
3. **The thread**: earlier replies on the same comment and the PR conversation.
4. **The line’s history**. Use Repowise `get_why` with `include: ["history"]` and `git log -L <start>,<end>:<file>`.
5. **The tracker**: the issue the work closes, and its decisions.
6. **Owner instructions** given in the session, and loaded memory.

## Steps, per request

1. State the request in one line and what it would change.
2. Search the sources for that area (`knowledge` reaches the indexes); note every decision, test, or commit that speaks to it, with its date.
3. Classify it, exactly one:
   - **Consistent**: the record agrees or is silent but implies it. Apply it.
   - **Superseded**: a newer decision already answers it. Change nothing; reply citing the decision.
   - **Conflicting**: applying it breaks a decision in force or a test that encodes one. No edit, no resolve, no partial application. Surface both sides (request, decision with source and date) to whoever decides; when two parties hold them, settle it as a conflict.
   - **Unrecorded**: nothing either way. Apply it and propose a record (direction and reason) to the record's owner.
4. **Owner override**: the newest owner statement wins once it is recorded, or when the request itself says it replaces the decision. Then apply it and propose the record update.

Guardrails: weakening or rewriting a convention test to fit a request is a conflict, never a fix. Split a multi-part request and classify each part. This skill writes no record.

Done when each request has one line: request, class, cited source, action taken.
