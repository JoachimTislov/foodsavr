import { esc, cls, act, icon } from '../tools/html.mjs';

// Material 3 segmented button: one choice of a few. The selected segment
// carries a check mark as well as the container color.
export default {
  name: 'segmented',
  title: 'Segmented button',
  description: 'Single-select segments, 48px tall. Selected segment shows a check.',
  css: `
.c-seg { display: inline-flex; align-items: stretch; width: max-content; max-width: 100%; min-height: var(--target); border: 1px solid var(--outline); border-radius: var(--radius-full); overflow: hidden; }
.c-seg__opt { display: inline-flex; align-items: center; gap: var(--space-8); min-height: calc(var(--target) - 2px); padding: 0 var(--space-16); font: var(--label-large); letter-spacing: var(--label-large-ls); color: var(--on-surface); }
.c-seg__opt + .c-seg__opt { border-left: 1px solid var(--outline); }
.c-seg__opt--on { background: var(--secondary-container); color: var(--on-secondary-container); }
.c-seg__opt .ico { font-size: 18px; }
`,
  render(p) {
    const opts = p.options
      .map((o) => `<button type="button" role="radio" aria-checked="${o.selected ? 'true' : 'false'}" class="${cls('c-seg__opt', o.selected && 'c-seg__opt--on')}"${act(o.action)}>${o.selected ? icon('check') : o.icon ? icon(o.icon) : ''}<span>${esc(o.label)}</span></button>`)
      .join('');
    return `<div class="c-seg" role="radiogroup" aria-label="${esc(p.ariaLabel ?? '')}">${opts}</div>`;
  },
  states: [
    { id: 'week', label: 'Week selected', props: { ariaLabel: 'Calendar view', options: [{ label: 'Week', selected: true }, { label: 'Month' }] } },
    { id: 'month', label: 'Month selected', props: { ariaLabel: 'Calendar view', options: [{ label: 'Week' }, { label: 'Month', selected: true }] } },
  ],
};
