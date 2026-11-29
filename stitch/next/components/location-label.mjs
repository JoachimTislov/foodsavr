import { esc, act, icon } from '../tools/html.mjs';

const GLYPH = { Fridge: 'kitchen', Freezer: 'ac_unit', Pantry: 'shelves', Cabinet: 'shelves' };

// Where an item is stored. Icon + text; tappable when it has an action.
export default {
  name: 'location-label',
  title: 'Location label',
  description: 'Storage location (inventory section). Neutral outline so it never competes with expiry tone. With an action it becomes a 48px picker ("Move").',
  css: `
.c-loc { display: inline-flex; align-items: center; gap: var(--space-4); height: 24px; padding: 0 var(--space-8); border-radius: var(--chip-radius); border: 1px solid var(--outline-variant); color: var(--on-surface-variant); font: var(--label-medium); letter-spacing: var(--label-medium-ls); white-space: nowrap; flex: none; }
.c-loc .ico { font-size: 16px; }
button.c-loc-btn { display: inline-flex; align-items: center; min-height: var(--target); }
button.c-loc-btn .c-loc { color: var(--on-surface); }
`,
  render(p) {
    const inner = `<span class="c-loc">${icon(GLYPH[p.location] ?? 'inventory_2', { size: 16 })}<span>${esc(p.location)}</span>${p.action ? icon('arrow_drop_down', { size: 16 }) : ''}</span>`;
    return p.action ? `<button type="button" class="c-loc-btn" aria-label="Location: ${esc(p.location)}. Change"${act(p.action)}>${inner}</button>` : inner;
  },
  states: [
    { id: 'fridge', label: 'Fridge', props: { location: 'Fridge' } },
    { id: 'freezer', label: 'Freezer', props: { location: 'Freezer' } },
    { id: 'pantry', label: 'Pantry', props: { location: 'Pantry' } },
    { id: 'editable', label: 'Editable', props: { location: 'Fridge', action: 'move' } },
  ],
};
