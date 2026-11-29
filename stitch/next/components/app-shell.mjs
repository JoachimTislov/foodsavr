import { cls, slot } from '../tools/html.mjs';

// Window frame for every screen: navigation, header, content column,
// sticky bottom actions, undo message and modal layer, per window size.
export default {
  name: 'app-shell',
  title: 'App shell',
  description: 'Compact: header, content, then a sticky bottom group (action bar, undo message, navigation bar). Medium/expanded: rail on the left, header and content in a centered column capped at the size token (760 / 960) or the detail width; the undo message floats bottom-left of the content.',
  css: `
.c-shell { min-height: 100vh; background: var(--surface); color: var(--on-surface); }
.c-shell--compact { display: flex; flex-direction: column; }
.c-shell--compact .c-shell__body { flex: 1; display: flex; flex-direction: column; }
.c-shell__content { display: flex; flex-direction: column; gap: var(--section-gap); padding: var(--page-pad-y) var(--page-pad-x) var(--space-24); width: 100%; }
.c-shell--compact .c-shell__bottom { position: sticky; bottom: 0; z-index: 10; }
.c-shell__undo { padding: 0 var(--space-8) var(--space-8); }
.c-shell--wide { display: grid; grid-template-columns: auto minmax(0, 1fr); }
.c-shell--wide .c-shell__rail { position: sticky; top: 0; height: 100vh; }
.c-shell--wide .c-shell__body { display: flex; flex-direction: column; min-width: 0; }
.c-shell--wide .c-shell__column { width: 100%; max-width: calc(var(--shell-max) + 2 * var(--page-pad-x)); margin: 0 auto; padding: 0 var(--page-pad-x); display: flex; flex-direction: column; gap: var(--space-8); }
.c-shell--wide .c-shell__content { padding: var(--space-8) 0 var(--space-32); }
.c-shell--wide .c-shell__bottom { position: sticky; bottom: 0; z-index: 10; }
.c-shell--wide .c-shell__undo { position: fixed; left: calc(var(--rail-w) + var(--space-24)); bottom: var(--space-24); width: 480px; padding: 0; z-index: 20; }
`,
  render(p, x) {
    const width = { page: 'var(--content-max)', detail: 'var(--detail-max-width)', full: '100%' }[p.width ?? 'page'];
    const nav = p.nav === false ? '' : x.c.nav({ selected: p.nav ?? 'home', badges: p.badges });
    const undo = p.undo ? `<div class="c-shell__undo">${x.c.undoMessage(p.undo)}</div>` : '';
    const banner = slot(p.banner);
    const overlay = slot(p.overlay);
    if (x.size === 'compact') {
      return `<div class="c-shell c-shell--compact"><div class="c-shell__body">${x.c.header(p.header)}<main class="c-shell__content">${banner}${slot(p.children)}</main></div><div class="c-shell__bottom">${undo}${slot(p.actionBar)}${nav}</div>${overlay}</div>`;
    }
    const railW = x.size === 'expanded' ? '240px' : '80px';
    const style = `--shell-max:${width === '100%' ? '100%' : width};--rail-w:${p.nav === false ? '0px' : railW}`;
    return `<div class="c-shell c-shell--wide" style="${style}">${nav ? `<div class="c-shell__rail">${nav}</div>` : '<div></div>'}<div class="c-shell__body"><div class="c-shell__column">${x.c.header(p.header)}<main class="c-shell__content">${banner}${slot(p.children)}</main></div>${p.actionBar ? `<div class="c-shell__bottom">${slot(p.actionBar)}</div>` : ''}</div>${undo}${overlay}</div>`;
  },
  states: [],
};
