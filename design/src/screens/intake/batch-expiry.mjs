// A9: Batch Expiry Registration & Scan Review (camera date scan + quick-date
// presets + review queue before saving). Composes components only.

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

export default {
  title: 'Register expiry',
  design: 'A9',
  states: {
    capture: { label: 'Quick date / scan', mode: 'capture', variants: ['compact-light', 'medium-light', 'expanded-light'] },
    review: { label: 'Batch review (3 dates)', mode: 'review', variants: ['compact-light', 'medium-light', 'expanded-light', 'medium-dark'] },
  },
  render({ mode, c, size }) {
    const wide = size === 'expanded';

    if (mode === 'capture') {
      const quick = c.section({
        title: 'One-step date entry',
        subtitle: 'TINE Lettmelk 1 l · Fridge',
        children: [
          c.layout({
            kind: 'row',
            gap: 'item',
            children: [
              c.chip({ kind: 'filter', label: 'Today (30 Nov)', action: 'pick-today' }),
              c.chip({ kind: 'filter', label: '+3 days (3 Dec)', action: 'pick-3d' }),
              c.chip({ kind: 'filter', label: '+7 days (7 Dec)', selected: true, action: 'pick-7d' }),
              c.chip({ kind: 'filter', label: '+14 days', action: 'pick-14d' }),
            ],
          }),
          c.stepper({ label: 'Units with this date', value: 2, actionMinus: 'qty-down', actionPlus: 'qty-up' }),
          c.layout({
            kind: 'row',
            gap: 'item',
            children: [
              c.button({ label: 'Save batch (Mon 7 Dec)', icon: 'check', action: 'save-one' }),
              c.button({ kind: 'outlined', icon: 'document_scanner', label: 'Scan printed date', action: 'go-review' }),
            ],
          }),
        ],
      });

      const scanCard = c.statePanel({
        kind: 'empty',
        icon: 'document_scanner',
        title: 'Batch scan best-before dates',
        text: 'Scan multiple packages back-to-back, then confirm all dates in one step.',
        actions: [{ kind: 'tonal', icon: 'camera_alt', label: 'Review 3 scanned dates', action: 'go-review' }],
      });

      return c.adaptiveShell({
        mode: 'expiry',
        modes: MODES,
        secondaryModes: SECONDARY_MODES,
        showFab: false,
        actionSettings: 'open-settings',
        title: 'Register expiry',
        omitTitle: true,
        crumbs: [
          { label: 'Dashboard', action: 'mode-dashboard' },
          { label: 'Expiry', action: 'mode-expiry' },
          { label: 'Register expiry' },
        ],
        children: wide ? [c.layout({ kind: 'split', gap: 'section', side: '360px', children: [quick, scanCard] })] : [quick, scanCard],
      });
    }

    const reviewList = c.section({
      title: 'Ready to save',
      count: '3',
      subtitle: 'Dates detected from package labels',
      children: c.list({
        items: [
          c.productRow({ name: 'TINE Lettmelk 1 l', quantity: '1 pc', glyph: 'local_drink', location: 'Fridge', expiry: { label: 'Mon 7 Dec', tone: 'neutral' }, action: 'edit-1', trailing: 'chevron' }),
          c.productRow({ name: 'Kyllingfilet 400 g', quantity: '1 pc', glyph: 'set_meal', location: 'Fridge', expiry: { label: 'Thu 3 Dec', tone: 'caution' }, action: 'edit-2', trailing: 'chevron' }),
          c.productRow({ name: 'Lettrømme 3 dl', quantity: '1 pc', glyph: 'local_drink', location: 'Fridge', expiry: { label: 'Sat 12 Dec', tone: 'neutral' }, action: 'edit-3', trailing: 'chevron' }),
        ],
      }),
    });

    const summary = c.section({
      title: 'Batch summary',
      children: [
        c.factList({
          facts: [
            { label: 'Items', value: '3 storage batches' },
            { label: 'Location', value: 'Fridge' },
            { label: 'Reminders', value: '1 day before expiry' },
          ],
        }),
        c.button({ label: 'Save 3 expiry dates', full: true, action: 'confirm-batch' }),
        c.button({ kind: 'outlined', label: 'Back to capture', full: true, action: 'go-capture' }),
      ],
    });

    return c.adaptiveShell({
      mode: 'expiry',
      modes: MODES,
      secondaryModes: SECONDARY_MODES,
      showFab: false,
      actionSettings: 'open-settings',
      title: 'Review scanned dates',
      subtitle: '3 items scanned · Mon 30 Nov',
      crumbs: [
        { label: 'Dashboard', action: 'mode-dashboard' },
        { label: 'Expiry', action: 'mode-expiry' },
        { label: 'Review batch' },
      ],
      children: wide ? [c.layout({ kind: 'split', gap: 'section', side: '320px', children: [reviewList, summary] })] : [reviewList],
      actionBar: wide
        ? null
        : c.actionBar({
            summary: '3 batches ready · Fridge',
            buttons: [
              { kind: 'outlined', label: 'Back', action: 'go-capture' },
              { label: 'Save 3 dates', action: 'confirm-batch' },
            ],
          }),
    });
  },
};
