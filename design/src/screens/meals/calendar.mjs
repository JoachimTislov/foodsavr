// G1-G2: Meal calendar (future Global Registry preview, ported onto adaptiveShell).
// Week and month views showing planned meals, empty slots, and expiring ingredients.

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
  title: 'Meal calendar',
  design: 'G1',
  states: {
    week: { label: 'Week', mode: 'week', variants: ['compact-light', 'medium-light', 'expanded-light', 'expanded-dark'] },
    month: { label: 'Month', mode: 'month', variants: ['compact-light', 'expanded-light'] },
    planned: { label: 'Week (meal planned)', mode: 'planned', variants: ['compact-light', 'expanded-light'] },
  },
  render({ mode, fx, c }) {
    const month = mode === 'month';
    const days = fx.week.map((d) => {
      if (d.dow === 'Fri' && mode === 'planned') return { ...d, meals: [{ slot: 'Dinner', title: 'Taco Friday', fresh: true, action: 'open-taco' }] };
      return {
        ...d,
        planAction: d.dow === 'Fri' ? 'plan-fri' : `plan-${d.dow.toLowerCase()}`,
        planLabel: 'Plan dinner',
        meals: d.meals.map((m) => ({ ...m, action: 'open-meal' })),
      };
    });

    return c.adaptiveShell({
      mode: 'meals',
      modes: MODES,
      secondaryModes: SECONDARY_MODES,
      actionSettings: 'open-settings',
      actionToggleFab: 'toggle-fab',
      title: 'Meals',
      subtitle: month ? 'December 2026 · 10 planned' : `Week 49 · ${mode === 'planned' ? 4 : 3} planned · 2 items to use up`,
      crumbs: [{ label: 'Dashboard', action: 'mode-dashboard' }, { label: 'Meals' }],
      headerActions: [c.button({ kind: 'outlined', icon: 'menu_book', label: 'Recipes', action: 'open-recipes' })],
      children: [
        c.layout({
          kind: 'spread',
          gap: 'item',
          children: [
            c.segmented({
              ariaLabel: 'Calendar view',
              options: [
                { label: 'Week', selected: !month, action: 'view-week' },
                { label: 'Month', selected: month, action: 'view-month' },
              ],
            }),
            c.button({ kind: 'text', icon: 'today', label: 'Today', action: 'today' }),
          ],
        }),
        month
          ? c.section({
              children: c.calendar({
                view: 'month',
                range: 'December 2026',
                actionPrev: 'prev',
                actionNext: 'next',
                cells: fx.month.map((cell) => ({ ...cell, today: cell.date === '30' && cell.out, action: 'open-day' })),
              }),
            })
          : c.calendar({ view: 'week', range: '30 Nov – 6 Dec', actionPrev: 'prev', actionNext: 'next', days }),
      ],
      undo: mode === 'planned' ? { message: 'Taco Friday planned for Fri 4 Dec', actionUndo: 'undo-plan' } : null,
    });
  },
};
