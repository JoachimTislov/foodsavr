// Adaptive mode shell (A11): Ported FoodSavr app design (no giant outer M3
// wrapper boxes; crisp canvas controls + individual FoodSavr cards) plus two
// layout suggestions: dense ProductCardCompact inventory & inline-suggestion
// shopping with quantity steppers.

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
    {
      id: 'products',
      label: 'Products',
      icon: 'widgets_outlined',
      selectedIcon: 'widgets',
      count: fx.personalCatalog.length,
      action: 'mode-products',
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
    c.layout({
      kind: 'spread',
      gap: 'item',
      children: [
        c.chip({ kind: 'select', icon: 'storefront', label: 'All stores (3)', action: 'pick-store' }),
        c.button({ kind: 'text', icon: 'playlist_add', label: 'Add list', action: 'add-list' }),
      ],
    }),
    c.actionRow({
      icon: 'auto_awesome',
      title: `${fx.suggestions.length} suggested before you shop`,
      text: 'Lettmelk, Smør, Tortilla, Kyllingfilet · Review',
      tone: 'primary',
      action: 'open-suggestions',
    }),
    c.section({
      title: 'To buy',
      count: `${fx.shoppingList.items.length}`,
      children: c.list({
        items: fx.shoppingList.items.map((item) => c.shoppingRow({ ...item, actionCheck: 'check-item' })),
      }),
    }),
  ];
}

function shoppingInlineSuggestContent(c, fx) {
  return [
    c.layout({
      kind: 'row',
      gap: 'tight',
      children: [
        c.chip({ kind: 'select', icon: 'storefront', label: 'All stores (3)', action: 'pick-store' }),
        c.chip({ kind: 'assist', icon: 'auto_awesome', label: `${fx.suggestions.length} suggested`, tonal: true, action: 'open-suggestions' }),
        c.button({ kind: 'text', icon: 'playlist_add', label: 'Add list', action: 'add-list' }),
      ],
    }),
    c.section({
      title: 'To buy',
      count: `${fx.shoppingList.items.length}`,
      children: c.list({
        items: fx.shoppingList.items.map((item, idx) =>
          c.shoppingRow({ ...item, stepper: true, count: idx === 0 ? 2 : 1, actionCheck: 'check-item' }),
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
          gap: 'tight',
          children: [
            c.chip({ kind: 'filter', label: 'All', count: fx.expiring.length, selected: true }),
            c.chip({ kind: 'filter', label: 'Expired', count: expired.length }),
            c.chip({ kind: 'filter', label: 'Next 3d', count: soon.length }),
          ],
        }),
        c.chip({ kind: 'select', label: 'Soonest', icon: 'sort' }),
      ],
    }),
    c.section({
      title: 'Expired',
      count: `${expired.length}`,
      children: c.list({
        items: expired.map((p) => c.productRow({ ...p, trailing: 'chevron', action: 'open-product' })),
      }),
    }),
    c.section({
      title: 'Expiring soon',
      count: `${soon.length}`,
      subtitle: 'through Thu 3 Dec',
      children: c.list({
        items: soon.map((p) => c.productRow({ ...p, trailing: 'chevron', action: 'open-product' })),
      }),
    }),
  ];
}

function expiryEmptyContent(c) {
  return [
    c.section({
      surface: 'card',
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

function inventoryContent(c, fx, { compactDense = false } = {}) {
  return [
    c.searchFilter({
      placeholder: 'Search inventory',
      filters: [
        { label: 'Fridge', count: 9 },
        { label: 'Freezer', count: 6 },
        { label: 'Pantry', count: 9 },
      ],
      sort: 'Expiry',
    }),
    c.section({
      title: 'Tracked items',
      count: `${fx.insights.tracked}`,
      trailing: compactDense ? c.text({ kind: 'caption', muted: true, text: 'Compact view' }) : null,
      children: c.list({
        tight: compactDense,
        items: fx.products.map((p) =>
          c.productRow({
            ...p,
            density: compactDense ? 'compact' : undefined,
            qtyBadge: compactDense ? 'x1' : undefined,
            meta: compactDense ? p.location : p.meta,
            location: compactDense ? undefined : p.location,
            trailing: compactDense ? undefined : 'chevron',
            action: 'open-product',
            actionExpiry: 'add-expiry',
          }),
        ),
        footer: c.button({ kind: 'text', label: `Show all ${fx.insights.tracked}`, action: 'show-all' }),
      }),
    }),
  ];
}

// Products mode (#1241): owned base products incl. zero-stock, with search
// and a category filter. Rows carry a read-only stock-unit badge only — no
// expiry dates, no expiry-status filters, no batch editing.
function productsContent(c, fx) {
  const items = fx.personalCatalog;
  const categories = [...new Set(items.map((p) => p.category))].sort();
  return [
    c.searchFilter({
      placeholder: 'Search products',
      filters: [
        { label: 'All', count: items.length, selected: true },
        ...categories.map((cat) => ({ label: cat, count: items.filter((p) => p.category === cat).length })),
      ],
      sort: 'Name',
    }),
    c.section({
      title: 'My products',
      count: `${items.length}`,
      subtitle: 'Base products you own · stock summary only',
      children: c.list({
        items: items.map((p) =>
          c.productRow({
            name: p.name,
            glyph: p.glyph,
            meta: [p.brand, p.category, p.barcode].filter(Boolean).join(' · '),
            qtyBadge: p.stockUnits > 0 ? `x${p.stockUnits}` : 'No stock',
            trailing: 'chevron',
            action: 'open-product',
          }),
        ),
      }),
    }),
  ];
}

function activityContent(c) {
  return [
    c.section({
      title: 'Recent changes',
      count: '3',
      subtitle: 'Mon 30 Nov – Sat 28 Nov',
      children: c.list({
        items: [
          c.actionRow({
            icon: 'receipt_long',
            title: 'Added 11 items from Rema 1000',
            text: 'Today, 17:42 · 8 Fridge, 3 Pantry · Revert available',
            action: 'revert-receipt',
          }),
          c.actionRow({
            icon: 'check_box',
            title: 'Bought Egg (12 pc) → Fridge',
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
    }),
  ];
}

function shellSpec(mode, c, size, empty) {
  const wide = size === 'expanded';
  if (mode === 'shopping') {
    return {
      title: 'Shopping',
      crumbs: [{ label: 'Dashboard', action: 'mode-dashboard' }, { label: 'Shopping' }],
      headerActions: wide ? [c.button({ icon: 'add', label: 'Add item', action: 'add-item' })] : null,
      fabAction: { icon: 'add', ariaLabel: 'Add item', action: 'add-item' },
    };
  }
  if (mode === 'expiry') {
    return {
      title: 'Expiry',
      crumbs: [{ label: 'Dashboard', action: 'mode-dashboard' }, { label: 'Expiry' }],
      headerActions: wide && !empty ? [c.button({ icon: 'qr_code_scanner', label: 'Scan / date', action: 'register-expiry' })] : null,
      fabAction: empty ? null : { icon: 'qr_code_scanner', label: 'Scan', action: 'register-expiry' },
    };
  }
  if (mode === 'products') {
    return {
      title: 'Products',
      crumbs: [{ label: 'Dashboard', action: 'mode-dashboard' }, { label: 'Products' }],
      headerActions: wide ? [c.button({ icon: 'add', label: 'Add product', action: 'add-product' })] : null,
      fabAction: { icon: 'add', label: 'Add product', action: 'add-product' },
    };
  }
  if (mode === 'activity') {
    return {
      title: 'Activity',
      crumbs: [{ label: 'Dashboard', action: 'mode-dashboard' }, { label: 'Activity' }],
      headerActions: null,
      fabAction: null,
    };
  }
  return {
    title: 'Inventory',
    crumbs: [{ label: 'Dashboard', action: 'mode-dashboard' }, { label: 'Inventory' }],
    headerActions: wide
      ? [
          c.button({ kind: 'outlined', icon: 'qr_code_scanner', label: 'Barcode', action: 'scan-barcode' }),
          c.button({ icon: 'document_scanner', label: 'Receipt', action: 'scan-receipt' }),
        ]
      : null,
    fabAction: { icon: 'qr_code_scanner', label: 'Scan', action: 'open-scan' },
  };
}

const MODE_VARIANTS = ['medium-light', 'medium-dark', 'compact-light', 'expanded-light'];
const SUGG_VARIANTS = ['compact-light', 'medium-light', 'expanded-light'];

export default {
  title: 'Adaptive mode shell',
  design: 'A11',
  states: {
    shopping: { label: 'Shopping mode (ported app)', mode: 'shopping', variants: MODE_VARIANTS },
    'shopping-inline-suggest': { label: 'Suggestion · Inline suggest pill + steppers', mode: 'shopping', inlineSuggest: true, variants: SUGG_VARIANTS },
    expiry: { label: 'Expiry mode (ported app)', mode: 'expiry', variants: MODE_VARIANTS },
    'expiry-empty': { label: 'Expiry mode (empty)', mode: 'expiry', empty: true, variants: ['medium-light', 'compact-light'] },
    inventory: { label: 'Inventory mode (ported app)', mode: 'inventory', variants: MODE_VARIANTS },
    products: { label: 'Products mode (personal base products, #1241)', mode: 'products', variants: MODE_VARIANTS },
    'inventory-compact-app': { label: 'Suggestion · Dense ProductCardCompact', mode: 'inventory', compactDense: true, variants: SUGG_VARIANTS },
    activity: { label: 'Activity mode (secondary)', mode: 'activity', variants: ['medium-light', 'compact-light', 'expanded-light'] },
    'switcher-open': {
      label: 'Mode switcher FAB open',
      mode: 'shopping',
      fabOpen: true,
      fit: true,
      variants: ['medium-light', 'medium-dark', 'compact-light'],
    },
  },
  render({ mode, fabOpen, empty, compactDense, inlineSuggest, fx, c, size }) {
    const modes = enabledModes(fx, { expiryEmpty: mode === 'expiry' && !!empty });
    const sec = secondaryModes();
    const spec = shellSpec(mode, c, size, !!empty);
    const children =
      mode === 'shopping'
        ? inlineSuggest
          ? shoppingInlineSuggestContent(c, fx)
          : shoppingContent(c, fx)
        : mode === 'expiry'
          ? empty
            ? expiryEmptyContent(c)
            : expiryContent(c, fx)
          : mode === 'products'
            ? productsContent(c, fx)
            : mode === 'activity'
              ? activityContent(c)
              : inventoryContent(c, fx, { compactDense: !!compactDense });
    return c.adaptiveShell({
      modes,
      secondaryModes: sec,
      mode,
      title: spec.title,
      omitTitle: true,
      crumbs: spec.crumbs,
      headerActions: spec.headerActions,
      fabAction: spec.fabAction,
      fabOpen: !!fabOpen,
      actionToggleFab: 'toggle-modes',
      actionSettings: 'open-settings',
      children,
    });
  },
};
