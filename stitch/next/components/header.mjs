import { esc, cls, slot, icon } from '../tools/html.mjs';

// Page header. Compact: top app bar with a back button (or the brand on root
// screens) and icon actions. Medium and expanded: breadcrumbs above a title
// row with actions; no back button (spec: breadcrumbs instead of back).
export default {
  name: 'header',
  title: 'Header',
  description: 'Compact top app bar (64px) with back button or LettMat brand, title and up to two icon actions. From medium: breadcrumbs, headline, subtitle status line and actions in one row that wraps.',
  css: `
.c-header { display: flex; flex-direction: column; gap: var(--space-4); }
.c-header__bar { display: flex; align-items: center; gap: var(--space-4); min-height: 64px; padding: 0 var(--space-4); }
.c-header__brand { display: inline-flex; align-items: center; gap: var(--space-8); padding-left: var(--space-12); }
.c-header__mark { width: 32px; height: 32px; border-radius: 9px; background: var(--brand); color: var(--on-brand); display: inline-flex; align-items: center; justify-content: center; }
.c-header__mark .ico { font-size: 20px; }
.c-header__brandname { font: var(--title-medium); font-weight: 700; }
.c-header__title { flex: 1; min-width: 0; font: var(--title-large); font-weight: 600; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
.c-header__actions { display: flex; align-items: center; gap: var(--space-4); }
.c-header__intro { display: flex; flex-direction: column; gap: var(--space-2); padding: 0 var(--page-pad-x); }
.c-header__headline { font: var(--headline-small); }
.c-header__sub { font: var(--body-medium); color: var(--on-surface-variant); }
.c-header--wide { padding-top: var(--space-8); gap: var(--space-8); }
.c-header--wide .c-header__crumbs { min-height: var(--target); display: flex; align-items: center; }
.c-header--wide .c-header__row { display: flex; align-items: flex-end; justify-content: space-between; flex-wrap: wrap; gap: var(--space-12); }
.c-header--wide .c-header__intro { padding: 0; }
.c-header--wide .c-header__headline { font: var(--headline-medium); }
`,
  render(p, x) {
    const subtitle = p.subtitle ? `<p class="c-header__sub">${esc(p.subtitle)}</p>` : '';
    if (x.size === 'compact') {
      const lead = p.back
        ? x.c.button({ kind: 'icon', icon: 'arrow_back', ariaLabel: 'Back', action: p.back })
        : `<span class="c-header__brand"><span class="c-header__mark">${icon('eco')}</span><span class="c-header__brandname">LettMat</span></span>`;
      const title = p.back ? `<h1 class="c-header__title">${esc(p.title)}</h1>` : '<span class="c-header__title"></span>';
      const actions = (p.actions ?? []).map((a) => x.c.button({ kind: 'icon', ...a })).join('');
      const intro = !p.back && p.title ? `<div class="c-header__intro"><h1 class="c-header__headline">${esc(p.title)}</h1>${subtitle}</div>` : p.back && p.subtitle ? `<div class="c-header__intro">${subtitle}</div>` : '';
      return `<header class="c-header c-header--compact"><div class="c-header__bar">${lead}${title}<div class="c-header__actions">${actions}</div></div>${intro}</header>`;
    }
    const crumbs = p.crumbs ? `<div class="c-header__crumbs">${x.c.breadcrumbs({ items: p.crumbs })}</div>` : '';
    const actions = [...(p.actions ?? []).map((a) => x.c.button({ kind: 'icon', ...a })), slot(p.wideActions)].join('');
    return `<header class="${cls('c-header', 'c-header--wide')}">${crumbs}<div class="c-header__row"><div class="c-header__intro"><h1 class="c-header__headline">${esc(p.title)}</h1>${subtitle}</div><div class="c-header__actions">${actions}</div></div></header>`;
  },
  states: [
    { id: 'compact-root', label: 'Compact, root screen', size: 'compact', width: 390, props: { title: 'Dashboard', subtitle: '2 to use today', actions: [{ icon: 'search', ariaLabel: 'Search' }] } },
    { id: 'compact-back', label: 'Compact, child screen', size: 'compact', width: 390, props: { title: 'Review receipt', back: 'back', actions: [{ icon: 'more_vert', ariaLabel: 'More actions' }] } },
    { id: 'wide', label: 'Expanded', size: 'expanded', width: 900, props: { title: 'Meals', subtitle: 'Week 48 · 3 planned', crumbs: [{ label: 'Dashboard', action: 'home' }, { label: 'Meals' }] } },
  ],
};
