// Global (catalog) product detail (C9): shared GTIN product identity in the
// global registry (read-only product facts, observed shelf life, and actions
// to add into personal inventory or shopping list). Future registry expansion:
// meals, recipes, products, and possibly meal plans.

const RAIL_MODES = [
  { id: 'dashboard', label: 'Dashboard', icon: 'home_outlined', selectedIcon: 'home', action: 'mode-dashboard' },
  { id: 'shopping', label: 'Shopping', icon: 'shopping_cart_outlined', selectedIcon: 'shopping_cart', count: 3, action: 'mode-shopping' },
  { id: 'expiry', label: 'Expiry', icon: 'schedule', selectedIcon: 'schedule', count: 4, tone: 'caution', action: 'mode-expiry' },
  { id: 'inventory', label: 'Inventory', icon: 'inventory_2_outlined', selectedIcon: 'inventory_2', count: 24, action: 'mode-inventory' },
];

const SECONDARY_MODES = [
  { id: 'activity', label: 'Activity', icon: 'history', selectedIcon: 'history', count: 3, action: 'mode-activity' },
  { id: 'catalog', label: 'Catalog', icon: 'public', selectedIcon: 'public', action: 'mode-catalog' },
];

export default {
  title: 'Global product (catalog)',
  design: 'C9',
  states: {
    linked: {
      label: 'Catalog product already owned in household inventory',
      owned: true,
      variants: ['compact-light', 'medium-light', 'medium-dark', 'expanded-light'],
    },
    'not-owned': {
      label: 'Catalog product not yet in personal inventory',
      owned: false,
      variants: ['compact-light', 'medium-light', 'expanded-light'],
    },
  },
  render({ owned, c, size }) {
    const isCompact = size === 'compact';
    const title = owned ? 'TINE Lettmelk 1,2% 1 l' : 'Oatly Havredrikk 1 l';
    const gtin = owned ? '7038010000836' : '7394376616013';
    const brand = owned ? 'TINE SA' : 'Oatly AB';

    const crumbs = isCompact
      ? [
          { label: 'Catalog', action: 'mode-catalog' },
          { label: owned ? 'TINE Lettmelk' : 'Oatly Havredrikk' },
        ]
      : [
          { label: 'Dashboard', action: 'mode-dashboard' },
          { label: 'Catalog', action: 'mode-catalog' },
          { label: title },
        ];

    const catalogFacts = c.section({
      title: 'Shared catalog facts',
      subtitle: 'Read-only global registry',
      children: c.factList({
        facts: [
          { label: 'GTIN / Barcode', value: gtin },
          { label: 'Brand & packaging', value: `${brand} · 1 l carton` },
          { label: 'Category', value: owned ? 'Dairy & milk' : 'Plant-based drinks' },
          { label: 'Default storage', value: owned ? 'Fridge' : 'Pantry (unopened) · Fridge (opened)' },
          { label: 'Observed shelf life', value: owned ? '7 days unopened · 4 days opened' : '90 days unopened · 5 days opened' },
        ],
        source: 'Shared global registry (Open Food Facts + verified product facts)',
      }),
    });

    const householdCard = owned
      ? c.section({
          title: 'In your household',
          count: '2',
          children: c.actionRow({
            icon: 'inventory_2',
            title: '2 pc currently in Fridge',
            text: '1 expires today · 1 expires Fri 4 Dec · Open personal product',
            tone: 'primary',
            action: 'open-personal-product',
          }),
        })
      : c.section({
          title: 'In your household',
          children: c.text({
            kind: 'body',
            muted: true,
            text: 'Not currently tracked in your inventory or shopping list. Use the actions above to stock it or add it to a shopping list.',
          }),
        });

    const registryNote = c.section({
      title: 'Global registry scope',
      children: c.layout({
        kind: 'stack',
        gap: 'tight',
        children: [
          c.text({
            kind: 'body',
            muted: true,
            text: 'Catalog entries are shared, canonical definitions separate from your private stock batches, quantities and expiry dates.',
          }),
          c.layout({
            kind: 'row',
            gap: 'tight',
            children: [
              c.chip({ label: 'Products (active)', selected: true }),
              c.chip({ label: 'Recipes (future)' }),
              c.chip({ label: 'Meals (future)' }),
              c.chip({ label: 'Meal plans (future)' }),
            ],
          }),
        ],
      }),
    });

    const headerActions = c.layout({
      kind: 'row',
      gap: 'tight',
      children: [
        c.button({ kind: 'outlined', icon: 'add_shopping_cart', label: 'Shopping list', action: 'add-to-shopping' }),
        c.button({ icon: 'add', label: 'Add to inventory', action: 'add-to-inventory' }),
      ],
    });

    const body =
      size === 'expanded'
        ? c.layout({
            kind: 'split',
            side: '380px',
            gap: 'section',
            children: [
              catalogFacts,
              c.layout({ kind: 'stack', gap: 'section', children: [householdCard, registryNote] }),
            ],
          })
        : c.layout({
            kind: 'stack',
            gap: 'section',
            children: [householdCard, catalogFacts, registryNote],
          });

    return c.adaptiveShell({
      mode: 'catalog',
      modes: RAIL_MODES,
      secondaryModes: SECONDARY_MODES,
      showFab: true,
      crumbs,
      title,
      subtitle: `Global catalog · GTIN ${gtin} · ${brand}`,
      headerActions,
      actionSettings: 'open-settings',
      children: [body],
    });
  },
};
