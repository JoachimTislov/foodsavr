// B1: Suggested shopping list (ported from stitch/next onto adaptiveShell).
// Explains why each item is suggested; one-tap approval with Undo.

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

const MEAL_ITEMS = [
  { name: 'Tortilla', quantity: '8 pc', reason: 'For Taco Friday, Fri 4 Dec', reasonIcon: 'restaurant_menu' },
  { name: 'Tacokrydder', quantity: '1 bag', reason: 'For Taco Friday, Fri 4 Dec', reasonIcon: 'restaurant_menu' },
];

function suggestionsSection(c, list) {
  if (!list.length) {
    return c.section({
      title: 'Suggested for you',
      children: c.statePanel({
        kind: 'empty',
        icon: 'auto_awesome',
        title: 'No more suggestions',
        text: 'New ones appear when something runs out or a planned meal needs it.',
      }),
    });
  }
  return c.section({
    title: 'Suggested for you',
    count: `${list.length}`,
    trailing: c.button({ kind: 'tonal', icon: 'done_all', label: `Approve all (${list.length})`, action: 'approve-all' }),
    children: [
      c.text({ kind: 'caption', muted: true, text: 'From your receipts, what ran out, and planned meals. Nothing is added until you approve it.' }),
      c.list({
        items: list.map((s) =>
          c.shoppingRow({
            kind: 'suggested',
            ...s,
            actionApprove: `approve-${s.id}`,
            actionDismiss: `dismiss-${s.id}`,
            actionWhy: `why-${s.id}`,
          }),
        ),
      }),
    ],
  });
}

function listSection(c, fx, extra) {
  const items = [...extra, ...fx.shoppingList.items];
  return c.section({
    title: 'To buy',
    count: `${items.length}`,
    trailing: c.button({ kind: 'text', icon: 'content_paste', label: 'Paste a list', action: 'paste-list' }),
    children: [
      c.list({ items: items.map((i) => c.shoppingRow({ ...i, trailing: 'more', actionCheck: 'check-item' })) }),
      c.chip({ kind: 'assist', icon: 'add', label: 'Add item', action: 'add-item' }),
    ],
  });
}

function whySheet(c, fx) {
  const w = fx.why.milk;
  return c.sheet({
    title: w.title,
    actionClose: 'close-sheet',
    children: c.factList({ facts: w.facts, source: w.source }),
    actions: [
      { kind: 'text', label: 'Stop suggesting', action: 'stop-milk' },
      { kind: 'outlined', label: 'Dismiss', action: 'dismiss-milk' },
      { label: 'Approve', icon: 'add_shopping_cart', action: 'approve-milk' },
    ],
  });
}

export default {
  title: 'Suggested shopping',
  design: 'B1',
  states: {
    suggested: { label: '4 suggestions', mode: 'suggested', variants: ['compact-light', 'medium-light', 'expanded-light'] },
    why: { label: 'Why sheet', mode: 'why', fit: true, variants: ['compact-light', 'expanded-light'] },
    approved: { label: 'One approved (Undo)', mode: 'approved', variants: ['compact-light'] },
    all: { label: 'All approved (Undo)', mode: 'all', variants: ['compact-light', 'expanded-light'] },
    'from-meal': { label: 'After planning a meal', mode: 'from-meal', variants: ['compact-light'] },
  },
  render({ mode, fx, c, size }) {
    const s = fx.suggestions;
    let suggestions = s;
    let extra = [];
    let undo = null;
    if (mode === 'approved') {
      suggestions = s.filter((x) => x.id !== 'milk');
      extra = [{ name: 'Lettmelk', quantity: '2 l', reason: 'Suggested: usually every 5 days', reasonIcon: 'history' }];
      undo = { message: 'Lettmelk added to Helg', actionUndo: 'undo-approve' };
    }
    if (mode === 'all') {
      suggestions = [];
      extra = s.map((x) => ({
        name: x.name,
        quantity: x.quantity,
        reason: `Suggested: ${x.reason.charAt(0).toLowerCase()}${x.reason.slice(1)}`,
        reasonIcon: x.reasonIcon,
      }));
      undo = { message: '4 suggestions added to Helg', actionUndo: 'undo-approve' };
    }
    if (mode === 'from-meal') {
      suggestions = s.filter((x) => x.id !== 'tortilla');
      extra = MEAL_ITEMS;
    }
    const count = fx.shoppingList.items.length + extra.length;
    const sug = suggestionsSection(c, suggestions);
    const list = listSection(c, fx, extra);
    return c.adaptiveShell({
      mode: 'shopping',
      modes: MODES,
      secondaryModes: SECONDARY_MODES,
      actionSettings: 'open-settings',
      actionToggleFab: 'toggle-fab',
      title: `Shopping · ${fx.shoppingList.name}`,
      subtitle: `${count} to buy${suggestions.length ? ` · ${suggestions.length} suggested` : ''}`,
      crumbs: [{ label: 'Dashboard', action: 'mode-dashboard' }, { label: 'Shopping' }],
      children: size === 'expanded' ? c.layout({ kind: 'split', gap: 'section', side: '380px', children: [list, sug] }) : [sug, list],
      undo,
      overlay: mode === 'why' ? whySheet(c, fx) : null,
    });
  },
};
