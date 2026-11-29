import { esc, cls, act, icon } from '../tools/html.mjs';

// Buttons from AppTheme: filled (primary), tonal, outlined, text (link
// style: no highlight, underline on hover/focus), and icon buttons. Every
// button is at least 48px tall/wide (accessibility target).
export default {
  name: 'button',
  title: 'Button',
  description:
    'Kinds: filled, tonal, outlined, text, icon, icon-tonal. `full` stretches; `icon` adds a leading glyph; `ariaLabel` is required for icon-only buttons. Forced states: hover, focus, disabled.',
  css: `
.c-button {
  position: relative; display: inline-flex; align-items: center; justify-content: center; gap: var(--space-8);
  min-height: var(--target); padding: var(--button-pad-y) var(--button-pad-x);
  border-radius: var(--button-radius); font: var(--label-large); font-weight: 600; letter-spacing: var(--label-large-ls);
  white-space: nowrap; text-decoration: none; cursor: pointer;
}
.c-button .ico { font-size: 18px; }
.c-button--filled { background: var(--primary); color: var(--on-primary); }
.c-button--filled.is-hover, .c-button--filled:hover { box-shadow: var(--shadow-1); background-image: linear-gradient(color-mix(in srgb, var(--on-primary) 8%, transparent), color-mix(in srgb, var(--on-primary) 8%, transparent)); }
.c-button--tonal { background: var(--secondary-container); color: var(--on-secondary-container); }
.c-button--outlined { border: 1px solid var(--outline); color: var(--primary); background: transparent; }
.c-button--outlined.is-hover, .c-button--outlined:hover { border: 1.5px solid var(--focus-ring); background: var(--hover-overlay); }
.c-button--text { color: var(--link); padding-left: var(--space-12); padding-right: var(--space-12); border-radius: var(--control-radius); }
.c-button--text.is-hover, .c-button--text:hover { color: var(--link-hover); text-decoration: underline; }
.c-button--icon, .c-button--icon-tonal { width: var(--target); padding: 0; border-radius: var(--radius-full); color: var(--on-surface-variant); }
.c-button--icon .ico, .c-button--icon-tonal .ico { font-size: 24px; }
.c-button--icon.is-hover, .c-button--icon:hover { background: color-mix(in srgb, var(--on-surface) 8%, transparent); }
.c-button--icon-tonal { background: var(--secondary-container); color: var(--on-secondary-container); }
.c-button--full { width: 100%; }
.c-button--large { min-height: 56px; font: var(--title-medium); font-weight: 600; }
.c-button--large .ico { font-size: 22px; }
.c-button--danger.c-button--text { color: var(--error); }
.c-button[disabled] { cursor: default; color: color-mix(in srgb, var(--on-surface) 38%, transparent); box-shadow: none; }
.c-button--filled[disabled], .c-button--tonal[disabled] { background: color-mix(in srgb, var(--on-surface) 12%, transparent); }
.c-button--outlined[disabled] { border-color: color-mix(in srgb, var(--outline) 38%, transparent); }
`,
  render(p) {
    const kind = p.kind ?? 'filled';
    const iconOnly = kind.startsWith('icon');
    if (iconOnly && !p.ariaLabel) throw new Error(`icon button "${p.icon}" needs ariaLabel`);
    const label = iconOnly ? '' : `<span>${esc(p.label)}</span>`;
    const lead = p.icon ? icon(p.icon) : '';
    const aria = p.ariaLabel ? ` aria-label="${esc(p.ariaLabel)}"` : '';
    const title = iconOnly ? ` title="${esc(p.ariaLabel)}"` : '';
    return `<button type="button" class="${cls('c-button', `c-button--${kind}`, p.full && 'c-button--full', p.large && 'c-button--large', p.danger && 'c-button--danger', p.state && `is-${p.state}`)}"${aria}${title}${p.disabled ? ' disabled' : ''}${act(p.action)}>${lead}${label}</button>`;
  },
  states: [
    { id: 'filled', label: 'Filled', props: { label: 'Add 11 items' } },
    { id: 'filled-icon-large', label: 'Filled, large with icon', props: { label: 'Scan receipt', icon: 'document_scanner', large: true } },
    { id: 'filled-hover', label: 'Filled, hover', props: { label: 'Add 11 items', state: 'hover' } },
    { id: 'filled-focus', label: 'Filled, focus', props: { label: 'Add 11 items', state: 'focus' } },
    { id: 'filled-disabled', label: 'Filled, disabled', props: { label: 'Add 0 items', disabled: true } },
    { id: 'tonal', label: 'Tonal', props: { label: 'Approve all (4)', icon: 'done_all' } },
    { id: 'outlined', label: 'Outlined', props: { label: 'Import', icon: 'upload' } },
    { id: 'outlined-hover', label: 'Outlined, hover', props: { label: 'Import', icon: 'upload', state: 'hover' } },
    { id: 'text', label: 'Text (link style)', props: { kind: 'text', label: 'New shopping list' } },
    { id: 'text-hover', label: 'Text, hover', props: { kind: 'text', label: 'New shopping list', state: 'hover' } },
    { id: 'icon', label: 'Icon', props: { kind: 'icon', icon: 'more_vert', ariaLabel: 'More actions' } },
    { id: 'icon-tonal', label: 'Icon, tonal', props: { kind: 'icon-tonal', icon: 'check', ariaLabel: 'Approve' } },
  ],
};
