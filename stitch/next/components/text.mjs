import { esc, cls } from '../tools/html.mjs';

// Typography roles from tokens.css. Text is always escaped.
export default {
  name: 'text',
  title: 'Text',
  description: 'Type roles from AppTheme._buildTextTheme. `muted` uses on-surface-variant.',
  css: `
.c-text { margin: 0; }
.c-text--display { font: var(--headline-medium); }
.c-text--headline { font: var(--headline-small); }
.c-text--title { font: var(--title-large); }
.c-text--subtitle { font: var(--title-medium); letter-spacing: var(--title-medium-ls); }
.c-text--body { font: var(--body-medium); letter-spacing: var(--body-medium-ls); }
.c-text--body-large { font: var(--body-large); letter-spacing: var(--body-large-ls); }
.c-text--caption { font: var(--body-small); letter-spacing: var(--body-small-ls); }
.c-text--overline { font: var(--label-medium); letter-spacing: 0.8px; text-transform: uppercase; }
.c-text--muted { color: var(--on-surface-variant); }
.c-text--center { text-align: center; }
`,
  render(p) {
    const tag = p.as ?? ({ display: 'h1', headline: 'h1', title: 'h2', subtitle: 'h3' }[p.kind] ?? 'p');
    return `<${tag} class="${cls('c-text', `c-text--${p.kind ?? 'body'}`, p.muted && 'c-text--muted', p.center && 'c-text--center')}">${esc(p.text)}</${tag}>`;
  },
  states: [
    { id: 'headline', label: 'Headline', props: { kind: 'headline', text: 'Dashboard' } },
    { id: 'title', label: 'Title', props: { kind: 'title', text: 'Taco Friday' } },
    { id: 'subtitle', label: 'Subtitle', props: { kind: 'subtitle', text: 'Your kitchen starts empty' } },
    { id: 'body', label: 'Body', props: { kind: 'body', text: 'Create what you need, or start with a kickstarter.' } },
    { id: 'muted', label: 'Muted caption', props: { kind: 'caption', muted: true, text: '2 to use today' } },
    { id: 'overline', label: 'Overline', props: { kind: 'overline', muted: true, text: 'Expiring soon' } },
  ],
};
