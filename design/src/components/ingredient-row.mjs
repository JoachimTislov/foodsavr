import { esc, cls, act, icon } from '../tools/html.mjs';

// Ingredient against the inventory: have (with where and expiry), partial,
// missing (one tap to add to the shopping list), on list.
export default {
  name: 'ingredient-row',
  title: 'Ingredient row',
  description: 'Status icon + word for have / partial / missing / on list (never color alone). Have rows show location and expiry labels; missing rows have a 48px "Add to list" button.',
  css: `
.c-ing { display: flex; align-items: center; gap: var(--space-12); min-height: 56px; padding: 8px 12px; border-radius: 14px; background: var(--surface-card); border: 1px solid var(--border-subtle); }
.c-ing__status { width: 32px; height: 32px; border-radius: var(--radius-full); display: inline-flex; align-items: center; justify-content: center; flex: none; }
.c-ing__status .ico { font-size: 20px; }
.c-ing--have .c-ing__status { background: var(--secondary-container); color: var(--on-secondary-container); }
.c-ing--partial .c-ing__status { background: var(--caution-container); color: var(--on-caution-container); }
.c-ing--missing .c-ing__status { border: 1.5px dashed var(--outline); color: var(--on-surface-variant); }
.c-ing--listed .c-ing__status { background: var(--primary-container); color: var(--on-primary-container); }
.c-ing__main { flex: 1; min-width: 0; display: flex; flex-direction: column; gap: 2px; }
.c-ing__name { font: var(--body-large); letter-spacing: var(--body-large-ls); }
.c-ing__amount { color: var(--on-surface-variant); }
.c-ing__note { display: flex; flex-wrap: wrap; align-items: center; gap: var(--space-6); font: var(--body-small); color: var(--on-surface-variant); }
`,
  render(p, x) {
    const s = p.status ?? 'have';
    const glyph = { have: 'check', partial: 'timelapse', missing: 'remove_shopping_cart', listed: 'shopping_cart' }[s];
    const word = { have: 'In stock', partial: `Only ${p.haveAmount ?? 'some'}`, missing: 'Missing', listed: `On ${p.list ?? 'list'}` }[s];
    const labels = s === 'have' || s === 'partial' ? `${p.days !== undefined ? x.c.expiryLabel({ days: p.days }) : ''}${p.location ? x.c.locationLabel({ location: p.location }) : ''}` : '';
    const trail = s === 'missing' && p.actionAdd ? x.c.button({ kind: 'text', icon: 'add_shopping_cart', label: 'Add', action: p.actionAdd }) : '';
    return `<div class="${cls('c-ing', `c-ing--${s}`)}"><span class="c-ing__status" role="img" aria-label="${esc(word)}">${icon(glyph)}</span><span class="c-ing__main"><span class="c-ing__name">${esc(p.name)} <span class="c-ing__amount">· ${esc(p.amount)}</span></span><span class="c-ing__note"><span>${esc(word)}</span>${labels}</span></span>${trail}</div>`;
  },
  states: [
    { id: 'have', label: 'Have, expiring', width: 380, props: { name: 'Kjøttdeig', amount: '400 g', status: 'have', days: 1, location: 'Fridge' } },
    { id: 'partial', label: 'Partly in stock', width: 380, props: { name: 'Revet ost', amount: '200 g', status: 'partial', haveAmount: '100 g', days: 9, location: 'Fridge' } },
    { id: 'missing', label: 'Missing', width: 380, props: { name: 'Tortilla', amount: '8 pc', status: 'missing', actionAdd: 'add' } },
    { id: 'listed', label: 'On shopping list', width: 380, props: { name: 'Tortilla', amount: '8 pc', status: 'listed', list: 'Helg' } },
  ],
};
