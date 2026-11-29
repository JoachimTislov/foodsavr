import { esc, cls, icon, slot } from '../tools/html.mjs';

// Whole-area states: empty, loading, error, offline. Centered, capped at the
// empty-state width. Each state says what to do next.
export default {
  name: 'state-panel',
  title: 'Empty, loading, error and offline states',
  description: 'Icon + title + text + actions. Loading uses an indeterminate bar (motion is not the only cue: the title says it is loading). Width capped at AdaptiveLayout.emptyStateMaxWidth.',
  css: `
.c-state { display: flex; flex-direction: column; align-items: center; text-align: center; gap: var(--space-12); padding: var(--space-32) var(--space-16); max-width: var(--empty-state-max-width); margin: 0 auto; }
.c-state__icon { width: 64px; height: 64px; border-radius: var(--radius-full); display: inline-flex; align-items: center; justify-content: center; background: var(--secondary-container); color: var(--on-secondary-container); }
.c-state__icon .ico { font-size: 32px; }
.c-state--error .c-state__icon { background: var(--error-container); color: var(--on-error-container); }
.c-state--offline .c-state__icon { background: var(--surface-container-high); color: var(--on-surface); }
.c-state__title { font: var(--title-medium); letter-spacing: var(--title-medium-ls); }
.c-state__text { font: var(--body-medium); color: var(--on-surface-variant); }
.c-state__actions { display: flex; flex-wrap: wrap; justify-content: center; gap: var(--space-8); margin-top: var(--space-4); }
.c-state__bar { width: 200px; height: 4px; border-radius: 2px; background: var(--secondary-container); overflow: hidden; position: relative; }
.c-state__bar::after { content: ""; position: absolute; left: 20%; width: 40%; top: 0; bottom: 0; background: var(--primary); border-radius: 2px; }
`,
  render(p, x) {
    const kind = p.kind ?? 'empty';
    const glyph = p.icon ?? { empty: 'inventory_2', loading: 'hourglass_empty', error: 'error_outline', offline: 'cloud_off' }[kind];
    const bar = kind === 'loading' ? '<div class="c-state__bar" role="progressbar" aria-label="Loading"></div>' : '';
    const actions = (p.actions ?? []).map((a) => x.c.button(a)).join('');
    return `<div class="${cls('c-state', `c-state--${kind}`)}"${kind === 'error' ? ' role="alert"' : ''}><span class="c-state__icon">${icon(glyph)}</span><p class="c-state__title">${esc(p.title)}</p>${p.text ? `<p class="c-state__text">${esc(p.text)}</p>` : ''}${bar}${actions ? `<div class="c-state__actions">${actions}</div>` : ''}${slot(p.children)}</div>`;
  },
  states: [
    { id: 'empty', label: 'Empty', width: 380, props: { kind: 'empty', title: 'No products yet', text: 'Scan a receipt or add one product to start.', actions: [{ label: 'Scan receipt', icon: 'document_scanner' }, { kind: 'outlined', label: 'Add product' }] } },
    { id: 'loading', label: 'Loading', width: 380, props: { kind: 'loading', title: 'Reading your receipt', text: 'This usually takes a few seconds.' } },
    { id: 'error', label: 'Error', width: 380, props: { kind: 'error', title: 'Could not read the receipt', text: 'The photo was too dark. Try again in better light, or type the items.', actions: [{ label: 'Try again', icon: 'refresh' }, { kind: 'outlined', label: 'Type items' }] } },
    { id: 'offline', label: 'Offline', width: 380, props: { kind: 'offline', title: 'Receipt reading needs a connection', text: 'The photo is kept. It is read when you are back online.', actions: [{ kind: 'outlined', label: 'OK' }] } },
  ],
};
