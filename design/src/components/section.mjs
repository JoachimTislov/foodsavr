import { esc, cls, slot } from '../tools/html.mjs';

// FoodSavr section:
//  default   Canvas-level section directly on #f6f8f8/#101f22 (matches
//            ExpiringSoonSection & DashboardCollectionsSection — bold title
//            outside, individual crisp cards below; NO giant outer M3 box).
//  group     SettingsSection (lib/widgets/settings/settings_section.dart):
//            uppercase labelSmall outside above a flat 20px surfaceContainer
//            group with hairline border.
//  card      Clean flat white/surface card for forms or empty states.
export default {
  name: 'section',
  title: 'Section',
  description: 'Canvas-level FoodSavr section by default (bold title + individual cards below, no giant outer M3 box). Use surface:"group" for SettingsSection or surface:"card" for a single flat card.',
  css: `
.c-section { display: flex; flex-direction: column; gap: var(--space-8); min-width: 0; }
.c-section__head { display: flex; align-items: center; justify-content: space-between; flex-wrap: wrap; gap: var(--space-4) var(--space-8); min-height: 32px; }
.c-section__title { display: inline-flex; align-items: center; gap: var(--space-8); font: var(--title-large); font-size: 18px; font-weight: 700; letter-spacing: -0.01em; color: var(--on-surface); }
.c-section__count { display: inline-flex; align-items: center; justify-content: center; min-width: 22px; height: 22px; padding: 0 7px; border-radius: var(--radius-full); background: var(--surface-container-high); color: var(--on-surface-variant); font: var(--label-small); font-weight: 600; letter-spacing: 0; }
.c-section__sub { font: var(--body-small); color: var(--on-surface-variant); font-weight: 400; }
.c-section__trail { display: flex; align-items: center; flex-wrap: wrap; gap: var(--space-4); margin-right: calc(-1 * var(--space-8)); }
.c-section__trail .c-button--text { min-height: 36px; padding-top: 6px; padding-bottom: 6px; }
.c-section__body { display: flex; flex-direction: column; gap: var(--space-8); min-width: 0; }

/* SettingsSection (lib/widgets/settings/settings_section.dart) */
.c-section--group { gap: var(--space-6); }
.c-section--group .c-section__head { min-height: 20px; padding: 0 var(--space-8); }
.c-section--group .c-section__title { font: var(--label-small); font-weight: 700; letter-spacing: 1.1px; text-transform: uppercase; color: var(--on-surface-variant); }
.c-section--group .c-section__body {
  background: var(--surface-group);
  border: 1px solid var(--border-group);
  border-radius: 20px;
  padding: var(--space-6) var(--space-12);
  gap: 0;
  overflow: hidden;
}
.c-section--group.c-section--flush .c-section__body { padding: 4px 0; }

/* Clean flat card surface (forms, single summary cards) */
.c-section--card .c-section__body {
  background: var(--surface-card);
  border: 1px solid var(--border-subtle);
  border-radius: var(--card-radius);
  padding: var(--card-pad);
  gap: var(--item-gap);
}
`,
  render(p) {
    const surface = p.surface ?? (p.plain ? 'plain' : 'open');
    const count = p.count !== undefined ? `<span class="c-section__count">${esc(p.count)}</span>` : '';
    const sub = p.subtitle ? `<span class="c-section__sub">${esc(p.subtitle)}</span>` : '';
    const head = p.title ? `<div class="c-section__head"><h2 class="c-section__title">${esc(p.title)}${count}${sub}</h2>${p.trailing ? `<div class="c-section__trail">${slot(p.trailing)}</div>` : ''}</div>` : '';
    return `<section class="${cls('c-section', surface !== 'open' && `c-section--${surface}`, p.flush && 'c-section--flush')}"${p.id ? ` id="${esc(p.id)}"` : ''}>${head}<div class="c-section__body">${slot(p.children)}</div></section>`;
  },
  states: [
    { id: 'open', label: 'App section (canvas title + cards)', width: 390, props: (fx, c) => ({ title: 'Expiring soon', count: '3', subtitle: 'next 3 days', trailing: c.button({ kind: 'text', label: 'Show all' }), children: c.list({ items: fx.expiring.slice(0, 2).map((p) => c.productRow(p)) }) }) },
    { id: 'group', label: 'SettingsSection group', width: 390, props: (fx, c) => ({ title: 'General', surface: 'group', flush: true, children: c.list({ divided: true, items: [c.actionRow({ variant: 'settings', icon: 'person_outline', title: 'Account', text: 'Joachim · Google connected' }), c.actionRow({ variant: 'settings', icon: 'tune', title: 'Features & modes', text: 'Modules · Switcher · Camera' })] }) }) },
  ],
};
