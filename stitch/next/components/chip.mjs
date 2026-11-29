import { esc, cls, act, icon } from '../tools/html.mjs';

// Chips from AppTheme.chipTheme (secondary container, chip radius). Filter
// chips show a check when selected, so selection is not shown by color alone.
export default {
  name: 'chip',
  title: 'Chip',
  description: 'Kinds: filter (toggle, check mark when selected), select (opens a picker, trailing arrow), assist (action with icon). 48px hit area around a 32px chip.',
  css: `
.c-chip {
  display: inline-flex; align-items: center; min-height: var(--target); padding: 0; cursor: pointer; flex: none;
}
.c-chip__body {
  display: inline-flex; align-items: center; gap: var(--space-6); height: 32px; padding: 0 var(--space-12);
  border-radius: var(--chip-radius); border: 1px solid var(--outline-variant); color: var(--on-surface-variant);
  font: var(--label-large); letter-spacing: var(--label-large-ls); white-space: nowrap;
}
.c-chip__body .ico { font-size: 18px; }
.c-chip--selected .c-chip__body { background: var(--secondary-container); color: var(--on-secondary-container); border-color: transparent; }
.c-chip--select .c-chip__body { color: var(--on-surface); }
.c-chip__count { font: var(--label-medium); opacity: 0.85; }
`,
  render(p) {
    const kind = p.kind ?? 'filter';
    const lead = kind === 'filter' && p.selected ? icon('check', { size: 18 }) : p.icon ? icon(p.icon, { size: 18 }) : '';
    const trail = kind === 'select' ? icon('arrow_drop_down', { size: 18 }) : '';
    const count = p.count !== undefined ? `<span class="c-chip__count">${esc(p.count)}</span>` : '';
    const pressed = kind === 'filter' ? ` aria-pressed="${p.selected ? 'true' : 'false'}"` : '';
    const aria = p.ariaLabel ? ` aria-label="${esc(p.ariaLabel)}"` : '';
    return `<button type="button" class="${cls('c-chip', `c-chip--${kind}`, p.selected && 'c-chip--selected')}"${pressed}${aria}${act(p.action)}><span class="c-chip__body">${lead}<span>${esc(p.label)}</span>${count}${trail}</span></button>`;
  },
  states: [
    { id: 'filter', label: 'Filter', props: { label: 'Fridge', count: 4 } },
    { id: 'filter-selected', label: 'Filter, selected', props: { label: 'Fridge', count: 4, selected: true } },
    { id: 'select', label: 'Select', props: { kind: 'select', label: 'To: Fridge', icon: 'kitchen' } },
    { id: 'assist', label: 'Assist', props: { kind: 'assist', label: 'Paste a list', icon: 'content_paste' } },
  ],
};
