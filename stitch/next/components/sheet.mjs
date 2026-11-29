import { esc, cls, slot } from '../tools/html.mjs';

// Adaptive sheet: a modal bottom sheet on compact windows, a centered dialog
// from medium up. One component for every modal (ux-layout-suggestions row
// 9: one sheet component). A single close control (spec: legal modals).
export default {
  name: 'sheet',
  title: 'Adaptive sheet / dialog',
  description: 'Compact: bottom sheet, 28px top radius, drag handle, scrim, actions full width at the bottom. Medium/expanded: dialog (max 560px), actions right-aligned. One close button only. `inline` keeps it in flow (catalog only).',
  css: `
.c-sheet-layer { position: fixed; inset: 0; z-index: 30; display: flex; background: var(--scrim-color); }
.c-sheet-layer--bottom { align-items: flex-end; }
.c-sheet-layer--center { align-items: center; justify-content: center; padding: var(--space-24); }
.c-sheet-layer--inline { position: relative; inset: auto; height: 100%; }
.c-sheet { background: var(--surface-container-low); color: var(--on-surface); display: flex; flex-direction: column; max-height: 92%; width: 100%; box-shadow: var(--shadow-3); }
.c-sheet--bottom { border-radius: var(--radius-extra-large) var(--radius-extra-large) 0 0; padding-bottom: var(--space-16); }
.c-sheet--dialog { max-width: 560px; border-radius: var(--radius-extra-large); }
.c-sheet__handle { width: 32px; height: 4px; border-radius: 2px; background: var(--on-surface-variant); opacity: 0.4; margin: var(--space-16) auto var(--space-4); }
.c-sheet__head { display: flex; align-items: center; gap: var(--space-8); padding: var(--space-8) var(--space-8) var(--space-4) var(--space-24); }
.c-sheet--dialog .c-sheet__head { padding-top: var(--space-16); }
.c-sheet__title { flex: 1; font: var(--title-large); }
.c-sheet__sub { padding: 0 var(--space-24); font: var(--body-medium); color: var(--on-surface-variant); }
.c-sheet__body { padding: var(--space-12) var(--space-24); overflow: auto; display: flex; flex-direction: column; gap: var(--space-16); }
.c-sheet__actions { display: flex; gap: var(--space-8); padding: var(--space-8) var(--space-24) var(--space-8); }
.c-sheet--bottom .c-sheet__actions { flex-direction: column-reverse; }
.c-sheet--bottom .c-sheet__actions > * { width: 100%; }
.c-sheet--dialog .c-sheet__actions { justify-content: flex-end; padding-bottom: var(--space-24); }
`,
  render(p, x) {
    const bottom = x.size === 'compact';
    const close = x.c.button({ kind: 'icon', icon: 'close', ariaLabel: 'Close', action: p.actionClose });
    const actions = (p.actions ?? []).map((a) => x.c.button(a)).join('');
    const layer = bottom ? 'bottom' : 'center';
    return `<div class="${cls('c-sheet-layer', `c-sheet-layer--${layer}`, p.inline && 'c-sheet-layer--inline')}"><div class="${cls('c-sheet', bottom ? 'c-sheet--bottom' : 'c-sheet--dialog')}" role="dialog" aria-modal="true" aria-label="${esc(p.title)}">${bottom ? '<div class="c-sheet__handle" aria-hidden="true"></div>' : ''}<div class="c-sheet__head"><h2 class="c-sheet__title">${esc(p.title)}</h2>${close}</div>${p.subtitle ? `<p class="c-sheet__sub">${esc(p.subtitle)}</p>` : ''}<div class="c-sheet__body">${slot(p.children)}</div>${actions ? `<div class="c-sheet__actions">${actions}</div>` : ''}</div></div>`;
  },
  states: [
    { id: 'bottom', label: 'Compact: bottom sheet', width: 390, height: 460, props: (fx, c) => ({ inline: true, title: fx.why.milk.title, actionClose: 'close', children: c.factList({ facts: fx.why.milk.facts, source: fx.why.milk.source }), actions: [{ kind: 'outlined', label: 'Dismiss' }, { label: 'Approve' }] }) },
    { id: 'dialog', label: 'Medium and expanded: dialog', size: 'expanded', width: 640, height: 440, props: (fx, c) => ({ inline: true, title: fx.why.milk.title, actionClose: 'close', children: c.factList({ facts: fx.why.milk.facts, source: fx.why.milk.source }), actions: [{ kind: 'text', label: 'Stop suggesting' }, { kind: 'outlined', label: 'Dismiss' }, { label: 'Approve' }] }) },
  ],
};
