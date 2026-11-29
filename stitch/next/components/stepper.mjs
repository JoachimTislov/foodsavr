import { esc, act, icon } from '../tools/html.mjs';

// Quantity stepper with 48px minus and plus buttons and a labelled value.
export default {
  name: 'stepper',
  title: 'Stepper',
  description: 'Labelled numeric value with 48px decrease/increase buttons that have tooltips (ux-layout-suggestions row 7). Minimum disables decrease.',
  css: `
.c-stepper { display: flex; align-items: center; justify-content: space-between; gap: var(--space-12); min-height: var(--target); }
.c-stepper__label { font: var(--body-large); letter-spacing: var(--body-large-ls); }
.c-stepper__ctl { display: inline-flex; align-items: center; border: 1px solid var(--outline-variant); border-radius: var(--radius-full); }
.c-stepper__btn { width: var(--target); height: var(--target); display: inline-flex; align-items: center; justify-content: center; color: var(--on-surface); border-radius: var(--radius-full); }
.c-stepper__btn[disabled] { color: color-mix(in srgb, var(--on-surface) 38%, transparent); cursor: default; }
.c-stepper__value { min-width: 64px; text-align: center; font: var(--title-medium); }
`,
  render(p) {
    const atMin = p.value <= (p.min ?? 1);
    return `<div class="c-stepper"><span class="c-stepper__label">${esc(p.label)}</span><span class="c-stepper__ctl"><button type="button" class="c-stepper__btn" aria-label="Decrease ${esc(p.label)}" title="Decrease"${atMin ? ' disabled' : ''}${act(p.actionMinus)}>${icon('remove')}</button><span class="c-stepper__value" aria-live="polite">${esc(p.value)}${p.unit ? ' ' + esc(p.unit) : ''}</span><button type="button" class="c-stepper__btn" aria-label="Increase ${esc(p.label)}" title="Increase"${act(p.actionPlus)}>${icon('add')}</button></span></div>`;
  },
  states: [
    { id: 'default', label: 'Default', props: { label: 'Servings', value: 4 } },
    { id: 'min', label: 'At minimum', props: { label: 'Servings', value: 1 } },
  ],
};
