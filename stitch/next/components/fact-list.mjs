import { esc, icon } from '../tools/html.mjs';

// Label/value pairs that explain a decision ("Why Lettmelk?"), with an
// optional source line so automation is traceable (#337).
export default {
  name: 'fact-list',
  title: 'Fact list',
  description: 'Two-column label/value rows with dividers, plus a source line with an icon.',
  css: `
.c-facts { display: flex; flex-direction: column; }
.c-facts__row { display: flex; justify-content: space-between; gap: var(--space-16); padding: var(--space-12) 0; border-bottom: 1px solid var(--outline-variant); }
.c-facts__label { color: var(--on-surface-variant); font: var(--body-medium); }
.c-facts__value { font: var(--body-large); text-align: right; }
.c-facts__source { display: flex; align-items: center; gap: var(--space-6); padding-top: var(--space-12); font: var(--body-small); color: var(--on-surface-variant); }
.c-facts__source .ico { font-size: 16px; }
`,
  render(p) {
    const rows = p.facts.map((f) => `<div class="c-facts__row"><span class="c-facts__label">${esc(f.label)}</span><span class="c-facts__value">${esc(f.value)}</span></div>`).join('');
    return `<div class="c-facts">${rows}${p.source ? `<p class="c-facts__source">${icon('info_outline')}${esc(p.source)}</p>` : ''}</div>`;
  },
  states: [{ id: 'default', label: 'Default', width: 380, props: { facts: [{ label: 'Bought', value: '6 times in 30 days' }, { label: 'Usually lasts', value: '5 days' }], source: 'From your receipts' } }],
};
