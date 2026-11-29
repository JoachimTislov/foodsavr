import { esc, cls, act, icon } from '../tools/html.mjs';

// Main navigation (lib/views/main_navigation_view.dart): Dashboard,
// Inventory, Shopping list, then Profile and Settings. Compact: bottom
// navigation bar with all five. Medium: rail with labels under icons.
// Expanded from 1200: labels beside icons; profile and settings are slim
// buttons at the bottom left (spec: Sign-in and account).
const MAIN = [
  { id: 'home', label: 'Dashboard', icon: 'home_outlined', on: 'home' },
  { id: 'inventory', label: 'Inventory', icon: 'inventory_2_outlined', on: 'inventory_2' },
  { id: 'shopping', label: 'Shopping', icon: 'shopping_cart_outlined', on: 'shopping_cart' },
];
const FOOT = [
  { id: 'profile', label: 'Profile', icon: 'person_outline', on: 'person' },
  { id: 'settings', label: 'Settings', icon: 'settings_outlined', on: 'settings' },
];

export default {
  name: 'nav',
  title: 'Navigation bar and rail',
  description: 'Selected destination: indicator pill + filled icon + bold label (not color alone), aria-current. Badge shows a count with a label. Window sizes: compact bar, medium rail, extended rail (>= 1200).',
  css: `
.c-nav { background: var(--surface); color: var(--on-surface-variant); }
.c-nav__item { display: flex; align-items: center; color: inherit; text-decoration: none; position: relative; }
.c-nav__ind { display: inline-flex; align-items: center; justify-content: center; border-radius: var(--radius-full); position: relative; }
.c-nav__item--on { color: var(--on-surface); }
.c-nav__item--on .c-nav__ind { background: var(--secondary-container); color: var(--on-secondary-container); }
.c-nav__item--on .c-nav__label { font-weight: 700; }
.c-nav__label { font: var(--label-medium); letter-spacing: var(--label-medium-ls); }
.c-nav__badge { position: absolute; top: -2px; right: 8px; min-width: 16px; height: 16px; padding: 0 4px; border-radius: 8px; background: var(--error); color: var(--on-error); font: var(--label-small); display: inline-flex; align-items: center; justify-content: center; }

.c-nav--bar { display: grid; grid-template-columns: repeat(5, 1fr); height: 80px; border-top: 1px solid var(--outline-variant); background: var(--surface-container); }
.c-nav--bar .c-nav__item { flex-direction: column; justify-content: center; gap: var(--space-4); min-height: 80px; }
.c-nav--bar .c-nav__ind { width: 64px; height: 32px; }

.c-nav--rail { display: flex; flex-direction: column; align-items: center; width: 80px; height: 100%; padding: var(--space-12) 0 var(--space-16); border-right: 1px solid var(--outline-variant); gap: var(--space-4); }
.c-nav__brand { width: 40px; height: 40px; border-radius: 11px; background: var(--brand); color: var(--on-brand); display: inline-flex; align-items: center; justify-content: center; margin-bottom: var(--space-16); flex: none; }
.c-nav--rail .c-nav__group { display: flex; flex-direction: column; gap: var(--space-4); width: 100%; }
.c-nav--rail .c-nav__item { flex-direction: column; gap: var(--space-4); min-height: 64px; justify-content: center; }
.c-nav--rail .c-nav__ind { width: 56px; height: 32px; }
.c-nav__spacer { flex: 1; }
.c-nav__foot { display: flex; flex-direction: column; gap: var(--space-4); width: 100%; align-items: center; }
.c-nav--rail .c-nav__foot .c-nav__item { min-height: var(--target); width: var(--target); }
.c-nav--rail .c-nav__foot .c-nav__label { display: none; }
.c-nav--rail .c-nav__foot .c-nav__ind { width: 40px; height: 40px; }

.c-nav--extended { width: 240px; align-items: stretch; padding: var(--space-12) var(--space-12) var(--space-16); }
.c-nav--extended .c-nav__brandrow { display: flex; align-items: center; gap: var(--space-12); padding: 0 var(--space-4) var(--space-16); }
.c-nav--extended .c-nav__brand { margin: 0; }
.c-nav--extended .c-nav__brandname { font: var(--title-medium); font-weight: 700; color: var(--on-surface); }
.c-nav--extended .c-nav__item { flex-direction: row; min-height: 56px; }
.c-nav--extended .c-nav__ind { width: 100%; height: 56px; justify-content: flex-start; gap: var(--space-12); padding: 0 var(--space-16); }
.c-nav--extended .c-nav__label { font: var(--label-large); letter-spacing: var(--label-large-ls); }
.c-nav--extended .c-nav__badge { position: static; margin-left: auto; }
.c-nav--extended .c-nav__foot { flex-direction: row; justify-content: flex-start; gap: var(--space-8); padding: 0 var(--space-4); }
.c-nav--extended .c-nav__foot .c-nav__item { min-height: var(--target); width: auto; }
.c-nav--extended .c-nav__foot .c-nav__ind { width: auto; height: 40px; padding: 0 var(--space-12); gap: var(--space-8); border: 1px solid var(--outline-variant); }
.c-nav--extended .c-nav__foot .c-nav__label { display: inline; font: var(--label-medium); }
`,
  render(p, x) {
    const badges = p.badges ?? {};
    const item = (d) => {
      const on = p.selected === d.id;
      const badge = badges[d.id] ? `<span class="c-nav__badge" aria-label="${esc(badges[d.id])} new">${esc(badges[d.id])}</span>` : '';
      return `<a href="#" class="${cls('c-nav__item', on && 'c-nav__item--on')}"${on ? ' aria-current="page"' : ''}${act(`nav-${d.id}`)}><span class="c-nav__ind">${icon(on ? d.on : d.icon)}${x.size === 'expanded' ? `<span class="c-nav__label">${esc(d.label)}</span>${badge}` : badge}</span>${x.size === 'expanded' ? '' : `<span class="c-nav__label">${esc(d.label)}</span>`}</a>`;
    };
    if (x.size === 'compact') {
      return `<nav class="c-nav c-nav--bar" aria-label="Main">${[...MAIN, ...FOOT].map(item).join('')}</nav>`;
    }
    const extended = x.size === 'expanded';
    const brand = extended
      ? `<div class="c-nav__brandrow"><span class="c-nav__brand">${icon('eco')}</span><span class="c-nav__brandname">LettMat</span></div>`
      : `<span class="c-nav__brand" role="img" aria-label="LettMat">${icon('eco')}</span>`;
    return `<nav class="${cls('c-nav', 'c-nav--rail', extended && 'c-nav--extended')}" aria-label="Main">${brand}<div class="c-nav__group">${MAIN.map(item).join('')}</div><span class="c-nav__spacer"></span><div class="c-nav__foot">${FOOT.map(item).join('')}</div></nav>`;
  },
  states: [
    { id: 'bar', label: 'Compact bar, Dashboard selected', size: 'compact', width: 390, props: { selected: 'home' } },
    { id: 'bar-badge', label: 'Compact bar, Shopping with badge', size: 'compact', width: 390, props: { selected: 'shopping', badges: { shopping: 4 } } },
    { id: 'rail', label: 'Medium rail', size: 'medium', width: 80, height: 560, props: { selected: 'home', badges: { shopping: 4 } } },
    { id: 'extended', label: 'Expanded rail (from 1200)', size: 'expanded', width: 240, height: 560, props: { selected: 'shopping', badges: { shopping: 4 } } },
  ],
};
