import { esc, cls, act, icon } from '../tools/html.mjs';

// Inline banner. Every banner is dismissible and disappears once its reason
// is fulfilled (Direction rule 5).
export default {
  name: 'banner',
  title: 'Banner',
  description: 'Kinds: info (primary container), install, offline (surface container high), warning (error container). Icon + title carry the meaning. Optional action under the text (never squeezes it); close button always (48px).',
  css: `
.c-banner { display: flex; align-items: flex-start; gap: var(--space-12); padding: var(--space-12) var(--space-4) var(--space-12) var(--space-16); border-radius: var(--card-radius); background: var(--primary-container); color: var(--on-primary-container); }
.c-banner--offline { background: var(--surface-container-high); color: var(--on-surface); }
.c-banner--warning { background: var(--error-container); color: var(--on-error-container); }
.c-banner__icon { padding-top: 12px; }
.c-banner__body { flex: 1; min-width: 0; display: flex; flex-direction: column; gap: 2px; padding: var(--space-8) 0; }
.c-banner__title { font: var(--title-small); letter-spacing: var(--title-small-ls); }
.c-banner__text { font: var(--body-medium); }
.c-banner__actions { display: flex; align-items: center; flex: none; }
.c-banner__action { margin-left: calc(-1 * var(--space-12)); margin-bottom: calc(-1 * var(--space-8)); }
.c-banner .c-button--text { color: inherit; text-decoration: underline; }
.c-banner .c-button--icon { color: inherit; }
`,
  render(p, x) {
    const kind = p.kind ?? 'info';
    const glyph = p.icon ?? { info: 'info_outline', install: 'install_mobile', offline: 'cloud_off', warning: 'warning_amber' }[kind];
    const action = p.actionLabel ? x.c.button({ kind: 'text', label: p.actionLabel, action: p.action }) : '';
    const close = x.c.button({ kind: 'icon', icon: 'close', ariaLabel: 'Dismiss', action: p.actionDismiss });
    return `<div class="${cls('c-banner', `c-banner--${kind}`)}" role="${kind === 'warning' ? 'alert' : 'status'}"><span class="c-banner__icon">${icon(glyph)}</span><div class="c-banner__body"><span class="c-banner__title">${esc(p.title)}</span>${p.text ? `<span class="c-banner__text">${esc(p.text)}</span>` : ''}${action ? `<span class="c-banner__action">${action}</span>` : ''}</div><div class="c-banner__actions">${close}</div></div>`;
  },
  states: [
    { id: 'install', label: 'Install app', width: 380, props: { kind: 'install', title: 'Install LettMat', text: 'Works offline and opens from your home screen.', actionLabel: 'Install' } },
    { id: 'offline', label: 'Offline', width: 380, props: { kind: 'offline', title: 'You are offline', text: 'Changes are saved on this device and sync when you reconnect.' } },
    { id: 'info', label: 'Info', width: 380, props: { kind: 'info', title: '2 lines need a look', text: 'Check them before adding.' } },
    { id: 'warning', label: 'Warning', width: 380, props: { kind: 'warning', title: 'Camera access is blocked', text: 'Allow it in your browser settings to scan.', actionLabel: 'Show how' } },
  ],
};
