// Generates design/map.html from design/map.json and the live built screens/flows.
// Output works offline directly from file:// with zero external dependencies,
// connecting every rendered PNG in design/renders/ with interactive SVG edges,
// breakpoint/theme switches, per-node state selectors, and an inspector drawer.

import fs from 'node:fs';
import path from 'node:path';

export function buildHtmlMap({ designRoot, mapSpec, screenPages, flows }) {
  // Attach actual rendered PNG variants from screenPages to each declared page node.
  const enrichedPages = mapSpec.pages.map((p) => {
    const states = [];
    for (const [key, sp] of screenPages.entries()) {
      if (sp.screen.key !== p.screenKey) continue;
      if (p.onlyStates && !p.onlyStates.includes(sp.stateId)) continue;
      const renders = {};
      for (const [variant, v] of Object.entries(sp.variants)) {
        // v.png is `../../../../renders/pages/...` — relative to design/map.html it is `renders/pages/...`
        renders[variant] = v.png.replace(/^(?:\.\.\/)+/, '');
      }
      states.push({
        id: sp.stateId,
        label: sp.state.label ?? sp.stateId,
        renders,
      });
    }
    return { ...p, states };
  });

  const boards = flows.map((f) => ({
    id: f.id,
    title: f.title,
    description: f.description,
    design: f.design,
    png: `renders/boards/${f.id}.png`,
    stepCount: f.steps.length,
  }));

  const payload = {
    title: mapSpec.title,
    spec: mapSpec.spec,
    layout: mapSpec.layout,
    groups: mapSpec.groups,
    pages: enrichedPages,
    edges: mapSpec.edges,
    boards,
  };

  const json = JSON.stringify(payload).replace(/</g, '\\u003c');

  const html = `<!doctype html>
<html lang="en" data-theme="light">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<meta name="generator" content="design/src/build.mjs (generated from design/map.json)">
<title>FoodSavr — Interactive Design &amp; PNG Map</title>
<style>
  :root {
    --bg: #f6f8fa;
    --canvas: #eef2f5;
    --dot: #cbd5e1;
    --card: #ffffff;
    --card-border: #d0d7de;
    --text: #0f172a;
    --muted: #475569;
    --accent: #00687b;
    --accent-soft: #d9f2f7;
    --chip-bg: #f1f5f9;
    --shadow: 0 8px 24px rgba(15, 23, 42, 0.08);
    --edge: #64748b;
    --edge-active: #00687b;
    --topbar: rgba(255, 255, 255, 0.94);
  }
  [data-theme="dark"] {
    --bg: #0b1116;
    --canvas: #0f1720;
    --dot: #243240;
    --card: #151f2b;
    --card-border: #263545;
    --text: #e2e8f0;
    --muted: #94a3b8;
    --accent: #4dd0e8;
    --accent-soft: #103742;
    --chip-bg: #1e2c3b;
    --shadow: 0 10px 28px rgba(0, 0, 0, 0.45);
    --edge: #64748b;
    --edge-active: #4dd0e8;
    --topbar: rgba(15, 23, 32, 0.94);
  }
  * { box-sizing: border-box; margin: 0; padding: 0; }
  body {
    font-family: -apple-system, BlinkMacSystemFont, "Segoe UI", Roboto, sans-serif;
    background: var(--bg);
    color: var(--text);
    height: 100vh;
    overflow: hidden;
    display: flex;
    flex-direction: column;
  }
  .topbar {
    display: flex;
    align-items: center;
    gap: 12px;
    flex-wrap: wrap;
    padding: 10px 16px;
    background: var(--topbar);
    border-bottom: 1px solid var(--card-border);
    backdrop-filter: blur(8px);
    z-index: 20;
  }
  .brand {
    display: flex;
    align-items: center;
    gap: 8px;
    font-weight: 700;
    font-size: 14px;
    margin-right: 6px;
  }
  .brand-dot {
    width: 10px; height: 10px; border-radius: 50%; background: var(--accent);
  }
  .seg {
    display: inline-flex;
    background: var(--chip-bg);
    border: 1px solid var(--card-border);
    border-radius: 999px;
    padding: 2px;
    gap: 2px;
  }
  .seg button, .btn {
    border: 0;
    background: transparent;
    color: var(--muted);
    font: 600 12px/1 inherit;
    padding: 7px 11px;
    border-radius: 999px;
    cursor: pointer;
    white-space: nowrap;
  }
  .seg button.on {
    background: var(--accent);
    color: #fff;
  }
  [data-theme="dark"] .seg button.on { color: #052026; }
  .btn {
    background: var(--chip-bg);
    border: 1px solid var(--card-border);
    color: var(--text);
  }
  .btn:hover, .seg button:hover:not(.on) { filter: brightness(0.95); }
  .search {
    background: var(--chip-bg);
    border: 1px solid var(--card-border);
    color: var(--text);
    border-radius: 999px;
    padding: 6px 12px;
    font: 12px/1.2 inherit;
    width: 180px;
  }
  .spacer { flex: 1; }
  .meta-pill {
    font-size: 11px; font-weight: 600; color: var(--muted);
    background: var(--chip-bg); padding: 5px 10px; border-radius: 999px;
  }
  .main {
    position: relative;
    flex: 1;
    overflow: hidden;
    background-color: var(--canvas);
    background-image: radial-gradient(var(--dot) 1px, transparent 1px);
    background-size: 22px 22px;
  }
  .viewport {
    position: absolute;
    inset: 0;
    cursor: grab;
    overflow: hidden;
  }
  .viewport.dragging { cursor: grabbing; }
  .world {
    position: absolute;
    top: 0; left: 0;
    transform-origin: 0 0;
    width: 1750px;
    height: 2150px;
  }
  svg.edges {
    position: absolute;
    top: 0; left: 0;
    width: 1750px;
    height: 2150px;
    pointer-events: none;
    overflow: visible;
  }
  .edge-path {
    fill: none;
    stroke: var(--edge);
    stroke-width: 1.75;
    opacity: 0.55;
    transition: opacity .15s, stroke .15s, stroke-width .15s;
  }
  .edge-path.hi {
    stroke: var(--edge-active);
    stroke-width: 2.6;
    opacity: 1;
  }
  .edge-path.dim { opacity: 0.14; }
  .edge-label {
    font: 600 10.5px/1 -apple-system, BlinkMacSystemFont, "Segoe UI", Roboto, sans-serif;
    fill: var(--muted);
  }
  .edge-label-bg {
    fill: var(--card);
    stroke: var(--card-border);
    stroke-width: 1;
    rx: 6;
  }
  .node {
    position: absolute;
    width: 310px;
    background: var(--card);
    border: 1.5px solid var(--card-border);
    border-radius: 14px;
    box-shadow: var(--shadow);
    overflow: hidden;
    transition: border-color .15s, opacity .15s, transform .15s;
    user-select: none;
  }
  .node:hover { border-color: var(--accent); }
  .node.selected { border-color: var(--accent); box-shadow: 0 0 0 3px var(--accent-soft), var(--shadow); }
  .node.dim { opacity: 0.25; }
  .node-head {
    display: flex;
    align-items: center;
    gap: 8px;
    padding: 9px 11px;
    border-bottom: 1px solid var(--card-border);
  }
  .badge {
    font: 700 10px/1 inherit;
    padding: 4px 7px;
    border-radius: 6px;
    color: #fff;
    flex: none;
  }
  .node-title {
    font: 700 13px/1.2 inherit;
    flex: 1;
    min-width: 0;
    overflow: hidden;
    text-overflow: ellipsis;
    white-space: nowrap;
  }
  .node-route {
    font: 500 10.5px/1 ui-monospace, SFMono-Regular, Menlo, monospace;
    color: var(--muted);
  }
  .thumb-wrap {
    position: relative;
    background: var(--canvas);
    height: 186px;
    display: flex;
    align-items: flex-start;
    justify-content: center;
    overflow: hidden;
    cursor: pointer;
  }
  .thumb-wrap img {
    width: 100%;
    height: 100%;
    object-fit: cover;
    object-position: top center;
    display: block;
  }
  .variant-tag {
    position: absolute;
    right: 8px;
    bottom: 8px;
    font: 600 10px/1 inherit;
    background: rgba(15, 23, 42, 0.78);
    color: #fff;
    padding: 4px 7px;
    border-radius: 6px;
  }
  .future-tag {
    position: absolute;
    left: 8px;
    top: 8px;
    font: 700 10px/1 inherit;
    background: rgba(46, 125, 50, 0.9);
    color: #fff;
    padding: 4px 7px;
    border-radius: 6px;
  }
  .node-foot {
    padding: 8px 10px;
    display: flex;
    flex-wrap: wrap;
    gap: 5px;
    align-items: center;
    border-top: 1px solid var(--card-border);
  }
  .state-pill {
    border: 1px solid var(--card-border);
    background: var(--chip-bg);
    color: var(--muted);
    font: 600 10.5px/1 inherit;
    padding: 4px 8px;
    border-radius: 999px;
    cursor: pointer;
  }
  .state-pill.on {
    background: var(--accent-soft);
    border-color: var(--accent);
    color: var(--accent);
  }

  /* Inspector drawer */
  .inspector {
    position: absolute;
    top: 0; right: 0; bottom: 0;
    width: min(460px, 94vw);
    background: var(--card);
    border-left: 1px solid var(--card-border);
    box-shadow: -8px 0 32px rgba(15, 23, 42, 0.16);
    z-index: 30;
    display: none;
    flex-direction: column;
  }
  .inspector.open { display: flex; }
  .insp-head {
    display: flex;
    align-items: center;
    gap: 10px;
    padding: 14px 16px;
    border-bottom: 1px solid var(--card-border);
  }
  .insp-body {
    flex: 1;
    overflow-y: auto;
    padding: 16px;
    display: flex;
    flex-direction: column;
    gap: 14px;
  }
  .insp-img {
    width: 100%;
    border-radius: 10px;
    border: 1px solid var(--card-border);
    background: var(--canvas);
    display: block;
  }
  .insp-sec h3 {
    font: 700 11px/1.2 inherit;
    text-transform: uppercase;
    letter-spacing: 0.06em;
    color: var(--muted);
    margin-bottom: 6px;
  }
  .insp-sec ul {
    padding-left: 16px;
    font-size: 12.5px;
    line-height: 1.5;
  }
  .insp-sec p, .insp-sec code {
    font-size: 12.5px;
    line-height: 1.5;
  }
  .insp-links {
    display: flex;
    flex-wrap: wrap;
    gap: 6px;
  }
  .jump-btn {
    border: 1px solid var(--card-border);
    background: var(--chip-bg);
    color: var(--text);
    font: 600 11.5px/1.2 inherit;
    padding: 6px 10px;
    border-radius: 8px;
    cursor: pointer;
  }
  .jump-btn:hover { border-color: var(--accent); color: var(--accent); }

  /* Boards & Layout views */
  .panel-view {
    position: absolute;
    inset: 0;
    overflow-y: auto;
    padding: 24px;
    background: var(--bg);
    display: none;
  }
  .panel-view.on { display: block; }
  .panel-inner { max-width: 1240px; margin: 0 auto; display: flex; flex-direction: column; gap: 20px; }
  .boards-grid { display: grid; grid-template-columns: repeat(auto-fill, minmax(460px, 1fr)); gap: 18px; }
  .board-card {
    background: var(--card);
    border: 1px solid var(--card-border);
    border-radius: 14px;
    overflow: hidden;
    box-shadow: var(--shadow);
  }
  .board-card img { width: 100%; display: block; background: var(--canvas); border-bottom: 1px solid var(--card-border); }
  .board-card .bc-body { padding: 12px 14px; }
  .board-card h4 { font-size: 14px; margin-bottom: 4px; }
  .board-card p { font-size: 12.5px; color: var(--muted); line-height: 1.45; }
  .layout-grid { display: grid; grid-template-columns: repeat(auto-fit, minmax(300px, 1fr)); gap: 16px; }
  .layout-card {
    background: var(--card);
    border: 1px solid var(--card-border);
    border-radius: 14px;
    padding: 16px;
    box-shadow: var(--shadow);
  }
  .layout-card h3 { font-size: 15px; margin-bottom: 6px; }
  .layout-card .sub { font-size: 12px; color: var(--muted); margin-bottom: 10px; }
  .layout-card ul { padding-left: 16px; font-size: 12.5px; line-height: 1.55; margin-bottom: 10px; }
  .legend {
    position: absolute;
    left: 14px;
    bottom: 14px;
    display: flex;
    gap: 10px;
    flex-wrap: wrap;
    background: var(--topbar);
    border: 1px solid var(--card-border);
    padding: 7px 12px;
    border-radius: 10px;
    font-size: 11.5px;
    z-index: 15;
  }
  .legend span { display: inline-flex; align-items: center; gap: 5px; font-weight: 600; }
  .legend i { width: 9px; height: 9px; border-radius: 50%; display: inline-block; }
</style>
</head>
<body>
<header class="topbar">
  <div class="brand"><span class="brand-dot"></span>FoodSavr Design Map</div>
  <div class="seg" id="tab-seg" role="radiogroup" aria-label="View">
    <button type="button" role="radio" aria-checked="true" class="on" data-tab="map">PNG Flow Map</button>
    <button type="button" role="radio" aria-checked="false" data-tab="layout">Declared Layout &amp; Spec</button>
    <button type="button" role="radio" aria-checked="false" data-tab="boards">Flow Boards</button>
  </div>
  <div class="seg" id="size-seg" role="radiogroup" aria-label="Breakpoint">
    <button type="button" role="radio" aria-checked="true" class="on" data-size="compact">Compact 390</button>
    <button type="button" role="radio" aria-checked="false" data-size="medium">Medium 768</button>
    <button type="button" role="radio" aria-checked="false" data-size="expanded">Expanded 1280</button>
  </div>
  <div class="seg" id="theme-seg" role="radiogroup" aria-label="Theme">
    <button type="button" role="radio" aria-checked="true" class="on" data-theme="light">Light</button>
    <button type="button" role="radio" aria-checked="false" data-theme="dark">Dark</button>
  </div>
  <div class="seg" id="group-seg" role="radiogroup" aria-label="Group"></div>
  <input class="search" id="search" type="search" placeholder="Filter screens or content…">
  <div class="spacer"></div>
  <button class="btn" id="zoom-out">−</button>
  <button class="btn" id="zoom-fit">Fit</button>
  <button class="btn" id="zoom-in">+</button>
  <span class="meta-pill" id="stats-pill"></span>
</header>

<main class="main">
  <div class="viewport" id="viewport">
    <div class="world" id="world">
      <svg class="edges" id="edges"></svg>
      <div id="nodes"></div>
    </div>
    <div class="legend" id="legend"></div>
  </div>

  <aside class="inspector" id="inspector">
    <div class="insp-head">
      <span class="badge" id="insp-badge"></span>
      <div style="flex:1;min-width:0">
        <div id="insp-title" style="font-weight:700;font-size:15px"></div>
        <div id="insp-route" class="node-route"></div>
      </div>
      <button class="btn" id="insp-close">Close</button>
    </div>
    <div class="insp-body" id="insp-body"></div>
  </aside>

  <section class="panel-view" id="panel-layout">
    <div class="panel-inner" id="layout-inner"></div>
  </section>

  <section class="panel-view" id="panel-boards">
    <div class="panel-inner">
      <h2>Rendered Flow Boards</h2>
      <div class="boards-grid" id="boards-grid"></div>
    </div>
  </section>
</main>

<script id="map-data" type="application/json">${json}</script>
<script>
const DATA = JSON.parse(document.getElementById('map-data').textContent);
const groupColor = Object.fromEntries(DATA.groups.map((g) => [g.id, g.color]));
const pageById = Object.fromEntries(DATA.pages.map((p) => [p.id, p]));

const state = {
  tab: 'map',
  size: 'compact',
  theme: 'light',
  group: 'all',
  query: '',
  selected: null,
  activeStates: Object.fromEntries(DATA.pages.map((p) => [p.id, p.defaultState])),
  tx: 24,
  ty: 16,
  scale: 0.72,
};

const NODE_W = 310;
const NODE_H = 266;

function pickRender(page) {
  const stId = state.activeStates[page.id] || page.defaultState;
  const st = page.states.find((s) => s.id === stId) || page.states[0];
  if (!st) return { src: '', label: 'missing', st: null };
  const exact = \`\${state.size}-\${state.theme}\`;
  if (st.renders[exact]) return { src: st.renders[exact], label: exact, st };
  const sameSizeLight = \`\${state.size}-light\`;
  if (st.renders[sameSizeLight]) return { src: st.renders[sameSizeLight], label: sameSizeLight, st };
  const fallbacks = state.size === 'expanded'
    ? ['medium-light', 'compact-light']
    : state.size === 'medium'
      ? ['compact-light', 'expanded-light']
      : ['medium-light', 'expanded-light'];
  for (const f of fallbacks) {
    if (st.renders[f]) return { src: st.renders[f], label: f + ' (fallback)', st };
  }
  const firstKey = Object.keys(st.renders)[0];
  return { src: st.renders[firstKey] || '', label: firstKey || '', st };
}

function visiblePage(p) {
  if (state.group !== 'all' && p.group !== state.group) return false;
  if (state.query) {
    const q = state.query.toLowerCase();
    const hay = [p.title, p.designId, p.route, p.globalMode, p.adr0008Gate, ...(p.content || []), ...(p.widgets || [])].join(' ').toLowerCase();
    if (!hay.includes(q)) return false;
  }
  return true;
}

function applyTransform() {
  document.getElementById('world').style.transform = \`translate(\${state.tx}px, \${state.ty}px) scale(\${state.scale})\`;
}

function renderEdges() {
  const svg = document.getElementById('edges');
  const defs = \`<defs>
    <marker id="arr" viewBox="0 0 10 10" refX="8" refY="5" markerWidth="6" markerHeight="6" orient="auto-start-reverse">
      <path d="M 0 1 L 10 5 L 0 9 z" fill="var(--edge)" />
    </marker>
    <marker id="arr-hi" viewBox="0 0 10 10" refX="8" refY="5" markerWidth="6" markerHeight="6" orient="auto-start-reverse">
      <path d="M 0 1 L 10 5 L 0 9 z" fill="var(--edge-active)" />
    </marker>
  </defs>\`;

  const pieces = [defs];
  for (const e of DATA.edges) {
    const a = pageById[e.from];
    const b = pageById[e.to];
    if (!a || !b) continue;
    const visA = visiblePage(a);
    const visB = visiblePage(b);
    const isHi = state.selected && (e.from === state.selected || e.to === state.selected);
    const isDim = (!visA || !visB) || (state.selected && !isHi);

    const elA = document.querySelector(\`.node[data-id="\${e.from}"]\`);
    const elB = document.querySelector(\`.node[data-id="\${e.to}"]\`);
    const wA = elA ? elA.offsetWidth : NODE_W;
    const hA = elA ? elA.offsetHeight : NODE_H;
    const wB = elB ? elB.offsetWidth : NODE_W;
    const hB = elB ? elB.offsetHeight : NODE_H;

    const ax = a.pos.x + wA / 2;
    const ay = a.pos.y + hA / 2;
    const bx = b.pos.x + wB / 2;
    const by = b.pos.y + hB / 2;
    const dx = bx - ax;
    const dy = by - ay;

    let x1 = ax, y1 = ay, x2 = bx, y2 = by;
    if (Math.abs(dx) > Math.abs(dy)) {
      x1 = dx > 0 ? a.pos.x + wA : a.pos.x;
      x2 = dx > 0 ? b.pos.x : b.pos.x + wB;
    } else {
      y1 = dy > 0 ? a.pos.y + hA : a.pos.y;
      y2 = dy > 0 ? b.pos.y : b.pos.y + hB;
    }
    const cx1 = Math.abs(dx) > Math.abs(dy) ? x1 + (x2 - x1) * 0.45 : x1;
    const cy1 = Math.abs(dx) > Math.abs(dy) ? y1 : y1 + (y2 - y1) * 0.45;
    const cx2 = Math.abs(dx) > Math.abs(dy) ? x2 - (x2 - x1) * 0.45 : x2;
    const cy2 = Math.abs(dx) > Math.abs(dy) ? y2 : y2 - (y2 - y1) * 0.45;

    const cls = \`edge-path \${isHi ? 'hi' : ''} \${isDim ? 'dim' : ''}\`;
    const mEnd = isHi ? 'url(#arr-hi)' : 'url(#arr)';
    const mStart = e.bidirectional ? mEnd : '';
    pieces.push(\`<path class="\${cls}" d="M \${x1} \${y1} C \${cx1} \${cy1}, \${cx2} \${cy2}, \${x2} \${y2}" marker-end="\${mEnd}" \${mStart ? \`marker-start="\${mStart}"\` : ''} />\`);

    if (!isDim || isHi) {
      const mx = (x1 + x2) / 2;
      const my = (y1 + y2) / 2;
      const w = Math.max(54, e.label.length * 6.1 + 14);
      pieces.push(\`<rect class="edge-label-bg" x="\${mx - w / 2}" y="\${my - 10}" width="\${w}" height="20" />\`);
      pieces.push(\`<text class="edge-label" x="\${mx}" y="\${my + 3.5}" text-anchor="middle">\${e.label}</text>\`);
    }
  }
  svg.innerHTML = pieces.join('');
}

function renderNodes() {
  const host = document.getElementById('nodes');
  host.innerHTML = '';
  let totalPngs = 0;
  for (const p of DATA.pages) {
    for (const st of p.states) totalPngs += Object.keys(st.renders).length;
    const vis = visiblePage(p);
    const { src, label, st } = pickRender(p);
    const el = document.createElement('article');
    el.dataset.id = p.id;
    el.className = \`node \${state.selected === p.id ? 'selected' : ''} \${vis ? '' : 'dim'}\`;
    el.style.left = p.pos.x + 'px';
    el.style.top = p.pos.y + 'px';

    const pills = p.states
      .map((s) => \`<button class="state-pill \${st && s.id === st.id ? 'on' : ''}" data-page="\${p.id}" data-state="\${s.id}">\${s.label}</button>\`)
      .join('');

    el.innerHTML = \`
      <div class="node-head">
        <span class="badge" style="background:\${groupColor[p.group] || '#00687b'}">\${p.designId}</span>
        <div class="node-title" title="\${p.title}">\${p.title}</div>
        <span class="node-route">\${p.route}</span>
      </div>
      <div class="thumb-wrap" data-open="\${p.id}">
        \${p.status === 'future-registry' ? '<span class="future-tag">Future Global Registry</span>' : ''}
        <img src="\${src}" alt="\${p.title}" loading="lazy">
        <span class="variant-tag">\${label}</span>
      </div>
      <div class="node-foot">\${pills}</div>
    \`;
    host.appendChild(el);
  }
  document.getElementById('stats-pill').textContent = \`\${DATA.pages.length} screens · \${DATA.edges.length} links · \${totalPngs} PNGs\`;
}

function openInspector(id) {
  state.selected = id;
  const p = pageById[id];
  if (!p) return;
  const { src, label, st } = pickRender(p);
  document.getElementById('insp-badge').textContent = p.designId;
  document.getElementById('insp-badge').style.background = groupColor[p.group] || '#00687b';
  document.getElementById('insp-title').textContent = p.title;
  document.getElementById('insp-route').textContent = \`\${p.route}  ·  mode: \${p.globalMode}\`;

  const outgoing = DATA.edges.filter((e) => e.from === id);
  const incoming = DATA.edges.filter((e) => e.to === id || (e.bidirectional && e.from === id));

  const statePills = p.states
    .map((s) => \`<button class="state-pill \${st && s.id === st.id ? 'on' : ''}" data-page="\${p.id}" data-state="\${s.id}">\${s.label}</button>\`)
    .join('');

  document.getElementById('insp-body').innerHTML = \`
    <div style="display:flex;flex-wrap:wrap;gap:6px">\${statePills}</div>
    <a href="\${src}" target="_blank" title="Open full PNG in new tab">
      <img class="insp-img" src="\${src}" alt="\${p.title}">
    </a>
    <div style="font-size:11.5px;color:var(--muted)">Rendered PNG: <code>\${src}</code> (\${label})</div>
    <div class="insp-sec">
      <h3>ADR 0008 Gate &amp; Global Mode</h3>
      <p><strong>Global mode:</strong> <code>\${p.globalMode}</code><br><strong>Gate:</strong> \${p.adr0008Gate}</p>
    </div>
    <div class="insp-sec">
      <h3>Declared Layout</h3>
      <p>\${p.layout.column}</p>
      <ul>\${p.layout.regions.map((r) => \`<li>\${r}</li>\`).join('')}</ul>
    </div>
    <div class="insp-sec">
      <h3>Declared Content</h3>
      <ul>\${p.content.map((c) => \`<li>\${c}</li>\`).join('')}</ul>
    </div>
    <div class="insp-sec">
      <h3>Flutter WIDGETS Mapping</h3>
      <ul>\${p.widgets.map((w) => \`<li><code>\${w}</code></li>\`).join('')}</ul>
    </div>
    \${outgoing.length ? \`<div class="insp-sec"><h3>Outgoing Transitions</h3><div class="insp-links">\${outgoing.map((e) => \`<button class="jump-btn" data-jump="\${e.to}">→ \${pageById[e.to]?.title || e.to} (\${e.label})</button>\`).join('')}</div></div>\` : ''}
    \${incoming.length ? \`<div class="insp-sec"><h3>Incoming Transitions</h3><div class="insp-links">\${incoming.map((e) => \`<button class="jump-btn" data-jump="\${e.from}">← \${pageById[e.from]?.title || e.from} (\${e.label})</button>\`).join('')}</div></div>\` : ''}
  \`;
  document.getElementById('inspector').classList.add('open');
  renderNodes();
  renderEdges();
}

function closeInspector() {
  state.selected = null;
  document.getElementById('inspector').classList.remove('open');
  renderNodes();
  renderEdges();
}

function fitToScreen() {
  const vp = document.getElementById('viewport');
  const pad = 28;
  const maxX = Math.max(...DATA.pages.map((p) => p.pos.x + NODE_W)) + 40;
  const maxY = Math.max(...DATA.pages.map((p) => p.pos.y + NODE_H)) + 40;
  const sx = (vp.clientWidth - pad * 2) / maxX;
  const sy = (vp.clientHeight - pad * 2) / maxY;
  state.scale = Math.max(0.32, Math.min(1.0, Math.min(sx, sy)));
  state.tx = Math.max(16, (vp.clientWidth - maxX * state.scale) / 2);
  state.ty = 16;
  applyTransform();
}

function renderStaticPanels() {
  const layoutInner = document.getElementById('layout-inner');
  layoutInner.innerHTML = \`
    <div>
      <h2 style="margin-bottom:6px">Declared Mode &amp; Registry Architecture</h2>
      <p style="color:var(--muted);font-size:13.5px;line-height:1.5">\${DATA.spec.mode.definition} Tracked in global state <code>\${DATA.spec.mode.globalState}</code>.</p>
    </div>
    <div class="layout-grid">
      \${DATA.spec.mode.evolution.map((e) => \`<div class="layout-card"><h3>Mode \${e.phase}</h3><p style="font-size:13px;line-height:1.5">\${e.scope}</p></div>\`).join('')}
    </div>
    <h2>Declared Breakpoint Layout</h2>
    <div class="layout-grid">
      \${DATA.layout.breakpoints.map((b) => \`
        <div class="layout-card">
          <h3>\${b.id.toUpperCase()} (\${b.range})</h3>
          <div class="sub">Reference width: \${b.referenceWidth}px · Padding X: \${b.paddingX}px · Max column: \${b.maxContentWidth ? b.maxContentWidth + 'px' : 'full width'}</div>
          <strong>Chrome regions</strong>
          <ul>\${b.chrome.map((c) => \`<li>\${c}</li>\`).join('')}</ul>
          <strong>Forbidden</strong>
          <ul>\${b.forbidden.map((f) => \`<li>\${f}</li>\`).join('')}</ul>
        </div>
      \`).join('')}
    </div>
    <div class="layout-card">
      <h3>Global Layout &amp; Content Invariants</h3>
      <ul>\${DATA.layout.invariants.map((i) => \`<li>\${i}</li>\`).join('')}</ul>
      <p style="font-size:12.5px;color:var(--muted)"><strong>Global Registry:</strong> Current: <code>\${DATA.spec.globalRegistry.current.join(', ')}</code> · Future: <code>\${DATA.spec.globalRegistry.future.join(', ')}</code></p>
    </div>
  \`;

  document.getElementById('boards-grid').innerHTML = DATA.boards
    .map((b) => \`
      <article class="board-card">
        <a href="\${b.png}" target="_blank"><img src="\${b.png}" alt="\${b.title}"></a>
        <div class="bc-body">
          <h4>\${b.title} (\${b.stepCount} steps)</h4>
          <p>\${b.description}</p>
        </div>
      </article>
    \`)
    .join('');
}

function setTab(tab) {
  state.tab = tab;
  document.querySelectorAll('#tab-seg button').forEach((b) => {
    const on = b.dataset.tab === tab;
    b.classList.toggle('on', on);
    b.setAttribute('aria-checked', String(on));
  });
  document.getElementById('panel-layout').classList.toggle('on', tab === 'layout');
  document.getElementById('panel-boards').classList.toggle('on', tab === 'boards');
}

function showMissingAssetHint() {
  if (document.getElementById('asset-hint')) return;
  const bar = document.createElement('div');
  bar.id = 'asset-hint';
  bar.style.cssText = 'background:#fef3c7;color:#78350f;border-bottom:1px solid #f59e0b;padding:8px 16px;font:600 12px/1.4 inherit;z-index:25';
  bar.textContent = 'Relative PNG files (renders/…) could not load from this embedded viewer. Open design/map.html directly in a browser (file://) or serve design/ with: python3 -m http.server -d design';
  document.body.insertBefore(bar, document.querySelector('.main'));
}

// Init group filter & legend
const gSeg = document.getElementById('group-seg');
gSeg.innerHTML = \`<button type="button" role="radio" aria-checked="true" class="on" data-group="all">All</button>\` + DATA.groups.map((g) => \`<button type="button" role="radio" aria-checked="false" data-group="\${g.id}">\${g.label.split(' ')[0]}</button>\`).join('');
document.getElementById('legend').innerHTML = DATA.groups.map((g) => \`<span><i style="background:\${g.color}"></i>\${g.label}</span>\`).join('');

// Detect broken relative image loads (e.g. single-file sandboxed preview)
document.addEventListener('error', (ev) => {
  if (ev.target && ev.target.tagName === 'IMG') showMissingAssetHint();
}, true);

// Toolbar events
document.getElementById('tab-seg').addEventListener('click', (ev) => {
  const btn = ev.target.closest('button'); if (!btn) return;
  setTab(btn.dataset.tab);
});
document.getElementById('size-seg').addEventListener('click', (ev) => {
  const btn = ev.target.closest('button'); if (!btn) return;
  state.size = btn.dataset.size;
  document.querySelectorAll('#size-seg button').forEach((b) => {
    const on = b === btn;
    b.classList.toggle('on', on);
    b.setAttribute('aria-checked', String(on));
  });
  if (state.tab !== 'map') setTab('map');
  renderNodes();
  renderEdges();
  if (state.selected) openInspector(state.selected);
});
document.getElementById('theme-seg').addEventListener('click', (ev) => {
  const btn = ev.target.closest('button'); if (!btn) return;
  state.theme = btn.dataset.theme;
  document.documentElement.dataset.theme = state.theme;
  document.querySelectorAll('#theme-seg button').forEach((b) => {
    const on = b === btn;
    b.classList.toggle('on', on);
    b.setAttribute('aria-checked', String(on));
  });
  renderNodes();
  renderEdges();
  if (state.selected) openInspector(state.selected);
});
gSeg.addEventListener('click', (ev) => {
  const btn = ev.target.closest('button'); if (!btn) return;
  state.group = btn.dataset.group;
  gSeg.querySelectorAll('button').forEach((b) => {
    const on = b === btn;
    b.classList.toggle('on', on);
    b.setAttribute('aria-checked', String(on));
  });
  if (state.tab !== 'map') setTab('map');
  renderNodes(); renderEdges();
});
document.getElementById('search').addEventListener('input', (ev) => {
  state.query = ev.target.value.trim();
  if (state.query && state.tab !== 'map') setTab('map');
  renderNodes(); renderEdges();
});
document.getElementById('insp-close').addEventListener('click', closeInspector);

// Delegated node & inspector clicks
document.body.addEventListener('click', (ev) => {
  const pill = ev.target.closest('.state-pill');
  if (pill) {
    ev.stopPropagation();
    state.activeStates[pill.dataset.page] = pill.dataset.state;
    renderNodes();
    if (state.selected === pill.dataset.page) openInspector(state.selected);
    return;
  }
  const open = ev.target.closest('[data-open]');
  if (open) { openInspector(open.dataset.open); return; }
  const jump = ev.target.closest('[data-jump]');
  if (jump) { openInspector(jump.dataset.jump); return; }
});

// Pan & zoom
const vp = document.getElementById('viewport');
let drag = null;
vp.addEventListener('mousedown', (ev) => {
  if (ev.target.closest('.node') || ev.target.closest('.legend')) return;
  drag = { x: ev.clientX - state.tx, y: ev.clientY - state.ty };
  vp.classList.add('dragging');
});
window.addEventListener('mousemove', (ev) => {
  if (!drag) return;
  state.tx = ev.clientX - drag.x;
  state.ty = ev.clientY - drag.y;
  applyTransform();
});
window.addEventListener('mouseup', () => { drag = null; vp.classList.remove('dragging'); });
vp.addEventListener('wheel', (ev) => {
  ev.preventDefault();
  const f = ev.deltaY < 0 ? 1.1 : 0.9;
  state.scale = Math.max(0.28, Math.min(1.6, state.scale * f));
  applyTransform();
}, { passive: false });
document.getElementById('zoom-in').addEventListener('click', () => { state.scale = Math.min(1.6, state.scale * 1.15); applyTransform(); });
document.getElementById('zoom-out').addEventListener('click', () => { state.scale = Math.max(0.28, state.scale * 0.87); applyTransform(); });
document.getElementById('zoom-fit').addEventListener('click', fitToScreen);

renderStaticPanels();
renderNodes();
renderEdges();
fitToScreen();
</script>
</body>
</html>
`;

  fs.writeFileSync(path.join(designRoot, 'map.html'), html);
}
