import { esc, cls, act, icon } from '../tools/html.mjs';

// Verbatim license text viewer for one third-party package. Keeps line length
// comfortable and separates metadata from the legal notice block.
export default {
  name: 'license-text',
  title: 'License text viewer',
  description: 'Header with package name, version, SPDX license pill, copyright line and Copy text action, above a bordered verbatim legal-notice block.',
  css: `
.c-ltext { display: flex; flex-direction: column; gap: var(--space-16); min-width: 0; }
.c-ltext__head { display: flex; align-items: flex-start; justify-content: space-between; flex-wrap: wrap; gap: var(--space-12); }
.c-ltext__intro { display: flex; flex-direction: column; gap: var(--space-4); min-width: 0; }
.c-ltext__title { font: var(--title-large); font-weight: 600; color: var(--on-surface); }
.c-ltext__meta { display: flex; align-items: center; flex-wrap: wrap; gap: var(--space-8); font: var(--body-medium); color: var(--on-surface-variant); }
.c-ltext__pill {
  display: inline-flex; align-items: center; height: 24px; padding: 0 var(--space-8);
  border-radius: var(--chip-radius); background: var(--secondary-container); color: var(--on-secondary-container);
  font: var(--label-small); font-weight: 600;
}
.c-ltext__body {
  padding: var(--space-16); border-radius: var(--control-radius);
  border: 1px solid var(--outline-variant); background: var(--surface-container-lowest);
  color: var(--on-surface); font: var(--body-medium); line-height: 1.55;
  display: flex; flex-direction: column; gap: var(--space-12);
}
[data-theme="dark"] .c-ltext__body { background: var(--surface-container-low); }
.c-ltext__para { margin: 0; max-width: 68ch; }
.c-ltext__source { display: flex; align-items: center; gap: var(--space-6); font: var(--body-small); color: var(--on-surface-variant); margin: 0; }
.c-ltext__source .ico { font-size: 16px; }
`,
  render(p, x) {
    const copy = p.actionCopy
      ? x.c.button({ kind: 'outlined', icon: 'content_copy', label: 'Copy text', action: p.actionCopy })
      : '';
    const title = p.hideTitle ? '' : `<h2 class="c-ltext__title">${esc(p.name)}</h2>`;
    const meta = `<div class="c-ltext__meta"><span class="c-ltext__pill">${esc(p.license)}</span><span>v${esc(p.version)}</span>${p.holder ? `<span>· ${esc(p.holder)}</span>` : ''}</div>`;
    const head = title || p.holder || copy ? `<div class="c-ltext__head"><div class="c-ltext__intro">${title}${meta}</div>${copy}</div>` : '';
    const paras = (p.paragraphs ?? []).map((t) => `<p class="c-ltext__para">${esc(t)}</p>`).join('');
    const source = p.source ? `<p class="c-ltext__source">${icon('info_outline')}${esc(p.source)}</p>` : '';
    return `<article class="${cls('c-ltext')}">${head}<div class="c-ltext__body">${paras}</div>${source}</article>`;
  },
  states: [
    {
      id: 'default',
      label: 'BSD-3-Clause notice',
      width: 520,
      props: {
        name: 'go_router',
        version: '18.2.1',
        license: 'BSD-3-Clause',
        holder: 'Copyright 2013 The Flutter Authors',
        actionCopy: 'copy-license',
        paragraphs: [
          'Redistribution and use in source and binary forms, with or without modification, are permitted provided that the following conditions are met:',
          '1. Redistributions of source code must retain the above copyright notice, this list of conditions and the following disclaimer.',
          '2. Redistributions in binary form must reproduce the above copyright notice, this list of conditions and the following disclaimer in the documentation and/or other materials provided with the distribution.',
        ],
        source: 'Bundled from Flutter LicenseRegistry (pubspec.lock)',
      },
    },
  ],
};
