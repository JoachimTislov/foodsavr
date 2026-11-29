// Recipe detail (exploratory, #196): ingredients against the inventory,
// method, and planning it onto the calendar, which can add the missing
// ingredients to the shopping list in the same step. Composes components only.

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
      c.switchRow({ label: 'Add missing ingredients', text: add ? 'Tortilla and Tacokrydder go on Helg' : 'You can add them later from the recipe', on: add, action: 'toggle-add' }),
    ],
    actions: [{ label: add ? 'Plan and add 2 to Helg' : 'Plan for Fri 4 Dec', icon: 'event', action: 'plan-confirm' }],
  });
}

export default {
  title: 'Recipe',
  design: 'G4',
  states: {
    detail: { label: 'Detail', mode: 'detail', variants: ['compact-light', 'expanded-light'] },
    plan: { label: 'Plan it (sheet, add missing on)', mode: 'plan', fit: true, variants: ['compact-light', 'expanded-light'] },
    'plan-off': { label: 'Plan it (sheet, add missing off)', mode: 'plan-off', fit: true, variants: ['compact-light'] },
    'planned-added': { label: 'Planned, missing added', mode: 'planned-added', variants: ['compact-light', 'expanded-light'] },
    planned: { label: 'Planned, missing not added', mode: 'planned', variants: ['compact-light'] },
    added: { label: 'Missing added later', mode: 'added', variants: ['compact-light'] },
  },
  render({ mode, fx, c, size }) {
    const wide = size === 'expanded';
    const planned = ['planned-added', 'planned', 'added'].includes(mode);
    const listed = mode === 'planned-added' || mode === 'added';
    const t = fx.taco;

    const status = planned
      ? c.banner({ kind: 'info', icon: 'event', title: 'Planned for Fri 4 Dec, dinner', text: listed ? 'Tortilla and Tacokrydder are on Helg.' : '2 ingredients are still missing.', actionLabel: 'Open calendar', action: 'open-calendar', actionDismiss: 'dismiss-banner' })
      : c.banner({ kind: 'info', icon: 'schedule', title: 'Uses 2 items that expire soon', text: 'Kjøttdeig tomorrow, Isbergsalat in 3 days.', actionDismiss: 'dismiss-banner' });

    const ingredientSection = c.section({
      title: 'Ingredients',
      count: '4 of 6 in stock',
      children: [
        c.stepper({ label: 'Servings', value: t.servings, actionMinus: 'servings-down', actionPlus: 'servings-up' }),
        c.list({
          items: ingredients(c, fx, listed),
          footer: mode === 'planned' ? c.button({ label: 'Add 2 missing to Helg', icon: 'add_shopping_cart', action: 'add-missing' }) : null,
        }),
      ],
    });
    const method = c.section({ title: 'Method', count: `${t.steps.length} steps`, children: c.steps({ items: t.steps }) });
    const decide = planned
      ? [{ kind: 'outlined', label: 'View Helg', icon: 'shopping_cart', action: 'view-list' }, { label: 'Cook now', icon: 'restaurant', action: 'cook' }]
      : [{ kind: 'outlined', label: 'Cook now', icon: 'restaurant', action: 'cook' }, { label: 'Plan it', icon: 'event', action: 'plan' }];

    const undo = {
      'planned-added': { message: 'Planned for Fri 4 Dec · 2 added to Helg', viewLabel: 'View list', actionView: 'view-list', actionUndo: 'undo-plan' },
      planned: { message: 'Planned for Fri 4 Dec', actionUndo: 'undo-plan' },
      added: { message: '2 ingredients added to Helg', viewLabel: 'View list', actionView: 'view-list', actionUndo: 'undo-add' },
    }[mode];

    return c.appShell({
      nav: 'home',
      width: wide ? 'page' : 'detail',
      header: {
        title: t.title,
        subtitle: `${t.time} · ${t.servings} servings`,
        back: 'back',
        crumbs: [{ label: 'Dashboard', action: 'nav-home' }, { label: 'Meals', action: 'open-calendar' }, { label: 'Recipes', action: 'back' }, { label: t.title }],
        actions: [{ icon: 'edit', ariaLabel: 'Edit recipe', action: 'edit-recipe' }],
      },
      children: wide
        ? [status, c.layout({ kind: 'split', gap: 'section', side: '360px', children: [ingredientSection, c.layout({ gap: 'section', children: [c.section({ title: 'Plan', children: decide.map((b) => c.button({ ...b, full: true })) }), method] })] })]
        : [status, ingredientSection, method],
      actionBar: wide ? null : c.actionBar({ buttons: decide }),
      undo,
      overlay: mode === 'plan' || mode === 'plan-off' ? planSheet(c, fx, mode === 'plan') : null,
    });
  },
};
