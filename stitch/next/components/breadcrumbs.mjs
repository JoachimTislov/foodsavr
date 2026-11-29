import { esc, act, icon } from '../tools/html.mjs';

// Wide-window path navigation, replacing back buttons and the task bar (spec:
// Dashboard, breadcrumbs). The last item is the current page.
export default {
  name: 'breadcrumbs',
  title: 'Breadcrumbs',
  description: 'Link-colored ancestors (48px tall targets), chevron separators, current page as plain text with aria-current. Used from medium up; compact uses a back button.',
  css: `
.c-crumbs { display: flex; align-items: center; flex-wrap: wrap; gap: 0 var(--space-2); font: var(--label-large); letter-spacing: var(--label-large-ls); }
.c-crumbs__link { display: inline-flex; align-items: center; min-height: var(--target); padding: 0 var(--space-4); color: var(--link); border-radius: var(--control-radius); }
.c-crumbs__link:hover { color: var(--link-hover); text-decoration: underline; }
.c-crumbs__sep { color: var(--on-surface-variant); }
.c-crumbs__sep .ico { font-size: 18px; }
.c-crumbs__here { padding: 0 var(--space-4); color: var(--on-surface); }
`,
  render(p) {
    const items = p.items ?? [];
    const parts = items.map((it, i) =>
      i === items.length - 1
        ? `<span class="c-crumbs__here" aria-current="page">${esc(it.label)}</span>`
        : `<a href="#" class="c-crumbs__link"${act(it.action)}>${esc(it.label)}</a><span class="c-crumbs__sep">${icon('chevron_right', { size: 18 })}</span>`,
    );
    return `<nav class="c-crumbs" aria-label="Breadcrumb">${parts.join('')}</nav>`;
  },
  states: [
    { id: 'root', label: 'Root', size: 'expanded', props: { items: [{ label: 'Dashboard' }] } },
    { id: 'deep', label: 'Three levels', size: 'expanded', props: { items: [{ label: 'Dashboard', action: 'home' }, { label: 'Meals', action: 'meals' }, { label: 'Taco Friday' }] } },
  ],
};
