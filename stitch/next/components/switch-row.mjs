import { esc, cls, act, icon } from '../tools/html.mjs';

// A labelled on/off setting. Material 3 switch with a check or close glyph
// in the thumb, so the state is not shown by color alone; whole row is the
// 48px target.
export default {
  name: 'switch-row',
  title: 'Switch row',
  description: 'Label, supporting text and an M3 switch (52x32, glyph in the thumb). The whole row toggles. Used for "Add missing ingredients" and automation settings.',
  css: `
.c-switch { display: flex; align-items: center; gap: var(--space-16); min-height: 56px; width: 100%; text-align: left; color: inherit; padding: var(--space-8) 0; }
.c-switch__main { flex: 1; min-width: 0; display: flex; flex-direction: column; gap: 2px; }
.c-switch__label { font: var(--body-large); letter-spacing: var(--body-large-ls); }
.c-switch__text { font: var(--body-medium); color: var(--on-surface-variant); }
.c-switch__track { width: 52px; height: 32px; border-radius: 16px; border: 2px solid var(--outline); background: var(--surface-container-highest); position: relative; flex: none; }
.c-switch__thumb { position: absolute; top: 50%; left: 4px; width: 20px; height: 20px; margin-top: -10px; border-radius: 50%; background: var(--outline); color: var(--surface-container-highest); display: inline-flex; align-items: center; justify-content: center; }
.c-switch__thumb .ico { font-size: 14px; }
.c-switch--on .c-switch__track { background: var(--primary); border-color: var(--primary); }
.c-switch--on .c-switch__thumb { left: auto; right: 2px; width: 24px; height: 24px; margin-top: -12px; background: var(--on-primary); color: var(--on-primary-container); }
.c-switch--on .c-switch__thumb .ico { font-size: 16px; }
`,
  render(p) {
    return `<button type="button" role="switch" aria-checked="${p.on ? 'true' : 'false'}" class="${cls('c-switch', p.on && 'c-switch--on')}"${act(p.action, p.label)}><span class="c-switch__main"><span class="c-switch__label">${esc(p.label)}</span>${p.text ? `<span class="c-switch__text">${esc(p.text)}</span>` : ''}</span><span class="c-switch__track" aria-hidden="true"><span class="c-switch__thumb">${icon(p.on ? 'check' : 'close')}</span></span></button>`;
  },
  states: [
    { id: 'on', label: 'On', width: 380, props: { label: 'Add missing ingredients', text: 'Tortilla and Tacokrydder go on Helg', on: true } },
    { id: 'off', label: 'Off', width: 380, props: { label: 'Add missing ingredients', text: 'You can add them later from the recipe', on: false } },
  ],
};
