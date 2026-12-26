import { esc, cls, act, icon } from '../tools/html.mjs';

export default {
  name: 'shopping-row',
  title: 'Shopping row',
  description: 'Ported FoodSavr ShoppingListItemCard: individual crisp card, 48px checkbox target, optional inline quantity stepper (zero dots overflow menus).',
  css: `
.c-srow {
  display: flex; align-items: center; gap: var(--space-4); min-height: 56px;
  padding: 4px 12px 4px 4px; border-radius: 14px;
  background: var(--surface-card); border: 1px solid var(--border-subtle);
}
.c-srow--bought {
  background: var(--surface-container-high); border-color: transparent;
}
.c-srow--suggested {
  background: var(--surface-card);
  border-color: color-mix(in srgb, var(--primary) 26%, transparent);
  padding: 6px 8px 6px 12px; gap: var(--space-8);
}
.c-srow__check { width: var(--target); height: var(--target); display: inline-flex; align-items: center; justify-content: center; color: var(--on-surface-variant); flex: none; }
.c-srow__check--on { color: var(--primary); }
.c-srow__main { flex: 1 1 auto; min-width: 0; display: flex; flex-direction: column; gap: 2px; padding: 6px 0; }
.c-srow__name { font: var(--title-medium); font-weight: 600; color: var(--on-surface); overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
.c-srow__qty { color: var(--on-surface-variant); font-weight: 400; font-size: 14px; }
.c-srow--bought .c-srow__name { text-decoration: line-through; color: var(--on-surface-variant); font-weight: 500; }
.c-srow__note { display: inline-flex; align-items: center; gap: 4px; font: var(--body-small); color: var(--on-surface-variant); text-align: left; }
.c-srow__note .ico { font-size: 15px; }
button.c-srow__note { min-height: 28px; color: var(--link); }
button.c-srow__note:hover { text-decoration: underline; }
.c-srow__actions { display: inline-flex; align-items: center; gap: 2px; flex: none; }
.c-srow__spark { width: 38px; height: 38px; border-radius: 10px; display: inline-flex; align-items: center; justify-content: center; background: var(--primary-container); color: var(--on-primary-container); flex: none; }
.c-srow__spark .ico { font-size: 20px; }
.c-srow__step { display: inline-flex; align-items: center; gap: 2px; background: var(--surface-container-low); border-radius: 10px; padding: 2px; }
.c-srow__stepbtn { width: 32px; height: 32px; border-radius: 8px; display: inline-flex; align-items: center; justify-content: center; color: var(--on-surface-variant); }
.c-srow__stepbtn:hover { background: var(--hover-overlay); color: var(--on-surface); }
.c-srow__stepbtn .ico { font-size: 18px; }
.c-srow__stepval { min-width: 24px; text-align: center; font: var(--label-large); font-weight: 700; color: var(--on-surface); }
`,
  render(p, x) {
    const kind = p.kind ?? 'item';
    const qty = !p.stepper && p.quantity ? ` <span class="c-srow__qty">· ${esc(p.quantity)}</span>` : '';
    if (kind === 'suggested') {
      const why = `<button type="button" class="c-srow__note" aria-label="Why ${esc(p.name)} is suggested: ${esc(p.reason)}"${act(p.actionWhy)}><span>${esc(p.reason)}</span>${icon('chevron_right', { size: 15 })}</button>`;
      return `<div class="${cls('c-srow', 'c-srow--suggested')}"><span class="c-srow__spark">${icon(p.reasonIcon ?? 'auto_awesome')}</span><span class="c-srow__main"><span class="c-srow__name">${esc(p.name)}${qty}</span>${why}</span><span class="c-srow__actions">${x.c.button({ kind: 'icon', icon: 'close', ariaLabel: `Dismiss ${p.name}`, action: p.actionDismiss })}${x.c.button({ kind: 'icon-tonal', icon: 'add_shopping_cart', ariaLabel: `Approve ${p.name}`, action: p.actionApprove })}</span></div>`;
    }
    const checked = kind === 'bought';
    const box = `<button type="button" role="checkbox" aria-checked="${checked}" aria-label="Bought ${esc(p.name)}" class="${cls('c-srow__check', checked && 'c-srow__check--on')}"${act(p.actionCheck)}>${icon(checked ? 'check_box' : 'check_box_outline_blank')}</button>`;
    let note = '';
    if (kind === 'bought' && p.destination) note = `<span class="c-srow__note">${icon('inventory_2', { size: 15 })}<span>Added to ${esc(p.destination)}</span></span>`;
    else if (p.reason) note = `<span class="c-srow__note">${icon(p.reasonIcon ?? 'auto_awesome', { size: 15 })}<span>${esc(p.reason)}</span></span>`;
    else if (p.stepper && p.quantity) note = `<span class="c-srow__note"><span>${esc(p.quantity)}</span></span>`;

    let trail = '';
    if (p.stepper) {
      const count = p.count ?? 1;
      trail = `<span class="c-srow__step"><button type="button" class="c-srow__stepbtn" aria-label="Decrease ${esc(p.name)}">${icon(count <= 1 ? 'delete_outline' : 'remove', { size: 17 })}</button><span class="c-srow__stepval">${esc(count)}</span><button type="button" class="c-srow__stepbtn" aria-label="Increase ${esc(p.name)}">${icon('add', { size: 17 })}</button></span>`;
    } else if (p.trailing === 'chevron') {
      trail = `<span class="c-srow__actions" aria-hidden="true">${icon('chevron_right', { size: 20 })}</span>`;
    }
    return `<div class="${cls('c-srow', `c-srow--${kind}`)}">${box}<span class="c-srow__main"><span class="c-srow__name">${esc(p.name)}${qty}</span>${note}</span>${trail}</div>`;
  },
  states: [
    { id: 'item', label: 'Item', width: 380, props: { name: 'Egg', quantity: '12 pc' } },
    { id: 'stepper', label: 'Item with stepper', width: 380, props: { name: 'Egg', quantity: '12 pc', stepper: true, count: 1 } },
    { id: 'bought', label: 'Bought', width: 380, props: { kind: 'bought', name: 'Egg', quantity: '12 pc', destination: 'Fridge' } },
    { id: 'suggested', label: 'Suggested', width: 380, props: { kind: 'suggested', name: 'Lettmelk', quantity: '2 l', reason: 'Usually every 5 days; last 6 days ago', reasonIcon: 'history', actionApprove: 'approve', actionWhy: 'why' } },
  ],
};
