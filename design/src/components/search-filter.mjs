import { esc, act, icon } from '../tools/html.mjs';

export default {
  name: 'search-filter',
  title: 'Search and filter',
  description: 'Filter chips and sort picker above a crisp FoodSavr search input on the page canvas.',
  css: `
.c-search { display: flex; flex-direction: column; gap: var(--space-8); }
.c-search__field {
  display: flex; align-items: center; gap: var(--space-8); min-height: 46px;
  padding: 0 var(--space-4) 0 14px; border-radius: 14px;
  border: 1px solid var(--border-subtle); background: var(--input-fill); color: var(--on-surface-variant);
}
.c-search__field--focus { border: var(--focus-ring-width) solid var(--focus-ring); }
.c-search__input { flex: 1; min-width: 0; border: 0; background: transparent; outline: none; font: var(--body-medium); color: var(--on-surface); padding: 10px 0; }
.c-search__input::placeholder { color: var(--on-surface-variant); }
.c-search__chips { display: flex; flex-wrap: wrap; align-items: center; gap: 4px 6px; }
.c-search__spacer { flex: 1; }
.c-search__result { font: var(--body-small); color: var(--on-surface-variant); }
`,
  render(p, x) {
    const clear = p.query ? x.c.button({ kind: 'icon', icon: 'close', ariaLabel: 'Clear search', action: p.actionClear }) : '';
    const field = `<label class="c-search__field${p.focus ? ' c-search__field--focus' : ''}">${icon(p.icon ?? 'search', { size: 20 })}<span class="sr-only">${esc(p.placeholder)}</span><input class="c-search__input" type="search" placeholder="${esc(p.placeholder)}" value="${esc(p.query ?? '')}"${act(p.action)}>${clear}</label>`;
    const chips = (p.filters ?? []).map((f) => x.c.chip({ ...f, kind: 'filter' })).join('');
    const sort = p.sort ? `<span class="c-search__spacer"></span>${x.c.chip({ kind: 'select', label: `Sort: ${p.sort}`, icon: 'sort', action: p.actionSort })}` : '';
    const result = p.result ? `<span class="c-search__result" aria-live="polite">${esc(p.result)}</span>` : '';
    return `<div class="c-search" role="search">${chips || sort ? `<div class="c-search__chips">${chips}${sort}</div>` : ''}${field}${result}</div>`;
  },
  states: [
    { id: 'idle', label: 'Idle with filters', width: 380, props: { placeholder: 'Search products', filters: [{ label: 'Fridge', count: 9 }, { label: 'Freezer', count: 6 }, { label: 'Pantry', count: 9 }] } },
    { id: 'filtered', label: 'Filter and sort', width: 380, props: { placeholder: 'Search products', filters: [{ label: 'Fridge', count: 9, selected: true }, { label: 'Freezer', count: 6 }], sort: 'Expiry' } },
    { id: 'typed', label: 'Typed, focused', width: 380, props: { placeholder: 'Search products', query: 'melk', focus: true, result: '2 results' } },
  ],
};
