# User stories

This is the canonical user-intent spec: what FoodSavr must do for the people using it. It absorbs the historical stories in `doc/plan/user-stories.md`, which stays as backlog material only. New intent here is owner-gated (ADR 0002) and comes from the November 27, 2026 web walkthrough feedback, tracked in #532. Stories describe the intended behavior; built state lives in [status.md](status.md), and the feedback items behind each change live in #532.

## Direction

Five rules shape every story below.

1. You decide your structure. Nothing is provisioned for you: no default inventory and no default shopping list exist until you create them. Empty states offer kickstarters — create, import, or scan — so setup never becomes tedious data entry.
2. Every way in is supported. Receipt scan, barcode scan, expiry scan, pasted text from another app, and picks from the global catalog are all first-class import paths that can start with one scan and finish later.
3. Every way out is supported. Export covers all, some, or one section, inventory, or shopping list, with fewer steps on mobile and more control on PC.
4. The layout adapts to the platform and stays consistent. One spacing and sizing system serves every view; wide screens get desktop affordances instead of stretched mobile sizing.
5. Notifications respect you. Every banner, including "Install app", is dismissible and disappears once its reason is fulfilled.

## First run

A brand-new account starts empty and guided, never pre-filled.

- As a new user, I want to create my own inventory and shopping list as a simple step, so that what exists in my account is what I chose.
- As a new user, I want to delete anything created for me, so that no undeletable, oddly named list is stuck in my account.
- As a new user, I want the dashboard's inventory and shopping sections to show a create fallback when none exists, so that I know exactly where to start.
- As a new user, I want kickstarters like an essentials catalog import or a receipt scan, so that a working inventory takes minutes, not typing.

## Sign-in and account

- As a signed-out visitor, I want a LettMat landing page that leads to getting started (the entry to onboarding, sign-up until then), to signing in, or to trying the app as a guest, so that I understand the app before I see a form; the login and sign-up screens lead back to it and offer no guest access.
- As a user, I want no "Delete Account" action on the login screen or in the terms and privacy modals, so that a destructive action does not compete with reading or signing in; its URL stays public.
- As a user, I want to sign up and log in with email and password or Google and Facebook, so that I can reach my data my way.
- As a social-login user, I want the app to detect my sign-in method and offer "Add password" instead of "Forgot password", so that the action matches my account.
- As a user, I want failures from a missing guest, Google, or Facebook setup surfaced clearly, so that I am never stuck on a silent blank screen.
- As a user, I want profile and settings as two separate slim buttons at the bottom left of the navigation rail (bottom-bar destinations on compact windows), with sign-out in the profile, so that account and app preferences are not mixed.
- As a user, I want two-factor authentication either working or hidden, so that settings never advertise something I cannot use.

## Dashboard

The dashboard is the home of the app; inventory and shopping are sections of it.

- As a user, I want inventory and shopping-list views as dashboard sections, so that everything I track is one scroll away.
- As a user, I want widgets and entry points on the dashboard — scan receipt, import, export, integrations when they exist — so that I know where to click without hunting through views.
- As a user, I want the dashboard Import quick link to open the Intake Import view, so that every way into the app is listed in one place.
- As a user on a compact layout, I want a Loyalty Cards dashboard link only when at least one store is connected, so that checkout cards stay one tap away on a phone without crowding desktop.
- As a user, I want "My products" kept apart from the shared product registry (the catalog, later also a discount registry), so that my own items and the catalog never blur.
- As a user, I want readable insights on the dashboard (products tracked, expiring, expired, shopping-list items, receipts) where an insight without data shows the action that would fill it, and no action repeated elsewhere in the view, so that the overview always leads somewhere.
- As a user on a wide window, I want breadcrumbs instead of a task bar and instead of back buttons, so that navigation reads as one path.
- As a user, I want a single compact column with enough margin between widgets, and content under each section title spanning at least the title row, so that nothing collides or floats.
- As a user, I want quick actions like "Create product" to open a modal on the dashboard, so that I never lose my place to a wide dedicated view.
- As a user, I want a register-new-expiry fallback whenever a view has no expiry to show, so that a dead end becomes an action.
- As a user, I want to edit by clicking the text or widget itself (a collection title, a product name), so that the workflow stays streamlined.

## Inventory

- As a user, I want to see, search, filter, and sort my products, so that I always know what I have.
- As a user, I want expiry reminders, so that food is used before it wastes.
- As a user, I want to add products by barcode scan or manual entry, so that either a camera or a keyboard is enough.
- As a user, I want a small icon per product when it is cheap to support, so that lists are scannable even without image support.
- As a user, I want badges that never collide and sit above the search field, so that the list header stays readable on wide screens.
- As a user, I want "New inventory" to create one at once with a unique default name that is already selected for editing, and "New shopping list" to allow an empty stored name that displays as "Shopping list", with the add button beside the collection title, so that creating never forces a name dialog.

## Shopping

- As a user, I want a shopping section on the dashboard, so that planning purchases stays next to my inventory.
- As a user, I want to mark items as bought so inventory updates automatically, and duplicates merged, so that the list stays truthful.
- As a user, I want a manual shopping-list check-off to be undoable (unchecking or an Undo snackbar restores the item and removes the matching purchase-history entry), while purchases from receipts or third-party store APIs stay irreversible from the list, so that accidental ticks are recoverable but transaction records stay authoritative.
- As a user, I want to paste a word-based list from another app, so that moving to FoodSavr does not mean retyping.

## Imports and ingestion

Any scan can start the record; details can arrive later.

- As a user with a camera, I want product creation to start by scanning the barcode, so that manual entry is a fallback, not the default.
- As a user without a camera, I want "Add product" with unlimited barcode attempts and basic validation, so that one typo does not restart the flow.
- As a user, I want partial-search results from the foods API listed as candidates, so that a half-remembered barcode still finds the product.
- As a user, I want to scan an expiry date first and fill in the missing details later, so that a receipt or package goes in with one gesture.
- As a user, I want a session that repeats scan or pick a registration, connect it to an existing one or create a new one, and capture the date on an inventory batch, plus a one-step date on stock already held, so that registering many dates needs no joined steps.
- As a user, I want a list of every receipt I registered, so that receipts are not write-only.
- As a user, I want "Add product" to offer global catalog products covering the essentials, so that common items are one tap away.
- As a user, I want camera-permission errors handled with clear state, retry, and persistence, and steps for my own operating system and browser (from Flutter's platform API) when access is blocked, so that I control the access and can recover from a denied grant.
- As a web or installed-PWA user, I want live barcode scanning in the browser, including Firefox on Android, so that the camera works outside the native apps.
- As a user, I want Import to list receipt scan, barcode, shopping-list paste, catalog pick, and every available grocery store with connect or status, so that Intake owns the ways in.
- As a user with a connected store that can deliver purchase history, I want Import to offer Sync purchases, so that accepted store lines enter inventory and withheld lines wait on the loyalty review.
- As a user, I want in-app loyalty cards on web, Android, and iOS, including desktop web, and native home-screen widgets only on Android and iOS, so that checkout works on every client without pretending a browser has a home-screen widget.
- As a user, I want loyalty cards to come from connected stores, so that unsupported manual barcodes are not offered.

## Settings

Settings are a fixed-width, centered column. Exports live in Import and export. Store connections are managed in Functionality and shown in Import; both edit the same per-store connection.

- As a user, I want settings laid out at a fixed width with centered rows, so that nothing stretches into hard-to-read lines.
- As a user, I want small shorthand toggles for language and dark/light mode in the appearance settings, so that switching is one click and replaces the dual-language selector.
- As a user, I want a section per social provider showing connection status, so that I can connect or disconnect Google and Facebook in place.
- As a user, I want Functionality to manage each grocery-store connection, so that connecting or disconnecting a store is the same state Import shows. There is no separate hide flag and no Integrations settings section.
- As a user, I want camera access as an optional settings toggle, so that I can grant or revoke deliberately.
- As a user, I want "Delete Account" placed with account actions, not under "About", so that destructive and informational settings are separate.
- As a user, I want account and legal flows such as "Delete Account", terms of service, and privacy notice to open as small modals like "New Shopping List", each reachable through the URL state but showing neither the path nor a second close button beside the close icon, so that they are consistent, linkable from outside (for example the Facebook app's policy links), and render a sensible default state directly.
- As a user, I want the export section to offer all, some, or one section, inventory, or shopping list, so that mobile gets fast taps and PC gets granular control.

## Platform behavior

- As a returning user, I want the first paint in my selected theme's color with a loader until the app resolves to login or dashboard, so that startup never flashes the wrong color or a blank screen.
- As a desktop user, I want zoom with Ctrl and +/- or the scroll wheel, so that I control how much I see.
- As a mobile user, I want pinch to zoom, so that the app obeys the platform's natural gesture.
- As a desktop user, I want hover states, cursors, and focus rings that signal interactivity, so that it is obvious what reacts to a click.
- As a user, I want desktop-appropriate border radius and spacing, so that wide screens do not wear mobile sizing.
- As a desktop user, I want breadcrumbs for quick navigation, so that deep views are one click back up; on mobile a back button is enough.
- As a user, I want buttons placed by platform detection and window size, so that actions like "Scan receipt" center correctly at any width.
- As a user on any browser, I want to install the app as a PWA, so that Firefox on mobile and PC works as well as Chromium.
- As a user, I want blue links without button highlight or hover, so that navigation reads as text, darker and calmer.
- As a user, I want notifications dismissible and self-hiding, so that fulfilled prompts like "Install app" never linger.

## UI guidelines

Every view follows these rules (#599).

- **Fixed sizes.** Cards, boxes and panels take their fixed dimensions from the size tokens `AppSizes` in `lib/utils/app_theme.dart`.
- **No stranded content.** No row holds only one thing alone on the right or in the middle.
- **Card alignment.** Card content aligns the same way everywhere, including with long Norwegian strings and in both light and dark themes.
- **Consistent actions.** The same operation looks, groups and sits in the same place everywhere, and each screen has one obvious primary action.
- **Empty input.** A submit or add affordance, such as the plus icon in an inline input, is disabled or hidden while the input is empty. Inline fields get this from the shared `InlineSubmitField`.
- **Fewer boxes.** A widget earns its place only by showing something actionable or non-trivial.
- **Quick actions.** Tap does the default; long-press (right-click on desktop) lists the actions for that object. Item rows, collection widgets and add buttons share `QuickActions`; an add button lists the ways to register products (#608). Item menus also offer Select, which enters selection mode: select all or by expiry status, then move to an inventory or delete, each with Undo (#350).

### Layout and interaction rules

Hard constraints from the owner ruleset (#803). They bind every view, and the rework tracked in #532 and #611 implements against them; the examples are evidence, not the rule. Rules 1, 4 and 12 are checked mechanically in `test/validation/ui_guidelines_test.dart`.

1. **Tooltips add, never repeat.** A tooltip must not duplicate the label its control already shows; tooltips belong on icon-only controls and carry supplementary detail only.
2. **Actions dock to one edge.** Buttons that act on a view group on one edge — trailing by default, leading when the user's preference setting asks for it — and never scatter inline between content.
3. **Lists batch.** Every list surface must support multi-selection with batch actions; the products list alone is not enough.
4. **Interaction never moves elements.** Hover, focus and press change color and elevation only; no interaction state may shift, resize or reflow any element.
5. **Identical elements act identically.** The same visual element triggers the same action everywhere it appears; a badge that looks the same must not behave differently per view.
6. **Banners carry exactly what is needed.** A banner or header shows the information and actions the user needs and nothing more; a large decorative banner is an anti-pattern even when it fits the theme.
7. **No control is alone on a line.** The card-mode toggle and its sibling actions share their line with the controls they belong to.
8. **Settings has a single entry point**, with sub-sections for profile, functionality, import/export and more; no parallel settings surfaces.
9. **Layouts differ per form factor.** Mobile and desktop get distinct layouts; a column stretched to desktop width is wrong. The desktop dashboard is a grid, and the add action sits with the content on large screens, not only as a floating mobile action.
10. **Users choose their actions.** A view must not show every available action by default; the user toggles which actions display.
11. **Info banners are integrated.** A banner never floats alone between sections; it belongs to the section it summarizes.
12. **No redundant prefixes.** A label must not state what its context already states; expiry dates show the date alone, without an "Anslått:"/"Estimated:" prefix.

## Test data and web configuration

- As a developer, I want the test environment seeded with global products that have valid barcodes, so that scan and search flows are verifiable.
- As a developer, I want public client configuration served from the GitHub `test` environment and nested into the app bundle, so that the web never serves a raw `.env` file. Anything the client can read is public by definition: private credentials never reach the browser. A backend or proxy holds them and makes the integration requests on the client's behalf.

## Changelog

- As a user, I want a "What's new" list in settings, also reachable by URL, showing each change under the date it was made, so that I can see what has changed.

## Legal and brand

- As a user, I want finalized privacy policy and terms of service with a real contact (`dev.joachim.tislov@gmail.com`), so that the drafts I read are the documents that govern.
- As a user, I want a classically designed, transparent LettMat logo, so that the app's identity matches its intent.

## Not planned

Product image support is not planned; per-product icons are in scope only while they stay cheap. Historical wishlist stories (recipes, meal plans, groups) remain backlog in `doc/plan/user-stories.md` and are not canonical intent until separately owner-gated.
