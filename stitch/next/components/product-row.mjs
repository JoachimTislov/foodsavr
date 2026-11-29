import { esc, cls, act, icon } from '../tools/html.mjs';

// One product in a list: category glyph, name, meta, expiry and location.
// Compact puts the labels on their own line under the name so they never
// collide with it (spec: badges never collide); wider windows put them at
// the end. The open target, the "Add expiry" label and the "more" button are
// sibling controls, never nested.
export default {
  name: 'product-row',
  title: 'Product row',
  description: 'Glyph is a cheap per-category icon (product images are not planned). Name area opens the product; `trailing` adds a 48px "more" button or a chevron. Expiry without a date offers "Add expiry".',
  css: `
.c-prow { display: grid; grid-template-columns: minmax(0, 1fr) auto auto; align-items: center; column-gap: var(--space-8); padding: var(--space-4) 0; }
.c-prow__open { display: flex; align-items: center; gap: var(--space-12); min-height: 56px; min-width: 0; text-align: left; color: inherit; border-radius: var(--control-radius); }
button.c-prow__open:hover { background: var(--hover-overlay); }
.c-prow__glyph { width: 40px; height: 40px; border-radius: var(--radius-full); background: var(--secondary-container); color: var(--on-secondary-container); display: inline-flex; align-items: center; justify-content: center; flex: none; }
.c-prow__glyph .ico { font-size: 22px; }
.c-prow__main { flex: 1 1 auto; min-width: 0; display: flex; flex-direction: column; gap: 2px; }
.c-prow__name { font: var(--body-large); letter-spacing: var(--body-large-ls); overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
.c-prow__meta { font: var(--body-small); letter-spacing: var(--body-small-ls); color: var(--on-surface-variant); overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
.c-prow__labels { display: flex; align-items: center; gap: var(--space-6); flex-wrap: wrap; }
.c-prow--compact .c-prow__labels { grid-column: 1 / -1; grid-row: 2; padding-left: 52px; margin-top: calc(-1 * var(--space-8)); min-height: 32px; }
.c-prow--wide .c-prow__labels { justify-content: flex-end; }
.c-prow__trail { display: inline-flex; color: var(--on-surface-variant); }
.c-prow--compact .c-prow__trail { grid-column: 3; grid-row: 1; }
`,
  render(p, x) {
    const wide = x.size !== 'compact';
    const labelHtml = `${p.days !== undefined ? x.c.expiryLabel({ days: p.days, action: p.days === null ? p.actionExpiry : undefined }) : ''}${p.location ? x.c.locationLabel({ location: p.location }) : ''}`;
    const labels = labelHtml ? `<span class="c-prow__labels">${labelHtml}</span>` : wide ? '<span></span>' : '';
    const inner = `<span class="c-prow__glyph">${icon(p.glyph ?? 'inventory_2')}</span><span class="c-prow__main"><span class="c-prow__name">${esc(p.name)}</span>${p.meta ? `<span class="c-prow__meta">${esc(p.meta)}</span>` : ''}</span>`;
    const open = p.action ? `<button type="button" class="c-prow__open"${act(p.action)}>${inner}</button>` : `<span class="c-prow__open">${inner}</span>`;
    const trail =
      p.trailing === 'more'
        ? `<span class="c-prow__trail">${x.c.button({ kind: 'icon', icon: 'more_vert', ariaLabel: `More actions for ${p.name}`, action: p.actionMore })}</span>`
        : p.trailing === 'chevron'
          ? `<span class="c-prow__trail" aria-hidden="true">${icon('chevron_right')}</span>`
          : '<span></span>';
    return `<div class="${cls('c-prow', wide ? 'c-prow--wide' : 'c-prow--compact')}">${open}${labels}${trail}</div>`;
  },
  states: [
    { id: 'expiring', label: 'Expiring soon', width: 380, props: { name: 'TINE Lettmelk 1 l', meta: '1 pc · bought Tue', glyph: 'local_drink', days: 2, location: 'Fridge', action: 'open' } },
    { id: 'expired', label: 'Expired', width: 380, props: { name: 'Kyllingfilet 400 g', meta: '1 pack', glyph: 'set_meal', days: -1, location: 'Fridge', action: 'open' } },
    { id: 'ok', label: 'Fresh, with more menu', width: 380, props: { name: 'Jarlsberg 700 g', meta: '1 pc', glyph: 'egg_alt', days: 14, location: 'Fridge', trailing: 'more', action: 'open' } },
    { id: 'no-date', label: 'No expiry date', width: 380, props: { name: 'Havregryn 1 kg', meta: '1 bag', glyph: 'rice_bowl', days: null, location: 'Pantry', actionExpiry: 'add-expiry', action: 'open' } },
    { id: 'expanded', label: 'Expanded window', size: 'expanded', width: 720, props: { name: 'TINE Lettmelk 1 l', meta: '1 pc · bought Tue', glyph: 'local_drink', days: 2, location: 'Fridge', trailing: 'chevron', action: 'open' } },
    { id: 'expanded-no-date', label: 'Expanded, no date', size: 'expanded', width: 720, props: { name: 'Havregryn 1 kg', meta: '1 bag', glyph: 'rice_bowl', days: null, location: 'Pantry', actionExpiry: 'add-expiry', action: 'open', trailing: 'more' } },
  ],
};
