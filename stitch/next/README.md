# Design drafts (next)

Modular HTML design drafts for LettMat. This is the pilot: tokens, the core components, and four flows. Drafts are not spec. A drawn screen stays `proposed` or `exploratory` until the owner agrees it in `specs/` (ADR 0002).

Rebuild everything (HTML and PNG renders) with one command from the repository root:

```sh
node stitch/next/build.mjs
```

`--no-render` builds HTML only; `--only <text>` renders only the screens or flows whose path contains the text (`--only components` renders the catalog).

Open `stitch/next/dist/index.html` in a browser; everything works from `file://` without a server.

## Requirements

- Node 18 or newer, standard library only. Nothing to install.
- A Flutter SDK with its cache (`flutter precache`). The build copies Roboto and Material Icons from `bin/cache/artifacts/material_fonts/`, the same files the app ships, and resolves icon names through its `codepoints` file. Set `FLUTTER_ROOT` if it is not found.
- For renders, a headless Chromium: `CHROME`, the Playwright cache (`~/.cache/ms-playwright`), or `chromium` on `PATH`.

## Architecture

```text
stitch/next/
  tokens/        tokens.css (colors light and dark, type, spacing, radii per window size), base.css
  components/    one .mjs per component: markup, CSS and every state
  fixtures/      sample data shared by screens
  screens/<flow>/ one .mjs per screen: states and variants, composed from components only
  flows/         one .json per flow: ordered steps, which control leads where
  tools/         build helpers and the preview runtime (bridge, preview, board)
  build.mjs      the one build command
  dist/          generated; never edit
```

1. **Tokens.** `tokens/tokens.css` is the only place colors, type, spacing and radii are defined. Colors are `ColorScheme.fromSeed(0xFF13C8EC)` from `lib/utils/app_theme.dart`, computed with the `material_color_utilities` version Flutter pins, plus the theme's surface, link and focus overrides. Window-size tokens mirror `AdaptiveLayoutTokens` (compact < 600, medium 600-839, expanded 840+). `data-theme` and `data-size` attributes switch them. One token is proposed rather than taken from the theme: `--caution-container` (see open questions).
2. **Components.** Each file in `components/` exports `name`, `title`, `description`, `css`, `render(props, x)` and `states`. `x.size` is the window size and `x.c` renders other components (`x.c.button({...})`). Text props are escaped; slot props (`children`, `trailing`, `footer`) take other components' output. Every state appears in the catalog in light and dark.
3. **Screens.** Each file in `screens/<flow>/` exports `title`, `design` (an index ID below), `states` and `render({ ...state, fx, c, size })`. A screen may only call components: the build fails if a screen file contains markup or imports the HTML helpers. Each state lists its `variants` (`compact-light`, `expanded-dark`, ...); each variant becomes a standalone page and a render.
4. **Flows.** Each file in `flows/` is data: `start`, and `steps` with `screen`, `state`, a `note` and `on`, a map from a control's `data-action` to the next step. Several entries in `on` are branches. The build checks every step exists and every action exists on its screen, and takes the control's visible label from the render. Screens never know which flow they are in, so a screen can appear in any number of flows.

Generated output in `dist/`:

| Path | What |
| --- | --- |
| `dist/index.html` | Main preview: flows, components, screens, index |
| `dist/flows/<flow>/preview.html` | Clickable preview: size and theme switches, tappable controls outlined |
| `dist/flows/<flow>/board.html` | Overview board: every step, its note and where each control leads |
| `dist/components/<name>.html` | Component catalog page, light and dark |
| `dist/screens/<flow>/<screen>/<state>.<size>-<theme>.html` | Standalone screen page |
| `dist/renders/<flow>/<screen>/<state>/screen[_<size>][_dark].png` | Screen render (`screen.png` is compact light, as in `stitch/1.2.0/`) |
| `dist/renders/components/<name>.png`, `dist/renders/flows/<flow>/board.png` | Catalog and board renders |

## Adding things

- **A component:** add `components/<name>.mjs` with the exports above and at least one state per visual state (default, hover, focus, disabled, empty, error where they apply). Use tokens only; give every control a 48px target; never show status by color alone. Screens can then call it as `c.<camelName>(...)`.
- **A screen:** add `screens/<flow>/<name>.mjs`; add its row to the index first and set `design` to that ID. Compose components; if something cannot be expressed, add or extend a component instead of writing markup. Draw `compact-light`; add `medium` and `expanded` variants where the layout changes, and `dark` where the owner asked for it.
- **A flow:** add `flows/<id>.json` with `id`, `title`, `description`, `design`, `start` and `steps`. Reuse existing screen states; to try another order, write another flow file rather than editing screens.

## Conventions

- Font is Roboto (the theme sets no family, so Flutter's default applies), not the Manrope used in `stitch/1.2.0/` renders.
- Today in every draft is Monday 30 November 2026; sample data is in `fixtures/kitchen.mjs`.
- No product or recipe photos (not planned); a cheap per-category glyph stands in.
- Status words: **agreed** means a story in `specs/user-stories.md` backs the design (that domain is itself still `proposed` in `specs/status.md`); **proposed** means an open issue backs it but the spec does not yet; **exploratory** means backlog only (`doc/plan/user-stories.md`).

## Index

Drawn: **pilot** (drawn now), **component** (only its components exist), **planned** (not drawn).

<!-- index -->
| ID | Group | Design | Issues | Spec | Status | Drawn |
| --- | --- | --- | --- | --- | --- | --- |
| A1 | A core journey | First run and onboarding | #535 #532 | `specs/user-stories.md:19-22` | agreed | component |
| A2 | A core journey | Dashboard, empty and filled | #532 | `specs/user-stories.md:38-46` | agreed | pilot |
| A3 | A core journey | Add product modal (scan, search, catalog) | #532 #351 | `specs/user-stories.md:44`, `:67-69`, `:73` | agreed | planned |
| A4 | A core journey | Continuous scanning session | #351 | `specs/user-stories.md:71` (related) | proposed | planned |
| A5 | A core journey | Receipt review ending in items added with Undo | #193 #337 | `specs/user-stories.md:22` (receipt kickstarter) | proposed | pilot |
| A6 | A core journey | Bought to inventory, with Undo | #353 | `specs/user-stories.md:60` | agreed | component |
| A7 | A core journey | Use today (expiry reminder list) | #198 | `specs/user-stories.md:51` | agreed | planned |
| A8 | A core journey | Receipt list | #532 | `specs/user-stories.md:72` | agreed | planned |
| A9 | A core journey | Add expiry session and one-step Add expiry | #532 | `specs/user-stories.md:70-71` | agreed | planned |
| A10 | A core journey | Camera permission states | #532 | `specs/user-stories.md:74` | agreed | component |
| B1 | B automation and trust | Suggested shopping list (says why, one-tap approve) | #195 #338 | `specs/architecture.md:18` (vision) | proposed | pilot |
| B2 | B automation and trust | Activity feed with revert | #337 | `specs/architecture.md:23` (ADR 0005) | proposed | component |
| B3 | B automation and trust | Automation level setting | #341 | none | proposed | planned |
| B4 | B automation and trust | Placement rules | #340 #359 | none | proposed | planned |
| B5 | B automation and trust | Personalized shelf life | #288 | none | proposed | planned |
| B6 | B automation and trust | Offline, still-saving and live-update states | #348 #510 #347 | `specs/status.md:9` (offline built) | proposed | component |
| C1 | C inventory work | Search, filter and sort | #349 | `specs/user-stories.md:50`, `:54` | agreed | component |
| C2 | C inventory work | Multi-select bulk actions with Undo | #350 | none | proposed | planned |
| C3 | C inventory work | Used and thrown away | #336 | none | proposed | planned |
| C4 | C inventory work | Moving between inventories | #106 | none | proposed | planned |
| C5 | C inventory work | Import and export | #352 | `specs/user-stories.md:11`, `:87` | agreed | planned |
| C6 | C inventory work | New inventory or list, named in place | #532 | `specs/user-stories.md:55` | agreed | planned |
| C7 | C inventory work | Product detail, edit in place | #101 | `specs/user-stories.md:46` | agreed | planned |
| C8 | C inventory work | Delete with Undo instead of a dialog | #104 | none | proposed | planned |
| D1 | D insights and stores | Waste and consumption summary | #343 #360 | none | proposed | planned |
| D2 | D insights and stores | Spending per month and store | #344 | none | proposed | planned |
| D3 | D insights and stores | Statistics widget | #32 | `specs/user-stories.md:41` | proposed | component |
| D4 | D insights and stores | Store purchase sync | #332 | none | proposed | planned |
| D5 | D insights and stores | Store connections (Rema, Coop) | #194 #514 #97 | none | proposed | planned |
| E1 | E households | Shared household inventory and shopping | #536 #197 | `doc/plan/user-stories.md:36`, `:50` | exploratory | planned |
| E2 | E households | Pro and Family plans, guardian-invited minors | #388 | none | proposed | planned |
| F1 | F account and plans | Landing, sign-in, sign-up | #532 | `specs/user-stories.md:26-30` | agreed | planned |
| F2 | F account and plans | Profile (with sign-out) and settings split | #532 | `specs/user-stories.md:31` | agreed | component |
| F3 | F account and plans | Settings: fixed width, toggles, social providers, camera, delete account, legal modals, What's new | #532 | `specs/user-stories.md:81-87`, `:109` | agreed | planned |
| F4 | F account and plans | Feature modules: hiding and kill switches | #381 #382 #383 #389 | `specs/architecture.md:24` | proposed | planned |
| F5 | F account and plans | Free plan limits, read-only over limit | #384 | none | proposed | planned |
| F6 | F account and plans | Trials, paywall, billing | #385 #386 #387 #400 | none | proposed | planned |
| F7 | F account and plans | Legal acceptance and re-prompt | #390 #391 #392 #393 | `specs/architecture.md:25` | proposed | planned |
| F8 | F account and plans | In-app feedback | #260 | none | proposed | planned |
| F9 | F account and plans | Phone sign-in | #30 | none | proposed | planned |
| F10 | F account and plans | Email verification and guest account banner | #204 | none | proposed | planned |
| F11 | F account and plans | Startup loader | #99 | `specs/user-stories.md:91` | agreed | planned |
| G1 | G meals | Meal calendar, week | #196 | `doc/plan/user-stories.md:34-35` | exploratory | pilot |
| G2 | G meals | Meal calendar, month | #196 | `doc/plan/user-stories.md:34` | exploratory | pilot |
| G3 | G meals | Recipe list | #196 | `doc/plan/user-stories.md:32` | exploratory | pilot |
| G4 | G meals | Recipe detail | #196 | `doc/plan/user-stories.md:32-33` | exploratory | pilot |
| G5 | G meals | Recipe create and import | #196 | `doc/plan/user-stories.md:32` | exploratory | planned |
| G6 | G meals | Plan a meal | #196 | `doc/plan/user-stories.md:34` | exploratory | pilot |
| G7 | G meals | Cooking and consuming ingredients | #196 #336 | `doc/plan/user-stories.md:35` | exploratory | planned |
| G8 | G meals | Missing ingredients to the shopping list | #196 | `doc/plan/user-stories.md:42` | exploratory | pilot |
<!-- /index -->

## Pilot notes

Drawn in the pilot: 31 components (catalog light and dark), 7 screens with 26 states, and 4 flows (`dashboard`, `receipt-review`, `suggested-shopping`, `meals`). Compact light for every screen; medium and expanded where the layout changes; dark for all components, the dashboard and the meal calendar.

### Spec conflicts (flagged, not overridden)

1. **Shopping as a destination.** `specs/user-stories.md:36-38` makes inventory and shopping sections of the dashboard; the app (`lib/views/main_navigation_view.dart`) also has them as navigation destinations. The drafts keep the code's five destinations and also show both as dashboard sections.
2. **Insights on first run.** `:41` wants empty insights to show their fill action without repeating actions; `:21` wants create fallbacks in the sections. Both together repeat "scan receipt" and "create". The first-run dashboard hides the insight tiles until there is data.
3. **48px targets vs theme padding.** The theme's medium and expanded button padding (12px) gives 44px buttons; the drafts enforce 48px everywhere. Compact uses 14px instead of the theme's 16px vertical padding to land on 48px.
4. **Link style.** `:99` asks for blue links without hover; `app_theme.dart` uses a deep teal with an underline on hover. The drafts follow the theme.
5. **Meals are outside the spec.** `:118` keeps recipes and meal plans as backlog, so every G design is exploratory. There is no navigation destination for meals; the drafts keep Dashboard selected with the path Dashboard › Meals.
6. **`stitch/1.2.0/` renders** use Manrope, a two-column desktop dashboard and sign-out in the rail. The drafts use Roboto, one column (`:43`) and sign-out in the profile (`:31`).

### Open design questions

1. Where meals are entered: a "This week" dashboard section, or a destination (the bar already holds five, the Material 3 maximum)?
2. Receipt lines left unchecked: added as matched and marked unconfirmed (drawn), or blocked until checked?
3. The caution color for "expires soon" (`--caution-container`) is proposed, not in the theme. Add a caution role to `app_theme.dart`, or use an existing role?
4. "Plan it" adds missing ingredients by default (switch on). Keep that zero-tap default?
5. A suggestion's Dismiss hides it this time; "Stop suggesting" in the Why sheet stops it for good. Is that split right?
6. Approve uses an add-to-cart icon button; a labelled "Add" button would be clearer but wider.
7. Resolved: `dist/renders/` is committed; the rest of `dist/` is ignored. Run the build before opening previews.

### Not verified

- Contrast was computed for the main text and background token pairs (all at least 4.5:1; the lowest is 4.96:1, inverse primary on inverse surface in dark), not measured on every render.
- No screen reader or keyboard pass; ARIA roles and labels are in the markup but untested.
- Renders come from one headless Chromium on Linux. No Firefox, Safari or real-device check, and no text-scale test.
- The clickable preview was checked by a render with control outlines visible, not by clicking through every transition in a browser.
