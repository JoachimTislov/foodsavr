// Adaptive default Dashboard (A12): one root view that dynamically composes
// breadcrumbs, insights, sections and actions from the datamodel and resolved
// ADR 0008 feature modules, degrading cleanly down to read-only stored items
// and export/delete when every switchable module is off. Uses concrete,
// item-grounded copy rather than generic filler.
// Composes components only.

function primaryModes(fx, { shopping, expiry, inventory, empty }) {
  const modes = [];
  if (shopping) {
    modes.push({
      id: 'shopping',
      label: 'Shopping',
      icon: 'shopping_cart_outlined',
      selectedIcon: 'shopping_cart',
      count: empty ? null : fx.shoppingList.items.length,
      action: 'mode-shopping',
    });
  }
  if (expiry) {
    modes.push({
      id: 'expiry',
      label: 'Expiry',
      icon: 'schedule',
      selectedIcon: 'schedule',
      count: empty ? null : fx.expiring.length,
      tone: empty ? undefined : 'caution',
      action: 'mode-expiry',
    });
  }
  if (inventory) {
    modes.push({
      id: 'inventory',
      label: 'Inventory',
      icon: 'inventory_2_outlined',
      selectedIcon: 'inventory_2',
      count: empty ? null : fx.insights.tracked,
      action: 'mode-inventory',
    });
  }
  // Only include Dashboard as a peer mode when >= 2 functional modes exist.
  if (modes.length >= 2) {
    return [
      { id: 'dashboard', label: 'Dashboard', icon: 'home_outlined', selectedIcon: 'home', action: 'mode-dashboard' },
      ...modes,
    ];
  }
  return modes;
}

function insightsStrip(c, fx, { expiry, shopping, autoShopping, receipt }) {
  const tiles = [];
  if (expiry) {
    tiles.push(
      c.statTile({ label: 'Expiring', value: fx.insights.expiring, icon: 'schedule', tone: 'caution', hint: 'Lettmelk today, Kjøttdeig tomorrow', action: 'mode-expiry' }),
      c.statTile({ label: 'Expired', value: fx.insights.expired, icon: 'error_outline', tone: 'error', hint: 'Kyllingfilet (yesterday)', action: 'mode-expiry' }),
    );
  }
  tiles.push(
    c.statTile({ label: 'Tracked', value: fx.insights.tracked, icon: 'inventory_2', hint: '9 Fridge · 6 Freezer · 9 Pantry', action: 'mode-inventory' }),
  );
  if (shopping) {
    tiles.push(
      c.statTile({
        label: 'To buy',
        value: fx.shoppingList.items.length,
        icon: 'shopping_cart',
        hint: autoShopping ? '+ 4 suggested' : 'Egg, Bananer, Kaffe',
        action: 'mode-shopping',
      }),
    );
  }
  if (receipt) {
    tiles.push(
      c.statTile({ label: 'Receipts', value: fx.insights.receipts, icon: 'receipt_long', hint: 'Rema 1000 · Thu', action: 'open-receipts' }),
    );
  }
  const n = tiles.length;
  return c.layout({
    kind: 'grid',
    cols: { compact: Math.min(2, n), medium: n, expanded: n },
    spanLast: n % 2 === 1,
    children: tiles,
  });
}

function expiringSection(c, fx) {
  return c.section({
    title: 'Use first',
    count: `${fx.expiring.length}`,
    subtitle: 'expired and through Thu 3 Dec',
    trailing: c.button({ kind: 'text', label: 'Open Expiry', action: 'mode-expiry' }),
    children: c.list({
      items: fx.expiring.slice(0, 3).map((p) => c.productRow({ ...p, trailing: 'chevron', action: 'open-product' })),
    }),
  });
}

function shoppingSection(c, fx, { autoShopping }) {
  const children = [];
  if (autoShopping) {
    children.push(
      c.actionRow({
        icon: 'auto_awesome',
        title: `${fx.suggestions.length} suggested items`,
        text: 'Lettmelk, Smør, Tortilla, Kyllingfilet',
        tone: 'primary',
        action: 'mode-shopping',
      }),
    );
  }
  children.push(
    c.list({
      items: fx.shoppingList.items.map((item) => c.shoppingRow({ ...item, actionCheck: 'check-item' })),
    }),
  );
  return c.section({
    title: 'To buy',
    count: `${fx.shoppingList.items.length}`,
    trailing: c.button({ kind: 'text', label: 'Open Shopping', action: 'mode-shopping' }),
    children,
  });
}

function inventoryPreviewSection(c, fx, { expiry, readOnly, fullList, skipExpiring = false, title = 'Inventory' }) {
  const pool = skipExpiring ? fx.products.filter((p) => p.days === null || p.days > 3) : fx.products;
  const items = fullList ? pool : pool.slice(0, 4);
  const children = [];
  if (!readOnly) {
    children.push(
      c.searchFilter({
        placeholder: 'Search inventory',
        filters: [
          { label: 'Fridge', count: 9 },
          { label: 'Freezer', count: 6 },
          { label: 'Pantry', count: 9 },
        ],
        sort: expiry ? 'Expiry' : 'Name',
      }),
    );
  }
  children.push(
    c.list({
      items: items.map((p) =>
        c.productRow({
          ...p,
          // When expiryTracking is off or readOnly, stored dates stay visible without write controls.
          days: p.days === null && (!expiry || readOnly) ? undefined : p.days,
          trailing: readOnly ? 'more' : 'chevron',
          action: readOnly ? undefined : 'open-product',
          actionExpiry: expiry && !readOnly ? 'add-expiry' : undefined,
        }),
      ),
      footer: fullList ? null : c.button({ kind: 'text', label: `Show all ${fx.insights.tracked}`, action: 'mode-inventory' }),
    }),
  );
  return c.section({
    title,
    count: `${fx.insights.tracked}`,
    subtitle: readOnly ? 'Read-only · Delete still available' : undefined,
    trailing: fullList || readOnly ? undefined : c.button({ kind: 'text', label: 'Open Inventory', action: 'mode-inventory' }),
    children,
  });
}

function activitySection(c) {
  return c.section({
    title: 'Recent changes',
    count: '2',
    trailing: c.button({ kind: 'text', label: 'Open Activity', action: 'mode-activity' }),
    children: [
      c.actionRow({
        icon: 'receipt_long',
        title: 'Added 11 items from Rema 1000',
        text: 'Today, 17:42 · 8 Fridge, 3 Pantry · Revert available',
        action: 'mode-activity',
      }),
      c.actionRow({
        icon: 'check_box',
        title: 'Bought Egg (12 pc) -> Fridge',
        text: 'Yesterday, 19:15 · Checked off in Shopping',
        action: 'mode-activity',
      }),
    ],
  });
}

function portabilitySection(c) {
  return c.section({
    title: 'Export or erase',
    children: [
      c.actionRow({
        icon: 'download',
        title: 'Export stored data (JSON)',
        text: '24 inventory items and recorded history',
        tone: 'primary',
        action: 'export-data',
      }),
      c.actionRow({
        icon: 'delete_outline',
        title: 'Delete account data',
        text: 'Permanently erase all stored items and history',
        action: 'delete-data',
      }),
    ],
  });
}

function emptyFirstRunSections(c, { receipt, shopping }) {
  return [
    c.section({
      title: 'Inventory',
      children: [
        c.statePanel({
          kind: 'empty',
          icon: 'kitchen',
          title: '0 items in inventory',
          text: 'Scan a Rema 1000 or Coop receipt, pick everyday staples, or add one item.',
        }),
        receipt
          ? c.actionRow({
              icon: 'document_scanner',
              title: 'Scan a receipt',
              text: 'Reads items and suggests Fridge, Freezer or Pantry',
              tone: 'primary',
              action: 'scan-receipt',
            })
          : null,
        c.actionRow({
          icon: 'checklist',
          title: 'Pick everyday staples',
          text: 'Milk, eggs, bread, butter and cheese',
          action: 'add-product',
        }),
        c.actionRow({
          icon: 'add',
          title: 'Add one product',
          text: 'Scan a barcode or type a name',
          action: 'add-product',
        }),
      ],
    }),
    shopping
      ? c.section({
          title: 'Shopping',
          children: [
            c.actionRow({
              icon: 'content_paste',
              title: 'Paste a shopping list',
              text: 'Import lines from Notes, Keep or a message',
              action: 'paste-list',
            }),
            c.actionRow({
              icon: 'add_shopping_cart',
              title: 'Add first shopping item',
              text: 'Build your list manually',
              action: 'mode-shopping',
            }),
          ],
        })
      : null,
  ];
}

const FULL_VARIANTS = ['medium-light', 'medium-dark', 'compact-light', 'expanded-light'];
const STD_VARIANTS = ['medium-light', 'compact-light', 'expanded-light'];

export default {
  title: 'Adaptive dashboard variants',
  design: 'A12',
  states: {
    full: { label: 'All core modules on', variant: 'full', variants: FULL_VARIANTS },
    'partial-no-expiry': { label: 'Partial (Expiry & Receipt off)', variant: 'partial', variants: STD_VARIANTS },
    'single-mode-inventory': { label: 'Single mode (Inventory only)', variant: 'single', variants: STD_VARIANTS },
    'all-off-readonly': { label: 'All switchable off (read-only data)', variant: 'readonly', variants: FULL_VARIANTS },
    'empty-first-run': { label: 'Empty first run (modules on)', variant: 'empty-on', variants: STD_VARIANTS },
    'empty-all-off': { label: 'Empty and all modules off', variant: 'empty-off', variants: ['medium-light', 'compact-light'] },
  },
  render({ variant, fx, c, size }) {
    const wide = size !== 'compact';

    if (variant === 'full') {
      const modes = primaryModes(fx, { shopping: true, expiry: true, inventory: true });
      const secondaryModes = [
        { id: 'activity', label: 'Activity', icon: 'history', selectedIcon: 'history', count: 3, action: 'mode-activity' },
      ];
      return c.adaptiveShell({
        modes,
        secondaryModes,
        mode: 'dashboard',
        title: 'Dashboard',
        subtitle: 'Kyllingfilet expired · Lettmelk today · 3 to buy',
        crumbs: [{ label: 'Dashboard' }],
        headerActions: wide
          ? [
              c.button({ kind: 'outlined', icon: 'add', label: 'Add product', action: 'add-product' }),
              c.button({ icon: 'document_scanner', label: 'Scan receipt', action: 'scan-receipt' }),
            ]
          : c.button({ icon: 'document_scanner', label: 'Scan receipt', action: 'scan-receipt' }),
        actionToggleFab: 'toggle-modes',
        actionSettings: 'open-settings',
        children: [
          insightsStrip(c, fx, { expiry: true, shopping: true, autoShopping: true, receipt: true }),
          expiringSection(c, fx),
          shoppingSection(c, fx, { autoShopping: true }),
          inventoryPreviewSection(c, fx, { expiry: true, readOnly: false, fullList: false, skipExpiring: true }),
          activitySection(c),
        ],
      });
    }

    if (variant === 'partial') {
      // expiryTracking, receiptScan, autoShoppingList, activity are OFF.
      const modes = primaryModes(fx, { shopping: true, expiry: false, inventory: true });
      return c.adaptiveShell({
        modes,
        mode: 'dashboard',
        title: 'Dashboard',
        subtitle: '24 items in Fridge, Freezer & Pantry · 3 to buy',
        crumbs: [{ label: 'Dashboard' }],
        headerActions: c.button({ icon: 'add', label: 'Add product', action: 'add-product' }),
        actionToggleFab: 'toggle-modes',
        actionSettings: 'open-settings',
        children: [
          insightsStrip(c, fx, { expiry: false, shopping: true, autoShopping: false, receipt: false }),
          shoppingSection(c, fx, { autoShopping: false }),
          inventoryPreviewSection(c, fx, { expiry: false, readOnly: false, fullList: false }),
        ],
      });
    }

    if (variant === 'single') {
      // Only inventory is ON -> switcher collapses away; Dashboard becomes Inventory directly.
      const modes = primaryModes(fx, { shopping: false, expiry: false, inventory: true });
      return c.adaptiveShell({
        modes,
        mode: 'inventory',
        title: 'Inventory',
        subtitle: '24 items · 9 Fridge · 6 Freezer · 9 Pantry',
        crumbs: [{ label: 'Inventory' }],
        headerActions: c.button({ icon: 'add', label: 'Add product', action: 'add-product' }),
        actionSettings: 'open-settings',
        children: [inventoryPreviewSection(c, fx, { expiry: false, readOnly: false, fullList: true, title: 'Tracked items' })],
      });
    }

    if (variant === 'readonly') {
      // All switchable modules OFF; read-only items + export/delete stay available (ADR 0008).
      return c.adaptiveShell({
        modes: [{ id: 'readonly', label: 'My data', icon: 'inventory_2_outlined', selectedIcon: 'inventory_2' }],
        mode: 'readonly',
        title: 'My data',
        subtitle: '24 stored items · Read-only',
        crumbs: [{ label: 'My data' }],
        actionSettings: 'open-settings',
        banner: c.banner({
          kind: 'offline',
          icon: 'visibility_off',
          title: 'Editing modules are off',
          text: 'Showing 24 stored items read-only. Delete and JSON export remain enabled.',
          actionLabel: 'Manage modules in Settings',
          action: 'open-settings',
          actionDismiss: 'dismiss-banner',
        }),
        children: [
          inventoryPreviewSection(c, fx, { expiry: false, readOnly: true, fullList: true, title: 'Stored items' }),
          portabilitySection(c),
        ],
      });
    }

    if (variant === 'empty-on') {
      const modes = primaryModes(fx, { shopping: true, expiry: true, inventory: true, empty: true });
      return c.adaptiveShell({
        modes,
        mode: 'dashboard',
        title: 'Dashboard',
        subtitle: '0 items tracked · 0 to buy',
        crumbs: [{ label: 'Dashboard' }],
        actionToggleFab: 'toggle-modes',
        actionSettings: 'open-settings',
        children: emptyFirstRunSections(c, { receipt: true, shopping: true }),
      });
    }

    // Worst-case floor: zero data AND all switchable modules off.
    return c.adaptiveShell({
      modes: [{ id: 'readonly', label: 'My data', icon: 'inventory_2_outlined', selectedIcon: 'inventory_2' }],
      mode: 'readonly',
      title: 'My data',
      subtitle: '0 stored items · Read-only',
      crumbs: [{ label: 'My data' }],
      actionSettings: 'open-settings',
      children: [
        c.section({
          children: c.statePanel({
            kind: 'empty',
            icon: 'visibility_off',
            title: '0 stored items · Editing modules are off',
            text: 'Turn Inventory or Shopping back on in Settings to add items, or export your account archive.',
            actions: [
              { label: 'Open Settings', icon: 'settings_outlined', action: 'open-settings' },
              { kind: 'outlined', label: 'Export data (JSON)', icon: 'download', action: 'export-data' },
            ],
          }),
        }),
      ],
    });
  },
};
