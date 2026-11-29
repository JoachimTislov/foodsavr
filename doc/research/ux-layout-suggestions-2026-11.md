# UX and layout suggestions (November 2026)

Draft suggestions, not spec. Base: PR #561 (`stitch/1.2.0/`).
Sources: Antigravity (Gemini 4 Neon, "AG") and OpenCode (GLM-5.3, "OC", read the Stitch HTML only, no renders), merged by Claude.

"Checked" means confirmed against the code, spec or renders by reading them; nothing was run. Other rows are the drafts' claims.

## Ranked

| # | Suggestion | Source | Effort | Checked | Owner decision |
| - | - | - | - | - | - |
| 1 | Navigation: give collection detail a back control on compact windows; use `PageTrail.push` for product detail, which at 600-839 hides the back button and uses a raw push (`product_list_view.dart:340`) | AG | S | Code | No |
| 2 | First run: build the `dashboard_kickstart` screen in place of the text-only card and empty tiles; offer paste for shopping lists; let quick import create a list instead of dead-ending (#535) | Both | M | Render, partly code | No |
| 3 | Shopping check-off should stock an inventory, with Undo; today it removes the item and records the purchase | AG | M | Code, spec | Which inventory by default |
| 4 | Dashboard: "All products" widget with search and location badges; same badges in the products view | OC | M | Renders, code | No |
| 5 | Actions: one primary "Scan receipt" (without a camera, "Add product"), then Import and Export; "Register new expiry" inside Expiring soon; paste in the shopping section | Both | S | Renders, partly code | No |
| 6 | Receipt review before saving: today one button ingests everything. Flag uncertain lines, confirm the rest in one tap (#193) | Both | L | Code, spec | Review UI design |
| 7 | Accessibility: tooltips on the shopping quantity buttons; scrim behind camera instructions; button semantics on insight tiles; badges not by color alone; text-scale overflow | Both | S | Tooltips only | No |
| 8 | One add-product modal as in `add_product_modal`: scanner, search, one-tap Add, keep scanning (#351) | AG | L | No | Keep-scanning session |
| 9 | Consistency: stop overriding theme card, radius and input-border tokens; one sheet component; replace remaining "FoodSavr" strings | AG | M | Borders, strings | Confirm the LettMat rename |
| 10 | Hide Transfer until it uses real data; it shows hardcoded warehouse locations (#106) | AG | S | Code | No |

Smaller: cap the expired and expiring lists with "Show all"; equal-width insight grid; visible edit and menu affordances; one-tap Used / Thrown away (#336, waste tracking is a new concept); design the 600-839 window.

## Wireframes

First run (2), as rendered in `stitch/1.2.0/mobile/dashboard_kickstart/`:

```text
  Your kitchen starts empty
  CREATE
  [ Inventory                 > ]
  [ Shopping list             > ]
  OR JUMP IN WITH A KICKSTARTER
  [ Fill with essentials      > ]
  [ Scan your latest receipt  > ]
  [ Paste a list              > ]
```

Dashboard, compact (4, 5):

```text
  [        Scan receipt        ]
       [ Import ] [ Export ]
  EXPIRING SOON      + Register new expiry
  ALL PRODUCTS     [Fridge 4] [Freezer 6]
  [ Search products...         ]
  SHOPPING LIST    Paste a list · New list
```

Receipt review (6):

```text
  Review receipt            To: [Fridge v]
  CHECK THESE (2)   raw line -> name  [Skip]
  READY (9)                            [v]
  [Cancel]                   [ Add 11 ]
```

## Conflicts to resolve first

- **Columns.** The desktop dashboard render uses two columns; `specs/user-stories.md` asks for a single compact column. The spec wins unless the owner changes it.
- **Navigation.** The desktop render has sign-out and language/theme toggles in the rail; the spec puts sign-out in the profile. OC suggests removing the inventory and shopping destinations, which the spec does not ask for.
- **Stale renders.** AG reports that the login, legal modal and settings renders show elements the spec has removed (unchecked). Note this in `stitch/README.md` before building from them.

## Reliability

AG's draft puts phrases in quotation marks as spec direction that are not in the five Direction rules, for example "Add by lookup first, manual second". Verify its quotes before relying on them.

## Suggested order

1, then 2 and 5, then 3 and 4.
