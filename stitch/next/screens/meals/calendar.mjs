// Meal calendar (exploratory, #196): week and month. Each day shows planned
// meals, an empty slot to plan, and what to use up. Composes components only.

export default {
  title: 'Meal calendar',
  design: 'G1',
  states: {
    week: { label: 'Week', mode: 'week', variants: ['compact-light', 'compact-dark', 'medium-light', 'expanded-light', 'expanded-dark'] },
    month: { label: 'Month', mode: 'month', variants: ['compact-light', 'compact-dark', 'expanded-light', 'expanded-dark'] },
    planned: { label: 'Week, meal just planned', mode: 'planned', variants: ['compact-light', 'expanded-light'] },
  },
  render({ mode, fx, c }) {
    const month = mode === 'month';
    const days = fx.week.map((d) => {
      if (d.dow === 'Fri' && mode === 'planned') return { ...d, meals: [{ slot: 'Dinner', title: 'Taco Friday', fresh: true, action: 'open-taco' }] };
      return { ...d, planAction: d.dow === 'Fri' ? 'plan-fri' : `plan-${d.dow.toLowerCase()}`, planLabel: 'Plan dinner', meals: d.meals.map((m) => ({ ...m, action: 'open-meal' })) };
    });
    return c.appShell({
      nav: 'home',
      header: {
        title: 'Meals',
        subtitle: month ? 'December 2026 · 10 planned' : `Week 49 · ${mode === 'planned' ? 4 : 3} planned · 2 items to use up`,
        back: 'nav-home',
        crumbs: [{ label: 'Dashboard', action: 'nav-home' }, { label: 'Meals' }],
        actions: [{ icon: 'today', ariaLabel: 'Go to today', action: 'today' }],
      },
      children: [
        c.layout({
          kind: 'spread',
          gap: 'item',
          children: [
            c.segmented({ ariaLabel: 'Calendar view', options: [{ label: 'Week', selected: !month, action: 'view-week' }, { label: 'Month', selected: month, action: 'view-month' }] }),
            c.button({ kind: 'outlined', icon: 'menu_book', label: 'Recipes', action: 'open-recipes' }),
          ],
        }),
        month
          ? c.section({ children: c.calendar({ view: 'month', range: 'December 2026', actionPrev: 'prev', actionNext: 'next', cells: fx.month.map((cell) => ({ ...cell, today: cell.date === '30' && cell.out, action: 'open-day' })) }) })
          : c.calendar({ view: 'week', range: '30 Nov – 6 Dec', actionPrev: 'prev', actionNext: 'next', days }),
      ],
      undo: mode === 'planned' ? { message: 'Taco Friday planned for Fri 4 Dec', actionUndo: 'undo-plan' } : null,
    });
  },
};
