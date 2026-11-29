#!/usr/bin/env node
// Builds stitch/next into dist/: standalone HTML (opens from file://), the
// component catalog, clickable flow previews, flow boards and PNG renders.
//
//   node stitch/next/build.mjs              build and render
//   node stitch/next/build.mjs --no-render  HTML only
//   node stitch/next/build.mjs --only meals render only flows/screens matching
//
// Node standard library only. Fonts and icon codepoints come from the local
// Flutter SDK cache (the same files the app ships); renders use a local
// headless Chromium (CHROME env, Playwright cache, or chromium on PATH).

import fs from 'node:fs';
import path from 'node:path';
import os from 'node:os';
import { fileURLToPath, pathToFileURL } from 'node:url';
import { setIcons, esc } from './tools/html.mjs';
import { renderAll, findChrome } from './tools/render.mjs';

const ROOT = path.dirname(fileURLToPath(import.meta.url));
const DIST = path.join(ROOT, 'dist');
const args = process.argv.slice(2);
const NO_RENDER = args.includes('--no-render');
const ONLY = args.includes('--only') ? args[args.indexOf('--only') + 1] : null;

export const SIZES = {
  compact: { width: 390, height: 844, label: 'Compact (390)' },
  medium: { width: 768, height: 1024, label: 'Medium (768)' },
  expanded: { width: 1280, height: 800, label: 'Expanded (1280)' },
};

const fail = (msg) => {
  console.error(`build: ${msg}`);
  process.exit(1);
};

// ---------------------------------------------------------------- Flutter

function findMaterialFonts() {
  const candidates = [];
  if (process.env.FLUTTER_ROOT) candidates.push(process.env.FLUTTER_ROOT);
  const home = os.homedir();
  for (const d of fs.readdirSync(home).filter((n) => /^flutter/.test(n)).sort().reverse()) candidates.push(path.join(home, d));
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

// ---------------------------------------------------------------- sources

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

/** Screens compose components only: no markup, no html helpers. */
function checkScreenSource(file) {
  const src = fs.readFileSync(file, 'utf8');
  const tag = src.match(/<\/?[a-z][a-z0-9-]*(\s[^>]*)?>/i);
  if (tag) fail(`${path.relative(ROOT, file)} contains markup "${tag[0]}"; screens may only compose components`);
  if (/tools\/html/.test(src)) fail(`${path.relative(ROOT, file)} imports tools/html; screens may only compose components`);
}

/** Index table in README.md (single source for issue, spec line, status). */
function readIndex() {
  const md = fs.readFileSync(path.join(ROOT, 'README.md'), 'utf8');
  const start = md.indexOf('<!-- index -->');
  const end = md.indexOf('<!-- /index -->');
  if (start < 0 || end < 0) fail('README.md lacks the <!-- index --> table');
  const rows = md
    .slice(start, end)
    .split('\n')
    .filter((l) => /^\|\s*[A-G]\d/.test(l))
    .map((l) => l.split('|').slice(1, -1).map((c) => c.trim()));
  return rows.map(([id, group, design, issues, spec, status, drawn]) => ({ id, group, design, issues, spec, status, drawn }));
}

// ---------------------------------------------------------------- output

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
  const css = ['tokens.css', 'base.css', 'components.css', ...extraCss].map((c) => `<link rel="stylesheet" href="${base}assets/css/${c}">`).join('\n');
  const js = [...scripts, 'measure.js'].map((s) => `<script src="${base}assets/js/${s}"></script>`).join('\n');
  const fitCss = fit ? `<style>html,body{height:${SIZES[size].height}px;overflow:hidden}</style>` : '';
  return `<!doctype html>
<html lang="en" data-theme="${theme}" data-size="${size}">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<meta name="generator" content="stitch/next/build.mjs (generated, do not edit)">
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

// ---------------------------------------------------------------- main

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
  const index = readIndex();
  const indexIds = new Set(index.map((r) => r.id));

  fs.rmSync(DIST, { recursive: true, force: true });
  fs.mkdirSync(DIST, { recursive: true });
  write('README.md', '# Generated\n\nEverything in this folder is generated by `node stitch/next/build.mjs`. Do not edit; edit the sources one level up.\n');

  // Assets.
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

  // Screens: one standalone page per state and variant.
  const screenPages = new Map(); // `${key}#${state}` -> { variants: {id: {rel, png}}, html, labels }
  for (const s of screens.values()) {
    if (!indexIds.has(s.design)) fail(`screen ${s.key}: design "${s.design}" missing from README index`);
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
        const png = `renders/${s.key}/${stateId}/${renderName(size, theme)}`;
        variants[v] = { rel, png, size, theme };
        if (v === 'compact-light' || !Object.keys(labels).length) labels = { ...actionLabels(body), ...labels };
        if (matches(s.key)) jobs.push({ html: rel, png, width: SIZES[size].width, height: SIZES[size].height, fit: !!state.fit });
      }
      screenPages.set(`${s.key}#${stateId}`, { screen: s, stateId, state, variants, labels });
    }
  }

  // Components: catalog page per component, light and dark side by side.
  const catalogRows = [];
  for (const comp of components) {
    const states = typeof comp.states === 'function' ? comp.states(fixtures) : comp.states;
    if (!states.length) continue;
    const frame = (st, theme) => {
      const size = st.size ?? 'compact';
      const x = makeContext(components, size, theme);
      const props = typeof st.props === 'function' ? st.props(fixtures, x.c) : st.props;
      const w = st.width ? `width:${st.width}px;` : '';
      const h = st.height ? `height:${st.height}px;` : '';
      return `<div class="cat__frame" data-size="${size}" data-theme="${theme}"><span class="cat__theme">${theme}</span><div class="cat__inner" style="${w}${h}">${comp.render(props, x)}</div></div>`;
    };
    const rows = states
      .map((st) => {
        const stack = (st.width ?? 0) > 440;
        return `<figure class="cat__state"><figcaption>${esc(st.label)}<span>${esc(st.size ?? 'compact')}</span></figcaption><div class="cat__pair${stack ? ' cat__pair--stack' : ''}">${frame(st, 'light')}${frame(st, 'dark')}</div></figure>`;
      })
      .join('');
    const rel = `components/${comp.name}.html`;
    const body = `<div class="cat"><header class="cat__head"><a href="index.html">All components</a><h1>${esc(comp.title)}</h1><p>${esc(comp.description)}</p><p class="cat__src">Source: <code>components/${comp.name}.mjs</code> · each state in light and dark</p></header><div class="cat__states">${rows}</div></div>`;
    write(rel, page({ rel, title: `${comp.title} (component)`, body, extraCss: ['catalog.css'], scripts: [] }));
    const png = `renders/components/${comp.name}.png`;
    if (!ONLY || ONLY === 'components') jobs.push({ html: rel, png, width: 1080, height: 600 });
    catalogRows.push({ comp, rel, png, count: states.length });
  }
  const layoutOnly = components.filter((c) => !(typeof c.states === 'function' ? c.states(fixtures) : c.states).length);
  write(
    'components/index.html',
    page({
      rel: 'components/index.html',
      title: 'Components',
      scripts: [],
      extraCss: ['catalog.css'],
      body: `<div class="cat"><header class="cat__head"><a href="../index.html">Preview home</a><h1>Components</h1><p>Each component is one source file in <code>components/</code> with all its states, shown in light and dark.</p></header><ul class="cat__index">${catalogRows.map((r) => `<li><a href="${r.comp.name}.html"><strong>${esc(r.comp.title)}</strong><span>${r.count} states</span></a><p>${esc(r.comp.description)}</p></li>`).join('')}</ul><h2 class="cat__h2">Layout components</h2><p class="cat__note">No standalone states; see them in every screen.</p><ul class="cat__index">${layoutOnly.map((c) => `<li><div><strong>${esc(c.title)}</strong><span>components/${c.name}.mjs</span></div><p>${esc(c.description)}</p></li>`).join('')}</ul></div>`,
    }),
  );

  // Flows: validate, then preview and board.
  for (const flow of flows) {
    if (!indexIds.has(flow.design)) fail(`flow ${flow.id}: design "${flow.design}" missing from README index`);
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
      const variants = Object.fromEntries(Object.entries(sp.variants).map(([k, v]) => [k, { href: `../../${v.rel}`, png: `../../${v.png}`, size: v.size }]));
      return { n: i + 1, id: step.id, title: step.title ?? `${sp.screen.title}: ${sp.state.label}`, note: step.note ?? '', screen: step.screen, state: step.state, on, variants };
    });
    const data = { id: flow.id, title: flow.title, description: flow.description, start: flow.start, sizes: SIZES, steps };
    const json = JSON.stringify(data).replace(/</g, '\\u003c');
    const prel = `flows/${flow.id}/preview.html`;
    write(prel, page({ rel: prel, title: `${flow.title} (preview)`, scripts: ['preview.js'], extraCss: ['preview.css'], body: `<script type="application/json" id="flow">${json}</script><div id="app"></div>` }));
    const brel = `flows/${flow.id}/board.html`;
    write(brel, page({ rel: brel, title: `${flow.title} (board)`, scripts: ['board.js'], extraCss: ['preview.css'], body: `<script type="application/json" id="flow">${json}</script><div id="board"></div>` }));
    if (matches(flow.id) || ONLY === 'flows') jobs.push({ html: brel, png: `renders/flows/${flow.id}/board.png`, width: 1600, height: 900 });
    flow._steps = steps;
  }

  // Hub.
  const drawnScreens = [...screenPages.values()];
  const hubBody = `<div class="hub">
<header class="hub__head"><h1>LettMat design drafts</h1><p>Pilot of the modular design system in <code>stitch/next/</code>. Drafts are not spec: status per design is in the index below and in <code>stitch/next/README.md</code>.</p></header>
<h2>Flows</h2>
<ul class="hub__flows">${flows.map((f) => `<li><h3>${esc(f.title)}</h3><p>${esc(f.description)}</p><p class="hub__meta">${esc(f._steps.length)} steps · design ${esc(f.design)}</p><p><a class="hub__btn" href="flows/${f.id}/preview.html">Clickable preview</a> <a class="hub__btn hub__btn--o" href="flows/${f.id}/board.html">Overview board</a></p></li>`).join('')}</ul>
<h2>Components</h2>
<p><a class="hub__btn" href="components/index.html">Component catalog (${components.length} components)</a></p>
<h2>Screens</h2>
<table class="hub__table"><thead><tr><th>Screen</th><th>State</th><th>Design</th><th>Variants</th></tr></thead><tbody>${drawnScreens.map((sp) => `<tr><td>${esc(sp.screen.title)}<br><code>screens/${esc(sp.screen.key)}.mjs</code></td><td>${esc(sp.state.label)}</td><td>${esc(sp.screen.design)}</td><td>${Object.entries(sp.variants).map(([k, v]) => `<a href="${v.rel}">${esc(k)}</a> (<a href="${v.png}">png</a>)`).join('<br>')}</td></tr>`).join('')}</tbody></table>
<h2>Index</h2>
<table class="hub__table"><thead><tr><th>ID</th><th>Group</th><th>Design</th><th>Issues</th><th>Spec</th><th>Status</th><th>Drawn</th></tr></thead><tbody>${index.map((r) => `<tr><td>${esc(r.id)}</td><td>${esc(r.group)}</td><td>${esc(r.design)}</td><td>${esc(r.issues)}</td><td>${esc(r.spec.replace(/`/g, ''))}</td><td><span class="hub__status hub__status--${esc(r.status)}">${esc(r.status)}</span></td><td>${esc(r.drawn)}</td></tr>`).join('')}</tbody></table>
</div>`;
  write('index.html', page({ rel: 'index.html', title: 'LettMat design drafts', body: hubBody, scripts: [], extraCss: ['catalog.css'] }));

  console.log(`build: ${components.length} components, ${screens.size} screens, ${drawnScreens.length} screen states, ${flows.length} flows -> ${path.relative(process.cwd(), DIST) || DIST}`);

  if (NO_RENDER) return;
  const chrome = findChrome();
  if (!chrome) fail('no headless Chromium found; set CHROME or use --no-render');
  await renderAll(chrome, DIST, jobs);
  console.log(`build: rendered ${jobs.length} PNGs into dist/renders`);
}

main().catch((e) => fail(e.stack ?? String(e)));
