---
name: spec
description: Encode intent into specs, sync specs to the code, or challenge a request against the spec. Use when a decision should be recorded in `specs/`, the spec and code disagree, or a request may contradict the spec.
metadata:
  audience: agent
  chain: "feedback, triage, wayfinder, grilling, improve-codebase-architecture, settle"
---

# Spec

`specs/` records project state and constrains drift (ADR 0001); it does not outrank the rest of the repo. Read [specs/INDEX.md](../../../specs/INDEX.md) and `specs/status.md` first. Pick the mode:

- **Encode**: new intent becomes spec. New specs, sections, or shapes need explicit owner intent, agreed before edits (ADR 0002); with it, write the change where the reading order places it, shaped artifacts first (ADR 0004). Without it, draft the change as a proposal on the issue.
- **Sync**: the code moved and is correct. Update the spec to match (contract-first), docs only, no new concepts (#213). Load `domain` to find the drift.
- **Challenge**: a request, from the owner or anyone, conflicts with the spec. Quote the spec line and the request side by side, state what each would cost, and ask which wins; the answer is an encode or a sync. Run `decision` first when an ADR is involved.

## Terms and ADRs

- **Terms**: when a word is used against its glossary meaning, or vaguely, name it and propose the canonical term; stress it with a concrete edge-case scenario. Record resolved terms in `specs/glossary.md` as they land ([GLOSSARY-FORMAT.md](GLOSSARY-FORMAT.md)); the glossary holds meanings only, no implementation. Creating the glossary needs owner intent (ADR 0002).
- **ADRs**: offer one only when the choice is hard to reverse, surprising without context, and the result of a real trade-off ([ADR-FORMAT.md](ADR-FORMAT.md)).
- Log spec changes in the `specs/status.md` sync ledger.

Write prose with `docs-writer`.

Done when the spec, the code, and the request agree, or the remaining disagreement is one question to the owner.
