// A5: Receipt review (ported from stitch/next onto adaptiveShell).
// Uncertain lines first with Fix and Skip; ready lines grouped; one decision to add.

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
  const shown = size === 'compact' ? ready.slice(0, 4) : ready;
  return [
    c.banner({
      kind: 'info',
      icon: 'help_outline',
      title: mode === 'resolved' ? '1 line still needs a look' : '2 lines need a look',
      text: 'Fix or skip them. Lines you leave are added as matched and marked unconfirmed.',
      actionDismiss: 'dismiss-banner',
    }),
    c.section({ title: 'Check these', count: `${toCheck}`, children: c.list({ items: check }) }),
    c.section({
      title: 'Ready',
      count: `${ready.length}`,
      subtitle: 'Places from the product category',
      children: c.list({
        items: shown.map((l) => line(c, l)),
        footer: shown.length < ready.length ? c.button({ kind: 'text', label: `Show all ${ready.length}`, action: 'show-ready' }) : null,
      }),
    }),
    c.section({
      title: 'Not added',
      count: '1',
      children: c.list({ items: lines.filter((l) => l.status === 'skipped').map((l) => line(c, l)) }),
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
          { label: 'Lines', value: '12 (1 not food)' },
          { label: 'Fridge', value: '7 items' },
          { label: 'Pantry', value: '3 items' },
          { label: 'Freezer', value: '1 item' },
        ],
        source: 'Kept in your receipt list',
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
      c.searchFilter({ placeholder: 'Search products', query: 'grønnsak', result: '3 matches in Global Catalog' }),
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
      subtitle: 'Rema 1000 Lade · Mon 30 Nov, 17:42',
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
