import { esc, cls, act, icon } from '../tools/html.mjs';

export default {
  name: 'chip',
  title: 'Chip',
  description: 'Clean FoodSavr filter/select/assist chips with soft borders and secondaryContainer active fill.',
  css: `
.c-chip { display: inline-flex; align-items: center; min-height: 40px; padding: 0; cursor: pointer; flex: none; }
.c-chip__body {
  display: inline-flex; align-items: center; gap: 6px; height: 34px; padding: 0 12px;
  border-radius: var(--chip-radius); border: 1px solid var(--border-subtle);
  background: var(--surface-card); color: var(--on-surface-variant);
  font: var(--label-large); font-size: 13.5px; white-space: nowrap;
}
.c-chip__body .ico { font-size: 17px; }
.c-chip--selected .c-chip__body { background: var(--secondary-container); color: var(--on-secondary-container); border-color: transparent; font-weight: 600; }
.c-chip--tonal .c-chip__body { background: var(--primary-container); color: var(--on-primary-container); border-color: transparent; font-weight: 600; }
.c-chip--select .c-chip__body { color: var(--on-surface); font-weight: 500; }
.c-chip__count { font: var(--label-medium); opacity: 0.78; }
`,
  render(p) {
    const kind = p.kind ?? 'filter';
    const lead = kind === 'filter' && p.selected ? icon('check', { size: 17 }) : p.icon ? icon(p.icon, { size: 17 }) : '';
    const trail = kind === 'select' ? icon('arrow_drop_down', { size: 18 }) : '';
    const count = p.count !== undefined ? `<span class="c-chip__count">${esc(p.count)}</span>` : '';
    const pressed = kind === 'filter' ? ` aria-pressed="${p.selected ? 'true' : 'false'}"` : '';
    const aria = p.ariaLabel ? ` aria-label="${esc(p.ariaLabel)}"` : '';
    return `<button type="button" class="${cls('c-chip', `c-chip--${kind}`, p.selected && 'c-chip--selected', p.tonal && 'c-chip--tonal')}"${pressed}${aria}${act(p.action)}><span class="c-chip__body">${lead}<span>${esc(p.label)}</span>${count}${trail}</span></button>`;
  },
  states: [
    { id: 'filter', label: 'Filter', props: { label: 'Fridge', count: 9 } },
    { id: 'filter-selected', label: 'Filter, selected', props: { label: 'Fridge', count: 9, selected: true } },
    { id: 'select', label: 'Select', props: { kind: 'select', label: 'All stores (3)', icon: 'storefront' } },
    { id: 'tonal', label: 'Tonal highlight', props: { kind: 'assist', label: '4 suggested', icon: 'auto_awesome', tonal: true } },
  ],
};
