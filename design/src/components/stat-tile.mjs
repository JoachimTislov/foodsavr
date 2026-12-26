import { esc, cls, act, icon } from '../tools/html.mjs';

// Directly ported from lib/widgets/dashboard/insight_tile.dart:
// Compact 48px horizontal pill-card with primary icon, bold count, and muted label.
export default {
  name: 'stat-tile',
  title: 'Insight tile',
  description: 'Ported FoodSavr InsightTile: compact 48px flat pill-card with icon, bold value, and label (replaces bulky 96px M3 stat boxes).',
  css: `
.c-stat {
  display: flex; align-items: center; gap: 8px; min-height: 48px;
  padding: 8px 12px; width: 100%; text-align: left; color: inherit;
  border-radius: 14px; background: var(--surface-card); border: 1px solid var(--border-subtle);
}
button.c-stat:hover { background-image: linear-gradient(var(--hover-overlay), var(--hover-overlay)); }
.c-stat__ico { color: var(--primary); display: inline-flex; flex: none; }
.c-stat__ico .ico { font-size: 19px; }
.c-stat__body { display: flex; flex-direction: column; min-width: 0; gap: 1px; }
.c-stat__line { display: flex; align-items: baseline; gap: 5px; flex-wrap: wrap; }
.c-stat__value { font: var(--title-small); font-size: 15px; font-weight: 700; color: var(--on-surface); }
.c-stat__label { font: var(--label-medium); color: var(--on-surface-variant); white-space: nowrap; }
.c-stat__hint { font: var(--body-small); font-size: 11.5px; color: var(--on-surface-variant); }
.c-stat--caution {
  background: color-mix(in srgb, var(--caution-fg) 8%, var(--surface-card));
  border-color: color-mix(in srgb, var(--caution-fg) 28%, transparent);
}
.c-stat--caution .c-stat__ico, .c-stat--caution .c-stat__value { color: var(--caution-fg); }
.c-stat--error {
  background: color-mix(in srgb, var(--error) 8%, var(--surface-card));
  border-color: color-mix(in srgb, var(--error) 30%, transparent);
}
.c-stat--error .c-stat__ico, .c-stat--error .c-stat__value { color: var(--error); }
.c-stat--empty { background: transparent; border: 1px dashed var(--outline-variant); }
.c-stat__fill { font: var(--label-medium); font-weight: 600; color: var(--link); }
`,
  render(p) {
    const ico = `<span class="c-stat__ico">${icon(p.icon ?? 'inventory_2', { size: 19 })}</span>`;
    if (p.value === null || p.value === undefined) {
      return `<button type="button" class="c-stat c-stat--empty"${act(p.action, p.label)}>${ico}<span class="c-stat__body"><span class="c-stat__label">${esc(p.label)}</span><span class="c-stat__fill">${esc(p.fillLabel)}</span></span></button>`;
    }
    const hint = p.hint ? `<span class="c-stat__hint">${esc(p.hint)}</span>` : '';
    return `<button type="button" class="${cls('c-stat', p.tone && `c-stat--${p.tone}`)}"${act(p.action, p.label)}>${ico}<span class="c-stat__body"><span class="c-stat__line"><span class="c-stat__value">${esc(p.value)}</span><span class="c-stat__label">${esc(p.label)}</span></span>${hint}</span></button>`;
  },
  states: [
    { id: 'neutral', label: 'Tracked', width: 160, props: { label: 'Tracked', value: 24, icon: 'inventory_2_outlined' } },
    { id: 'caution', label: 'Expiring', width: 160, props: { label: 'Expiring', value: 4, icon: 'schedule', tone: 'caution' } },
    { id: 'error', label: 'Expired', width: 160, props: { label: 'Expired', value: 1, icon: 'error_outline', tone: 'error' } },
    { id: 'empty', label: 'Empty fill action', width: 160, props: { label: 'Receipts', icon: 'receipt_long', fillLabel: 'Scan receipt', action: 'scan' } },
  ],
};
