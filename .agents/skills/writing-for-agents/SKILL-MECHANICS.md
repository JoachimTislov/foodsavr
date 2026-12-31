# Skill mechanics

The skill-specific branch of [`writing-for-agents`](SKILL.md): what changes when the document is a skill (frontmatter, the invocation choice, and router skills). Everything else about writing it is the universal reference in `SKILL.md`.

## Authoring location

One standard, not per harness:

- **Skills** live only under `.agents/skills/<name>/SKILL.md`. After editing, run `scripts/agents/agentctl skills sync` so `.claude/skills/`, `.grok/skills/`, `.vibe/skills/`, and Gemini projections update. `skills check` fails hand-written skills or instruction files in those trees.
- **Always-loaded instructions** live only in `AGENTS.md`. `CLAUDE.md` and `GEMINI.md` are required symlinks to it; optional aliases such as `GROK.md` must be the same symlink or absent.
- **Alias folders**: a symlink inside `.agents/skills/` (e.g. `batch -> queue-planner`) gives a skill a second, shorter name for humans. The alias is not a skill: it resolves to the canonical skill, appears in the generated catalog, and `skills check` fails an alias that is invalid, collides with a real skill, dangles, or points at another alias. Whole-tree projections (`.claude/`, `.grok/`, `.vibe/`) expose aliases automatically through the tree symlink; per-skill Gemini projections do not.

## Invocation

Two choices, trading the two loads:

- A **model-invoked** skill keeps a `description`, so the agent can fire it autonomously, and other skills can reach it. You can still type its name: model-invocation always _includes_ user reach; a description only ever adds agent discovery, never removes the human's. The description is the skill's top-level context pointer, forced to stay loaded at all times: permanent context load in exchange for discoverability. A model-invoked skill whose content is all reference is also one home for shared reference: another skill can invoke it, so reference needed by several skills lives in one place. Mechanics: omit `disable-model-invocation`, and write a model-facing description carrying the trigger branches (the pointer-writing rules in `SKILL.md` apply in full).
- A **user-invoked** skill strips the description from the agent's reach: only the human typing its name can invoke it, and no other skill can. Zero context load, but it spends cognitive load: you are the index that must remember it exists. Mechanics: set `disable-model-invocation: true`; the `description` becomes human-facing: a one-line summary, trigger lists stripped.

Pick model-invocation only when the agent must reach the skill on its own, or another skill must. If it only ever fires by hand, make it user-invoked and pay no context load.

Shared reference that two user-invoked skills both need can live in neither: with no descriptions, neither can fire the other. Push it to a plain file outside the skill system: external reference any skill can point at.

## Splitting by invocation

The invocation cut of splitting (the sequence cut lives in `SKILL.md`): split off a model-invoked skill when you have a distinct leading word that should trigger it on its own (a trigger word you actually use in your prompts), or another skill must reach it. You pay context load for the new always-loaded description, so that independent reach has to be worth it.

## Router skills

When user-invoked skills multiply past what you can remember, that piled-up cognitive load is cured by a **router skill**: one user-invoked skill that names the others and when to reach for each, so the human has one skill to remember instead of many. It can only hint, never fire them: user-invoked skills have no description, so nothing but the human can reach them.

## Chaining

A skill does one job; larger flows are skills invoking skills, so each body stays short and loads only when its parent reaches it.

- **`x ¤ y`**: x is chained into y (y invokes x). Declare it once, on x: `metadata.chain: "y, z"`. The parent must point at the child by name in its body, so the link loads lazily; `skills check` fails a declared chain the parent never mentions, and any cycle.
- **Base** (`◇` in the catalog): a skill that invokes no other skill. Derived, never declared.
- **Variant**: `metadata.variant-of: <skill>` applies another skill's procedure with its own yardstick (for example `quality` and `domain` apply `eval`); the variant names its base in the body.
- Only agent skills can be chained: a human skill has no description, so nothing but the owner reaches it. A human skill may still invoke agent skills.
- **Owner-only is explicit**: an agent skill names a human skill only as `/name`, the form the owner types, and never invokes one; `skills check` fails a bare `name` or a Skill-tool call, so no agent mistakes it for a step it can run. To need one, an agent asks the owner through `align`.

Rules for the set:

- **One meaning, one place**: a skill points at `AGENTS.md`, `specs/`, `.agents/tracker.md`, or another skill rather than restating it.
- **Split by job**: a skill that grows past one job becomes subskills chained into it.
- **Decompose third-party skills** into the repo flow and credit them in [CREDITS.md](../CREDITS.md); reference dumps the codebase does not use are dropped, and the rules it does use go to the standards skill.
- **Ad hoc stays human**: a skill only the owner starts (`/pr-sync`, `/nvim`, `/retro`) keeps `disable-model-invocation`.
- **Skills serve the exchange**: they improve agent-to-agent and owner-to-agent work; orchestration stays with `AGENTS.md` and the model's own reasoning.
