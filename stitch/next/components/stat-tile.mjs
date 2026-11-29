import { esc, cls, act, icon } from '../tools/html.mjs';

// Dashboard insight. With data it shows a value and opens its list; without
// data it shows the action that would fill it (spec: dashboard insights).
export default {
  name: 'stat-tile',
  title: 'Stat tile',
  description: 'Value + label + icon; tones neutral, caution, error add an icon and a word, never color only. Empty tiles show a fill action instead of "0". Whole tile is a button (ux-layout-suggestions row 7).',
  css: `
.c-stat { display: flex; flex-direction: column; align-items: flex-start; gap: var(--space-4); min-height: 96px; padding: var(--space-12) var(--space-16); width: 100%; text-align: left; color: inherit; border-radius: var(--card-radius); background: var(--surface-container-low); border: 1px solid var(--card-border); }
button.c-stat:hover { background-image: linear-gradient(var(--hover-overlay), var(--hover-overlay)); }
.c-stat__top { display: flex; align-items: center; gap: var(--space-6); color: var(--on-surface-variant); font: var(--label-large); letter-spacing: var(--label-large-ls); }
.c-stat__top .ico { font-size: 18px; }
.c-stat__value { font: var(--headline-medium); }
.c-stat__hint { font: var(--body-small); color: var(--on-surface-variant); }
.c-stat--caution { background: var(--caution-container); color: var(--on-caution-container); }
.c-stat--caution .c-stat__top, .c-stat--caution .c-stat__hint { color: var(--on-caution-container); }
.c-stat--error { background: var(--error-container); color: var(--on-error-container); }
.c-stat--error .c-stat__top, .c-stat--error .c-stat__hint { color: var(--on-error-container); }
.c-stat--empty { background: transparent; border: 1px dashed var(--outline-variant); }
.c-stat__fill { display: inline-flex; align-items: center; gap: var(--space-4); color: var(--link); font: var(--label-large); font-weight: 600; margin-top: auto; }
.c-stat__fill .ico { font-size: 18px; }
`,
  render(p) {
    const top = `<span class="c-stat__top">${icon(p.icon ?? 'inventory_2')}<span>${esc(p.label)}</span></span>`;
    if (p.value === null || p.value === undefined) {
      return `<button type="button" class="c-stat c-stat--empty"${act(p.action, p.label)}>${top}<span class="c-stat__fill">${icon('add')}<span>${esc(p.fillLabel)}</span></span></button>`;
    }
    const hint = p.hint ? `<span class="c-stat__hint">${esc(p.hint)}</span>` : '';
    return `<button type="button" class="${cls('c-stat', p.tone && `c-stat--${p.tone}`)}"${act(p.action, p.label)}>${top}<span class="c-stat__value">${esc(p.value)}</span>${hint}</button>`;
  },
  states: [
    { id: 'neutral', label: 'Value', width: 180, props: { label: 'Tracked', value: 24, icon: 'inventory_2', hint: 'in 2 inventories' } },
    { id: 'caution', label: 'Caution', width: 180, props: { label: 'Expiring', value: 3, icon: 'schedule', tone: 'caution', hint: '2 today' } },
    { id: 'error', label: 'Error', width: 180, props: { label: 'Expired', value: 1, icon: 'error_outline', tone: 'error', hint: 'since yesterday' } },
    { id: 'empty', label: 'Empty, shows fill action', width: 180, props: { label: 'Receipts', icon: 'receipt_long', fillLabel: 'Scan a receipt', action: 'scan' } },
  ],
};
