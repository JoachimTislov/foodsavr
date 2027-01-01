// Adaptive Dashboard (A12) — Ported FoodSavr app design (no giant M3 wrapper
// boxes) + 3 distinct design suggestions for comparison in design/map.html.
// Respects all hard UI invariants: zero dots overflow icons, zero banners,
// Export lives exclusively in Settings, thumb-reach bottom dock on mobile.

function primaryModes(fx, { shopping, expiry, inventory, products = false, empty = false }) {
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
  if (products) {
    modes.push({
      id: 'products',
      label: 'Products',
      icon: 'widgets_outlined',
      selectedIcon: 'widgets',
      count: empty ? null : fx.personalCatalog.length,
      action: 'mode-products',
    });
  }
  if (modes.length >= 2) {
    return [
      { id: 'dashboard', label: 'Dashboard', icon: 'home_outlined', selectedIcon: 'home', action: 'mode-dashboard' },
      ...modes,
    ];
  }
  return modes;
}

const SECONDARY_ACTIVITY = [
  { id: 'activity', label: 'Activity', icon: 'history', selectedIcon: 'history', count: 3, action: 'mode-activity' },
];

// Real FoodSavr DashboardActionButton wrap (Scan filled + Create/Import tonal; Export stays in Settings)
function appQuickActions(c, { receipt }) {
  return c.layout({
    kind: 'row',
    gap: 'item',
    children: [
      receipt
        ? c.button({ kind: 'filled', icon: 'qr_code_scanner', label: 'Scan', action: 'open-scan' })
        : null,
      c.button({ kind: receipt ? 'tonal' : 'filled', icon: 'add_box_outlined', label: 'Create', action: 'add-product' }),
      c.button({ kind: 'tonal', icon: 'playlist_add', label: 'Import', action: 'paste-list' }),
    ].filter(Boolean),
  });
}

// Real FoodSavr ExpiringSoonSection (bold title on canvas + individual ExpiringItemCard rows)
function appExpiringSection(c, fx, limit = 2) {
  return c.section({
    title: 'Expiring soon',
    count: `${fx.expiring.length}`,
    trailing: c.button({ kind: 'text', label: 'All expiry', action: 'mode-expiry' }),
    children: c.list({
      items: fx.expiring.slice(0, limit).map((p) =>
        c.productRow({ ...p, meta: undefined, trailing: 'chevron', action: 'open-product' }),
      ),
    }),
  });
}

// Real FoodSavr DashboardCollectionsSection (bold title on canvas + CollectionCard rows)
function appListsSection(c, fx, { shopping, empty }) {
  return c.section({
    title: 'My lists',
    children: c.list({
      items: [
        c.actionRow({
          icon: 'inventory_2',
          title: 'Kitchen',
          badge: empty ? '0 items' : `${fx.insights.tracked} items`,
          text: empty ? 'Fridge · Pantry · Freezer' : '9 Fridge · 6 Freezer · 9 Pantry',
          action: 'mode-inventory',
        }),
        shopping
          ? c.actionRow({
              icon: 'shopping_cart_outlined',
              title: 'Shopping',
              badge: empty ? '0 items' : `${fx.shoppingList.items.length} to buy`,
              text: empty ? 'Add or paste your list' : 'Egg · Bananer · Kaffe · 4 suggested',
              tone: 'tertiary',
              action: 'mode-shopping',
            })
          : null,
        c.actionRow({
          icon: 'widgets',
          title: 'Products',
          badge: empty ? '0 products' : `${fx.personalCatalog.length} products`,
          text: 'Your base products · read-only stock summary (#1241)',
          action: 'mode-products',
        }),
      ].filter(Boolean),
    }),
  });
}

// Suggestion A: Progressive Disclosure 4-Action Launchpad (clean tiles, zero cramped wrapping)
function suggestionActionHub(c, fx, { shopping, expiry, receipt, empty }) {
  const summary = empty
    ? 'Start your inventory or shopping list'
    : [
        `${fx.insights.tracked} tracked`,
        shopping ? `${fx.shoppingList.items.length} to buy` : null,
        expiry ? `${fx.expiring.length} expiring` : null,
      ]
        .filter(Boolean)
        .join(' · ');

  return c.layout({
    kind: 'stack',
    gap: 'item',
    children: [
      c.actionRow({
        icon: 'inventory_2',
        title: 'Lists',
        badge: empty ? 'Empty' : `${fx.insights.tracked + (shopping ? fx.shoppingList.items.length : 0)} total`,
        text: summary,
        tone: 'primary',
        action: 'mode-inventory',
      }),
      c.layout({
        kind: 'grid',
        cols: { compact: 3, medium: 3, expanded: 3 },
        children: [
          receipt
            ? c.actionRow({
                variant: 'tile',
                icon: 'qr_code_scanner',
                title: 'Scan',
                text: 'Receipt / code',
                noChevron: true,
                action: 'open-scan',
              })
            : null,
          c.actionRow({
            variant: 'tile',
            icon: 'add_circle_outline',
            title: 'Create',
            text: 'Item or list',
            noChevron: true,
            action: 'add-product',
          }),
          c.actionRow({
            variant: 'tile',
            icon: 'playlist_add',
            title: 'Import',
            text: 'Paste list',
            noChevron: true,
            action: 'paste-list',
          }),
        ].filter(Boolean),
      }),
    ],
  });
}

// Suggestion B: Compact InsightTile strip + Use-First (zero top button clutter; actions in thumb dock)
function suggestionGlanceStrip(c, fx) {
  return c.layout({
    kind: 'grid',
    cols: { compact: 2, medium: 3, expanded: 3 },
    spanLast: true,
    children: [
      c.statTile({ icon: 'schedule', value: fx.expiring.length, label: 'Expiring', tone: 'caution', action: 'mode-expiry' }),
      c.statTile({ icon: 'shopping_cart_outlined', value: fx.shoppingList.items.length, label: 'To buy', action: 'mode-shopping' }),
      c.statTile({ icon: 'inventory_2_outlined', value: fx.insights.tracked, label: 'Tracked in Kitchen', action: 'mode-inventory' }),
    ],
  });
}

// Suggestion C: Calm "Today" focus — priority expiry list + horizontal list-jump chips
function suggestionFocusChips(c, fx) {
  return c.layout({
    kind: 'row',
    gap: 'tight',
    children: [
      c.chip({ kind: 'assist', icon: 'inventory_2_outlined', label: 'Inventory', count: fx.insights.tracked, action: 'mode-inventory' }),
      c.chip({ kind: 'assist', icon: 'shopping_cart_outlined', label: 'Shopping', count: fx.shoppingList.items.length, action: 'mode-shopping' }),
      c.chip({ kind: 'assist', icon: 'schedule', label: 'Expiry', count: fx.expiring.length, tonal: true, action: 'mode-expiry' }),
    ],
  });
}

const FULL_VARIANTS = ['medium-light', 'medium-dark', 'compact-light', 'expanded-light'];
const SUGG_VARIANTS = ['compact-light', 'medium-light', 'expanded-light'];
const STD_VARIANTS = ['medium-light', 'compact-light', 'expanded-light'];

export default {
  title: 'Adaptive dashboard variants',
  design: 'A12',
  states: {
    full: { label: 'Ported app design (default)', variant: 'full', variants: FULL_VARIANTS },
    'suggestion-action-hub': { label: 'Suggestion A · Progressive 4-action hub', variant: 'sugg-hub', variants: SUGG_VARIANTS },
    'suggestion-glance-first': { label: 'Suggestion B · Insight strip + bottom dock', variant: 'sugg-glance', variants: SUGG_VARIANTS },
    'suggestion-focus-today': { label: 'Suggestion C · Calm Today focus', variant: 'sugg-today', variants: SUGG_VARIANTS },
    'partial-no-expiry': { label: 'Partial (Expiry & Receipt off)', variant: 'partial', variants: STD_VARIANTS },
    'single-mode-inventory': { label: 'Single mode (Inventory only)', variant: 'single', variants: STD_VARIANTS },
    'all-off-readonly': { label: 'All switchable off (read-only data)', variant: 'readonly', variants: FULL_VARIANTS },
    'empty-first-run': { label: 'Empty first run (modules on)', variant: 'empty-on', variants: STD_VARIANTS },
    'empty-all-off': { label: 'Empty and all modules off', variant: 'empty-off', variants: ['medium-light', 'compact-light'] },
  },
  render({ variant, fx, c }) {
    if (variant === 'full') {
      const modes = primaryModes(fx, { shopping: true, expiry: true, inventory: true, products: true });
      return c.adaptiveShell({
        modes,
        secondaryModes: SECONDARY_ACTIVITY,
        mode: 'dashboard',
        title: 'Dashboard',
        subtitle: 'Monday, 30 November',
        crumbs: [{ label: 'Dashboard' }],
        fabAction: { icon: 'qr_code_scanner', label: 'Scan', action: 'open-scan' },
        actionToggleFab: 'toggle-modes',
        actionSettings: 'open-settings',
        children: [
          appQuickActions(c, { receipt: true }),
          appExpiringSection(c, fx, 2),
          appListsSection(c, fx, { shopping: true, empty: false }),
        ],
      });
    }

    if (variant === 'sugg-hub') {
      const modes = primaryModes(fx, { shopping: true, expiry: true, inventory: true, products: true });
      return c.adaptiveShell({
        modes,
        secondaryModes: SECONDARY_ACTIVITY,
        mode: 'dashboard',
        title: 'Dashboard',
        subtitle: 'Monday, 30 November',
        crumbs: [{ label: 'Dashboard' }],
        fabAction: { icon: 'qr_code_scanner', label: 'Scan', action: 'open-scan' },
        actionToggleFab: 'toggle-modes',
        actionSettings: 'open-settings',
        children: [
          suggestionActionHub(c, fx, { shopping: true, expiry: true, receipt: true, empty: false }),
          appExpiringSection(c, fx, 2),
        ],
      });
    }

    if (variant === 'sugg-glance') {
      const modes = primaryModes(fx, { shopping: true, expiry: true, inventory: true, products: true });
      return c.adaptiveShell({
        modes,
        secondaryModes: SECONDARY_ACTIVITY,
        mode: 'dashboard',
        title: 'Dashboard',
        subtitle: 'Monday, 30 November',
        crumbs: [{ label: 'Dashboard' }],
        fabActions: [
          { icon: 'add', ariaLabel: 'Create item or list', kind: 'tonal', action: 'add-product' },
          { icon: 'qr_code_scanner', label: 'Scan', action: 'open-scan' },
        ],
        actionToggleFab: 'toggle-modes',
        actionSettings: 'open-settings',
        children: [
          suggestionGlanceStrip(c, fx),
          appExpiringSection(c, fx, 3),
          c.section({
            title: 'Shopping',
            count: `${fx.shoppingList.items.length}`,
            trailing: c.button({ kind: 'text', label: 'Open list', action: 'mode-shopping' }),
            children: c.actionRow({
              icon: 'auto_awesome',
              title: '4 suggested before you shop',
              text: 'Lettmelk, Smør, Tortilla, Kyllingfilet',
              tone: 'primary',
              action: 'open-suggestions',
            }),
          }),
        ],
      });
    }

    if (variant === 'sugg-today') {
      const modes = primaryModes(fx, { shopping: true, expiry: true, inventory: true, products: true });
      return c.adaptiveShell({
        modes,
        secondaryModes: SECONDARY_ACTIVITY,
        mode: 'dashboard',
        title: 'Today',
        subtitle: '4 items need attention · 3 to buy',
        crumbs: [{ label: 'Dashboard' }],
        fabAction: { icon: 'qr_code_scanner', label: 'Scan', action: 'open-scan' },
        actionToggleFab: 'toggle-modes',
        actionSettings: 'open-settings',
        children: [
          suggestionFocusChips(c, fx),
          appExpiringSection(c, fx, 4),
        ],
      });
    }

    if (variant === 'partial') {
      const modes = primaryModes(fx, { shopping: true, expiry: false, inventory: true });
      return c.adaptiveShell({
        modes,
        mode: 'dashboard',
        title: 'Dashboard',
        subtitle: '24 products · 3 to buy',
        crumbs: [{ label: 'Dashboard' }],
        fabAction: { icon: 'add', label: 'Create', action: 'add-product' },
        actionToggleFab: 'toggle-modes',
        actionSettings: 'open-settings',
        children: [
          appQuickActions(c, { receipt: false }),
          appListsSection(c, fx, { shopping: true, empty: false }),
        ],
      });
    }

    if (variant === 'single') {
      const modes = primaryModes(fx, { shopping: false, expiry: false, inventory: true });
      return c.adaptiveShell({
        modes,
        mode: 'inventory',
        title: 'Inventory',
        crumbs: [{ label: 'Inventory' }],
        omitTitle: true,
        fabAction: { icon: 'add', label: 'Add', action: 'add-product' },
        actionSettings: 'open-settings',
        children: [
          c.searchFilter({
            placeholder: 'Search inventory',
            filters: [
              { label: 'Fridge', count: 9 },
              { label: 'Freezer', count: 6 },
              { label: 'Pantry', count: 9 },
            ],
            sort: 'Name',
          }),
          c.section({
            title: 'Tracked items',
            count: `${fx.insights.tracked}`,
            children: c.list({
              items: fx.products.slice(0, 5).map((p) => c.productRow({ ...p, days: undefined, trailing: 'chevron', action: 'open-product' })),
            }),
          }),
        ],
      });
    }

    if (variant === 'readonly') {
      return c.adaptiveShell({
        modes: [{ id: 'readonly', label: 'My data', icon: 'inventory_2_outlined', selectedIcon: 'inventory_2' }],
        mode: 'readonly',
        title: 'My data',
        subtitle: '24 stored items · Read-only (manage modules or export in Settings)',
        crumbs: [{ label: 'My data' }],
        actionSettings: 'open-settings',
        children: [
          c.section({
            title: 'Stored items',
            count: `${fx.insights.tracked}`,
            trailing: c.button({ kind: 'text', label: 'Settings', action: 'open-settings' }),
            children: c.list({
              items: fx.products.slice(0, 5).map((p) => c.productRow({ ...p, days: undefined, trailing: 'chevron', action: 'open-product' })),
            }),
          }),
        ],
      });
    }

    if (variant === 'empty-on') {
      const modes = primaryModes(fx, { shopping: true, expiry: true, inventory: true, products: true, empty: true });
      return c.adaptiveShell({
        modes,
        mode: 'dashboard',
        title: 'Dashboard',
        subtitle: '0 items tracked · pick where to start',
        crumbs: [{ label: 'Dashboard' }],
        fabAction: { icon: 'qr_code_scanner', label: 'Scan', action: 'open-scan' },
        actionToggleFab: 'toggle-modes',
        actionSettings: 'open-settings',
        children: [
          suggestionActionHub(c, fx, { shopping: true, expiry: true, receipt: true, empty: true }),
        ],
      });
    }

    return c.adaptiveShell({
      modes: [{ id: 'readonly', label: 'My data', icon: 'inventory_2_outlined', selectedIcon: 'inventory_2' }],
      mode: 'readonly',
      title: 'My data',
      subtitle: '0 stored items · Editing modules are off',
      crumbs: [{ label: 'My data' }],
      actionSettings: 'open-settings',
      children: [
        c.section({
          surface: 'card',
          children: c.statePanel({
            kind: 'empty',
            icon: 'visibility_off',
            title: '0 stored items',
            text: 'Turn Inventory or Shopping back on in Settings to add items, or export your data from Settings.',
            actions: [{ label: 'Open Settings', icon: 'settings_outlined', action: 'open-settings' }],
          }),
        }),
      ],
    });
  },
};
