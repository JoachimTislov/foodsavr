import { esc, cls, act, slot, icon } from '../tools/html.mjs';

// Single datamodel-driven adaptive shell across all three window sizes:
//  - compact (< 600):   no navbar, no rail, no radio bar; brand bar + inline
//                       path crumb when nested + mode header + floating mode-fab.
//  - medium (600-839):  no navbar, no rail, no radio bar (preserves full 760px
//                       column); AppBreadcrumbs bar (mirroring lib/widgets/common/
//                       app_breadcrumbs.dart) + mode header + floating mode-fab.
//  - expanded (>= 840): persistent left mode rail + AppBreadcrumbs bar + 960px
//                       column; no floating mode-fab.
// Whenever <= 1 mode is enabled (single-mode or all-off read-only), the FAB
// collapses away automatically.
export default {
  name: 'adaptive-shell',
  title: 'Adaptive mode shell',
  description: 'One top-down content shell driven by enabled feature modules. Relies on active state + AppBreadcrumbs (never a noisy radio/tab bar). Compact and medium switch modes via the floating mode-fab; expanded uses a persistent left mode rail.',
  css: `
.c-ashell { min-height: 100vh; background: var(--surface); color: var(--on-surface); }
.c-ashell--single { display: flex; flex-direction: column; }
.c-ashell__col {
  width: 100%; max-width: calc(var(--content-max, 760px) + 2 * var(--page-pad-x));
  margin: 0 auto; padding: 0 var(--page-pad-x);
  display: flex; flex-direction: column; flex: 1;
}
[data-size="compact"] .c-ashell__col { max-width: none; }

/* Utility top bar (compact & medium, where no rail holds brand/settings). */
.c-ashell__topbar {
  display: flex; align-items: center; justify-content: space-between; gap: var(--space-8);
  min-height: 56px; padding: var(--space-8) 0;
}
.c-ashell__brand { display: inline-flex; align-items: center; gap: var(--space-8); }
.c-ashell__mark {
  width: 32px; height: 32px; border-radius: 9px; background: var(--brand); color: var(--on-brand);
  display: inline-flex; align-items: center; justify-content: center; flex: none;
}
.c-ashell__mark .ico { font-size: 20px; }
.c-ashell__brandname { font: var(--title-medium); font-weight: 700; color: var(--on-surface); }
.c-ashell__util { display: inline-flex; align-items: center; gap: var(--space-4); margin-right: calc(-1 * var(--space-8)); }

/* AppBreadcrumbs bar (lib/widgets/common/app_breadcrumbs.dart): full-width strip
   with a 1px bottom divider on medium and expanded; compact shows inline trail
   only when nested inside a mode. */
.c-ashell__crumbbar {
  width: 100%; border-bottom: 1px solid var(--outline-variant); background: var(--surface);
}
.c-ashell__crumbinner {
  width: 100%; max-width: calc(var(--content-max, 760px) + 2 * var(--page-pad-x));
  margin: 0 auto; padding: 0 var(--page-pad-x);
  min-height: 44px; display: flex; align-items: center;
}
.c-ashell__crumbinner .c-crumbs { margin-left: calc(-1 * var(--space-4)); }
.c-ashell__crumbinner .c-crumbs__here { font-weight: 600; }
.c-ashell__crumbcompact { margin-left: calc(-1 * var(--space-4)); margin-bottom: calc(-1 * var(--space-8)); }

/* Mode header: title, concrete data-driven summary line and contextual actions. */
.c-ashell__head { display: flex; flex-direction: column; gap: var(--space-8); padding: var(--space-16) 0 var(--space-16); }
[data-size="compact"] .c-ashell__head { padding: var(--space-4) 0 var(--space-12); }
.c-ashell__head--compact-crumb { padding: var(--space-4) 0 var(--space-8); }
.c-ashell__headrow { display: flex; align-items: flex-end; justify-content: space-between; flex-wrap: wrap; gap: var(--space-12); }
.c-ashell__intro { display: flex; flex-direction: column; gap: var(--space-2); min-width: 0; }
.c-ashell__title { font: var(--headline-small); color: var(--on-surface); }
[data-size="medium"] .c-ashell__title, [data-size="expanded"] .c-ashell__title { font: var(--headline-medium); }
.c-ashell__sub { font: var(--body-medium); color: var(--on-surface-variant); }
.c-ashell__actions { display: inline-flex; align-items: center; gap: var(--space-8); flex-wrap: wrap; }

/* Bottom thumb-reach dock (compact & medium): primary action(s) beside ModeFab. */
.c-ashell__fabdock {
  position: fixed; right: var(--space-24); bottom: var(--space-24); z-index: 30;
  display: inline-flex; align-items: flex-end; gap: var(--space-12);
}
[data-size="compact"] .c-ashell__fabdock { right: var(--space-16); bottom: var(--space-16); gap: var(--space-8); }
.c-ashell__fabdock .c-mfab--floating,
[data-size="compact"] .c-ashell__fabdock .c-mfab--floating { position: relative; right: 0; bottom: 0; }
.c-ashell__fabact {
  display: inline-flex; align-items: center; gap: var(--space-8);
  height: 56px; padding: 0 var(--space-16); border-radius: 16px;
  background: var(--primary); color: var(--on-primary);
  box-shadow: var(--shadow-3); font: var(--label-large); font-weight: 600;
  white-space: nowrap;
}
.c-ashell__fabact--tonal { background: var(--secondary-container); color: var(--on-secondary-container); }
.c-ashell__fabact--icon { width: 56px; padding: 0; justify-content: center; }
.c-ashell__fabact .ico { font-size: 22px; }

/* Content column: 80px FAB clearance (Material3Config.fabClearance) only when FAB is rendered. */
.c-ashell__content { display: flex; flex-direction: column; gap: var(--section-gap); padding-bottom: var(--space-32); }
.c-ashell--has-fab .c-ashell__content { padding-bottom: 96px; }
.c-ashell--has-bar .c-ashell__content { padding-bottom: 96px; }
.c-ashell__undo {
  position: fixed; left: 50%; bottom: var(--space-16); transform: translateX(-50%);
  width: min(calc(100% - 32px), 520px); z-index: 25;
}
.c-ashell--has-fab .c-ashell__undo, .c-ashell--has-bar .c-ashell__undo { bottom: 84px; }
[data-size="expanded"] .c-ashell__undo { left: calc(50% + 120px); bottom: var(--space-24); }
.c-ashell__bar { position: sticky; bottom: 0; z-index: 15; }

/* Expanded (>= 840): persistent left mode rail + AppBreadcrumbs bar, no floating FAB. */
.c-ashell--rail { display: grid; grid-template-columns: 240px minmax(0, 1fr); }
.c-ashell__rail {
  position: sticky; top: 0; height: 100vh; display: flex; flex-direction: column;
  padding: var(--space-16) var(--space-12); border-right: 1px solid var(--outline-variant);
  background: var(--surface); gap: var(--space-4);
}
.c-ashell__railbrand { display: flex; align-items: center; gap: var(--space-12); padding: 0 var(--space-8) var(--space-16); }
.c-ashell__railbrand .c-ashell__mark { width: 36px; height: 36px; border-radius: 10px; }
.c-ashell__railgroup { display: flex; flex-direction: column; gap: var(--space-4); }
.c-ashell__raildiv { height: 1px; background: var(--outline-variant); margin: var(--space-8) var(--space-8); }
.c-ashell__railhead { padding: var(--space-4) var(--space-12); font: var(--label-small); letter-spacing: 0.8px; text-transform: uppercase; color: var(--on-surface-variant); }
.c-ashell__railitem {
  display: flex; align-items: center; gap: var(--space-12); min-height: 52px;
  padding: 0 var(--space-16); border-radius: var(--radius-full);
  color: var(--on-surface-variant); font: var(--label-large); letter-spacing: var(--label-large-ls);
  text-decoration: none;
}
.c-ashell__railitem:hover { background: var(--hover-overlay); color: var(--on-surface); text-decoration: none; }
.c-ashell__railitem--on { background: var(--secondary-container); color: var(--on-secondary-container); font-weight: 700; }
.c-ashell__railitem--on:hover { background: var(--secondary-container); color: var(--on-secondary-container); }
.c-ashell__railcount {
  margin-left: auto; min-width: 22px; height: 20px; padding: 0 7px; border-radius: var(--radius-full);
  display: inline-flex; align-items: center; justify-content: center;
  font: var(--label-small); font-weight: 600;
  background: var(--surface-container-highest); color: var(--on-surface-variant);
}
.c-ashell__railitem--on .c-ashell__railcount {
  background: color-mix(in srgb, var(--on-secondary-container) 12%, transparent);
  color: var(--on-secondary-container);
}
.c-ashell__railcount--caution { background: var(--caution-container); color: var(--on-caution-container); }
.c-ashell__railcount--error { background: var(--error-container); color: var(--on-error-container); }
.c-ashell__railspacer { flex: 1; }
.c-ashell__railfoot { padding-top: var(--space-8); border-top: 1px solid var(--outline-variant); }
.c-ashell__main { display: flex; flex-direction: column; min-width: 0; }
`,
  render(p, x) {
    const modes = p.modes ?? [];
    const secondary = p.secondaryModes ?? [];
    const hasSwitcher = p.showFab !== false && modes.length + secondary.length > 1;
    const crumbs = p.crumbs ?? [];
    const omitTitle = !!p.omitTitle;
    const subtitle = !omitTitle && p.subtitle ? `<p class="c-ashell__sub">${esc(p.subtitle)}</p>` : '';
    const actions = p.headerActions ? `<div class="c-ashell__actions">${slot(p.headerActions)}</div>` : '';
    const headRow = omitTitle
      ? actions
        ? `<div class="c-ashell__headrow">${actions}</div>`
        : ''
      : `<div class="c-ashell__headrow"><div class="c-ashell__intro"><h1 class="c-ashell__title">${esc(p.title)}</h1>${subtitle}</div>${actions}</div>`;
    const bar = p.actionBar ? `<div class="c-ashell__bar">${slot(p.actionBar)}</div>` : '';
    const undo = p.undo ? `<div class="c-ashell__undo">${x.c.undoMessage(p.undo)}</div>` : '';
    const overlay = slot(p.overlay);

    const fabActionsList = Array.isArray(p.fabActions)
      ? p.fabActions
      : p.fabAction
        ? [p.fabAction]
        : [];
    const renderFabAction = (a) => {
      const iconOnly = !a.label;
      const aria = a.ariaLabel ?? a.label ?? 'Action';
      return `<button type="button" class="${cls('c-ashell__fabact', a.kind === 'tonal' && 'c-ashell__fabact--tonal', iconOnly && 'c-ashell__fabact--icon')}" aria-label="${esc(aria)}"${act(a.action, aria)}>${a.icon ? icon(a.icon) : ''}${a.label ? `<span>${esc(a.label)}</span>` : ''}</button>`;
    };

    if (x.size === 'expanded') {
      const renderRail = (m) => {
        const on = m.id === p.mode;
        const count =
          m.count !== undefined && m.count !== null
            ? `<span class="${cls('c-ashell__railcount', !on && m.tone && `c-ashell__railcount--${m.tone}`)}">${esc(m.count)}</span>`
            : '';
        return `<a href="#" class="${cls('c-ashell__railitem', on && 'c-ashell__railitem--on')}"${on ? ' aria-current="page"' : ''}${act(m.action, m.label)}>${icon(on ? (m.selectedIcon ?? m.icon) : m.icon)}<span>${esc(m.label)}</span>${count}</a>`;
      };
      const secBlock = secondary.length
        ? `<span class="c-ashell__raildiv" role="separator"></span><span class="c-ashell__railhead">More</span><div class="c-ashell__railgroup">${secondary.map(renderRail).join('')}</div>`
        : '';
      const settingsOn = p.mode === 'settings';
      const settingsBtn = `<a href="#" class="${cls('c-ashell__railitem', settingsOn && 'c-ashell__railitem--on')}"${settingsOn ? ' aria-current="page"' : ''}${act(p.actionSettings, 'Settings')}>${icon(settingsOn ? 'settings' : 'settings_outlined')}<span>Settings</span></a>`;
      const rail = `<nav class="c-ashell__rail" aria-label="Modes"><div class="c-ashell__railbrand"><span class="c-ashell__mark">${icon('eco')}</span><span class="c-ashell__brandname">LettMat</span></div><div class="c-ashell__railgroup">${modes.map(renderRail).join('')}</div>${secBlock}<span class="c-ashell__railspacer"></span><div class="c-ashell__railfoot">${settingsBtn}</div></nav>`;
      const crumbBar = crumbs.length
        ? `<div class="c-ashell__crumbbar"><div class="c-ashell__crumbinner">${x.c.breadcrumbs({ items: crumbs })}</div></div>`
        : '';
      const headHtml = headRow ? `<header class="c-ashell__head">${headRow}</header>` : `<div style="height:var(--space-16)"></div>`;
      return `<div class="c-ashell c-ashell--rail">${rail}<div class="c-ashell__main">${crumbBar}<div class="c-ashell__col">${headHtml}<main class="c-ashell__content">${slot(p.children)}</main></div>${bar}</div>${undo}${overlay}</div>`;
    }

    const util = [
      ...(p.utilActions ?? []).map((a) => x.c.button({ kind: 'icon', ...a })),
      p.mode === 'settings'
        ? ''
        : x.c.button({ kind: 'icon', icon: 'settings_outlined', ariaLabel: 'Settings', action: p.actionSettings }),
    ].join('');
    const topbar = `<div class="c-ashell__topbar"><span class="c-ashell__brand"><span class="c-ashell__mark">${icon('eco')}</span><span class="c-ashell__brandname">LettMat</span></span><div class="c-ashell__util">${util}</div></div>`;
    const modeFabHtml = hasSwitcher && !p.actionBar ? x.c.modeFab({ modes, secondaryModes: secondary, selected: p.mode, open: p.fabOpen, floating: true, actionToggle: p.actionToggleFab }) : '';
    const extraFabsHtml = !p.actionBar && fabActionsList.length ? fabActionsList.map(renderFabAction).join('') : '';
    const fab = modeFabHtml || extraFabsHtml
      ? `<div class="c-ashell__fabdock">${extraFabsHtml}${modeFabHtml}</div>`
      : '';

    if (x.size === 'medium') {
      const crumbBar = crumbs.length
        ? `<div class="c-ashell__crumbbar"><div class="c-ashell__crumbinner">${x.c.breadcrumbs({ items: crumbs })}</div></div>`
        : '';
      const headHtml = headRow ? `<header class="c-ashell__head">${headRow}</header>` : `<div style="height:var(--space-12)"></div>`;
      return `<div class="${cls('c-ashell', 'c-ashell--single', fab && 'c-ashell--has-fab', bar && 'c-ashell--has-bar')}"><div class="c-ashell__col" style="flex:0">${topbar}</div>${crumbBar}<div class="c-ashell__col">${headHtml}<main class="c-ashell__content">${slot(p.children)}</main></div>${bar}${fab}${undo}${overlay}</div>`;
    }

    const compactCrumbs = crumbs.length > 1 ? `<div class="c-ashell__crumbcompact">${x.c.breadcrumbs({ items: crumbs })}</div>` : '';
    const headHtml = compactCrumbs || headRow
      ? `<header class="${cls('c-ashell__head', omitTitle && !headRow && 'c-ashell__head--compact-crumb')}">${compactCrumbs}${headRow}</header>`
      : '';
    return `<div class="${cls('c-ashell', 'c-ashell--single', fab && 'c-ashell--has-fab', bar && 'c-ashell--has-bar')}"><div class="c-ashell__col">${topbar}${headHtml}<main class="c-ashell__content">${slot(p.children)}</main></div>${bar}${fab}${undo}${overlay}</div>`;
  },
  states: [],
};
