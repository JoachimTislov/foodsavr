import { esc, cls, act, icon } from '../tools/html.mjs';

// Selectable row for an open-source package inside the license list.
// Shows package name, version/notice count, SPDX badge, and either a chevron
// (compact/medium drill-down) or selected container highlight (expanded split pane).
export default {
  name: 'license-row',
  title: 'License row',
  description: 'Third-party package row (56px min height) with version, SPDX license pill, selected highlight for expanded master-detail, and trailing chevron on stacked views.',
  css: `
.c-lrow {
  display: flex; align-items: center; gap: var(--space-12); min-height: 60px; width: 100%;
  padding: var(--space-8) var(--space-12); text-align: left; color: inherit;
  border-radius: 14px; background: var(--surface-card); border: 1px solid var(--border-subtle);
}
.c-lrow:hover { background: var(--hover-overlay); }
.c-lrow--selected { background: var(--secondary-container); color: var(--on-secondary-container); }
.c-lrow--selected:hover { background: var(--secondary-container); }
.c-lrow__main { flex: 1; min-width: 0; display: flex; flex-direction: column; gap: 2px; }
.c-lrow__name { font: var(--title-medium); font-weight: 600; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
.c-lrow__meta { font: var(--body-small); color: var(--on-surface-variant); }
.c-lrow--selected .c-lrow__meta { color: var(--on-secondary-container); opacity: 0.85; }
.c-lrow__tag {
  display: inline-flex; align-items: center; height: 26px; padding: 0 var(--space-8);
  border-radius: var(--chip-radius); border: 1px solid var(--outline-variant);
  background: var(--surface-container-lowest); color: var(--on-surface-variant);
  font: var(--label-small); font-weight: 600; white-space: nowrap; flex: none;
}
[data-theme="dark"] .c-lrow__tag { background: var(--surface-container-high); }
.c-lrow--selected .c-lrow__tag {
  background: color-mix(in srgb, var(--on-secondary-container) 10%, transparent);
  border-color: transparent; color: var(--on-secondary-container);
}
.c-lrow__chev { color: var(--on-surface-variant); flex: none; }
`,
  render(p) {
    const meta = [p.version && `v${p.version}`, p.notices].filter(Boolean).join(' · ');
    const chev = p.chevron === false ? '' : `<span class="c-lrow__chev">${icon('chevron_right')}</span>`;
    return `<button type="button" class="${cls('c-lrow', p.selected && 'c-lrow--selected')}"${p.selected ? ' aria-current="true"' : ''}${act(p.action, p.name)}><span class="c-lrow__main"><span class="c-lrow__name">${esc(p.name)}</span>${meta ? `<span class="c-lrow__meta">${esc(meta)}</span>` : ''}</span><span class="c-lrow__tag">${esc(p.license)}</span>${chev}</button>`;
  },
  states: [
    { id: 'default', label: 'Default', width: 390, props: { name: 'go_router', version: '18.2.1', notices: '1 license', license: 'BSD-3-Clause' } },
    { id: 'selected', label: 'Selected (expanded split)', width: 360, props: { name: 'go_router', version: '18.2.1', notices: '1 license', license: 'BSD-3-Clause', selected: true, chevron: false } },
  ],
};
