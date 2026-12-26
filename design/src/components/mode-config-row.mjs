import { esc, cls, act, icon } from '../tools/html.mjs';

// Configurable mode row inside the Mode switcher settings card.
// Supports four roles:
//  - pinned root (Dashboard): locked to slot 1, no drag grip or toggle.
//  - predefined enabled/disabled: drag grip + optional up/down reorder arrows
//    on medium/expanded + M3 switch.
//  - custom saved-view mode: same as predefined plus Custom pill and Edit button.
//  - module-off (ADR 0008 module disabled): muted row with Module off pill and
//    link to Feature modules.
export default {
  name: 'mode-config-row',
  title: 'Mode config row',
  description: 'Settings row (60px min height) for configuring a mode in the floating switcher and expanded rail. Shows drag grip, icon well, label/description, optional badge (Root, Custom, Module off), pointer reorder arrows on medium/expanded, and M3 switch.',
  css: `
.c-mrow {
  display: flex; align-items: center; gap: var(--space-8); min-height: 60px; width: 100%;
  padding: 8px 12px; color: var(--on-surface); border-radius: 14px; background: var(--surface-card); border: 1px solid var(--border-subtle);
}
.c-mrow--off { color: var(--on-surface-variant); }
.c-mrow__grip {
  width: 24px; height: 48px; display: inline-flex; align-items: center; justify-content: center;
  color: var(--on-surface-variant); opacity: 0.7; flex: none;
}
.c-mrow__grip--locked { opacity: 0.45; }
.c-mrow__grip .ico { font-size: 20px; }
.c-mrow__icon {
  width: 36px; height: 36px; border-radius: var(--control-radius);
  display: inline-flex; align-items: center; justify-content: center; flex: none;
  background: var(--secondary-container); color: var(--on-secondary-container);
}
.c-mrow--off .c-mrow__icon { background: var(--surface-container-highest); color: var(--on-surface-variant); }
.c-mrow__icon .ico { font-size: 20px; }
.c-mrow__main { flex: 1; min-width: 0; display: flex; flex-direction: column; gap: 2px; }
.c-mrow__head { display: flex; align-items: center; flex-wrap: wrap; gap: var(--space-6); }
.c-mrow__title { font: var(--title-medium); font-weight: 600; }
.c-mrow__sub { font: var(--body-small); color: var(--on-surface-variant); }
.c-mrow__pill {
  display: inline-flex; align-items: center; height: 22px; padding: 0 var(--space-8);
  border-radius: var(--chip-radius); font: var(--label-small); font-weight: 600;
  background: var(--surface-container-highest); color: var(--on-surface-variant);
}
.c-mrow__pill--custom { background: var(--secondary-container); color: var(--on-secondary-container); }
.c-mrow__pill--warn { background: var(--caution-container); color: var(--on-caution-container); }
.c-mrow__trail { display: inline-flex; align-items: center; gap: var(--space-4); flex: none; }
.c-mrow__reorder { display: inline-flex; align-items: center; }
.c-mrow__switch {
  display: inline-flex; align-items: center; justify-content: center;
  min-width: 52px; min-height: var(--target); padding: 0; cursor: pointer;
}
.c-mrow__switch[disabled] { cursor: default; opacity: 0.45; }
.c-mrow__track {
  width: 52px; height: 32px; border-radius: 16px; border: 2px solid var(--outline);
  background: var(--surface-container-highest); position: relative; flex: none;
}
.c-mrow__thumb {
  position: absolute; top: 50%; left: 4px; width: 20px; height: 20px; margin-top: -10px;
  border-radius: 50%; background: var(--outline); color: var(--surface-container-highest);
  display: inline-flex; align-items: center; justify-content: center;
}
.c-mrow__thumb .ico { font-size: 14px; }
.c-mrow__switch--on .c-mrow__track { background: var(--primary); border-color: var(--primary); }
.c-mrow__switch--on .c-mrow__thumb {
  left: auto; right: 2px; width: 24px; height: 24px; margin-top: -12px;
  background: var(--on-primary); color: var(--on-primary-container);
}
.c-mrow__switch--on .c-mrow__thumb .ico { font-size: 16px; }
`,
  render(p, x) {
    const locked = !!p.pinned || !!p.lastActive;
    const moduleOff = !!p.moduleOff;
    const on = !moduleOff && p.on !== false;
    const wide = x.size !== 'compact';

    const grip = p.pinned || p.lastActive
      ? `<span class="c-mrow__grip c-mrow__grip--locked" aria-hidden="true">${icon('lock_outline')}</span>`
      : moduleOff
        ? `<span class="c-mrow__grip c-mrow__grip--locked" aria-hidden="true">${icon('visibility_off')}</span>`
        : p.orderable === false
          ? ''
          : `<span class="c-mrow__grip" aria-hidden="true">${icon('drag_indicator')}</span>`;

    const badge = p.badge
      ? `<span class="${cls('c-mrow__pill', p.badgeTone && `c-mrow__pill--${p.badgeTone}`)}">${esc(p.badge)}</span>`
      : '';

    const reorder =
      wide && !p.pinned && !moduleOff && p.orderable !== false
        ? `<span class="c-mrow__reorder">${x.c.button({
            kind: 'icon',
            icon: 'arrow_upward',
            ariaLabel: `Move ${p.label} up`,
            disabled: !!p.first,
            action: p.actionUp,
          })}${x.c.button({
            kind: 'icon',
            icon: 'arrow_downward',
            ariaLabel: `Move ${p.label} down`,
            disabled: !!p.last,
            action: p.actionDown,
          })}</span>`
        : '';

    const editBtn =
      p.custom && p.actionEdit
        ? x.c.button({ kind: 'icon', icon: 'edit', ariaLabel: `Edit ${p.label}`, action: p.actionEdit })
        : '';

    let control = '';
    if (moduleOff) {
      control = x.c.button({ kind: 'text', label: 'Enable', action: p.actionEnableModule });
    } else if (p.pinned) {
      control = '';
    } else {
      control = `<button type="button" role="switch" aria-checked="${on ? 'true' : 'false'}" aria-label="Show ${esc(p.label)} in mode switcher" class="${cls('c-mrow__switch', on && 'c-mrow__switch--on')}"${locked ? ' disabled' : ''}${act(p.actionToggle, `Toggle ${p.label}`)}><span class="c-mrow__track" aria-hidden="true"><span class="c-mrow__thumb">${icon(on ? 'check' : 'close')}</span></span></button>`;
    }

    return `<div class="${cls('c-mrow', (!on || moduleOff) && 'c-mrow--off')}">${grip}<span class="c-mrow__icon">${icon(p.icon)}</span><div class="c-mrow__main"><div class="c-mrow__head"><span class="c-mrow__title">${esc(p.label)}</span>${badge}</div>${p.subtitle ? `<span class="c-mrow__sub">${esc(p.subtitle)}</span>` : ''}</div><div class="c-mrow__trail">${reorder}${editBtn}${control}</div></div>`;
  },
  states: [
    { id: 'pinned-root', label: 'Pinned root (Dashboard)', width: 420, props: { icon: 'home', label: 'Dashboard', subtitle: 'Always first when 2+ modes are active', badge: 'Root', pinned: true } },
    { id: 'enabled-compact', label: 'Enabled (compact)', size: 'compact', width: 390, props: { icon: 'shopping_cart', label: 'Shopping', subtitle: 'To buy & suggested items', on: true } },
    { id: 'wide-reorder', label: 'Medium/expanded with reorder arrows', size: 'medium', width: 640, props: { icon: 'schedule', label: 'Expiry', subtitle: 'Expired & next 3 days', on: true, first: false, last: false } },
    { id: 'custom', label: 'Custom saved-view mode', size: 'medium', width: 640, props: { icon: 'ac_unit', label: 'Freezer stock', subtitle: 'Inventory · Freezer · Sort: Expiry', badge: 'Custom', badgeTone: 'custom', custom: true, on: true, actionEdit: 'edit-custom' } },
    { id: 'module-off', label: 'Disabled by ADR 0008 module', size: 'medium', width: 640, props: { icon: 'schedule', label: 'Expiry', subtitle: 'Expiry tracking module is off in Functionality', badge: 'Module off', badgeTone: 'warn', moduleOff: true, actionEnableModule: 'open-modules' } },
  ],
};
