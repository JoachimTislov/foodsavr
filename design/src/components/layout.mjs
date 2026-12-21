import { cls, slot } from '../tools/html.mjs';

// Spacing and arrangement of other components. The only way screens lay
// things out, so spacing always comes from the size tokens.
export default {
  name: 'layout',
  title: 'Layout',
  description:
    'stack (vertical), row (horizontal, wraps), spread (ends apart), grid (equal columns, `cols` per size), split (main + side on expanded, stacked below). Gaps: item, section, tight, none.',
  css: `
.c-layout { display: flex; min-width: 0; }
.c-layout--stack { flex-direction: column; }
.c-layout--row { flex-direction: row; flex-wrap: wrap; align-items: center; }
.c-layout--spread { flex-direction: row; align-items: center; justify-content: space-between; flex-wrap: wrap; }
.c-layout--center { justify-content: center; }
.c-layout--grid { display: grid; grid-template-columns: repeat(var(--cols, 2), minmax(0, 1fr)); }
.c-layout--split { display: grid; grid-template-columns: minmax(0, 1fr) var(--side, 360px); align-items: start; }
.c-layout--gap-item { gap: var(--item-gap); }
.c-layout--gap-section { gap: var(--section-gap); }
.c-layout--gap-tight { gap: var(--space-4); }
.c-layout--gap-none { gap: 0; }
.c-layout > .c-layout__span { grid-column: 1 / -1; }
.c-layout--grow > * { flex: 1 1 0; }
.c-layout--pad { padding: var(--card-pad); }
.c-layout--span-last > :last-child:nth-child(odd) { grid-column: 1 / -1; }
`,
  render(p, x) {
    let kind = p.kind ?? 'stack';
    const cols = p.cols ? p.cols[x.size] ?? p.cols.compact ?? 2 : null;
    if (kind === 'split' && x.size !== 'expanded') kind = 'stack';
    const style = [cols ? `--cols:${cols}` : '', p.side ? `--side:${p.side}` : ''].filter(Boolean).join(';');
    return `<div class="${cls('c-layout', `c-layout--${kind}`, `c-layout--gap-${p.gap ?? 'item'}`, p.center && 'c-layout--center', p.grow && 'c-layout--grow', p.pad && 'c-layout--pad', p.spanLast && cols === 2 && 'c-layout--span-last')}"${style ? ` style="${style}"` : ''}>${slot(p.children)}</div>`;
  },
  states: [],
};
