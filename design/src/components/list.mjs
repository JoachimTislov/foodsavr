import { esc, cls, slot, icon } from '../tools/html.mjs';

// Stacked list of individual FoodSavr cards (8px gap), or divided rows inside
// a SettingsSection group (divided: true, 56px left indent matching Flutter).
export default {
  name: 'list',
  title: 'List',
  description: 'Stacks individual FoodSavr cards cleanly with 8px gap. Pass divided:true inside SettingsSection groups for 56px-indented hairline dividers.',
  css: `
.c-list { display: flex; flex-direction: column; gap: var(--space-6); }
.c-list__label { display: flex; align-items: center; gap: var(--space-8); min-height: 28px; padding: 0 2px; font: var(--label-large); font-weight: 600; color: var(--on-surface-variant); }
.c-list__label .ico { font-size: 17px; }
.c-list__items { display: flex; flex-direction: column; gap: var(--space-8); }
.c-list--tight .c-list__items { gap: var(--space-6); }
.c-list--divided .c-list__items { gap: 0; }
.c-list--divided .c-list__items > * + * { position: relative; }
.c-list--divided .c-list__items > * + *::before {
  content: ""; position: absolute; top: 0; left: 56px; right: 16px; height: 1px;
  background: var(--border-group);
}
.c-list--divided-full .c-list__items { gap: 0; }
.c-list--divided-full .c-list__items > * + * { border-top: 1px solid var(--border-subtle); }
.c-list__foot { padding-top: var(--space-2); }
`,
  render(p) {
    const label = p.label ? `<div class="c-list__label">${p.labelIcon ? icon(p.labelIcon) : ''}<span>${esc(p.label)}</span></div>` : '';
    const foot = p.footer ? `<div class="c-list__foot">${slot(p.footer)}</div>` : '';
    return `<div class="${cls('c-list', p.divided && 'c-list--divided', p.dividedFull && 'c-list--divided-full', p.tight && 'c-list--tight')}">${label}<div class="c-list__items" role="list">${(p.items ?? []).map((i) => `<div role="listitem">${i}</div>`).join('')}</div>${foot}</div>`;
  },
  states: [
    { id: 'label-footer', label: 'Group label and footer', width: 390, props: (fx, c) => ({ label: 'Bought today', labelIcon: 'check_circle', items: fx.shoppingList.items.slice(0, 2).map((i) => c.shoppingRow({ ...i, kind: 'bought', destination: 'Fridge' })), footer: c.button({ kind: 'text', label: 'Show all 6' }) }) },
  ],
};
