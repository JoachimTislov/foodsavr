// A5: Review receipt — combines develop's compact single-screen focus on
// uncertain lines with target's Fix/Skip sheet and sticky thumb-reach bottom
// confirmation bar. Zero banners, breadcrumbs replace title, no long scroll.

const MODES = [
  { id: 'dashboard', label: 'Dashboard', icon: 'dashboard_outlined', selectedIcon: 'dashboard', action: 'mode-dashboard' },
  { id: 'shopping', label: 'Shopping', icon: 'shopping_cart_outlined', selectedIcon: 'shopping_cart', count: 3, action: 'mode-shopping' },
  { id: 'expiry', label: 'Expiry', icon: 'schedule', selectedIcon: 'schedule', count: 3, tone: 'caution', action: 'mode-expiry' },
  { id: 'inventory', label: 'Inventory', icon: 'inventory_2_outlined', selectedIcon: 'inventory_2', count: 24, action: 'mode-inventory' },
];

const SECONDARY_MODES = [
  { id: 'activity', label: 'Activity', icon: 'history', selectedIcon: 'history', action: 'mode-activity' },
  { id: 'catalog', label: 'Catalog', icon: 'public', selectedIcon: 'public', action: 'mode-catalog' },
];

function line(c, l, overrides = {}) {
  const v = { ...l, ...overrides };
  return c.receiptLine({
    ...v,
    actionFix: v.fixAction,
    actionSkip: v.skipAction,
    actionUnskip: 'unskip',
    actionLocation: 'change-location',
  });
}

function sections(c, fx, mode, size) {
  const lines = fx.receipt.lines;
  const fixed = mode === 'resolved' || mode === 'fix';
  const check = lines
    .filter((l) => l.status === 'check')
    .map((l) =>
      fixed && l.fixAction === 'fix-veg' && mode === 'resolved'
        ? line(c, l, { status: 'fixed', name: 'Frosne wokgrønnsaker', glyph: 'soup_kitchen', days: 180 })
        : line(c, l),
    );
  const toCheck = mode === 'resolved' ? 1 : 2;
  const ready = lines.filter((l) => l.status === 'ready');

  const checkCard = c.section({
    title: 'Check these',
    count: `${toCheck}`,
    subtitle: 'Rema 1000 Lade · Fix or skip uncertain lines',
    trailing: c.button({ kind: 'text', label: 'Clear all', action: 'clear-all' }),
    children: c.list({ items: check }),
  });

  if (size === 'compact') {
    return [
      checkCard,
      c.actionRow({
        icon: 'check_circle_outline',
        title: `${ready.length} matched items ready · 1 skipped`,
        text: 'Auto-placed in Fridge, Pantry & Freezer · Tap to inspect',
        action: 'show-ready',
      }),
    ];
  }

  return [
    checkCard,
    c.section({
      title: 'Ready',
      count: `${ready.length}`,
      subtitle: 'Auto-placed by product category',
      children: c.list({
        items: ready.slice(0, 4).map((l) => line(c, l)),
        footer: ready.length > 4 ? c.button({ kind: 'text', label: `Show all ${ready.length}`, action: 'show-ready' }) : null,
      }),
    }),
  ];
}

function summary(c) {
  return c.section({
    title: 'Receipt summary',
    children: [
      c.factList({
        facts: [
          { label: 'Store', value: 'Rema 1000 Lade' },
          { label: 'Bought', value: 'Mon 30 Nov, 17:42' },
          { label: 'Lines', value: '12 (1 skipped)' },
          { label: 'Ready', value: '7 Fridge · 3 Pantry · 1 Freezer' },
        ],
      }),
      c.button({ label: 'Add 11 items', full: true, action: 'add-all' }),
      c.button({ kind: 'outlined', label: 'Cancel', full: true, action: 'cancel' }),
    ],
  });
}

function fixSheet(c, fx) {
  return c.sheet({
    title: 'Which product is it?',
    subtitle: 'Receipt line: GRØNNS.MIX 450G',
    actionClose: 'close-sheet',
    children: [
      c.searchFilter({ placeholder: 'Search products', query: 'grønnsak', result: '3 matches' }),
      c.list({
        items: fx.receipt.candidates.map((p) => c.productRow({ ...p, action: 'pick-candidate', trailing: 'chevron' })),
        footer: c.button({ kind: 'text', icon: 'add', label: 'Create a new product', action: 'create-product' }),
      }),
    ],
  });
}

export default {
  title: 'Review receipt',
  design: 'A5',
  states: {
    check: { label: '2 lines to check', mode: 'check', variants: ['compact-light', 'medium-light', 'expanded-light'] },
    fix: { label: 'Fix a line (sheet)', mode: 'fix', fit: true, variants: ['compact-light', 'expanded-light'] },
    resolved: { label: 'One line fixed', mode: 'resolved', variants: ['compact-light', 'expanded-light'] },
  },
  render({ mode, fx, c, size }) {
    const wide = size === 'expanded';
    const main = sections(c, fx, mode, size);
    const toCheck = mode === 'resolved' ? 1 : 2;
    return c.adaptiveShell({
      mode: 'dashboard',
      modes: MODES,
      secondaryModes: SECONDARY_MODES,
      showFab: false,
      actionSettings: 'open-settings',
      title: 'Review receipt',
      omitTitle: true,
      crumbs: [{ label: 'Dashboard', action: 'cancel' }, { label: 'Review receipt' }],
      children: wide
        ? c.layout({ kind: 'split', gap: 'section', side: '320px', children: [c.layout({ gap: 'section', children: main }), summary(c)] })
        : main,
      actionBar: wide
        ? null
        : c.actionBar({
            summary: `9 ready · ${toCheck} to check · 1 skipped`,
            buttons: [
              { kind: 'outlined', label: 'Cancel', action: 'cancel' },
              { label: 'Add 11 items', action: 'add-all' },
            ],
          }),
      overlay: mode === 'fix' ? fixSheet(c, fx) : null,
    });
  },
};
