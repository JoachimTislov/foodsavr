// Dashboard: the home of the app (specs/user-stories.md, Dashboard). One
// column at every size; inventory and shopping are sections of it.
// Composes components only.

function primaryActions(c, size) {
  const scan = { label: 'Scan receipt', icon: 'document_scanner', action: 'scan-receipt', large: size === 'compact', full: size === 'compact' };
  const others = [
    { kind: 'outlined', label: 'Import', icon: 'upload', action: 'import' },
    { kind: 'outlined', label: 'Export', icon: 'download', action: 'export' },
  ];
  if (size === 'compact') {
    return c.layout({ gap: 'item', children: [c.button(scan), c.layout({ kind: 'grid', cols: { compact: 2 }, children: others.map(c.button) })] });
  }
  return null;
}

function wideActions(c, size) {
  if (size === 'compact') return null;
  return [
    c.button({ kind: 'outlined', label: 'Import', icon: 'upload', action: 'import' }),
    c.button({ kind: 'outlined', label: 'Export', icon: 'download', action: 'export' }),
    c.button({ label: 'Scan receipt', icon: 'document_scanner', action: 'scan-receipt' }),
  ];
}

function insights(c, n) {
  return c.layout({
    kind: 'grid',
    cols: { compact: 2, medium: 5, expanded: 5 },
    spanLast: true,
    children: [
      c.statTile({ label: 'Expiring', value: n.expiring, icon: 'schedule', tone: 'caution', hint: '2 today or tomorrow', action: 'open-expiring' }),
      c.statTile({ label: 'Expired', value: n.expired, icon: 'error_outline', tone: 'error', hint: 'since yesterday', action: 'open-expired' }),
      c.statTile({ label: 'Tracked', value: n.tracked, icon: 'inventory_2', hint: 'in 2 inventories', action: 'open-products' }),
      c.statTile({ label: 'To buy', value: n.shopping, icon: 'shopping_cart', hint: '+ 4 suggested', action: 'open-shopping' }),
      c.statTile({ label: 'Receipts', value: n.receipts, icon: 'receipt_long', hint: 'last on Thursday', action: 'open-receipts' }),
    ],
  });
}

function expiringSection(c, fx) {
  return c.section({
    title: 'Expiring soon',
    count: `${fx.expiring.length}`,
    subtitle: 'next 3 days and expired',
    children: c.list({
      items: fx.expiring.map((p) => c.productRow({ ...p, action: 'open-product' })),
      footer: c.button({ kind: 'text', icon: 'event', label: 'Register new expiry', action: 'register-expiry' }),
    }),
  });
}

function productsSection(c, fx, tracked) {
  const shown = fx.products.filter((p) => p.days === null || p.days > 3);
  return c.section({
    title: 'My products',
    count: `${tracked}`,
    trailing: c.button({ kind: 'text', icon: 'add', label: 'Add product', action: 'add-product' }),
    children: [
      c.searchFilter({ placeholder: 'Search my products', filters: [{ label: 'Fridge', count: 9 }, { label: 'Freezer', count: 6 }, { label: 'Pantry', count: 9 }], sort: 'Expiry' }),
      c.list({
        items: shown.map((p) => c.productRow({ ...p, action: 'open-product', actionExpiry: 'add-expiry' })),
        footer: c.button({ kind: 'text', label: `Show all ${tracked}`, action: 'open-products' }),
      }),
    ],
  });
}

function shoppingSection(c, fx) {
  return c.section({
    title: `Shopping list · ${fx.shoppingList.name}`,
    count: `${fx.shoppingList.items.length}`,
    trailing: c.button({ kind: 'text', label: 'New list', action: 'new-list' }),
    children: [
      c.actionRow({ icon: 'auto_awesome', title: '4 suggestions', text: 'Each says why. Approve in one tap.', tone: 'primary', action: 'open-suggestions' }),
      c.list({ items: fx.shoppingList.items.map((i) => c.shoppingRow({ ...i, actionCheck: 'check-item' })) }),
      c.layout({ kind: 'row', gap: 'item', children: [c.chip({ kind: 'assist', label: 'Paste a list', icon: 'content_paste', action: 'paste-list' }), c.chip({ kind: 'assist', label: 'Open list', icon: 'shopping_cart', action: 'open-shopping' })] }),
    ],
  });
}

function emptySections(c) {
  return [
    c.section({
      title: 'Inventory',
      children: [
        c.statePanel({ kind: 'empty', icon: 'kitchen', title: 'Your kitchen starts empty', text: 'Nothing is created for you. Make an inventory, or start with a kickstarter.' }),
        c.actionRow({ icon: 'add', title: 'Create an inventory', text: 'Named "Kitchen"; rename it in place', action: 'create-inventory' }),
        c.text({ kind: 'overline', muted: true, text: 'Or jump in with a kickstarter' }),
        c.actionRow({ icon: 'document_scanner', title: 'Scan your latest receipt', text: 'Creates the inventory and fills it', tone: 'primary', action: 'scan-receipt' }),
        c.actionRow({ icon: 'checklist', title: 'Fill with essentials', text: 'Pick from milk, eggs, bread and more', action: 'essentials' }),
      ],
    }),
    c.section({
      title: 'Shopping list',
      children: [
        c.text({ kind: 'body', muted: true, text: 'No shopping list yet.' }),
        c.actionRow({ icon: 'add_shopping_cart', title: 'Create a shopping list', text: 'Named "Shopping"; rename it in place', action: 'create-list' }),
        c.actionRow({ icon: 'content_paste', title: 'Paste a list', text: 'From Notes, Keep or a message', action: 'paste-list' }),
      ],
    }),
  ];
}

const FILLED = ['compact-light', 'compact-dark', 'medium-light', 'expanded-light', 'expanded-dark'];

export default {
  title: 'Dashboard',
  design: 'A2',
  states: {
    empty: { label: 'Empty (first run)', mode: 'empty', variants: ['compact-light', 'compact-dark', 'medium-light', 'expanded-light', 'expanded-dark'] },
    filled: { label: 'Filled', mode: 'filled', variants: FILLED },
    added: { label: 'Receipt added, with Undo', mode: 'added', variants: ['compact-light', 'expanded-light'] },
    undone: { label: 'After Undo', mode: 'undone', variants: ['compact-light'] },
  },
  render({ mode, fx, c, size }) {
    const header = { title: 'Dashboard', crumbs: [{ label: 'Dashboard' }] };
    if (mode === 'empty') {
      return c.appShell({
        nav: 'home',
        header: { ...header, subtitle: 'You decide what to track.' },
        children: emptySections(c),
      });
    }
    const added = mode === 'added';
    const n = { ...fx.insights, tracked: added ? fx.insights.tracked + 11 : fx.insights.tracked, receipts: added ? 5 : fx.insights.receipts };
    const undo = added
      ? { message: 'Added 11 items from Rema 1000 to Fridge and Pantry', viewLabel: 'View', actionView: 'view-added', actionUndo: 'undo-receipt' }
      : mode === 'undone'
        ? { message: 'Removed the 11 receipt items again', done: true }
        : null;
    return c.appShell({
      nav: 'home',
      badges: { shopping: 4 },
      header: { ...header, subtitle: '1 expired · 2 to use today', wideActions: wideActions(c, size) },
      banner: mode === 'filled' ? c.banner({ kind: 'install', title: 'Install LettMat', text: 'Opens from your home screen and works offline.', actionLabel: 'Install', action: 'install', actionDismiss: 'dismiss-banner' }) : null,
      undo,
      children: [primaryActions(c, size), insights(c, n), expiringSection(c, fx), productsSection(c, fx, n.tracked), shoppingSection(c, fx)],
    });
  },
};
