---
name: card
description: "Show work as a visual card: diagram, table, chart, timeline. Use when it reads faster as a picture."
metadata:
  audience: agent
  chain: "align, onboard, feedback, pr"
---

# Card

Pick the form from the content:

| Content | Form |
|---|---|
| flow, dependencies, chains | diagram (Mermaid `flowchart`) |
| code: a change, call tree, file tree | [VISUALS.md](VISUALS.md) |
| state over time, a session's stream | timeline or sequence diagram |
| comparison, routing, status | table |
| numbers, trends | chart (load `dataviz`) |
| a page to keep or share | HTML artifact |

Render with the harness's visual tool when it has one (an HTML render or artifact tool); otherwise emit Mermaid or a Markdown table inline. One card answers one question: title it with that question. Keep text inside the card to labels.

Done when the card renders and its title question is answered without the surrounding text.
