import { esc, act } from '../tools/html.mjs';

// Snackbar for automatic or bulk changes: what happened, View and Undo
// (#337, ux-layout-suggestions row 13). Inverse surface for contrast.
export default {
  name: 'undo-message',
  title: 'Undo message',
  description: 'Inverse-surface snackbar, one line of what changed plus View and Undo (48px). Placed by app-shell above the navigation bar. `done` state confirms an undo.',
  css: `
.c-undo { display: flex; align-items: center; gap: var(--space-8); min-height: 56px; padding: var(--space-4) var(--space-8) var(--space-4) var(--space-16); border-radius: 4px; background: var(--inverse-surface); color: var(--inverse-on-surface); box-shadow: var(--shadow-3); font: var(--body-medium); letter-spacing: var(--body-medium-ls); }
[data-size="expanded"] .c-undo, [data-size="medium"] .c-undo { border-radius: var(--control-radius); }
.c-undo__text { flex: 1; min-width: 0; padding: var(--space-8) 0; }
.c-undo__btn { min-height: var(--target); padding: 0 var(--space-12); color: var(--inverse-primary); font: var(--label-large); font-weight: 600; border-radius: var(--control-radius); }
.c-undo__btn:hover { background: color-mix(in srgb, var(--inverse-primary) 10%, transparent); }
`,
  render(p) {
    const view = p.viewLabel ? `<button type="button" class="c-undo__btn"${act(p.actionView)}>${esc(p.viewLabel)}</button>` : '';
    const undo = p.done ? '' : `<button type="button" class="c-undo__btn"${act(p.actionUndo)}>Undo</button>`;
    return `<div class="c-undo" role="status" aria-live="polite"><span class="c-undo__text">${esc(p.message)}</span>${view}${undo}</div>`;
  },
  states: [
    { id: 'added', label: 'After an automatic add', width: 380, props: { message: 'Added 11 items to Fridge', viewLabel: 'View' } },
    { id: 'single', label: 'Single change', width: 380, props: { message: 'Lettmelk added to Helg' } },
    { id: 'done', label: 'After Undo', width: 380, props: { message: 'Removed the 11 items again', done: true } },
  ],
};
