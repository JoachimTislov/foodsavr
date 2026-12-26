import { esc, cls, act, icon } from '../tools/html.mjs';

// Single togglable floating button (FAB) that switches predefined modes
// (Dashboard, Shopping, Expiry, Inventory, plus optional secondary modes like
// Activity or Meals when enabled). Used on compact (< 600) and medium
// (600-839), paired with AppBreadcrumbs on medium so the current mode path is
// clear without a noisy radio/tab bar. Omitted on expanded (>= 840) where the
// left rail stays visible, and whenever <= 1 mode is active.
export default {
  name: 'mode-fab',
  title: 'Mode switcher FAB',
  description: 'M3 extended FAB (56px tall, 16px radius, primary-container) showing the active mode. Sole mode switcher on compact and medium (paired with AppBreadcrumbs for path orientation). Tapping toggles a floating mode menu directly above it with icons, live counts, optional secondary modes and an active check mark.',
  css: `
.c-mfab { display: inline-flex; flex-direction: column; align-items: flex-end; gap: var(--space-12); position: relative; }
.c-mfab--floating { position: fixed; right: var(--space-24); bottom: var(--space-24); z-index: 30; }
[data-size="compact"] .c-mfab--floating { right: var(--space-16); bottom: var(--space-16); }
.c-mfab__scrim { position: fixed; inset: 0; background: var(--scrim-color); z-index: 25; }
.c-mfab__menu {
  position: relative; z-index: 31; min-width: 240px; padding: var(--space-8);
  border-radius: 16px; background: var(--surface-container-high);
  border: 1px solid var(--outline-variant); box-shadow: var(--shadow-3);
  display: flex; flex-direction: column; gap: var(--space-2);
}
.c-mfab__head {
  padding: var(--space-4) var(--space-12) var(--space-6);
  font: var(--label-small); letter-spacing: 0.8px; text-transform: uppercase;
  color: var(--on-surface-variant);
}
.c-mfab__div { height: 1px; background: var(--outline-variant); margin: var(--space-6) var(--space-8); }
.c-mfab__opt {
  display: flex; align-items: center; gap: var(--space-12); width: 100%;
  min-height: var(--target); padding: 0 var(--space-12);
  border-radius: var(--control-radius); color: var(--on-surface);
  font: var(--label-large); letter-spacing: var(--label-large-ls); text-align: left;
}
.c-mfab__opt:hover { background: var(--hover-overlay); }
.c-mfab__opt--on { background: var(--secondary-container); color: var(--on-secondary-container); font-weight: 700; }
.c-mfab__opt--on:hover { background: var(--secondary-container); }
.c-mfab__opt .ico { font-size: 20px; }
.c-mfab__optlabel { flex: 1; }
.c-mfab__check { width: 18px; height: 18px; display: inline-flex; align-items: center; justify-content: center; flex: none; }
.c-mfab__count {
  display: inline-flex; align-items: center; justify-content: center;
  min-width: 22px; height: 20px; padding: 0 7px; border-radius: var(--radius-full);
  font: var(--label-small); font-weight: 600;
  background: var(--surface-container-highest); color: var(--on-surface-variant);
}
.c-mfab__opt--on .c-mfab__count {
  background: color-mix(in srgb, var(--on-secondary-container) 12%, transparent);
  color: var(--on-secondary-container);
}
.c-mfab__count--caution { background: var(--caution-container); color: var(--on-caution-container); }
.c-mfab__count--error { background: var(--error-container); color: var(--on-error-container); }
.c-mfab__btn {
  position: relative; z-index: 31; display: inline-flex; align-items: center; gap: var(--space-8);
  height: 56px; padding: 0 var(--space-16);
  border-radius: 16px; background: var(--primary-container); color: var(--on-primary-container);
  box-shadow: var(--shadow-3); font: var(--label-large); font-weight: 600; letter-spacing: var(--label-large-ls);
  white-space: nowrap;
}
.c-mfab__btn:hover { background-image: linear-gradient(var(--hover-overlay), var(--hover-overlay)); }
.c-mfab__btn .ico { font-size: 22px; }
.c-mfab__btn--open { background: var(--primary); color: var(--on-primary); }
.c-mfab__btn--open:hover { background-image: linear-gradient(color-mix(in srgb, var(--on-primary) 8%, transparent), color-mix(in srgb, var(--on-primary) 8%, transparent)); }
.c-mfab__cue { opacity: 0.85; display: inline-flex; }
.c-mfab__cue .ico { font-size: 18px; }
.c-mfab__btn--peek { width: 48px; min-width: 48px; padding: 0; justify-content: center; border-radius: 16px; }
.c-mfab__btn--peek span, .c-mfab__btn--peek .c-mfab__cue { display: none; }
`,
  render(p) {
    const primary = p.modes ?? [];
    const secondary = p.secondaryModes ?? [];
    const all = [...primary, ...secondary];
    if (all.length <= 1) return '';
    const active = all.find((m) => m.id === p.selected) ?? all[0];
    const open = !!p.open;
    const scrim = open && p.floating ? `<button type="button" class="c-mfab__scrim" aria-label="Close mode switcher"${act(p.actionToggle, 'Close modes')}></button>` : '';
    const renderOpt = (m) => {
      const on = m.id === active.id;
      const count =
        m.count !== undefined && m.count !== null
          ? `<span class="${cls('c-mfab__count', !on && m.tone && `c-mfab__count--${m.tone}`)}">${esc(m.count)}</span>`
          : '';
      const check = `<span class="c-mfab__check">${on ? icon('check', { size: 18 }) : ''}</span>`;
      return `<button type="button" role="menuitemradio" aria-checked="${on ? 'true' : 'false'}" class="${cls('c-mfab__opt', on && 'c-mfab__opt--on')}"${act(m.action, m.label)}>${icon(on ? (m.selectedIcon ?? m.icon) : m.icon, { size: 20 })}<span class="c-mfab__optlabel">${esc(m.label)}</span>${count}${check}</button>`;
    };
    const secBlock = secondary.length
      ? `<span class="c-mfab__div" role="separator"></span><span class="c-mfab__head">More views</span>${secondary.map(renderOpt).join('')}`
      : '';
    const menu = open
      ? `<div class="c-mfab__menu" role="menu" aria-label="Switch mode"><span class="c-mfab__head">Switch mode</span>${primary.map(renderOpt).join('')}${secBlock}</div>`
      : '';
    const btnIcon = open ? icon('close') : icon(active.selectedIcon ?? active.icon);
    const btnText = open ? 'Close' : active.label;
    const cue = open ? '' : `<span class="c-mfab__cue">${icon('unfold_more', { size: 18 })}</span>`;
    const aria = open ? 'Close mode switcher' : `Switch mode, current: ${active.label}`;
    const peek = !!p.peek && !open;
    const btn = `<button type="button" class="${cls('c-mfab__btn', open && 'c-mfab__btn--open', peek && 'c-mfab__btn--peek')}" aria-expanded="${open ? 'true' : 'false'}" aria-haspopup="menu" aria-label="${esc(aria)}"${act(p.actionToggle, open ? 'Close modes' : `Mode: ${active.label}`)}>${btnIcon}<span>${esc(btnText)}</span>${cue}</button>`;
    return `${scrim}<div class="${cls('c-mfab', p.floating && 'c-mfab--floating')}">${menu}${btn}</div>`;
  },
  states: [
    {
      id: 'collapsed',
      label: 'Collapsed (Shopping active)',
      props: {
        selected: 'shopping',
        modes: [
          { id: 'dashboard', label: 'Dashboard', icon: 'home_outlined', selectedIcon: 'home' },
          { id: 'shopping', label: 'Shopping', icon: 'shopping_cart_outlined', selectedIcon: 'shopping_cart', count: 3 },
          { id: 'expiry', label: 'Expiry', icon: 'schedule', selectedIcon: 'schedule', count: 4, tone: 'caution' },
          { id: 'inventory', label: 'Inventory', icon: 'inventory_2_outlined', selectedIcon: 'inventory_2', count: 24 },
        ],
      },
    },
    {
      id: 'open',
      label: 'Toggled open (4 primary + secondary)',
      props: {
        selected: 'dashboard',
        open: true,
        modes: [
          { id: 'dashboard', label: 'Dashboard', icon: 'home_outlined', selectedIcon: 'home' },
          { id: 'shopping', label: 'Shopping', icon: 'shopping_cart_outlined', selectedIcon: 'shopping_cart', count: 3 },
          { id: 'expiry', label: 'Expiry', icon: 'schedule', selectedIcon: 'schedule', count: 4, tone: 'caution' },
          { id: 'inventory', label: 'Inventory', icon: 'inventory_2_outlined', selectedIcon: 'inventory_2', count: 24 },
        ],
        secondaryModes: [
          { id: 'activity', label: 'Activity', icon: 'history', selectedIcon: 'history', count: 3 },
        ],
      },
    },
    {
      id: 'peek',
      label: 'Scroll-tuck peek (icon only)',
      props: {
        selected: 'shopping',
        peek: true,
        modes: [
          { id: 'dashboard', label: 'Dashboard', icon: 'home_outlined', selectedIcon: 'home' },
          { id: 'shopping', label: 'Shopping', icon: 'shopping_cart_outlined', selectedIcon: 'shopping_cart', count: 3 },
          { id: 'expiry', label: 'Expiry', icon: 'schedule', selectedIcon: 'schedule', count: 4, tone: 'caution' },
          { id: 'inventory', label: 'Inventory', icon: 'inventory_2_outlined', selectedIcon: 'inventory_2', count: 24 },
        ],
      },
    },
    {
      id: 'partial',
      label: 'Toggled open (Expiry module off)',
      props: {
        selected: 'inventory',
        open: true,
        modes: [
          { id: 'dashboard', label: 'Dashboard', icon: 'home_outlined', selectedIcon: 'home' },
          { id: 'shopping', label: 'Shopping', icon: 'shopping_cart_outlined', selectedIcon: 'shopping_cart', count: 3 },
          { id: 'inventory', label: 'Inventory', icon: 'inventory_2_outlined', selectedIcon: 'inventory_2', count: 24 },
        ],
      },
    },
  ],
};
