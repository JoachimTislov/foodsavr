import { esc, act, icon } from '../tools/html.mjs';

// Filter chips and a sort picker on their own line above the search field,
// so badges never collide and sit above it (specs/user-stories.md:54).
export default {
  name: 'search-filter',
  title: 'Search and filter',
  description: 'Filter chips with counts and an optional sort select above the field (spec: badges sit above the search field), then the search field (input theme: filled 30% surface-container-highest, outline-variant border, focus ring). Clear button when a query is typed.',
  css: `
.c-search { display: flex; flex-direction: column; gap: var(--space-4); }
.c-search__field { display: flex; align-items: center; gap: var(--space-8); min-height: 52px; padding: 0 var(--space-4) 0 var(--space-16); border-radius: var(--control-radius); border: 1px solid var(--outline-variant); background: var(--input-fill); color: var(--on-surface-variant); }
.c-search__field--focus { border: var(--focus-ring-width) solid var(--focus-ring); }
.c-search__input { flex: 1; min-width: 0; border: 0; background: transparent; outline: none; font: var(--body-large); letter-spacing: var(--body-large-ls); color: var(--on-surface); padding: var(--space-12) 0; }
.c-search__input::placeholder { color: var(--on-surface-variant); }
.c-search__chips { display: flex; flex-wrap: wrap; align-items: center; column-gap: var(--space-8); }
.c-search__spacer { flex: 1; }
.c-search__result { font: var(--body-small); color: var(--on-surface-variant); }
`,
  render(p, x) {
    const clear = p.query ? x.c.button({ kind: 'icon', icon: 'close', ariaLabel: 'Clear search', action: p.actionClear }) : '';
    const field = `<label class="c-search__field${p.focus ? ' c-search__field--focus' : ''}">${icon(p.icon ?? 'search')}<span class="sr-only">${esc(p.placeholder)}</span><input class="c-search__input" type="search" placeholder="${esc(p.placeholder)}" value="${esc(p.query ?? '')}"${act(p.action)}>${clear}</label>`;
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
