import { esc, cls, act, icon } from '../tools/html.mjs';

// One receipt line in review (#193). Shows the raw receipt text next to the
// product it was matched to, so the user can judge the match.
//  ready    confident match: name, quantity, location
//  check    low-confidence: raw text, suggested match, Fix and Skip
//  fixed    corrected by the user
//  skipped  will not be added (Undo skip)
export default {
  name: 'receipt-line',
  title: 'Receipt line',
  description: 'Raw line in monospace → matched product. "Check" lines carry a help icon and the word "Check", plus 48px Fix and Skip; skipped lines are struck through with "Skipped" and an Undo. Location label is editable per line.',
  css: `
.c-rline { display: flex; align-items: flex-start; gap: var(--space-12); padding: 10px 12px; min-height: 64px; border-radius: 14px; background: var(--surface-card); border: 1px solid var(--border-subtle); }
.c-rline__glyph { width: 40px; height: 40px; border-radius: var(--radius-full); display: inline-flex; align-items: center; justify-content: center; flex: none; background: var(--secondary-container); color: var(--on-secondary-container); margin-top: 4px; }
.c-rline--check .c-rline__glyph { background: var(--caution-container); color: var(--on-caution-container); }
.c-rline--skipped .c-rline__glyph { background: var(--surface-container-high); color: var(--on-surface-variant); }
.c-rline__main { flex: 1; min-width: 0; display: flex; flex-direction: column; gap: 2px; }
.c-rline__raw { font: 400 12px/16px ui-monospace, "DejaVu Sans Mono", monospace; color: var(--on-surface-variant); letter-spacing: 0; }
.c-rline__name { font: var(--body-large); letter-spacing: var(--body-large-ls); display: flex; flex-wrap: wrap; gap: 0 var(--space-6); align-items: baseline; }
.c-rline__qty { color: var(--on-surface-variant); font: var(--body-medium); }
.c-rline--skipped .c-rline__name { text-decoration: line-through; color: var(--on-surface-variant); }
.c-rline__flag { display: inline-flex; align-items: center; gap: var(--space-4); font: var(--label-medium); color: var(--on-surface); }
.c-rline__flag .ico { font-size: 16px; }
.c-rline__meta { display: flex; flex-wrap: wrap; align-items: center; gap: 0 var(--space-6); }
.c-rline__actions { display: flex; align-items: center; gap: var(--space-4); flex: none; margin-top: 4px; }
[data-size="compact"] .c-rline { flex-wrap: wrap; }
[data-size="compact"] .c-rline__main { flex-basis: calc(100% - 52px); }
[data-size="compact"] .c-rline__actions { width: 100%; padding-left: 52px; margin-top: 0; }
[data-size="compact"] .c-rline--check .c-rline__actions > :last-child { flex: 1; }
`,
  render(p, x) {
    const s = p.status ?? 'ready';
    const flag = {
      check: `<span class="c-rline__flag">${icon('help_outline')}Check: ${esc(p.why ?? 'unsure match')}</span>`,
      fixed: `<span class="c-rline__flag">${icon('edit')}Corrected</span>`,
      skipped: `<span class="c-rline__flag">${icon('block')}Skipped</span>`,
      ready: '',
    }[s];
    const meta = s === 'skipped' ? flag : `${flag}${x.c.locationLabel({ location: p.location ?? 'Fridge', action: p.actionLocation ?? 'move' })}${p.days !== undefined ? x.c.expiryLabel({ days: p.days }) : ''}`;
    let actions = '';
    if (s === 'check') actions = `${x.c.button({ kind: 'text', label: 'Skip', action: p.actionSkip })}${x.c.button({ kind: 'tonal', label: 'Fix', action: p.actionFix })}`;
    if (s === 'skipped') actions = x.c.button({ kind: 'text', label: 'Undo', action: p.actionUnskip });
    const glyph = s === 'check' ? 'help_outline' : s === 'skipped' ? 'block' : p.glyph ?? 'inventory_2';
    return `<div class="${cls('c-rline', `c-rline--${s}`)}"><span class="c-rline__glyph">${icon(glyph)}</span><span class="c-rline__main"><span class="c-rline__raw" aria-label="Receipt text">${esc(p.raw)}</span><span class="c-rline__name">${s === 'check' ? '<span class="sr-only">Suggested:</span>' : ''}${esc(p.name)}<span class="c-rline__qty">${esc(p.quantity ?? '')}</span></span><span class="c-rline__meta">${meta}</span></span>${actions ? `<span class="c-rline__actions">${actions}</span>` : ''}</div>`;
  },
  states: [
    { id: 'ready', label: 'Ready', width: 400, props: { raw: 'TINE LETTMELK 1L', name: 'TINE Lettmelk', quantity: '1 l', glyph: 'local_drink', location: 'Fridge', days: 7 } },
    { id: 'check', label: 'Check (low confidence)', width: 400, props: { status: 'check', raw: 'GRØNNS.MIX 450G', name: 'Grønnsaksblanding', quantity: '450 g', why: '3 possible products', location: 'Freezer' } },
    { id: 'fixed', label: 'Corrected', width: 400, props: { status: 'fixed', raw: 'GRØNNS.MIX 450G', name: 'Frosne wokgrønnsaker', quantity: '450 g', glyph: 'soup_kitchen', location: 'Freezer', days: 180 } },
    { id: 'skipped', label: 'Skipped', width: 400, props: { status: 'skipped', raw: 'PANT 3,00', name: 'Bottle deposit', quantity: '' } },
  ],
};
