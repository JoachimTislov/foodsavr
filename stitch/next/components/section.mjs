import { esc, cls, slot } from '../tools/html.mjs';

// Dashboard/page section: a card with a title row (overline title + count,
// trailing actions) and content that spans at least the title row (spec:
// Dashboard, single compact column).
export default {
  name: 'section',
  title: 'Section',
  description: 'Card from AppTheme.cardTheme: tinted elevation 1 below expanded, flat with an outline-variant border on expanded. Title row wraps instead of colliding. `plain` drops the card.',
  css: `
.c-section { display: flex; flex-direction: column; gap: var(--item-gap); padding: var(--card-pad); border-radius: var(--card-radius); background: var(--card-bg); border: 1px solid var(--card-border); box-shadow: var(--card-shadow); min-width: 0; }
.c-section--plain { padding: 0; background: none; border: 0; box-shadow: none; }
.c-section__head { margin-top: calc(-1 * var(--space-8)); display: flex; align-items: center; justify-content: space-between; flex-wrap: wrap; gap: var(--space-4) var(--space-8); min-height: var(--target); }
.c-section__title { display: flex; align-items: baseline; gap: var(--space-8); font: var(--title-small); letter-spacing: 0.8px; text-transform: uppercase; color: var(--on-surface-variant); }
.c-section__count { font: var(--label-medium); text-transform: none; letter-spacing: var(--label-medium-ls); }
.c-section__sub { font: var(--body-small); color: var(--on-surface-variant); text-transform: none; letter-spacing: var(--body-small-ls); }
.c-section__trail { display: flex; align-items: center; flex-wrap: wrap; gap: var(--space-4); margin-right: calc(-1 * var(--space-8)); }
`,
  render(p) {
    const count = p.count !== undefined ? `<span class="c-section__count">${esc(p.count)}</span>` : '';
    const sub = p.subtitle ? `<span class="c-section__sub">${esc(p.subtitle)}</span>` : '';
    const head = p.title ? `<div class="c-section__head"><h2 class="c-section__title">${esc(p.title)}${count}${sub}</h2>${p.trailing ? `<div class="c-section__trail">${slot(p.trailing)}</div>` : ''}</div>` : '';
    return `<section class="${cls('c-section', p.plain && 'c-section--plain')}"${p.id ? ` id="${esc(p.id)}"` : ''}>${head}${slot(p.children)}</section>`;
  },
  states: [
    { id: 'card', label: 'Card with count and trailing action', width: 390, props: (fx, c) => ({ title: 'Expiring soon', count: '3', subtitle: 'next 3 days', trailing: c.button({ kind: 'text', label: 'Show all' }), children: c.list({ items: fx.expiring.slice(0, 2).map((p) => c.productRow(p)) }) }) },
    { id: 'card-wide', label: 'Expanded (flat, bordered)', size: 'expanded', width: 640, props: (fx, c) => ({ title: 'Expiring soon', count: '3', trailing: c.button({ kind: 'text', label: 'Show all' }), children: c.list({ items: fx.expiring.slice(0, 2).map((p) => c.productRow(p)) }) }) },
  ],
};
