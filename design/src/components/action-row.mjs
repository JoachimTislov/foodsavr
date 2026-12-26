import { esc, cls, act, icon } from '../tools/html.mjs';

// Navigational & feature rows ported directly from FoodSavr widgets:
//  default    CollectionCard / LandingFeature: clean white card, 44px rounded-square icon well, optional count badge
//  settings   SettingsTile + SettingsIcon: flush inside SettingsSection group with 36px circular tinted icon
//  tile       Compact launchpad tile for 2x2 or 3-up grids (zero ugly line-wrapping)
export default {
  name: 'action-row',
  title: 'Action row',
  description: 'Ported CollectionCard / SettingsTile / launchpad tile. Supports badge pill (e.g. "24 items"), variant:"settings" (circular SettingsIcon), variant:"tile", and noChevron.',
  css: `
.c-arow {
  display: flex; align-items: center; gap: var(--space-12); min-height: 62px; width: 100%;
  padding: 10px 12px; text-align: left; color: inherit;
  border-radius: 16px; border: 1px solid var(--border-subtle); background: var(--surface-card);
}
.c-arow:hover { background-image: linear-gradient(var(--hover-overlay), var(--hover-overlay)); }
.c-arow__icon {
  width: 44px; height: 44px; border-radius: 12px;
  display: inline-flex; align-items: center; justify-content: center;
  background: var(--secondary-container); color: var(--on-secondary-container); flex: none;
}
.c-arow--primary .c-arow__icon { background: var(--primary); color: var(--on-primary); }
.c-arow--tertiary .c-arow__icon { background: var(--tertiary-container); color: var(--on-tertiary-container); }
.c-arow__main { flex: 1; min-width: 0; display: flex; flex-direction: column; gap: 2px; }
.c-arow__titleline { display: flex; align-items: center; gap: 8px; min-width: 0; }
.c-arow__title { font: var(--title-medium); font-weight: 600; color: var(--on-surface); overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
.c-arow__badge {
  display: inline-flex; align-items: center; padding: 2px 8px; border-radius: 8px;
  background: var(--secondary-container); color: var(--on-secondary-container);
  font: var(--label-small); font-weight: 600; white-space: nowrap; flex: none;
}
.c-arow__text { font: var(--body-small); color: var(--on-surface-variant); overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
.c-arow__chev { color: var(--on-surface-variant); opacity: 0.7; flex: none; display: inline-flex; }
.c-arow__chev .ico { font-size: 20px; }

/* SettingsTile + SettingsIcon (lib/widgets/settings/settings_tile.dart & settings_icon.dart) */
.c-arow--settings {
  min-height: 56px; padding: 8px 14px; border: 0; border-radius: 16px;
  background: transparent; gap: 14px;
}
.c-arow--settings .c-arow__icon {
  width: 36px; height: 36px; border-radius: var(--radius-full);
  background: color-mix(in srgb, var(--primary-container) 55%, transparent);
  color: var(--primary);
}
.c-arow--settings .c-arow__icon .ico { font-size: 20px; }
.c-arow--settings.c-arow--danger .c-arow__icon {
  background: color-mix(in srgb, var(--error-container) 70%, transparent);
  color: var(--error);
}

/* Compact launchpad tile (for 2x2 or 3-up progressive disclosure grids) */
.c-arow--tile {
  flex-direction: column; align-items: flex-start; justify-content: space-between;
  min-height: 88px; padding: 12px 13px; gap: 10px; border-radius: 16px;
}
.c-arow--tile .c-arow__top { display: flex; align-items: center; justify-content: space-between; width: 100%; }
.c-arow--tile .c-arow__icon { width: 38px; height: 38px; border-radius: 11px; }
.c-arow--tile .c-arow__icon .ico { font-size: 20px; }
.c-arow--tile .c-arow__main { width: 100%; gap: 2px; }
.c-arow--tile .c-arow__title { font-size: 14.5px; }
.c-arow--tile .c-arow__text { font-size: 12px; }
`,
  render(p) {
    const variant = p.variant ?? 'card';
    const badge = p.badge ? `<span class="c-arow__badge">${esc(p.badge)}</span>` : '';
    const chev = p.noChevron ? '' : `<span class="c-arow__chev">${icon('chevron_right', { size: 20 })}</span>`;
    if (variant === 'tile') {
      return `<button type="button" class="${cls('c-arow', 'c-arow--tile', p.tone && `c-arow--${p.tone}`)}"${act(p.action, p.title)}><span class="c-arow__top"><span class="c-arow__icon">${icon(p.icon)}</span>${badge || chev}</span><span class="c-arow__main"><span class="c-arow__title">${esc(p.title)}</span>${p.text ? `<span class="c-arow__text">${esc(p.text)}</span>` : ''}</span></button>`;
    }
    const tag = p.action ? 'button' : 'div';
    const attrs = p.action ? ` type="button"${act(p.action, p.title)}` : '';
    return `<${tag} class="${cls('c-arow', variant !== 'card' && `c-arow--${variant}`, p.tone && `c-arow--${p.tone}`)}"${attrs}><span class="c-arow__icon">${icon(p.icon)}</span><span class="c-arow__main"><span class="c-arow__titleline"><span class="c-arow__title">${esc(p.title)}</span>${badge}</span>${p.text ? `<span class="c-arow__text">${esc(p.text)}</span>` : ''}</span>${p.action && !p.noChevron ? chev : ''}</${tag}>`;
  },
  states: [
    { id: 'collection', label: 'CollectionCard style', width: 380, props: { icon: 'inventory_2', title: 'Kitchen', badge: '24 items', text: 'Fridge · Pantry · Freezer', action: 'open' } },
    { id: 'primary', label: 'Recommended', width: 380, props: { icon: 'qr_code_scanner', title: 'Scan receipt or barcode', text: 'Fills your inventory in seconds', tone: 'primary', action: 'scan' } },
    { id: 'settings', label: 'SettingsTile style', width: 380, props: { variant: 'settings', icon: 'person_outline', title: 'Account & sign-in', text: 'Joachim · Google connected', action: 'open' } },
    { id: 'tile', label: 'Compact Tile', width: 170, props: { variant: 'tile', icon: 'qr_code_scanner', title: 'Scan', text: 'Barcode or receipt', action: 'scan' } },
  ],
};
