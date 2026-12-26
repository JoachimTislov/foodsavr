// Personal (inventory) product detail (C7): household-owned stock batches,
// expiry dates, location, and quick actions on a single no-scroll screen.
// Personal facts & history delayed until data exists; Global Catalog bridge
// stays gated behind sharedCatalog remote config (off by default).
// Zero dots icons, zero banners.

const RAIL_MODES = [
  { id: 'dashboard', label: 'Dashboard', icon: 'home_outlined', selectedIcon: 'home', action: 'mode-dashboard' },
  { id: 'shopping', label: 'Shopping', icon: 'shopping_cart_outlined', selectedIcon: 'shopping_cart', count: 3, action: 'mode-shopping' },
  { id: 'expiry', label: 'Expiry', icon: 'schedule', selectedIcon: 'schedule', count: 4, tone: 'caution', action: 'mode-expiry' },
  { id: 'inventory', label: 'Inventory', icon: 'inventory_2_outlined', selectedIcon: 'inventory_2', count: 24, action: 'mode-inventory' },
];

const SECONDARY_MODES = [
  { id: 'activity', label: 'Activity', icon: 'history', selectedIcon: 'history', count: 3, action: 'mode-activity' },
];

export default {
  title: 'Personal product (inventory)',
  design: 'C7',
  states: {
    'in-stock': {
      label: 'Owned stock with expiry batches',
      readonly: false,
      variants: ['compact-light', 'medium-light', 'medium-dark', 'expanded-light'],
    },
    readonly: {
      label: 'Read-only floor (module_inventory off)',
      readonly: true,
      variants: ['compact-light', 'medium-light'],
    },
  },
  render({ readonly, c, size }) {
    const isCompact = size === 'compact';

    const crumbs = readonly
      ? [
          { label: 'My data', action: 'mode-dashboard' },
          { label: 'TINE Lettmelk 1 l' },
        ]
      : isCompact
        ? [
            { label: 'Inventory', action: 'mode-inventory' },
            { label: 'TINE Lettmelk 1 l' },
          ]
        : [
            { label: 'Dashboard', action: 'mode-dashboard' },
            { label: 'Inventory', action: 'mode-inventory' },
            { label: 'TINE Lettmelk 1 l' },
          ];

    const stockSection = c.section({
      title: 'Stock & expiry batches',
      count: '2',
      subtitle: readonly ? 'Fridge · 2 pc · Read-only (manage modules in Settings)' : 'Fridge · 2 pc total',
      trailing: readonly
        ? c.button({ kind: 'text', label: 'Settings', action: 'open-settings' })
        : c.button({ kind: 'text', icon: 'add', label: 'Add expiry', action: 'add-expiry' }),
      children: c.layout({
        kind: 'stack',
        gap: 'item',
        children: [
          c.list({
            items: [
              c.productRow({
                name: 'Batch 1 · Mon 30 Nov',
                meta: '1 pc · bought Thu at Rema 1000',
                glyph: 'local_drink',
                days: 0,
                location: 'Fridge',
                trailing: 'chevron',
              }),
              c.productRow({
                name: 'Batch 2 · Fri 4 Dec',
                meta: '1 pc · bought Sat at Coop Extra',
                glyph: 'local_drink',
                days: 4,
                location: 'Fridge',
                trailing: 'chevron',
              }),
            ],
          }),
          readonly
            ? c.layout({
                kind: 'row',
                gap: 'item',
                children: [
                  c.button({ kind: 'text', icon: 'delete_outline', label: 'Delete stored item', danger: true, action: 'delete-item' }),
                ],
              })
            : c.layout({
                kind: 'row',
                gap: 'item',
                children: [
                  c.button({ kind: 'outlined', icon: 'drive_file_move_outline', label: 'Move', action: 'move-location' }),
                  c.button({ kind: 'text', icon: 'add_shopping_cart', label: 'To Shopping', action: 'add-shopping' }),
                  c.button({ kind: 'text', icon: 'delete_outline', label: 'Thrown away', danger: true, action: 'discard-item' }),
                ],
              }),
        ],
      }),
    });

    return c.adaptiveShell({
      mode: readonly ? 'dashboard' : 'inventory',
      modes: readonly ? [] : RAIL_MODES,
      secondaryModes: readonly ? [] : SECONDARY_MODES,
      showFab: !readonly,
      crumbs,
      title: 'TINE Lettmelk 1 l',
      omitTitle: true,
      headerActions: !readonly && size === 'expanded'
        ? c.button({ icon: 'check', label: 'Mark 1 used', action: 'mark-used' })
        : null,
      fabAction: !readonly ? { icon: 'check', label: 'Mark 1 used', action: 'mark-used' } : null,
      actionSettings: 'open-settings',
      children: [stockSection],
    });
  },
};
