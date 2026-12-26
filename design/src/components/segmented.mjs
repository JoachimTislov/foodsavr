import { esc, cls, act, icon } from '../tools/html.mjs';

// Directly ported from lib/widgets/settings/segmented_pill.dart:
// surfaceContainerHighest pill track, primary-filled active pill with bold onPrimary label.
export default {
  name: 'segmented',
  title: 'Segmented pill',
  description: 'Ported FoodSavr SegmentedPill: soft rounded track with solid primary active pill (no clunky M3 outlines or checkmarks).',
  css: `
.c-seg {
  display: inline-flex; align-items: center; gap: 2px; padding: 3px;
  background: var(--surface-container-highest); border-radius: var(--radius-full);
  width: max-content; max-width: 100%;
}
.c-seg__opt {
  display: inline-flex; align-items: center; justify-content: center; gap: 6px;
  min-height: 36px; min-width: 40px; padding: 0 12px;
  border-radius: var(--radius-full);
  font: var(--label-large); font-weight: 600; color: var(--on-surface-variant);
  white-space: nowrap;
}
.c-seg__opt--icon { padding: 0 10px; }
.c-seg__opt--on { background: var(--primary); color: var(--on-primary); }
.c-seg__opt .ico { font-size: 18px; }
`,
  render(p) {
    const opts = p.options
      .map((o) => {
        const iconOnly = !!o.icon && !o.label;
        const aria = o.ariaLabel ?? o.label ?? '';
        return `<button type="button" role="radio" aria-checked="${o.selected ? 'true' : 'false'}" aria-label="${esc(aria)}" class="${cls('c-seg__opt', o.selected && 'c-seg__opt--on', iconOnly && 'c-seg__opt--icon')}"${act(o.action)}>${o.icon ? icon(o.icon, { size: 18 }) : ''}${o.label ? `<span>${esc(o.label)}</span>` : ''}</button>`;
      })
      .join('');
    return `<div class="c-seg" role="radiogroup" aria-label="${esc(p.ariaLabel ?? '')}">${opts}</div>`;
  },
  states: [
    { id: 'theme', label: 'Theme pill', props: { ariaLabel: 'Theme', options: [{ label: 'System', selected: true }, { label: 'Light' }, { label: 'Dark' }] } },
    { id: 'icons', label: 'Compact icon pill', props: { ariaLabel: 'Theme', options: [{ icon: 'brightness_auto', ariaLabel: 'System', selected: true }, { icon: 'light_mode', ariaLabel: 'Light' }, { icon: 'dark_mode', ariaLabel: 'Dark' }] } },
  ],
};
