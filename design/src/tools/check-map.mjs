#!/usr/bin/env node
// Verifies design/map.json <-> design/src/ <-> design/renders/ <-> design/map.html
// integrity and freshness. Also supports applying exported node positions JSON
// from map.html's Ctrl+drag "Copy positions" button directly into design/map.json:
//
//   node design/src/tools/check-map.mjs
//   node design/src/tools/check-map.mjs --apply-positions positions.json
//   pbpaste | node design/src/tools/check-map.mjs --apply-positions -

import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const designRoot = path.resolve(__dirname, '../..');
const repoRoot = path.resolve(designRoot, '..');
const mapJsonPath = path.join(designRoot, 'map.json');
const mapHtmlPath = path.join(designRoot, 'map.html');

const args = process.argv.slice(2);
const applyIdx = args.indexOf('--apply-positions');
if (applyIdx !== -1) {
  const srcArg = args[applyIdx + 1] ?? '-';
  const raw = srcArg === '-' ? fs.readFileSync(0, 'utf8') : fs.readFileSync(srcArg, 'utf8');
  const positions = JSON.parse(raw);
  const mapSpec = JSON.parse(fs.readFileSync(mapJsonPath, 'utf8'));
  let updated = 0;
  for (const page of mapSpec.pages) {
    const next = positions[page.id];
    if (next && Number.isFinite(next.x) && Number.isFinite(next.y)) {
      page.pos = { x: Math.round(next.x), y: Math.round(next.y) };
      updated += 1;
    }
  }
  fs.writeFileSync(mapJsonPath, `${JSON.stringify(mapSpec, null, 2)}\n`);
  console.log(`check-map: updated ${updated} page positions in design/map.json (run: node design/src/build.mjs --no-render)`);
  process.exit(0);
}

const errors = [];
const warnings = [];

const mapSpec = JSON.parse(fs.readFileSync(mapJsonPath, 'utf8'));
const groupIds = new Set((mapSpec.groups ?? []).map((g) => g.id));
const pageIds = new Set();

for (const page of mapSpec.pages ?? []) {
  if (!page.id) {
    errors.push('map.json: page missing id');
    continue;
  }
  if (pageIds.has(page.id)) errors.push(`map.json: duplicate page id "${page.id}"`);
  pageIds.add(page.id);

  if (!groupIds.has(page.group)) {
    errors.push(`map.json: page "${page.id}" references unknown group "${page.group}"`);
  }
  if (!page.pos || !Number.isFinite(page.pos.x) || !Number.isFinite(page.pos.y)) {
    errors.push(`map.json: page "${page.id}" missing numeric pos {x, y}`);
  }
  const screenFile = path.join(designRoot, 'src', 'screens', `${page.screenKey}.mjs`);
  if (!fs.existsSync(screenFile)) {
    errors.push(`map.json: page "${page.id}" screenKey "${page.screenKey}" missing ${path.relative(repoRoot, screenFile)}`);
  }

  for (const w of page.widgets ?? []) {
    if (typeof w !== 'string') continue;
    if (w.includes('*') || /\((?:new|planned|future|spec-ahead)\)/i.test(w)) continue;
    const clean = w.replace(/\s*\(.*\)\s*$/, '').trim();
    if (!clean.startsWith('lib/')) continue;
    if (!fs.existsSync(path.join(repoRoot, clean))) {
      warnings.push(`map.json: page "${page.id}" widget not yet in repo: ${clean}`);
    }
  }
}

for (const edge of mapSpec.edges ?? []) {
  if (!pageIds.has(edge.from)) errors.push(`map.json: edge.from unknown page "${edge.from}"`);
  if (!pageIds.has(edge.to)) errors.push(`map.json: edge.to unknown page "${edge.to}"`);
}

// Verify map.html exists, parses cleanly, matches map.json, and all PNGs exist on disk.
if (!fs.existsSync(mapHtmlPath)) {
  errors.push('design/map.html missing — run: node design/src/build.mjs');
} else {
  const html = fs.readFileSync(mapHtmlPath, 'utf8');
  const dataMatch = html.match(/<script id="map-data" type="application\/json">([\s\S]*?)<\/script>/);
  if (!dataMatch) {
    errors.push('design/map.html missing embedded #map-data JSON');
  } else {
    const embedded = JSON.parse(dataMatch[1]);
    if (embedded.pages.length !== mapSpec.pages.length) {
      errors.push(`design/map.html stale: ${embedded.pages.length} pages vs ${mapSpec.pages.length} in map.json`);
    }
    if (embedded.edges.length !== mapSpec.edges.length) {
      errors.push(`design/map.html stale: ${embedded.edges.length} edges vs ${mapSpec.edges.length} in map.json`);
    }
    const specById = Object.fromEntries(mapSpec.pages.map((p) => [p.id, p]));
    let targetPngCount = 0;
    let livePngCount = 0;
    for (const p of embedded.pages) {
      const sp = specById[p.id];
      if (!sp) {
        errors.push(`design/map.html stale page "${p.id}" not in map.json`);
        continue;
      }
      if (p.pos.x !== sp.pos.x || p.pos.y !== sp.pos.y || p.route !== sp.route) {
        errors.push(`design/map.html stale metadata/position for "${p.id}" — run: node design/src/build.mjs --no-render`);
      }
      if (!p.states || p.states.length === 0) {
        errors.push(`design/map.html page "${p.id}" has 0 rendered states`);
      }
      for (const st of p.states ?? []) {
        for (const rel of Object.values(st.renders ?? {})) {
          targetPngCount += 1;
          if (!fs.existsSync(path.join(designRoot, rel))) {
            errors.push(`missing target PNG referenced by map.html: design/${rel}`);
          }
        }
        for (const rel of Object.values(st.liveRenders ?? {})) {
          livePngCount += 1;
          if (!fs.existsSync(path.join(designRoot, rel))) {
            errors.push(`missing live PNG referenced by map.html: design/${rel}`);
          }
        }
      }
    }
    for (const b of embedded.boards ?? []) {
      if (!fs.existsSync(path.join(designRoot, b.png))) {
        errors.push(`missing flow board PNG referenced by map.html: design/${b.png}`);
      }
    }
    console.log(
      `check-map: ${embedded.pages.length} pages, ${embedded.edges.length} edges, ${targetPngCount} target PNGs, ${livePngCount} live PNGs, ${(embedded.boards ?? []).length} boards`,
    );
  }
}

// Deterministic UI invariants: zero dots overflow icons, zero banners across design/src.
function walkMjs(dir) {
  const out = [];
  if (!fs.existsSync(dir)) return out;
  for (const ent of fs.readdirSync(dir, { withFileTypes: true })) {
    const full = path.join(dir, ent.name);
    if (ent.isDirectory()) out.push(...walkMjs(full));
    else if (ent.isFile() && ent.name.endsWith('.mjs')) out.push(full);
  }
  return out;
}

const uiDirs = [
  path.join(designRoot, 'src', 'components'),
  path.join(designRoot, 'src', 'screens'),
];
for (const dir of uiDirs) {
  for (const file of walkMjs(dir)) {
    const rel = path.relative(repoRoot, file);
    const src = fs.readFileSync(file, 'utf8');
    if (path.basename(file) === 'banner.mjs') {
      errors.push(`ui-invariant: banned banner component exists: ${rel}`);
    }
    if (/\bmore_vert\b|\bmore_horiz\b|[⋮⋯]/.test(src)) {
      errors.push(`ui-invariant: banned dots overflow icon found in ${rel}`);
    }
    if (/\bc\.banner\s*\(|\bc-banner\b/.test(src)) {
      errors.push(`ui-invariant: banned banner usage found in ${rel}`);
    }
  }
}

for (const w of warnings) console.warn(`warn: ${w}`);
if (errors.length) {
  for (const e of errors) console.error(`error: ${e}`);
  process.exit(1);
}
console.log('check-map: OK');
