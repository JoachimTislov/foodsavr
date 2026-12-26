import { esc, cls, act, icon } from '../tools/html.mjs';
import { expiryInfo } from './expiry-label.mjs';

function inferCategory(p) {
  if (p.category) return p.category;
  const g = (p.glyph ?? '').toLowerCase();
  const n = (p.name ?? '').toLowerCase();
  if (/melk|milk|ost|jarlsberg|egg|rømme|smør|yogh|havredrikk/.test(n) || g === 'local_drink' || g === 'egg' || g === 'egg_alt') return 'dairy';
  if (/brød|bread|tortilla|bolle|bakst/.test(n) || g === 'bakery_dining') return 'bakery';
  if (/banan|eple|apple|frukt|bær|appelsin/.test(n) || g === 'apple') return 'fruits';
  if (/salat|tomat|grønns|erter|gulrot|agurk|brokkoli/.test(n) || g === 'eco' || g === 'grass') return 'vegetables';
  return 'pantry';
}

function shortExpiry(days) {
  if (days === null || days === undefined) return null;
  if (days < 0) return { tone: 'expired', glyph: 'error_outline', text: days === -1 ? 'Expired 1d' : `Expired ${-days}d` };
  if (days === 0) return { tone: 'soon', glyph: 'schedule', text: 'Today' };
  if (days === 1) return { tone: 'soon', glyph: 'schedule', text: 'Tomorrow' };
  if (days <= 3) return { tone: 'soon', glyph: 'schedule', text: `${days}d left` };
  if (days < 60) return { tone: 'ok', glyph: 'event', text: `${days}d` };
  return { tone: 'ok', glyph: 'event', text: `${Math.round(days / 30)} mo` };
}

// Individual FoodSavr product card ported from ExpiringItemCard & ProductCardCompact:
// - Category-tinted rounded-square ProductIcon (lib/constants/product_categories.dart)
// - Optional 4px left status accent bar for urgent/expired items
// - Clean single-row alignment: icon + name/meta on left, crisp colored expiry status on right
export default {
  name: 'product-row',
  title: 'Product row',
  description: 'Ported FoodSavr ExpiringItemCard / ProductCardCompact: category-tinted rounded-square ProductIcon, 4px urgent accent bar, clean single-row status (no stacked pill clutter).',
  css: `
.c-prow {
  display: flex; align-items: center; gap: var(--space-12); min-height: 58px;
  padding: 10px 12px; border-radius: 14px;
  background: var(--surface-card); border: 1px solid var(--border-subtle);
  position: relative;
}
.c-prow--compact-dense { min-height: 50px; padding: 7px 11px; border-radius: 12px; gap: 10px; }
.c-prow--expired {
  background: color-mix(in srgb, var(--error) 6%, var(--surface-card));
  border-color: color-mix(in srgb, var(--error) 35%, transparent);
}
.c-prow__bar { width: 4px; align-self: stretch; min-height: 34px; border-radius: 99px; flex: none; margin-left: -2px; }
.c-prow__bar--expired { background: var(--error); }
.c-prow__bar--soon { background: var(--caution-fg); }

.c-prow__open {
  display: flex; align-items: center; gap: var(--space-12);
  flex: 1 1 auto; min-width: 0; text-align: left; color: inherit;
}
.c-prow--compact-dense .c-prow__open { gap: 10px; }
.c-prow__glyph {
  width: 38px; height: 38px; border-radius: 10px;
  display: inline-flex; align-items: center; justify-content: center; flex: none;
  background: var(--cat-pantry-bg); color: var(--cat-pantry-fg);
}
.c-prow--compact-dense .c-prow__glyph { width: 34px; height: 34px; border-radius: 9px; }
.c-prow__glyph .ico { font-size: 20px; }
.c-prow--compact-dense .c-prow__glyph .ico { font-size: 18px; }
.c-prow__glyph--dairy { background: var(--cat-dairy-bg); color: var(--cat-dairy-fg); }
.c-prow__glyph--fruits { background: var(--cat-fruits-bg); color: var(--cat-fruits-fg); }
.c-prow__glyph--vegetables { background: var(--cat-vegetables-bg); color: var(--cat-vegetables-fg); }
.c-prow__glyph--bakery { background: var(--cat-bakery-bg); color: var(--cat-bakery-fg); }
.c-prow__glyph--pantry { background: var(--cat-pantry-bg); color: var(--cat-pantry-fg); }

.c-prow__main { flex: 1 1 auto; min-width: 0; display: flex; flex-direction: column; gap: 2px; }
.c-prow__name { font: var(--title-medium); font-weight: 600; color: var(--on-surface); overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
.c-prow--compact-dense .c-prow__name { font-size: 14.5px; line-height: 19px; }
.c-prow__meta { font: var(--body-small); color: var(--on-surface-variant); overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }

.c-prow__right { display: inline-flex; align-items: center; gap: 8px; flex: none; }
.c-prow__qty {
  display: inline-flex; align-items: center; justify-content: center;
  padding: 2px 7px; border-radius: 99px;
  background: var(--secondary-container); color: var(--on-secondary-container);
  font: var(--label-small); font-weight: 700;
}
.c-prow__status {
  display: inline-flex; align-items: center; gap: 4px;
  font: var(--label-medium); font-weight: 700; white-space: nowrap;
}
.c-prow__status .ico { font-size: 15px; }
.c-prow__status--expired { color: var(--error); }
.c-prow__status--soon { color: var(--caution-fg); }
.c-prow__status--ok { color: var(--on-surface-variant); font-weight: 500; }
.c-prow__add-exp {
  display: inline-flex; align-items: center; gap: 3px; min-height: 32px; padding: 0 8px;
  border-radius: 8px; border: 1px dashed var(--outline-variant);
  color: var(--link); font: var(--label-medium); font-weight: 600; white-space: nowrap;
}
.c-prow__add-exp .ico { font-size: 15px; }
.c-prow__trail { display: inline-flex; color: var(--on-surface-variant); opacity: 0.7; }
.c-prow__trail .ico { font-size: 20px; }
`,
  render(p) {
    const cat = inferCategory(p);
    const exp = p.days !== undefined ? shortExpiry(p.days) : null;
    const isExpired = exp?.tone === 'expired';
    const isSoon = exp?.tone === 'soon';
    const dense = p.density === 'compact';

    const metaParts = [p.meta, p.location].filter(Boolean);
    const metaText = metaParts.join(' · ');

    const bar = isExpired
      ? '<span class="c-prow__bar c-prow__bar--expired" aria-hidden="true"></span>'
      : isSoon
        ? '<span class="c-prow__bar c-prow__bar--soon" aria-hidden="true"></span>'
        : '';

    const inner = `<span class="c-prow__glyph c-prow__glyph--${cat}">${icon(p.glyph ?? 'inventory_2')}</span><span class="c-prow__main"><span class="c-prow__name">${esc(p.name)}</span>${metaText ? `<span class="c-prow__meta">${esc(metaText)}</span>` : ''}</span>`;
    const open = p.action ? `<button type="button" class="c-prow__open"${act(p.action)}>${inner}</button>` : `<span class="c-prow__open">${inner}</span>`;

    let statusHtml = '';
    if (p.days === null && p.actionExpiry) {
      statusHtml = `<button type="button" class="c-prow__add-exp"${act(p.actionExpiry)}>${icon('add', { size: 15 })}<span>Expiry</span></button>`;
    } else if (exp) {
      const longLabel = expiryInfo(p.days).long;
      statusHtml = `<span class="c-prow__status c-prow__status--${exp.tone}" aria-label="${esc(longLabel)}">${icon(exp.glyph, { size: 15 })}<span>${esc(exp.text)}</span></span>`;
    }

    const qtyHtml = p.qtyBadge ? `<span class="c-prow__qty">${esc(p.qtyBadge)}</span>` : '';
    const trail = p.trailing === 'chevron' ? `<span class="c-prow__trail" aria-hidden="true">${icon('chevron_right', { size: 20 })}</span>` : '';
    const right = qtyHtml || statusHtml || trail ? `<span class="c-prow__right">${qtyHtml}${statusHtml}${trail}</span>` : '';

    return `<div class="${cls('c-prow', isExpired && 'c-prow--expired', dense && 'c-prow--compact-dense')}">${bar}${open}${right}</div>`;
  },
  states: [
    { id: 'expiring', label: 'Expiring soon', width: 380, props: { name: 'TINE Lettmelk 1 l', meta: '1 pc', glyph: 'local_drink', days: 0, location: 'Fridge', trailing: 'chevron', action: 'open' } },
    { id: 'expired', label: 'Expired', width: 380, props: { name: 'Kyllingfilet 400 g', meta: '1 pack', glyph: 'set_meal', days: -1, location: 'Fridge', trailing: 'chevron', action: 'open' } },
    { id: 'ok', label: 'Fresh', width: 380, props: { name: 'Jarlsberg 700 g', meta: '1 pc', glyph: 'egg_alt', days: 14, location: 'Fridge', trailing: 'chevron', action: 'open' } },
    { id: 'compact-dense', label: 'Compact dense (ProductCardCompact)', width: 380, props: { name: 'Grovbrød', meta: 'Bakery', glyph: 'bakery_dining', days: 2, qtyBadge: 'x1', density: 'compact', action: 'open' } },
    { id: 'no-date', label: 'No expiry date', width: 380, props: { name: 'Havregryn 1 kg', meta: '1 bag', glyph: 'rice_bowl', days: null, location: 'Pantry', actionExpiry: 'add-expiry', action: 'open' } },
  ],
};
