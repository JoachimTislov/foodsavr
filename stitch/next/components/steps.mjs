import { esc } from '../tools/html.mjs';

// Numbered method steps (recipe detail).
export default {
  name: 'steps',
  title: 'Steps',
  description: 'Ordered list with 28px numbered markers; body-large text for reading while cooking.',
  css: `
.c-steps { display: flex; flex-direction: column; gap: var(--space-12); counter-reset: step; }
.c-steps__item { display: flex; gap: var(--space-12); font: var(--body-large); letter-spacing: var(--body-large-ls); }
.c-steps__n { width: 28px; height: 28px; border-radius: var(--radius-full); background: var(--secondary-container); color: var(--on-secondary-container); font: var(--label-large); display: inline-flex; align-items: center; justify-content: center; flex: none; }
`,
  render(p) {
    return `<ol class="c-steps">${p.items.map((s, i) => `<li class="c-steps__item"><span class="c-steps__n" aria-hidden="true">${i + 1}</span><span>${esc(s)}</span></li>`).join('')}</ol>`;
  },
  states: [{ id: 'default', label: 'Default', width: 380, props: { items: ['Brown the mince, about 5 minutes.', 'Add the spice mix and 1 dl water.'] } }],
};
