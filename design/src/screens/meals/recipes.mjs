// G3: Recipe list (future Global Registry preview, ported onto adaptiveShell).

const MODES = [
  { id: 'dashboard', label: 'Dashboard', icon: 'dashboard_outlined', selectedIcon: 'dashboard', action: 'mode-dashboard' },
  { id: 'shopping', label: 'Shopping', icon: 'shopping_cart_outlined', selectedIcon: 'shopping_cart', count: 3, action: 'mode-shopping' },
  { id: 'expiry', label: 'Expiry', icon: 'schedule', selectedIcon: 'schedule', count: 3, tone: 'caution', action: 'mode-expiry' },
  { id: 'inventory', label: 'Inventory', icon: 'inventory_2_outlined', selectedIcon: 'inventory_2', count: 24, action: 'mode-inventory' },
];

const SECONDARY_MODES = [
  { id: 'activity', label: 'Activity', icon: 'history', selectedIcon: 'history', action: 'mode-activity' },
  { id: 'catalog', label: 'Catalog', icon: 'public', selectedIcon: 'public', action: 'mode-catalog' },
  { id: 'meals', label: 'Meals', icon: 'restaurant_menu', selectedIcon: 'restaurant_menu', action: 'mode-meals' },
];

export default {
  title: 'Recipes',
  design: 'G3',
  states: {
    list: { label: 'Picking for Friday', mode: 'list', variants: ['compact-light', 'expanded-light'] },
    empty: { label: 'No recipes yet', mode: 'empty', variants: ['compact-light'] },
  },
  render({ mode, fx, c }) {
    const base = {
      mode: 'meals',
      modes: MODES,
      secondaryModes: SECONDARY_MODES,
      actionSettings: 'open-settings',
      actionToggleFab: 'toggle-fab',
      title: 'Recipes',
      subtitle: 'Planning dinner for Fri 4 Dec',
      crumbs: [
        { label: 'Dashboard', action: 'mode-dashboard' },
        { label: 'Meals', action: 'back' },
        { label: 'Recipes' },
      ],
      headerActions: [c.button({ kind: 'tonal', icon: 'add', label: 'New recipe', action: 'new-recipe' })],
    };

    if (mode === 'empty') {
      return c.adaptiveShell({
        ...base,
        children: [
          c.statePanel({
            kind: 'empty',
            icon: 'menu_book',
            title: 'No recipes yet',
            text: 'Write one, or import it from a recipe site or the Global Registry.',
            actions: [
              { label: 'New recipe', icon: 'add', action: 'new-recipe' },
              { kind: 'outlined', label: 'Import from link', icon: 'download', action: 'import-recipe' },
            ],
          }),
        ],
      });
    }

    return c.adaptiveShell({
      ...base,
      children: [
        c.searchFilter({
          placeholder: 'Search recipes',
          filters: [{ label: 'Uses expiring', selected: true }, { label: 'Have everything' }, { label: 'Under 30 min' }],
          result: '5 recipes · sorted by what uses expiring food',
        }),
        c.layout({
          kind: 'grid',
          cols: { compact: 1, medium: 2, expanded: 2 },
          children: fx.recipes.map((r) => c.recipeCard({ ...r, action: r.id === 'taco' ? 'open-taco' : `open-${r.id}` })),
        }),
      ],
    });
  },
};
