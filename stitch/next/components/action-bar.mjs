import { esc, slot } from '../tools/html.mjs';

// Sticky bottom bar for a screen's final decision (e.g. "Add 11 items").
// Optional summary text on the left; buttons on the right.
export default {
  name: 'action-bar',
  title: 'Action bar',
  description: 'Surface-container bar with a top divider, sticky at the bottom of the content. Compact: summary above full-width buttons when space is short. Wide: one row in the content column.',
  css: `
.c-abar { display: flex; align-items: center; gap: var(--space-8); flex-wrap: wrap; padding: var(--space-12) var(--page-pad-x); background: var(--surface-container); border-top: 1px solid var(--outline-variant); }
.c-abar__summary { flex: 1 1 140px; font: var(--body-medium); color: var(--on-surface-variant); }
.c-abar__buttons { display: flex; gap: var(--space-8); flex: 1 1 auto; justify-content: flex-end; }
[data-size="compact"] .c-abar__buttons > :last-child { flex: 1; }
[data-size="medium"] .c-abar, [data-size="expanded"] .c-abar { max-width: calc(var(--shell-max) + 2 * var(--page-pad-x)); margin: 0 auto; width: 100%; border-radius: var(--card-radius) var(--card-radius) 0 0; }
`,
  render(p, x) {
    const summary = p.summary ? `<p class="c-abar__summary">${esc(p.summary)}</p>` : '';
    return `<div class="c-abar">${summary}<div class="c-abar__buttons">${(p.buttons ?? []).map((b) => x.c.button(b)).join('')}${slot(p.extra)}</div></div>`;
  },
  states: [
    { id: 'review', label: 'Review decision', width: 390, size: 'compact', props: { summary: '9 ready · 2 to check', buttons: [{ kind: 'outlined', label: 'Cancel' }, { label: 'Add 11 items' }] } },
  ],
};
