#!/usr/bin/env node
// Builds design/src into:
//   - design/src/.build/  (ephemeral clickable HTML previews & catalog; gitignored)
//   - design/renders/     (tracked PNG renders for owner approval & Widgetbook parity)
//
//   node design/src/build.mjs              build HTML and render all PNGs
//   node design/src/build.mjs --no-render  HTML only
//   node design/src/build.mjs --only products  render only matching screens/flows

import fs from 'node:fs';
import path from 'node:path';
import os from 'node:os';
import { fileURLToPath, pathToFileURL } from 'node:url';
import { setIcons, esc } from './tools/html.mjs';
import { renderAll, findChrome } from './tools/render.mjs';
import { buildHtmlMap } from './tools/map-gen.mjs';

const ROOT = path.dirname(fileURLToPath(import.meta.url));
const DESIGN_ROOT = path.resolve(ROOT, '..');
const DIST = path.join(ROOT, '.build');
const RENDERS = path.join(DESIGN_ROOT, 'renders');
const args = process.argv.slice(2);
const NO_RENDER = args.includes('--no-render');
const ONLY = args.includes('--only') ? args[args.indexOf('--only') + 1] : null;

export const SIZES = {
  compact: { width: 390, height: 844, label: 'Compact (390)' },
  medium: { width: 768, height: 1024, label: 'Medium (768)' },
  expanded: { width: 1280, height: 800, label: 'Expanded (1280)' },
};

const fail = (msg) => {
  console.error(`design build: ${msg}`);
  process.exit(1);
};

function findMaterialFonts() {
  const candidates = [];
  if (process.env.FLUTTER_ROOT) candidates.push(process.env.FLUTTER_ROOT);
  const home = os.homedir();
  for (const d of fs.readdirSync(home).filter((n) => /^flutter/.test(n)).sort().reverse()) {
    candidates.push(path.join(home, d));
  }
  for (const dir of (process.env.PATH ?? '').split(path.delimiter)) {
    const bin = path.join(dir, 'flutter');
    if (fs.existsSync(bin)) candidates.push(path.resolve(fs.realpathSync(bin), '..', '..'));
  }
  for (const c of candidates) {
    const fonts = path.join(c, 'bin', 'cache', 'artifacts', 'material_fonts');
    if (fs.existsSync(path.join(fonts, 'codepoints'))) return fonts;
  }
  fail('Flutter material_fonts not found; set FLUTTER_ROOT (run `flutter precache` once)');
}

function loadIcons(fontsDir) {
  const map = new Map();
  for (const line of fs.readFileSync(path.join(fontsDir, 'codepoints'), 'utf8').split('\n')) {
    const [name, cp] = line.trim().split(/\s+/);
    if (name && cp) map.set(name, cp);
  }
  return map;
}

const camel = (s) => s.replace(/-([a-z])/g, (_, c) => c.toUpperCase());

async function importDir(dir) {
  const out = [];
  if (!fs.existsSync(dir)) return out;
  for (const entry of fs.readdirSync(dir, { withFileTypes: true }).sort((a, b) => a.name.localeCompare(b.name))) {
    const full = path.join(dir, entry.name);
    if (entry.isDirectory()) out.push(...(await importDir(full)));
    else if (entry.name.endsWith('.mjs')) out.push({ file: full, mod: (await import(pathToFileURL(full))).default });
  }
  return out;
}

function makeContext(components, size, theme) {
  const x = { size, theme, c: {} };
  for (const comp of components) x.c[camel(comp.name)] = (props = {}) => comp.render(props, x);
  return x;
}

function checkScreenSource(file) {
  const src = fs.readFileSync(file, 'utf8');
  const tag = src.match(/<\/?[a-z][a-z0-9-]*(\s[^>]*)?>/i);
  if (tag) fail(`${path.relative(ROOT, file)} contains markup "${tag[0]}"; screens may only compose components`);
  if (/tools\/html/.test(src)) fail(`${path.relative(ROOT, file)} imports tools/html; screens may only compose components`);
}

function write(rel, content) {
  const file = path.join(DIST, rel);
  fs.mkdirSync(path.dirname(file), { recursive: true });
  fs.writeFileSync(file, content);
}

function up(rel) {
  const depth = rel.split('/').length - 1;
  return depth ? '../'.repeat(depth) : './';
}

function page({ rel, title, body, size = 'compact', theme = 'light', extraCss = [], scripts = ['bridge.js'], fit = false }) {
  const base = up(rel);
  const css = ['tokens.css', 'base.css', 'components.css', ...extraCss]
    .map((c) => `<link rel="stylesheet" href="${base}assets/css/${c}">`)
    .join('\n');
  const js = [...scripts, 'measure.js'].map((s) => `<script src="${base}assets/js/${s}"></script>`).join('\n');
  const fitCss = fit ? `<style>html,body{height:${SIZES[size].height}px;overflow:hidden}</style>` : '';
  return `<!doctype html>
<html lang="en" data-theme="${theme}" data-size="${size}">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<meta name="generator" content="design/src/build.mjs (generated, do not edit)">
<title>${esc(title)}</title>
${css}
${fitCss}
</head>
<body>
${body}
${js}
</body>
</html>
`;
}

const variantId = (size, theme) => `${size}-${theme}`;
const renderName = (size, theme) => `screen${size === 'compact' ? '' : `_${size}`}${theme === 'dark' ? '_dark' : ''}.png`;

function actionLabels(html) {
  const labels = {};
  const re = /<(button|a|input)\b([^>]*?)data-action="([^"]+)"[^>]*>/g;
  let m;
  while ((m = re.exec(html))) {
    const [, tag, , action] = m;
    if (labels[action]) continue;
    const open = m[0];
    const named = open.match(/data-label="([^"]+)"/) ?? open.match(/aria-label="([^"]+)"/);
    let text = '';
    if (named) text = named[1];
    else {
      const close = html.indexOf(`</${tag}>`, m.index);
      text = html
        .slice(m.index + open.length, close)
        .replace(/<span class="ico[^"]*"[^>]*>[^<]*<\/span>/g, ' ')
        .replace(/<[^>]+>/g, ' ')
        .replace(/\s+/g, ' ')
        .trim();
    }
    labels[action] = text.replace(/&amp;/g, '&').replace(/&quot;/g, '"') || action;
  }
  return labels;
}

// Map screen key to clean render path under design/renders/pages/:
//   modes/mode-shell              -> modes/<state>
//   dashboard/dashboard-variants  -> dashboard/<state>
//   products/personal-product     -> products/personal/<state>
//   products/catalog-product      -> products/catalog/<state>
//   settings/settings             -> settings/settings/<state>
//   settings/licenses             -> settings/licenses/<state>
//   settings/mode-switcher        -> settings/mode-switcher/<state>
function pageRenderDir(screenKey, stateId) {
  const overrides = {
    'modes/mode-shell': `modes/${stateId}`,
    'dashboard/dashboard-variants': `dashboard/${stateId}`,
    'products/personal-product': `products/personal/${stateId}`,
    'products/catalog-product': `products/catalog/${stateId}`,
  };
  return overrides[screenKey] ?? `${screenKey}/${stateId}`;
}

async function main() {
  const fontsDir = findMaterialFonts();
  setIcons(loadIcons(fontsDir));
  const fixtures = await import(pathToFileURL(path.join(ROOT, 'fixtures', 'kitchen.mjs')));

  const components = (await importDir(path.join(ROOT, 'components'))).map((e) => e.mod);
  const names = new Set();
  for (const comp of components) {
    if (names.has(comp.name)) fail(`duplicate component ${comp.name}`);
    names.add(comp.name);
  }
  const screenEntries = await importDir(path.join(ROOT, 'screens'));
  for (const e of screenEntries) checkScreenSource(e.file);
  const screens = new Map();
  for (const { file, mod } of screenEntries) {
    const key = path.relative(path.join(ROOT, 'screens'), file).replace(/\\/g, '/').replace(/\.mjs$/, '');
    screens.set(key, { key, ...mod });
  }
  const flows = fs
    .readdirSync(path.join(ROOT, 'flows'))
    .filter((f) => f.endsWith('.json'))
    .sort()
    .map((f) => JSON.parse(fs.readFileSync(path.join(ROOT, 'flows', f), 'utf8')))
    .sort((a, b) => (a.order ?? 99) - (b.order ?? 99));

  fs.rmSync(DIST, { recursive: true, force: true });
  fs.mkdirSync(DIST, { recursive: true });
  if (!ONLY && !NO_RENDER) {
    fs.rmSync(path.join(RENDERS, 'pages'), { recursive: true, force: true });
    fs.rmSync(path.join(RENDERS, 'boards'), { recursive: true, force: true });
    fs.mkdirSync(RENDERS, { recursive: true });
  }

  for (const f of ['Roboto-Regular.ttf', 'Roboto-Medium.ttf', 'Roboto-Bold.ttf', 'MaterialIcons-Regular.otf']) {
    fs.mkdirSync(path.join(DIST, 'assets/fonts'), { recursive: true });
    fs.copyFileSync(path.join(fontsDir, f), path.join(DIST, 'assets/fonts', f));
  }
  for (const f of ['tokens.css', 'base.css']) write(`assets/css/${f}`, fs.readFileSync(path.join(ROOT, 'tokens', f), 'utf8'));
  write('assets/css/components.css', components.map((c) => `/* ${c.name} (components/${c.name}.mjs) */${c.css}`).join('\n'));
  for (const f of fs.readdirSync(path.join(ROOT, 'tools')).filter((n) => n.endsWith('.js') || n.endsWith('.css'))) {
    write(`assets/${f.endsWith('.css') ? 'css' : 'js'}/${f}`, fs.readFileSync(path.join(ROOT, 'tools', f), 'utf8'));
  }

  const jobs = [];
  const matches = (s) => !ONLY || s.includes(ONLY);

  const screenPages = new Map();
  for (const s of screens.values()) {
    for (const [stateId, state] of Object.entries(s.states)) {
      const variants = {};
      let labels = {};
      for (const v of state.variants ?? ['compact-light']) {
        const [size, theme] = v.split('-');
        if (!SIZES[size]) fail(`screen ${s.key}#${stateId}: unknown size ${size}`);
        const x = makeContext(components, size, theme);
        const body = s.render({ ...state, fx: fixtures, c: x.c, size });
        const rel = `screens/${s.key}/${stateId}.${variantId(size, theme)}.html`;
        write(rel, page({ rel, title: `${s.title}: ${state.label} (${size}, ${theme})`, body, size, theme, fit: state.fit }));
        const pngRel = `pages/${pageRenderDir(s.key, stateId)}/${renderName(size, theme)}`;
        const pngAbs = path.join(RENDERS, pngRel);
        variants[v] = { rel, png: `../../../../renders/${pngRel}`, size, theme };
        if (v === 'compact-light' || !Object.keys(labels).length) labels = { ...actionLabels(body), ...labels };
        if (matches(s.key)) jobs.push({ html: rel, png: pngAbs, width: SIZES[size].width, height: SIZES[size].height, fit: !!state.fit });
      }
      screenPages.set(`${s.key}#${stateId}`, { screen: s, stateId, state, variants, labels });
    }
  }

  for (const flow of flows) {
    const ids = new Set(flow.steps.map((s) => s.id));
    if (!ids.has(flow.start)) fail(`flow ${flow.id}: start "${flow.start}" is not a step`);
    const steps = flow.steps.map((step, i) => {
      const sp = screenPages.get(`${step.screen}#${step.state}`);
      if (!sp) fail(`flow ${flow.id}, step ${step.id}: no screen state ${step.screen}#${step.state}`);
      const on = {};
      for (const [action, to] of Object.entries(step.on ?? {})) {
        if (!ids.has(to)) fail(`flow ${flow.id}, step ${step.id}: action ${action} leads to unknown step ${to}`);
        if (!sp.labels[action]) fail(`flow ${flow.id}, step ${step.id}: screen ${step.screen}#${step.state} has no control with data-action="${action}"`);
        on[action] = { to, label: sp.labels[action] };
      }
      const variants = Object.fromEntries(Object.entries(sp.variants).map(([k, v]) => [k, { href: `../../${v.rel}`, png: v.png, size: v.size }]));
      return { n: i + 1, id: step.id, title: step.title ?? `${sp.screen.title}: ${sp.state.label}`, note: step.note ?? '', screen: step.screen, state: step.state, on, variants };
    });
    const data = { id: flow.id, title: flow.title, description: flow.description, start: flow.start, sizes: SIZES, steps };
    const json = JSON.stringify(data).replace(/</g, '\\u003c');
    const prel = `flows/${flow.id}/preview.html`;
    write(prel, page({ rel: prel, title: `${flow.title} (preview)`, scripts: ['preview.js'], extraCss: ['preview.css'], body: `<script type="application/json" id="flow">${json}</script><div id="app"></div>` }));
    const brel = `flows/${flow.id}/board.html`;
    write(brel, page({ rel: brel, title: `${flow.title} (board)`, scripts: ['board.js'], extraCss: ['preview.css'], body: `<script type="application/json" id="flow">${json}</script><div id="board"></div>` }));
    if (matches(flow.id) || ONLY === 'flows') {
      jobs.push({ html: brel, png: path.join(RENDERS, `boards/${flow.id}.png`), width: 1600, height: 900 });
    }
    flow._steps = steps;
  }

  const mapPath = path.join(DESIGN_ROOT, 'map.json');
  if (fs.existsSync(mapPath)) {
    const mapSpec = JSON.parse(fs.readFileSync(mapPath, 'utf8'));
    buildHtmlMap({ designRoot: DESIGN_ROOT, mapSpec, screenPages, flows });
    console.log('design build: wrote interactive PNG map -> design/map.html');
  }

  console.log(`design build: ${components.length} components, ${screens.size} screens, ${screenPages.size} states, ${flows.length} flows -> design/src/.build`);
  if (NO_RENDER) return;
  const chrome = findChrome();
  if (!chrome) fail('no headless Chromium found; set CHROME or use --no-render');
  await renderAll(chrome, DIST, jobs);
  console.log(`design build: rendered ${jobs.length} PNGs into design/renders`);
}

main().catch((e) => fail(e.stack ?? String(e)));
