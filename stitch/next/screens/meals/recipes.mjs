// Recipe list (exploratory, #196), opened from an empty calendar slot, so it
// knows which day it plans for. Composes components only.

export default {
  title: 'Recipes',
  design: 'G3',
  states: {
    list: { label: 'Picking for Friday', mode: 'list', variants: ['compact-light', 'expanded-light'] },
    empty: { label: 'No recipes yet', mode: 'empty', variants: ['compact-light'] },
  },
  render({ mode, fx, c }) {
    const header = {
      title: 'Recipes',
      subtitle: 'Planning dinner for Fri 4 Dec',
      back: 'back',
      crumbs: [{ label: 'Dashboard', action: 'nav-home' }, { label: 'Meals', action: 'back' }, { label: 'Recipes' }],
      actions: [{ icon: 'add', ariaLabel: 'New recipe', action: 'new-recipe' }],
    };
    if (mode === 'empty') {
      return c.appShell({
        nav: 'home',
        header,
        children: c.statePanel({
          kind: 'empty',
          icon: 'menu_book',
          title: 'No recipes yet',
          text: 'Write one, or import it from a recipe site or a photo of a cookbook page.',
          actions: [{ label: 'New recipe', icon: 'add', action: 'new-recipe' }, { kind: 'outlined', label: 'Import from link', icon: 'download', action: 'import-recipe' }],
        }),
      });
    }
    return c.appShell({
      nav: 'home',
      header,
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
