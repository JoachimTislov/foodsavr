## 2027-01-01

- Modal flows such as Date your stock, Import, Scan Expiry, and Scan Receipt now open as a fixed-size dialog on medium and wide screens, matching Add product, instead of stretching full width; phones keep the full-screen layout.
- Deleting your account now verifies your identity on the first attempt, so it no longer fails once with a recent-sign-in error that forced a second try; cancelling the verification or entering a wrong password aborts the deletion with a clear message.
- Creating or renaming a collection or shopping list now shows a visible placeholder in the title field: "Shopping list" for shopping lists and "Inventory name" for inventories, instead of a blank underline.
- Scan actions (receipt, barcode, and expiry date) are now hidden on platforms without a usable camera, such as desktop, instead of showing disabled buttons that lead to a "camera not available" screen.
- Settings now keeps its dashboard-action, module, and mode toggles in sync: a dashboard action whose module is turned off shows as off and disabled until the module is back, and Modules notes when the active mode preset hides a module's interface.
- Settings → Mode switcher now holds the Show mode button switch (moved from Functionality), and the floating mode button's menu has a Hide mode button action, so the mode switcher can be hidden and shown again without leaving it.
- The sidebar's language, theme, and sign-out controls now form a clean bar at the bottom of the navigation rail: a horizontal row on the wide rail and a centered stack on the collapsed rail, and the sidebar's top-right corner is square.
- Change Email is now only shown for accounts with a password; provider-only accounts (for example Google sign-in) add a password first via the Add password action on the profile.
- On desktop, the empty inventory kickstart now reads "Add Product" instead of "Scan Barcode" when the device has no camera, and the dashboard's "Paste a shopping list" action opens the quick-import dialog directly instead of the full Import screen.
- Dashboard Quick Actions no longer include Export, New shopping list, or New inventory; data export stays in Settings (and in read-only mode), and creating lists or inventories stays where the dashboard already offers it. The activity quick action is now labeled "View activity".

## 2026-12-31

- A dedicated Products tab now lists your personal base products (including products with no stock) separately from expiry tracking and the shared catalog, with a read-only stock count per product.
- Shopping-list rows no longer show a trailing three-dot menu; their actions live in the long-press/right-click quick actions, and a Select toggle in the list's action dock now enters selection mode.
- Check stock (from the scan screen) looks one product up by barcode or name, read-only: it shows the quantity and soonest expiry you already have registered, or "Not registered", and never adds anything by itself.
- The Expiry mode now opens a standalone expiry view with expiring-soon and expired items, estimated-date review, and expiry registration, without surfacing personal product management.
- The web update banner now appears only when the app code actually changed, not after every redeploy of docs or CI updates.
- Settings now separates Modes, Modules, and Functionality into three distinct sections, each stating what it controls: a mode changes only which surfaces are visible, hiding a module turns off its interface and API access, and Functionality holds the individual toggles.
- Sign in and account linking with Facebook are now enabled in the Beta production build.
- Data export (CSV and JSON) in Settings now works on phones too: the file opens in the system share sheet instead of only downloading in the web app.

## 2026-12-27

- Settings Mode switcher now lets you save up to three custom modes, such as Freezer stock, that open Inventory, Shopping, or Expiry with a saved filter. Deleting a custom mode offers Undo.
- Settings Functionality now lets you choose, reorder, and turn modes on or off and choose the floating mode button edge and start mode. The navigation rail and floating mode button follow that order immediately.
- Compact and medium windows now switch modes with a floating mode button instead of the bottom bar or rail, and the rail starts on expanded windows. Scrolling down tucks the button to an icon peek, and Settings → Functionality can hide it.
- Settings is now a single page: every section (account, appearance, functionality, data and connections, and about) lives in one centered column on all window sizes.
- List filter chips and the sort selector now sit above the search field, rows use consistent 60–64 px spacing with 48 px tap targets, and filtered empty states show how many items exist.
- The dashboard now adapts to the modules you have on: first run hides empty insight tiles, copy names items, dates, and counts, and turning editing modules off keeps stored items, delete, JSON export, and a Settings link.
- A guest who continues with Google now keeps the same account and data. If that Google account already belongs to someone else, the guest session stays and the error is shown.
- Undone consume and discard actions no longer count restored units in waste insights; only units that could not be restored remain in the totals.
- Personal product pages now show household stock batches, history, and a catalog link when the barcode matches a shared product. The catalog lists shared products with household ownership, and a catalog product shows read-only facts with Add to inventory and Shopping list.
- Settings About now opens Open-source licenses, a searchable list of bundled package notices with license-type filters.
- Buttons, chips, and input fields no longer change border thickness on hover or keyboard focus; only the color changes, so nothing shifts while you interact.
- Selection mode actions and the dashboard section headers (My Inventory, Shopping lists) now follow your "action edge" preference from Settings, docking their actions to the side you chose.
- Expiry review and catalog review no longer show a duplicate back arrow when breadcrumbs already give a way back.
- Breadcrumbs now follow the mode path on every window size: compact nested pages show an inline trail, and medium and expanded windows keep a full-width bar with Dashboard, Inventory, Catalog, and My data labels.

## 2026-12-26

- Settings now groups Language and Theme under Appearance and combines What's new and Legal under About, while expiring-soon window steps apply immediately.
- The channel design page now shows the refreshed target screens, including landing, add product, batch expiry, and the products catalog hub.
- Grocery store connections are now visible in Settings → Functionality and Import whenever Loyalty Cards is enabled, so you can link stores without enabling cloud purchase sync.

## 2026-12-24

- New shopping lists can be created without a name; the list title shows as "Shopping list" until you choose a name.
- Manual shopping-list check-offs can be undone from an Undo snackbar, which restores the item and removes the purchase-history entry; receipt and store purchases stay non-reversible from the list.
- Settings Functionality now offers an app mode that changes which navigation, dashboard sections, and quick actions you see without turning features off.
- Each app channel Hosting site now serves a design page and a static Widgetbook catalog for that commit; Widgetbook feedback opens a prefilled GitHub issue instead of email.
- Channel Hosting deploys succeed again, so those design and Widgetbook pages update with the current commit.
- Dashboard Import now opens an Import view that lists receipt scan, barcode, shopping-list paste, catalog pick, grocery-store connections, and Loyalty Cards. Settings Functionality edits the same store connections. Loyalty Cards on the dashboard appear only on a compact layout when a store is connected. Manual loyalty barcodes are no longer offered. Coop purchase history and loyalty codes go through the optional integration server.
- Import now offers Sync purchases when a connected store can deliver purchase history. Accepted lines are saved to inventory, and lines that need a closer look wait on the loyalty review. Leftover manual loyalty cards stored on the device are removed the next time Loyalty Cards load.
- Added Trumf receipt sync across Trumf grocery chains when the optional integration server is configured, plus optional store-backed shelf-life and storage-temperature hints when open product databases do not provide an expiry estimate.
- The Android app now uses the LettMat name, leaf launcher icon, light and dark splash screen, and a Loyalty Cards home-screen shortcut, matching the web app.
- Product expiry scan and add actions now wrap onto the next line on narrow screens instead of overflowing the header row.
- Local and release web builds now stamp a unique service-worker cache id, so a new build replaces the previous cached app on the next load.
- Removing a stored product from a shopping list with the delete icon now keeps it gone after reload, and Undo restores the item.
- The dashboard no longer shows a banner above the Expired section, and opening Settings on wide windows now shows the breadcrumbs bar right away.

## 2026-12-22
- Added native Android home-screen loyalty card widget support (and the shared mobile widget bridge), letting you display saved static EAN-13 barcodes offline on your home screen, cycle between saved cards, jump straight into live rotating QR codes with one tap, and automatically clear widget data when disconnecting a store or signing out.
- Added a unified Loyalty Cards checkout view (`/cards`) with a quick-access dashboard tile and PWA shortcut, letting you save static EAN-13 store barcodes offline on your device, display high-contrast scanner-ready barcodes and expiring QR codes while keeping your screen awake, and fall back to cached offline barcodes when rotating QR codes are temporarily unavailable.
- Grocery integrations on mobile now let you choose between keeping store tokens strictly on your phone (the default) or opting into encrypted server sync after reviewing a plain-language proxy notice, and Web/PWA shows your live server-synced connection status with one-tap disconnect and server token deletion without storing store credentials in the browser.

## 2026-12-20

- The storage entry detail no longer offers editing the product; products are only edited from the product module.
- The dashboard's Expired section now shows a dismissible banner above the expired products.
- Deleting a guest account now removes the sign-in even when the data cleanup fails, and a failed deletion always shows a message instead of doing nothing.
- The multi-scan list now keeps the newest scan visible at the bottom instead of adding it below the fold, and a hard barcode read now suggests the torch, then focus, then manual entry after a few silent seconds.
- Shopping-list select mode no longer paints two checkboxes on every row, and finishing a shopping trip no longer sends free-text entries to the inventory; items that fail to move are named in the result message and stay ticked for a retry.
- A multi-scan commit no longer aborts every remaining row when one barcode fails to save; the result names the failed rows and they stay tappable to retry.

## 2026-12-19

- Bakery and pantry items bought from a shopping list now get an estimated expiry date, same as other categories.
- A barcode no registry knows now shows its scan time in the multi-scan list instead of bare digits, the registration form opens with a prefilled name built from the code and scan time, and the expiry field leads the inventory section when every scanned unit is undated.
- Products you created yourself can now be added to shopping lists and inventories, adjusted in quantity, and re-added from purchase history without errors.
- Web updates now invalidate cached files and the service worker, so Firefox and other browsers load the new version on the next visit.
- Open web tabs now detect a newer deployed version and offer a Refresh banner on every screen, including the landing and login pages.
- Open web tabs no longer reload themselves when a new version is deployed. A newer version now waits until you accept the Refresh banner, so a deployment no longer discards what you are typing.
- Shopping lists, activity, insights, receipt review, and batch expiry can now be switched off from Remote Config, and Settings lets you hide shopping lists, activity, and insights. Turning expiry tracking off also hides expiry dating, OCR, expiring-soon state, and expiry sort and filters. Stored dates stay visible on inventory. Turning inventory off keeps stored inventories and products visible and hides adding, using, moving, and editing them. An open add form or shopping-list picker also closes when that module turns off. An open selection also drops Move when inventory turns off, and confirming or editing a date writes nothing after expiry tracking turns off. Barcode scan hides starting with the expiry date while expiry tracking is off, the dashboard hides registered receipts while receipt scanning is off, and saving a batch expiry or moving stock writes nothing if that module turns off first. An open receipt review, transfer picker, or activity feed also closes when that module turns off, and using stock, reverting activity, or changing a shopping list writes nothing if that module turns off first. Importing into a shopping list, moving stock, using stock from an open quantity sheet, discarding an entry, finishing a barcode add, or finishing a multi-scan also writes nothing if that module turns off first.
- The web update banner no longer applies the status-bar inset twice, and a fullscreen browser window no longer counts as an installed app, so the install option stays visible on desktop.

## 2026-12-18

- The Facebook sign-in button and the Facebook connect option in Settings stay hidden until Facebook sign-in is switched on.
- Adding a product now still saves when the deployed Firestore rules lag behind the app, and save failures appear inside the open form instead of behind it.
- Shopping lists, inventories, and products now use compact headers, so the title and the same controls take less space on phones and wide windows.
- Quick Actions on the dashboard now follow the actions you leave on under Settings, Functionality. Import always stays.
- The dashboard now leads with “Use these soon” for stock in your expiry window, soonest first, and does not put shopping-list suggestions first on that path. The list stays hidden when nothing is in the window, and it never adds those items to a shopping list.
- Android test builds now sign in as a guest on the test backend by using a registered App Check debug token.

## 2026-12-17

- Product registry wording now uses “catalog” consistently (including the Settings review section). Old `/settings/catalogue-review` links still open the review queue.
- Inventory lists no longer duplicate items or leak unassigned stock into a specific location.
- Clearing an expiry date, moving an entry to another inventory, and deleting an entry from its detail view now work reliably and return to the previous view on delete.
- Exporting your data to JSON now serializes timestamps cleanly, signing in with wrong credentials or after too many attempts shows clear error messages, offline barcode scans with a confirmed date no longer double-count stock, and web live barcode scanning now offers multi-scan mode.

## 2026-12-16

- Marking a product as Used or Thrown away now takes from the soonest-expiring batch first (then undated stock), and items whose stock reaches zero stay visible as out of stock after reload.
- Deleting a product, deleting an inventory with its items, bulk-deleting items (with Undo), and reverting an imported receipt now keep your inventory in sync so removed items do not reappear.
- Using, discarding, undoing, or adding an expiry date on a product now updates inventory directly, including items that exist only in inventory.
- Adding products to an inventory, moving bought items from a shopping list, and reviewing estimated dates now read and save directly through the catalog and inventory, and the empty-inventory prompt hides once an inventory holds more than three items.
- Editing an inventory batch expiry date now offers camera expiry scanning alongside the calendar picker on supported devices.
- Deep-linking directly to products, receipts, purchase history, waste, activity, inventories, or shopping lists on the web now keeps the startup loader visible until the destination finishes its first load.
- The dashboard collection add button now shows progress while a collection is being created, expiring and expired insight tiles open sorted by soonest expiry, and shopping list quantity buttons include accessible tooltips.

## 2026-12-12

- Creating an account from a guest session now finishes sign-up, or shows an error you can retry, instead of staying on the sign-up screen.
- Dating stock from the product form or the dashboard saves those units as inventory batches. The catalog entry keeps the name and barcode, and the dashboard talks about stock you have rather than an expiry on the product.
- Opening the terms or privacy notice from a link keeps that notice open, instead of leaving you on the dashboard.
- On a wide window, the language button is named Switch language, and a breadcrumb that returns to a section is named Back to that section.

## 2026-12-10

- List and view buttons now sit together on one edge. In Settings, under Functionality, you can keep them on the trailing edge or move them to the leading edge.
- The inventory list and the dashboard show the units saved in inventory, including a product you just scanned. Deleting an item removes it from the list immediately, and deleting it again does not report an error.
- Registering or scanning a product saves it in your catalog and puts the units in inventory, including a date read from the code.
- Matching a barcode to a receipt line no longer closes leftover units, and confirming an estimated date keeps that line open until you match it. You can pick a receipt line beyond the three suggestions.
- You can suggest a private product for the global registry (an admin reviews it before it is published) or open Open Food Facts to submit it there yourself.
- Quick Actions now sit at the top of the dashboard, so they stay on the first screen on phones.
- The web app is less likely to get stuck on a blank screen after a previous visit, because it waits for the first screen to paint before turning on offline caching.
- Expiry dates now show as plain dates, without the redundant "Estimated:" label.
- Hovering the category and collection filter chips no longer pops up a tooltip that repeats their own label.
- The card-mode button on the inventory page now shares the header line with the sort control instead of sitting alone on its own line.
- On a wide window the dashboard places your inventory and shopping list side by side, and Add Product sits with the inventory. The count of items with estimated dates now sits inside Insights.
- Settings is now the single place for your profile, how the app works, and import and export. On a wide window, language, theme and sign-out sit on the task bar.
- Purchase history lists what you bought from a scanned receipt, and it does not suggest what to buy next.

## 2026-12-08

- The dashboard New Shopping List and New Inventory buttons and the add button on the shopping list and inventory pages now show that they are busy while a create is running.
- Clearing every receipt line held for review means a rescan of the same receipt does not ask again, and tapping save twice no longer adds a receipt twice.
- On the web, the loading screen now stays until the app has finished loading, instead of showing a second loading screen in between. Feature switches also recover from a brief network failure at startup.

## 2026-12-07

- Scanned receipts add the count printed at the start of a line, such as 2 STK or 2x, when the receipt shows no separate quantity; a product name that starts with a number, such as 7 UP, is no longer read as a count.
- Receipt and store purchase lines held back for review can be added later without adding the other lines twice.
- Scanned products get an estimated best-before date from their name when Open Food Facts gives no category.
- You can now hide features you do not use, such as barcode or receipt scanning, in Settings.
- Switching tabs in the navigation bar now opens each section at its home screen instead of restoring an old sub-page.
- Fixed a web error that could occur when closing the terms or privacy notice while the dashboard was opening.
- Tapping a create button several times while it is still working now creates one shopping list, inventory or product instead of several; the button shows that it is busy.
- You now choose whether scanned receipt lines that do not clearly match your products are added, instead of them going straight into your inventory.

## 2026-12-05

- Start registering food from the welcome card. Scan identical packages in quick succession and keep their different expiry dates.
- Expiry estimates remember confirmed dates after you use the last item and count calendar days across clock changes.

## 2026-12-04

- Review estimated dates, match scans to receipt items, or register several products in one camera session.

- Scan a GS1 code to fill the product and its expiry together. When a date is unreadable, the batch expiry flow can estimate it from your history or typical shelf life.

## 2026-12-03
- Deleting several items at once is more reliable and reports how many were deleted, and Activity no longer offers Revert for food from a reverted receipt.
- Hold (or right-click) an item and choose Select to move or delete several at once, with undo.
- Hold (or right-click) an add button to choose how to register products, and a collection card to open it or add to it without opening it.
- Lists are tidier: filters sit below the search field, the sort order is shown in the heading, the dashboard skips zero figures, an empty shopping list takes one line, and the add button for inventories and lists is lighter.
- See what you used and threw away in the last 30 days, how it is changing and what you waste most, on the dashboard, with a week-by-week view.
- New Activity page on the dashboard: see added receipts and used or thrown-away food, and revert them.

## 2026-12-02
- Mark food as "Used" or "Thrown away" from a product, its card (swipe or long-press) or the dashboard, with undo.
- Tick off items on a shopping list and tap Done shopping to move them into your default inventory with estimated expiry dates, or have them move as soon as you check them. Swipe an item to remove it, with undo.
- Add buttons inside text fields, and the save and continue buttons for renaming, changing email and the access code, stay off until you have typed something.
- Boxes, cards and dialogs now share a few standard sizes.

## 2026-11-29
- Fixed: when sign-in fails, you now see why and can try again, also for guest access.
- Links to pages that do not exist now say so and take you home. Signed-out links to a page in the app open it after you sign in.
- Fixed: opening a link to the privacy notice or terms now shows them over the welcome page or your dashboard.
- You can now scan receipts in the web app: take a photo, check the items, and add them.
- Counting a shopping-list item down to zero removes it, with an undo option.
- The add button on inventory and shopping-list pages is back in the lower right corner.
- Dashboard insights take up less space.
- Fixed: the page no longer jumps while a change is being saved.
- Add anything to a shopping list as free text, without creating a product. Quick import does the same.
- Fixed: opening a list from the dashboard now selects its tab, and list pages on phones have a back button and a section name.
- The install banner on the welcome page stays fully visible on phones, pinned to the bottom of the screen.

## 2026-11-28
- FoodSavr is now LettMat, with a new logo, loading screen and welcome page.
- You can try the app as a guest from the welcome page.
- The dashboard is now your home screen, with shortcuts to common tasks.
- Shopping lists have an in-store view, purchase history and quick actions for items.
- Add products by scanning the barcode or the expiry date first.
- Pick common groceries from a list of essentials, and quickly import items into a shopping list.
- Products now have icons.
- Settings are redesigned, and you can export your data as CSV or JSON.
- New accounts start empty, with shortcuts for creating your first lists.
- Larger screens get better spacing and desktop controls.
- Privacy notice, terms and account deletion open as pop-ups.
- You can dismiss banners, including the one for installing the app.
- Fixed: you can recover from denied camera access, and cancel a sign-in window that gets stuck.
- The dashboard shows an overview of your products, expiry dates, shopping lists and receipts.
- Register several expiry dates in one go, or add one from a product.
- See a list of your registered receipts.
- Your own products are now separate from the product registry.
- New inventories and shopping lists are created right away. Click a name to change it.
- Profile and settings are now separate. Sign-out and connected sign-in accounts are in your profile.
- On wide screens, a path at the top replaces the back buttons.
- Scan barcodes in the web app, with help if camera access is blocked.
- Install instructions now fit your browser, including Firefox.
- This list shows what's new. You can find it in settings.

## 2026-11-26
- Changes made offline are saved and synced when you reconnect. Network errors are explained more clearly.
- The app starts in your device's language.
- Screen readers can now name buttons that only show an icon.

## 2026-11-25
- Deleting a collection no longer removes products that are also in other collections.
- You can disconnect store accounts, and each LettMat account keeps its own connections.
- Fixed: settings show the correct theme and app version.

## 2026-11-24
- The dashboard shows expired items above those expiring soon.
- Adding a product by hand suggests an expiry date.
- Without a camera, you can type in barcodes.

## 2026-11-23
- Wide screens have a new layout.
- Fixed: Facebook sign-in shows an error message when it fails.

## 2026-11-22
- Search, sort and filter your products.
- Your preferences follow your account across devices.
- You can delete your account.
- Expiry scanning understands Norwegian labels and dates with only month and year.
- Scanned receipt items are added to your inventory with estimated expiry dates, without duplicates when you scan again.
- Fixed: products with unknown barcodes can be saved.

## 2026-11-21
- You can install the web app on your device.
- Fixed: Google and Facebook sign-in work on web and Android.

## 2026-10-07
- Scan receipts and expiry dates with your camera.
- Reset a forgotten password or change your email address.
- Read the privacy notice and terms in the app.

## 2026-04-28
- Pull down to refresh lists.

## 2026-03-09
- Expiry dates can be estimated from the product category.

## 2026-03-01
- Move around with the new bottom navigation bar, and create, edit and delete your content.
