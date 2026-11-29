import { esc, cls, act, icon } from '../tools/html.mjs';

// A shopping-list item. Kinds:
//  item       checkbox + name + quantity; checking it means bought
//  bought     checked, with where it went ("Added to Fridge")
//  suggested  a proposal with its reason and one-tap Approve / Dismiss
//  approved   a just-approved suggestion, now a normal item
export default {
  name: 'shopping-row',
  title: 'Shopping row',
  description: 'Checkbox has a 48px target. Suggestions always say why (reason line with icon) and approve in one tap; the reason opens the "Why" sheet. Bought items name their destination inventory.',
  css: `
.c-srow { display: flex; align-items: center; gap: var(--space-4); min-height: 56px; }
.c-srow__check { width: var(--target); height: var(--target); display: inline-flex; align-items: center; justify-content: center; color: var(--on-surface-variant); flex: none; margin-left: calc(-1 * var(--space-12)); }
.c-srow__check--on { color: var(--primary); }
.c-srow__main { flex: 1 1 auto; min-width: 0; display: flex; flex-direction: column; gap: 2px; padding: var(--space-8) 0; }
.c-srow__name { font: var(--body-large); letter-spacing: var(--body-large-ls); }
.c-srow__qty { color: var(--on-surface-variant); }
.c-srow--bought .c-srow__name { text-decoration: line-through; color: var(--on-surface-variant); }
.c-srow__note { display: inline-flex; align-items: center; gap: var(--space-4); font: var(--body-small); letter-spacing: var(--body-small-ls); color: var(--on-surface-variant); text-align: left; }
.c-srow__note .ico { font-size: 16px; }
button.c-srow__note { min-height: 32px; color: var(--link); }
button.c-srow__note:hover { text-decoration: underline; }
.c-srow__actions { display: inline-flex; align-items: center; gap: var(--space-4); flex: none; }
.c-srow--suggested { padding-left: var(--space-4); }
.c-srow__spark { width: 40px; height: 40px; border-radius: var(--radius-full); display: inline-flex; align-items: center; justify-content: center; background: var(--tertiary-container); color: var(--on-tertiary-container); flex: none; margin-right: var(--space-8); }
.c-srow__spark .ico { font-size: 20px; }
`,
  render(p, x) {
    const kind = p.kind ?? 'item';
    const qty = p.quantity ? ` <span class="c-srow__qty">· ${esc(p.quantity)}</span>` : '';
    if (kind === 'suggested') {
      const why = `<button type="button" class="c-srow__note" aria-label="Why ${esc(p.name)} is suggested: ${esc(p.reason)}"${act(p.actionWhy)}><span>${esc(p.reason)}</span>${icon('chevron_right', { size: 16 })}</button>`;
      return `<div class="${cls('c-srow', 'c-srow--suggested')}"><span class="c-srow__spark">${icon(p.reasonIcon ?? 'auto_awesome')}</span><span class="c-srow__main"><span class="c-srow__name">${esc(p.name)}${qty}</span>${why}</span><span class="c-srow__actions">${x.c.button({ kind: 'icon', icon: 'close', ariaLabel: `Dismiss ${p.name}`, action: p.actionDismiss })}${x.c.button({ kind: 'icon-tonal', icon: 'add_shopping_cart', ariaLabel: `Approve ${p.name}`, action: p.actionApprove })}</span></div>`;
    }
    const checked = kind === 'bought';
    const box = `<button type="button" role="checkbox" aria-checked="${checked}" aria-label="Bought ${esc(p.name)}" class="${cls('c-srow__check', checked && 'c-srow__check--on')}"${act(p.actionCheck)}>${icon(checked ? 'check_box' : 'check_box_outline_blank')}</button>`;
    let note = '';
    if (kind === 'bought' && p.destination) note = `<span class="c-srow__note">${icon('inventory_2')}<span>Added to ${esc(p.destination)}</span></span>`;
    else if (p.reason) note = `<span class="c-srow__note">${icon(p.reasonIcon ?? 'auto_awesome')}<span>${esc(p.reason)}</span></span>`;
    const trail = p.trailing === 'more' ? x.c.button({ kind: 'icon', icon: 'more_vert', ariaLabel: `More actions for ${p.name}`, action: p.actionMore }) : '';
    return `<div class="${cls('c-srow', `c-srow--${kind}`)}">${box}<span class="c-srow__main"><span class="c-srow__name">${esc(p.name)}${qty}</span>${note}</span>${trail}</div>`;
  },
  states: [
    { id: 'item', label: 'Item', props: { name: 'Egg', quantity: '12 pc', trailing: 'more' } },
    { id: 'bought', label: 'Bought', props: { kind: 'bought', name: 'Egg', quantity: '12 pc', destination: 'Fridge' } },
    { id: 'suggested', label: 'Suggested', props: { kind: 'suggested', name: 'Lettmelk', quantity: '2 l', reason: 'Usually bought every 5 days; last 6 days ago', reasonIcon: 'history', actionApprove: 'approve', actionWhy: 'why' } },
    { id: 'suggested-meal', label: 'Suggested for a meal', props: { kind: 'suggested', name: 'Tortilla', quantity: '8 pc', reason: 'Missing for Taco Friday', reasonIcon: 'restaurant_menu', actionApprove: 'approve' } },
    { id: 'approved', label: 'Approved (now an item)', props: { name: 'Lettmelk', quantity: '2 l', reason: 'Suggested: usual every 5 days', reasonIcon: 'history' } },
  ],
};
