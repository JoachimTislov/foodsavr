// Personal (inventory) product detail (C7): household-owned stock batches,
// expiry dates, location, quick actions (Mark used, Add expiry, Move, Add to
// shopping list, Discard with Undo), and a bridge link to the shared Global
// Catalog entry when GTIN-linked.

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
      label: 'Owned stock with expiry batches & catalog link',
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

    const banner = readonly
      ? c.banner({
          icon: 'visibility_off',
          title: 'Editing modules are off',
          text: 'Viewing your stored inventory batches read-only. You can still delete items or re-enable Inventory in Settings.',
          action: 'open-settings',
          actionLabel: 'Open Settings',
        })
      : '';

    const stockSection = c.section({
      title: 'Stock & expiry batches',
      count: '2',
      subtitle: 'Fridge · 2 pc total',
      trailing: readonly
        ? ''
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
                trailing: 'more',
              }),
              c.productRow({
                name: 'Batch 2 · Fri 4 Dec',
                meta: '1 pc · bought Sat at Coop Extra',
                glyph: 'local_drink',
                days: 4,
                location: 'Fridge',
                trailing: 'more',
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
                  c.button({ kind: 'outlined', icon: 'drive_file_move_outline', label: 'Move location', action: 'move-location' }),
                  c.button({ kind: 'text', icon: 'add_shopping_cart', label: 'Add to Shopping', action: 'add-shopping' }),
                  c.button({ kind: 'text', icon: 'delete_outline', label: 'Thrown away', danger: true, action: 'discard-item' }),
                ],
              }),
        ],
      }),
    });

    const historySection = c.section({
      title: 'Personal facts & history',
      children: c.factList({
        facts: [
          { label: 'Storage', value: 'Fridge' },
          { label: 'Bought frequency', value: '6 times in 30 days' },
          { label: 'Your observed shelf life', value: '5 days after purchase' },
          { label: 'Last purchase', value: 'Thu 26 Nov · Rema 1000 Lade (22.90 kr)' },
        ],
        source: 'Private to your household inventory',
      }),
    });

    const catalogBridge = c.section({
      title: 'Global catalog entry',
      children: c.actionRow({
        icon: 'public',
        title: 'TINE Lettmelk 1,2% 1 l',
        text: 'GTIN 7038010000836 · TINE SA · View shared catalog facts',
        action: 'open-catalog-product',
      }),
    });

    const headerActions = readonly
      ? ''
      : c.layout({
          kind: 'row',
          gap: 'tight',
          children: [
            c.button({ kind: 'outlined', icon: 'public', label: 'Catalog', action: 'open-catalog-product' }),
            c.button({ icon: 'check', label: 'Mark 1 used', action: 'mark-used' }),
          ],
        });

    const mainCol =
      size === 'expanded' && !readonly
        ? c.layout({
            kind: 'split',
            side: '380px',
            gap: 'section',
            children: [
              stockSection,
              c.layout({ kind: 'stack', gap: 'section', children: [historySection, catalogBridge] }),
            ],
          })
        : c.layout({
            kind: 'stack',
            gap: 'section',
            children: [stockSection, historySection, catalogBridge],
          });

    return c.adaptiveShell({
      mode: readonly ? 'dashboard' : 'inventory',
      modes: readonly ? [] : RAIL_MODES,
      secondaryModes: readonly ? [] : SECONDARY_MODES,
      showFab: !readonly,
      crumbs,
      title: 'TINE Lettmelk 1 l',
      subtitle: readonly
        ? '2 pc in Fridge · Read-only stored data'
        : 'Dairy · 2 pc in Fridge · 1 expires today',
      headerActions,
      banner,
      actionSettings: 'open-settings',
      children: [mainCol],
    });
  },
};
