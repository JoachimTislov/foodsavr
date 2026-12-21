// Single datamodel-driven adaptive shell (A11): one UI that renders whatever
// the data and enabled feature modules imply, switching Dashboard, Shopping,
// Expiry, Inventory and secondary Activity. No radio/tab bar: AppBreadcrumbs
// shows the current mode path and the active list state shows what the user
// is looking at, while the floating mode-fab switches modes on compact/medium
// and the left rail takes over on expanded (840+).
// Composes components only.

function enabledModes(fx, { expiryEmpty = false } = {}) {
  return [
    {
      id: 'dashboard',
      label: 'Dashboard',
      icon: 'home_outlined',
      selectedIcon: 'home',
      action: 'mode-dashboard',
    },
    {
      id: 'shopping',
      label: 'Shopping',
      icon: 'shopping_cart_outlined',
      selectedIcon: 'shopping_cart',
      count: fx.shoppingList.items.length,
      action: 'mode-shopping',
    },
    {
      id: 'expiry',
      label: 'Expiry',
      icon: 'schedule',
      selectedIcon: 'schedule',
      count: expiryEmpty ? null : fx.expiring.length,
      tone: expiryEmpty ? undefined : 'caution',
      action: 'mode-expiry',
    },
    {
      id: 'inventory',
      label: 'Inventory',
      icon: 'inventory_2_outlined',
      selectedIcon: 'inventory_2',
      count: fx.insights.tracked,
      action: 'mode-inventory',
    },
  ];
}

function secondaryModes() {
  return [
    {
      id: 'activity',
      label: 'Activity',
      icon: 'history',
      selectedIcon: 'history',
      count: 3,
      action: 'mode-activity',
    },
  ];
}

function shoppingContent(c, fx) {
  return [
    c.section({
      title: 'To buy',
      count: `${fx.shoppingList.items.length}`,
      trailing: c.button({ kind: 'text', icon: 'content_paste', label: 'Paste a list', action: 'paste-list' }),
      children: [
        c.layout({
          kind: 'row',
          gap: 'item',
          children: [
            c.chip({ kind: 'filter', label: 'All stores', count: 3, selected: true }),
            c.chip({ kind: 'filter', label: 'Rema 1000', count: 2 }),
            c.chip({ kind: 'filter', label: 'Any store', count: 1 }),
          ],
        }),
        c.list({
          items: fx.shoppingList.items.map((item) => c.shoppingRow({ ...item, trailing: 'more', actionCheck: 'check-item' })),
        }),
      ],
    }),
    c.section({
      title: 'Suggested',
      count: `${fx.suggestions.length}`,
      subtitle: 'Rema 1000 receipts & Taco Friday (Fri 4 Dec)',
      trailing: c.button({ kind: 'tonal', icon: 'done_all', label: `Approve all (${fx.suggestions.length})`, action: 'approve-all' }),
      children: c.list({
        items: fx.suggestions.map((s) =>
          c.shoppingRow({
            kind: 'suggested',
            ...s,
            actionApprove: `approve-${s.id}`,
            actionDismiss: `dismiss-${s.id}`,
            actionWhy: `why-${s.id}`,
          }),
        ),
      }),
    }),
  ];
}

function expiryContent(c, fx) {
  const expired = fx.expiring.filter((p) => p.days < 0);
  const soon = fx.expiring.filter((p) => p.days >= 0);
  return [
    c.layout({
      kind: 'spread',
      gap: 'item',
      children: [
        c.layout({
          kind: 'row',
          gap: 'item',
          children: [
            c.chip({ kind: 'filter', label: 'All', count: fx.expiring.length, selected: true }),
            c.chip({ kind: 'filter', label: 'Expired', count: expired.length }),
            c.chip({ kind: 'filter', label: 'Next 3 days', count: soon.length }),
          ],
        }),
        c.chip({ kind: 'select', label: 'Sort: Soonest', icon: 'sort' }),
      ],
    }),
    c.section({
      title: 'Expired',
      count: `${expired.length}`,
      children: c.list({
        items: expired.map((p) => c.productRow({ ...p, trailing: 'more', action: 'open-product' })),
      }),
    }),
    c.section({
      title: 'Expiring soon',
      count: `${soon.length}`,
      subtitle: 'through Thu 3 Dec',
      children: c.list({
        items: soon.map((p) => c.productRow({ ...p, trailing: 'more', action: 'open-product' })),
      }),
    }),
  ];
}

function expiryEmptyContent(c) {
  return [
    c.section({
      children: c.statePanel({
        kind: 'empty',
        icon: 'event',
        title: 'No items expiring through Thu 3 Dec',
        text: 'All 24 tracked items have later dates or no expiry set.',
        actions: [{ label: 'Register expiry', icon: 'event', action: 'register-expiry' }],
      }),
    }),
  ];
}

function inventoryContent(c, fx) {
  return [
    c.section({
      title: 'Tracked items',
      count: `${fx.insights.tracked}`,
      children: [
        c.searchFilter({
          placeholder: 'Search inventory',
          filters: [
            { label: 'Fridge', count: 9 },
            { label: 'Freezer', count: 6 },
            { label: 'Pantry', count: 9 },
          ],
          sort: 'Expiry',
        }),
        c.list({
          items: fx.products.map((p) =>
            c.productRow({
              ...p,
              trailing: 'more',
              action: 'open-product',
              actionExpiry: 'add-expiry',
            }),
          ),
          footer: c.button({ kind: 'text', label: `Show all ${fx.insights.tracked}`, action: 'show-all' }),
        }),
      ],
    }),
  ];
}

function activityContent(c) {
  return [
    c.section({
      title: 'Recent changes',
      count: '3',
      subtitle: 'Mon 30 Nov – Sat 28 Nov',
      children: [
        c.actionRow({
          icon: 'receipt_long',
          title: 'Added 11 items from Rema 1000',
          text: 'Today, 17:42 · 8 Fridge, 3 Pantry · Revert available',
          action: 'revert-receipt',
        }),
        c.actionRow({
          icon: 'check_box',
          title: 'Bought Egg (12 pc) -> Fridge',
          text: 'Yesterday, 19:15 · Checked off in Shopping',
          action: 'revert-buy',
        }),
        c.actionRow({
          icon: 'delete_outline',
          title: 'Marked Kyllingfilet 400 g as thrown away',
          text: 'Sat 28 Nov · Counted in November waste',
          action: 'revert-discard',
        }),
      ],
    }),
  ];
}

function headerSpec(mode, c, fx, size, empty) {
  const wide = size !== 'compact';
  if (mode === 'shopping') {
    return {
      title: 'Shopping',
      subtitle: 'Egg, Bananer, Kaffe · 4 suggested from receipts & meals',
      crumbs: [{ label: 'Dashboard', action: 'mode-dashboard' }, { label: 'Shopping' }],
      headerActions: wide
        ? [
            c.button({ kind: 'outlined', icon: 'document_scanner', label: 'Scan receipt', action: 'scan-receipt' }),
            c.button({ icon: 'add', label: 'Add item', action: 'add-item' }),
          ]
        : c.button({ icon: 'add', label: 'Add item', action: 'add-item' }),
    };
  }
  if (mode === 'expiry') {
    return {
      title: 'Expiry',
      subtitle: empty ? '0 expired · 0 expiring through Thu 3 Dec' : 'Kyllingfilet expired · Lettmelk today · Kjøttdeig tomorrow',
      crumbs: [{ label: 'Dashboard', action: 'mode-dashboard' }, { label: 'Expiry' }],
      headerActions: empty ? null : c.button({ icon: 'event', label: 'Register expiry', action: 'register-expiry' }),
    };
  }
  if (mode === 'activity') {
    return {
      title: 'Activity',
      subtitle: '3 recent stock and list changes · Last: Rema 1000 (17:42)',
      crumbs: [{ label: 'Dashboard', action: 'mode-dashboard' }, { label: 'Activity' }],
      headerActions: null,
    };
  }
  return {
    title: 'Inventory',
    subtitle: '24 items · 9 Fridge · 6 Freezer · 9 Pantry',
    crumbs: [{ label: 'Dashboard', action: 'mode-dashboard' }, { label: 'Inventory' }],
    headerActions: wide
      ? [
          c.button({ kind: 'outlined', icon: 'document_scanner', label: 'Scan receipt', action: 'scan-receipt' }),
          c.button({ icon: 'add', label: 'Add product', action: 'add-product' }),
        ]
      : c.button({ icon: 'document_scanner', label: 'Scan receipt', action: 'scan-receipt' }),
  };
}

const MODE_VARIANTS = ['medium-light', 'medium-dark', 'compact-light', 'expanded-light'];

export default {
  title: 'Adaptive mode shell',
  design: 'A11',
  states: {
    shopping: { label: 'Shopping mode', mode: 'shopping', variants: MODE_VARIANTS },
    expiry: { label: 'Expiry mode', mode: 'expiry', variants: MODE_VARIANTS },
    'expiry-empty': { label: 'Expiry mode (empty)', mode: 'expiry', empty: true, variants: ['medium-light', 'compact-light'] },
    inventory: { label: 'Inventory mode', mode: 'inventory', variants: MODE_VARIANTS },
    activity: { label: 'Activity mode (secondary)', mode: 'activity', variants: ['medium-light', 'compact-light', 'expanded-light'] },
    'switcher-open': {
      label: 'Mode switcher FAB open',
      mode: 'shopping',
      fabOpen: true,
      fit: true,
      variants: ['medium-light', 'medium-dark', 'compact-light'],
    },
  },
  render({ mode, fabOpen, empty, fx, c, size }) {
    const modes = enabledModes(fx, { expiryEmpty: mode === 'expiry' && !!empty });
    const sec = secondaryModes();
    const head = headerSpec(mode, c, fx, size, !!empty);
    const children =
      mode === 'shopping'
        ? shoppingContent(c, fx)
        : mode === 'expiry'
          ? empty
            ? expiryEmptyContent(c)
            : expiryContent(c, fx)
          : mode === 'activity'
            ? activityContent(c)
            : inventoryContent(c, fx);
    return c.adaptiveShell({
      modes,
      secondaryModes: sec,
      mode,
      title: head.title,
      subtitle: head.subtitle,
      crumbs: head.crumbs,
      headerActions: head.headerActions,
      fabOpen: !!fabOpen,
      actionToggleFab: 'toggle-modes',
      actionSettings: 'open-settings',
      children,
    });
  },
};
