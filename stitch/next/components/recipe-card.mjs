import { esc, cls, act, icon } from '../tools/html.mjs';

// Recipe in a list (exploratory, #196). No photos: product and recipe images
// are not planned, so a category glyph stands in. The card leads with what
// matters for waste: which expiring items it uses and what is missing.
export default {
  name: 'recipe-card',
  title: 'Recipe card',
  description: 'Glyph, title, time and servings, then status lines: "Uses 2 expiring" (caution, icon), "Have everything" or "Missing 2" (icon + text), and "Planned Fri" when on the calendar. Whole card opens the recipe.',
  css: `
.c-recipe { display: flex; gap: var(--space-12); align-items: flex-start; width: 100%; padding: var(--space-12); border-radius: var(--card-radius); background: var(--card-bg); border: 1px solid var(--card-border); box-shadow: var(--card-shadow); text-align: left; color: inherit; min-height: 96px; }
.c-recipe:hover { background-image: linear-gradient(var(--hover-overlay), var(--hover-overlay)); }
.c-recipe__glyph { width: 56px; height: 56px; border-radius: var(--control-radius); background: var(--tertiary-container); color: var(--on-tertiary-container); display: inline-flex; align-items: center; justify-content: center; flex: none; }
.c-recipe__glyph .ico { font-size: 30px; }
.c-recipe__main { flex: 1; min-width: 0; display: flex; flex-direction: column; gap: var(--space-4); }
.c-recipe__title { font: var(--title-medium); letter-spacing: var(--title-medium-ls); }
.c-recipe__meta { display: flex; gap: var(--space-12); font: var(--body-small); color: var(--on-surface-variant); }
.c-recipe__meta span { display: inline-flex; align-items: center; gap: var(--space-4); }
.c-recipe__meta .ico { font-size: 16px; }
.c-recipe__tags { display: flex; flex-wrap: wrap; gap: var(--space-6); margin-top: var(--space-2); }
.c-recipe__tag { display: inline-flex; align-items: center; gap: var(--space-4); height: 24px; padding: 0 var(--space-8); border-radius: var(--chip-radius); font: var(--label-medium); letter-spacing: var(--label-medium-ls); }
.c-recipe__tag .ico { font-size: 16px; }
.c-recipe__tag--uses { background: var(--caution-container); color: var(--on-caution-container); }
.c-recipe__tag--have { background: var(--secondary-container); color: var(--on-secondary-container); }
.c-recipe__tag--missing { border: 1px solid var(--outline); color: var(--on-surface); }
.c-recipe__tag--planned { background: var(--primary-container); color: var(--on-primary-container); }
`,
  render(p) {
    const tags = [];
    if (p.usesExpiring) tags.push(`<span class="c-recipe__tag c-recipe__tag--uses">${icon('schedule')}Uses ${esc(p.usesExpiring)} expiring</span>`);
    if (p.missing === 0) tags.push(`<span class="c-recipe__tag c-recipe__tag--have">${icon('check_circle')}Have everything</span>`);
    else if (p.missing) tags.push(`<span class="c-recipe__tag c-recipe__tag--missing">${icon('remove_shopping_cart')}Missing ${esc(p.missing)}</span>`);
    if (p.planned) tags.push(`<span class="c-recipe__tag c-recipe__tag--planned">${icon('event')}Planned ${esc(p.planned)}</span>`);
    return `<button type="button" class="${cls('c-recipe')}"${act(p.action, p.title)}><span class="c-recipe__glyph">${icon(p.glyph ?? 'restaurant')}</span><span class="c-recipe__main"><span class="c-recipe__title">${esc(p.title)}</span><span class="c-recipe__meta"><span>${icon('timer')}${esc(p.time)}</span><span>${icon('people')}${esc(p.servings)} servings</span></span><span class="c-recipe__tags">${tags.join('')}</span></span></button>`;
  },
  states: [
    { id: 'uses-expiring', label: 'Uses expiring items', width: 380, props: { title: 'Taco Friday', time: '30 min', servings: 4, glyph: 'kebab_dining', usesExpiring: 2, missing: 2 } },
    { id: 'have-all', label: 'Have everything', width: 380, props: { title: 'Omelett med ost', time: '15 min', servings: 2, glyph: 'egg', usesExpiring: 1, missing: 0 } },
    { id: 'planned', label: 'Planned', width: 380, props: { title: 'Taco Friday', time: '30 min', servings: 4, glyph: 'kebab_dining', missing: 0, planned: 'Fri 4 Dec' } },
  ],
};
