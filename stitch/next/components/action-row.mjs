import { esc, cls, act, icon } from '../tools/html.mjs';

// A navigational list row: icon, title, supporting text, chevron. Used for
// kickstarters, settings-like lists and "see all" links.
export default {
  name: 'action-row',
  title: 'Action row',
  description: 'Full-width 64px button row. Tones: default, primary (filled icon well for the recommended choice).',
  css: `
.c-arow { display: flex; align-items: center; gap: var(--space-16); min-height: 64px; width: 100%; padding: var(--space-8) var(--space-8) var(--space-8) var(--space-12); text-align: left; color: inherit; border-radius: var(--control-radius); border: 1px solid var(--outline-variant); background: var(--surface-container-lowest); }
[data-theme="dark"] .c-arow { background: var(--surface-container-low); }
.c-arow:hover { background-image: linear-gradient(var(--hover-overlay), var(--hover-overlay)); }
.c-arow__icon { width: 40px; height: 40px; border-radius: var(--control-radius); display: inline-flex; align-items: center; justify-content: center; background: var(--secondary-container); color: var(--on-secondary-container); flex: none; }
.c-arow--primary .c-arow__icon { background: var(--primary); color: var(--on-primary); }
.c-arow__main { flex: 1; min-width: 0; display: flex; flex-direction: column; gap: 2px; }
.c-arow__title { font: var(--title-medium); letter-spacing: var(--title-medium-ls); }
.c-arow__text { font: var(--body-medium); color: var(--on-surface-variant); }
.c-arow__chev { color: var(--on-surface-variant); }
`,
  render(p) {
    return `<button type="button" class="${cls('c-arow', p.tone && `c-arow--${p.tone}`)}"${act(p.action, p.title)}><span class="c-arow__icon">${icon(p.icon)}</span><span class="c-arow__main"><span class="c-arow__title">${esc(p.title)}</span>${p.text ? `<span class="c-arow__text">${esc(p.text)}</span>` : ''}</span><span class="c-arow__chev">${icon('chevron_right')}</span></button>`;
  },
  states: [
    { id: 'default', label: 'Default', width: 380, props: { icon: 'inventory_2', title: 'Create an inventory', text: 'Name it later, for example Kitchen' } },
    { id: 'primary', label: 'Recommended', width: 380, props: { icon: 'document_scanner', title: 'Scan your latest receipt', text: 'Fills an inventory in one go', tone: 'primary' } },
  ],
};
