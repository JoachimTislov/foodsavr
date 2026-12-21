import { esc, cls, slot, icon } from '../tools/html.mjs';

// Rows separated by dividers, with an optional group label.
export default {
  name: 'list',
  title: 'List',
  description: 'Groups rows (product, shopping, receipt, ingredient) with outline-variant dividers. Optional group label with count, and a "Show all" footer slot.',
  css: `
.c-list { display: flex; flex-direction: column; }
.c-list__label { display: flex; align-items: center; gap: var(--space-8); min-height: 36px; font: var(--label-large); letter-spacing: var(--label-large-ls); color: var(--on-surface-variant); }
.c-list__label .ico { font-size: 18px; }
.c-list__items > * + * { border-top: 1px solid var(--outline-variant); }
.c-list--plain .c-list__items > * + * { border-top: 0; }
.c-list__foot { padding-top: var(--space-4); }
`,
  render(p) {
    const label = p.label ? `<div class="c-list__label">${p.labelIcon ? icon(p.labelIcon) : ''}<span>${esc(p.label)}</span></div>` : '';
    const foot = p.footer ? `<div class="c-list__foot">${slot(p.footer)}</div>` : '';
    return `<div class="${cls('c-list', p.plain && 'c-list--plain')}">${label}<div class="c-list__items" role="list">${(p.items ?? []).map((i) => `<div role="listitem">${i}</div>`).join('')}</div>${foot}</div>`;
  },
  states: [
    { id: 'label-footer', label: 'Group label and footer', width: 390, props: (fx, c) => ({ label: 'Bought today', labelIcon: 'check_circle', items: fx.shoppingList.items.slice(0, 2).map((i) => c.shoppingRow({ ...i, kind: 'bought', destination: 'Fridge' })), footer: c.button({ kind: 'text', label: 'Show all 6' }) }) },
  ],
};
