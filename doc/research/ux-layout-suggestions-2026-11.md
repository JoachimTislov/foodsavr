# UX and layout suggestions (November 2026)

Draft suggestions, not spec. Base: `develop` after PR #561 (`stitch/1.2.0/`).
Sources: Antigravity (Gemini 4 Neon, "AG") and OpenCode (GLM-5.3, "OC", read the Stitch HTML only, no renders), merged by Claude. Claude Opus 5.5 added a second round.
The first round was drafted before the latest `develop` changes; rows 1, 3, 6 and 7 are rechecked against them, as are line numbers there. Other rows are not rechecked.

"Checked" means confirmed against the code, spec or renders by reading them; nothing was run. Other rows are the drafts' claims.

## Ranked

| # | Suggestion | Source | Effort | Checked | Owner decision |
| - | - | - | - | - | - |
| 1 | Navigation: at 600-839, product detail hides the back button after a raw push (`product_list_view.dart`, `_navigateToProductDetail`); use `PageTrail.push`. Collection detail now has a back button | AG | S | Code | No |
| 2 | First run: build the `dashboard_kickstart` screen in place of the text-only card and empty tiles; offer paste for shopping lists; let quick import create a list instead of dead-ending (#535) | Both | M | Render, partly code | No |
| 3 | Shopping check-off should stock an inventory, with Undo; today it removes the item and records the purchase (Undo exists only for counting down to zero) | AG | M | Code, spec | Whether to reuse the default-inventory setting |
| 4 | Dashboard: "All products" widget with search and location badges; same badges in the products view | OC | M | Renders, code | No |
| 5 | Actions: one primary "Scan receipt" (without a camera, "Add product"), then Import and Export; "Register new expiry" inside Expiring soon; paste in the shopping section | Both | S | Renders, partly code | No |
| 6 | Receipt review: photo scanning now lets you remove items, but the live-camera path still ingests everything with one button. Flag uncertain lines on both (#193) | Both | L | Code, spec | Review UI design |
| 7 | Accessibility: tooltips on the shopping quantity buttons (increase has none, decrease only at 1 or less); scrim behind camera instructions; button semantics on insight tiles; badges not by color alone; text-scale overflow | Both | S | Tooltips only | No |
| 8 | One add-product modal as in `add_product_modal`: scanner, search, one-tap Add, keep scanning (#351) | AG | L | No | Keep-scanning session |
| 9 | Consistency: stop overriding theme card, radius and input-border tokens; one sheet component; replace remaining "FoodSavr" strings | AG | M | Borders, strings | Confirm the LettMat rename |
| 10 | Hide Transfer until it uses real data; it shows hardcoded warehouse locations (#106) | AG | S | Code | No |

Smaller: cap the expired and expiring lists with "Show all"; equal-width insight grid; visible edit and menu affordances; one-tap Used / Thrown away (#336, waste tracking is a new concept); design the 600-839 window.

## Added by Opus

Opus read the code; nothing was run. "Rechecked" is what Claude confirmed afterwards.

| # | Suggestion | Effort | Rechecked | Owner decision |
| - | - | - | - | - |
| 11 | Expiry reminders: one daily summary opening a linkable list with Used, Thrown away, New date, Buy again. There is no notification code, but the landing page promises reminders (#198) | L | No notification code | Time of day; Buy again |
| 12 | "Buy again" chips from purchase history, deduplicated and ranked by frequency, in the shopping list and dashboard: a first step toward auto-generated lists | M | No | Only if history moves to Firestore |
| 13 | Give automatic writes and removals View and Undo ("Added 9 items to Fridge"); replace the product delete dialog (#337) | M | Receipt message | No |
| 14 | Plural forms ("1 days"), "today" for day 0, one Norwegian term for expired and one day format (#362) | S | English strings | No |
| 15 | Separate "best før" from "siste forbruksdag"; past best-before should not show as a red "Expired" | M | Label type is not stored | New concept |
| 16 | Replace raw exception text in messages with `userErrorMessage` | S | Receipt scan | No |
| 17 | Guests: dismissible "create an account" banner before data is lost; hide "Change Email" | S | No | No |
| 18 | Dashboard subtitle as a status line ("2 to use today"); remove back arrows from root screens in renders; settle install-banner placement | S | No | No |

Also from Opus:

- A default-inventory setting already exists, so row 3 only asks whether check-off should use it.
- The settings render is stale: sign-out in settings, toggles in the header, no "What's new".
- Open issues #363 and #334 expect default collections, which contradicts Direction rule 1. Raise this in the next spec sync.

```text
USE TODAY (3)                                         (11)
Milk   today  [Used] [Thrown] [New date] [Buy again]

SHOPPING LIST                                         (12)
BUY AGAIN  [+ Milk] [+ Eggs] [+ Bread]
```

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
- **Stale renders.** AG reports that the login, legal modal and settings renders show elements the spec has removed (Opus confirmed settings; the others are unchecked). Note this in `stitch/README.md` before building from them.

## Reliability

AG's draft puts phrases in quotation marks as spec direction that are not in the five Direction rules, for example "Add by lookup first, manual second". Verify its quotes before relying on them.

## Suggested order

1, 16 and 14 (small fixes), then 2 and 5, then 3 with 13, then 4. Plan 11 and 12 next: they carry the vision.
