// G4-G8: Recipe detail & meal planning (future Global Registry preview, ported onto adaptiveShell).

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

function ingredients(c, fx, listed) {
  return fx.taco.ingredients.map((i) => {
    const status = i.status === 'missing' && listed ? 'listed' : i.status;
    return c.ingredientRow({ ...i, status, list: 'Helg', actionAdd: 'add-one' });
  });
}

function planSheet(c, fx, add) {
  const days = fx.week.map((d) => ({ ...d, selected: d.dow === 'Fri', action: `pick-${d.dow.toLowerCase()}` }));
  return c.sheet({
    title: 'Plan Taco Friday',
    actionClose: 'close-sheet',
    children: [
      c.text({ kind: 'overline', muted: true, text: 'Day · week 49' }),
      c.calendar({ view: 'strip', days }),
      c.text({ kind: 'overline', muted: true, text: 'Meal' }),
      c.segmented({ ariaLabel: 'Meal', options: [{ label: 'Breakfast' }, { label: 'Lunch' }, { label: 'Dinner', selected: true }] }),
      c.stepper({ label: 'Servings', value: 4, actionMinus: 'servings-down', actionPlus: 'servings-up' }),
      c.switchRow({
        label: 'Add missing ingredients',
        text: add ? 'Tortilla and Tacokrydder go on Helg' : 'You can add them later from the recipe',
        on: add,
        action: 'toggle-add',
      }),
    ],
    actions: [{ label: add ? 'Plan and add 2 to Helg' : 'Plan for Fri 4 Dec', icon: 'event', action: 'plan-confirm' }],
  });
}

export default {
  title: 'Recipe detail',
  design: 'G4',
  states: {
    detail: { label: 'Detail', mode: 'detail', variants: ['compact-light', 'expanded-light'] },
    plan: { label: 'Plan it (add missing on)', mode: 'plan', fit: true, variants: ['compact-light', 'expanded-light'] },
    'planned-added': { label: 'Planned, missing added', mode: 'planned-added', variants: ['compact-light', 'expanded-light'] },
  },
  render({ mode, fx, c, size }) {
    const wide = size === 'expanded';
    const planned = mode === 'planned-added';
    const listed = mode === 'planned-added';
    const t = fx.taco;

    const status = planned
      ? c.banner({
          kind: 'info',
          icon: 'event',
          title: 'Planned for Fri 4 Dec, dinner',
          text: 'Tortilla and Tacokrydder are on Helg.',
          actionLabel: 'Open calendar',
          action: 'open-calendar',
          actionDismiss: 'dismiss-banner',
        })
      : c.banner({
          kind: 'info',
          icon: 'schedule',
          title: 'Uses 2 items that expire soon',
          text: 'Kjøttdeig tomorrow, Isbergsalat in 3 days.',
          actionDismiss: 'dismiss-banner',
        });

    const ingredientSection = c.section({
      title: 'Ingredients',
      count: '4 of 6 in stock',
      children: [
        c.stepper({ label: 'Servings', value: t.servings, actionMinus: 'servings-down', actionPlus: 'servings-up' }),
        c.list({ items: ingredients(c, fx, listed) }),
      ],
    });
    const method = c.section({ title: 'Method', count: `${t.steps.length} steps`, children: c.steps({ items: t.steps }) });
    const decide = planned
      ? [
          { kind: 'outlined', label: 'View Helg', icon: 'shopping_cart', action: 'view-list' },
          { label: 'Cook now', icon: 'restaurant', action: 'cook' },
        ]
      : [
          { kind: 'outlined', label: 'Cook now', icon: 'restaurant', action: 'cook' },
          { label: 'Plan it', icon: 'event', action: 'plan' },
        ];

    return c.adaptiveShell({
      mode: 'meals',
      modes: MODES,
      secondaryModes: SECONDARY_MODES,
      showFab: false,
      actionSettings: 'open-settings',
      title: t.title,
      subtitle: `${t.time} · ${t.servings} servings · Global Registry preview`,
      crumbs: [
        { label: 'Dashboard', action: 'mode-dashboard' },
        { label: 'Meals', action: 'open-calendar' },
        { label: 'Recipes', action: 'back' },
        { label: t.title },
      ],
      headerActions: [c.button({ kind: 'outlined', icon: 'edit', label: 'Edit', action: 'edit-recipe' })],
      children: wide
        ? [
            status,
            c.layout({
              kind: 'split',
              gap: 'section',
              side: '340px',
              children: [
                ingredientSection,
                c.layout({
                  gap: 'section',
                  children: [c.section({ title: 'Plan', children: decide.map((b) => c.button({ ...b, full: true })) }), method],
                }),
              ],
            }),
          ]
        : [status, ingredientSection, method],
      actionBar: wide ? null : c.actionBar({ buttons: decide }),
      undo: planned
        ? { message: 'Planned for Fri 4 Dec · 2 added to Helg', viewLabel: 'View list', actionView: 'view-list', actionUndo: 'undo-plan' }
        : null,
      overlay: mode === 'plan' ? planSheet(c, fx, true) : null,
    });
  },
};
