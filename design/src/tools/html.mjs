// HTML helpers shared by components. Screens never import this file: they
// compose components only (enforced by build.mjs).

let iconMap = null;

export function setIcons(map) {
  iconMap = map;
}

/** Escapes text for HTML content and attribute values. */
export function esc(value) {
  return String(value ?? '')
    .replaceAll('&', '&amp;')
    .replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;')
    .replaceAll('"', '&quot;');
}

/** Joins class names, skipping falsy entries. */
export function cls(...names) {
  return names.flat().filter(Boolean).join(' ');
}

/** Renders attributes; `true` gives a bare attribute, falsy skips it. */
export function attrs(map) {
  return Object.entries(map)
    .filter(([, v]) => v !== false && v !== null && v !== undefined)
    .map(([k, v]) => (v === true ? ` ${k}` : ` ${k}="${esc(v)}"`))
    .join('');
}

/**
 * `data-action` attribute: flows bind these names to their next step.
 * `label` (optional) is the short name flow boards and previews show for a
 * control whose visible content is long (cards, switches).
 */
export function act(action, label) {
  if (!action) return '';
  return ` data-action="${esc(action)}"${label ? ` data-label="${esc(label)}"` : ''}`;
}

/** Joins slot content (component output, already HTML). */
export function slot(content) {
  if (content === undefined || content === null || content === false) return '';
  return Array.isArray(content) ? content.filter(Boolean).join('') : String(content);
}

/**
 * Material icon by Flutter name (`home`, `home_outlined`, ...). Decorative
 * unless `label` is given. Unknown names fail the build.
 */
export function icon(name, { size, label, className } = {}) {
  if (!iconMap) throw new Error('icons not loaded');
  const key = iconMap.has(name) ? name : `${name}_baseline`;
  const cp = iconMap.get(key);
  if (!cp) throw new Error(`unknown icon "${name}"`);
  const a11y = label ? ` role="img" aria-label="${esc(label)}"` : ' aria-hidden="true"';
  const sizeCls = size ? ` ico--${size}` : '';
  return `<span class="ico${sizeCls}${className ? ' ' + className : ''}"${a11y}>&#x${cp};</span>`;
}
