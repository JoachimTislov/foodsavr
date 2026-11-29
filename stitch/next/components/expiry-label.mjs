import { esc, cls, act, icon } from '../tools/html.mjs';

// Expiry status as icon + text + color. Color is never the only signal.
export function expiryInfo(days) {
  if (days === null || days === undefined) return { tone: 'none', glyph: 'event_busy', text: 'No date', long: 'No expiry date' };
  if (days < 0) {
    const n = -days;
    return { tone: 'expired', glyph: 'error_outline', text: 'Expired', long: `Expired ${n === 1 ? 'yesterday' : `${n} days ago`}` };
  }
  if (days === 0) return { tone: 'soon', glyph: 'schedule', text: 'Today', long: 'Expires today' };
  if (days === 1) return { tone: 'soon', glyph: 'schedule', text: 'Tomorrow', long: 'Expires tomorrow' };
  if (days <= 3) return { tone: 'soon', glyph: 'schedule', text: `${days} days`, long: `Expires in ${days} days` };
  if (days < 60) return { tone: 'ok', glyph: 'event', text: `${days} days`, long: `Expires in ${days} days` };
  const months = Math.round(days / 30);
  return { tone: 'ok', glyph: 'event', text: `${months} mo`, long: `Expires in ${months} months` };
}

export default {
  name: 'expiry-label',
  title: 'Expiry label',
  description: 'Tones: expired (error container), soon, 0-3 days (proposed caution token), ok (neutral), none (outlined, becomes "Add expiry" when it has an action). Accessible name is the long form.',
  css: `
.c-expiry { display: inline-flex; align-items: center; gap: var(--space-4); height: 24px; padding: 0 var(--space-8); border-radius: var(--chip-radius); font: var(--label-medium); letter-spacing: var(--label-medium-ls); white-space: nowrap; flex: none; }
.c-expiry .ico { font-size: 16px; }
.c-expiry--expired { background: var(--error-container); color: var(--on-error-container); }
.c-expiry--soon { background: var(--caution-container); color: var(--on-caution-container); }
.c-expiry--ok { background: var(--surface-container-high); color: var(--on-surface-variant); }
.c-expiry--none { border: 1px dashed var(--outline); color: var(--on-surface-variant); }
button.c-expiry { height: var(--target); padding: 0; background: none; border: 0; }
button.c-expiry .c-expiry__in { display: inline-flex; align-items: center; gap: var(--space-4); height: 24px; padding: 0 var(--space-8); border-radius: var(--chip-radius); border: 1px dashed var(--outline); color: var(--link); }
`,
  render(p) {
    const info = expiryInfo(p.days);
    if (info.tone === 'none' && p.action) {
      return `<button type="button" class="c-expiry"${act(p.action)}><span class="c-expiry__in">${icon('add', { size: 16 })}<span>Add expiry</span></span></button>`;
    }
    const text = p.long ? info.long : info.text;
    return `<span class="${cls('c-expiry', `c-expiry--${info.tone}`)}" role="img" aria-label="${esc(info.long)}">${icon(info.glyph, { size: 16 })}<span aria-hidden="true">${esc(text)}</span></span>`;
  },
  states: [
    { id: 'expired', label: 'Expired', props: { days: -1 } },
    { id: 'today', label: 'Today', props: { days: 0 } },
    { id: 'soon', label: 'Soon (2 days)', props: { days: 2 } },
    { id: 'ok', label: 'Ok (14 days)', props: { days: 14 } },
    { id: 'long', label: 'Long (3 months)', props: { days: 92 } },
    { id: 'long-text', label: 'Long form', props: { days: 2, long: true } },
    { id: 'none', label: 'No date', props: { days: null } },
    { id: 'none-action', label: 'No date, with action', props: { days: null, action: 'add-expiry' } },
  ],
};
