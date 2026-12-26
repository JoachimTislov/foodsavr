// Generates design/map.html from design/map.json and the live built screens/flows.
// Output works offline directly from file:// with zero external dependencies,
// connecting every rendered PNG in design/renders/ (target mockups + optional
// live Flutter Widgetbook goldens in design/renders/live/) with interactive SVG
// edges, cursor-anchored pan/zoom, Ctrl+drag node box movement, breakpoint/theme
// switches, per-node state selectors, a resizable inspector drawer, and a
// zoomable/resizable image lightbox dialog.

import fs from 'node:fs';
import path from 'node:path';

const LIVE_VARIANT_FILES = [
  ['compact-light', 'screen.png'],
  ['compact-dark', 'screen_dark.png'],
  ['medium-light', 'screen_medium.png'],
  ['medium-dark', 'screen_medium_dark.png'],
  ['expanded-light', 'screen_expanded.png'],
  ['expanded-dark', 'screen_expanded_dark.png'],
];

function discoverLiveRenders(designRoot, pageId, stateId) {
  const dir = path.join(designRoot, 'renders', 'live', pageId, stateId);
  if (!fs.existsSync(dir)) return {};
  const found = {};
  for (const [variant, file] of LIVE_VARIANT_FILES) {
    if (fs.existsSync(path.join(dir, file))) {
      found[variant] = `renders/live/${pageId}/${stateId}/${file}`;
    }
  }
  return found;
}

export function buildHtmlMap({ designRoot, mapSpec, screenPages, flows }) {
  // Attach actual rendered PNG variants from screenPages (target) and
  // renders/live/<pageId>/<stateId>/ (live Flutter Widgetbook goldens).
  const enrichedPages = mapSpec.pages.map((p) => {
    const states = [];
    let hasLive = false;
    for (const [key, sp] of screenPages.entries()) {
      if (sp.screen.key !== p.screenKey) continue;
      if (p.onlyStates && !p.onlyStates.includes(sp.stateId)) continue;
      const renders = {};
      for (const [variant, v] of Object.entries(sp.variants)) {
        // v.png is `../../../../renders/pages/...` — relative to design/map.html it is `renders/pages/...`
        renders[variant] = v.png.replace(/^(?:\.\.\/)+/, '');
      }
      const liveRenders = discoverLiveRenders(designRoot, p.id, sp.stateId);
      if (Object.keys(liveRenders).length > 0) hasLive = true;
      states.push({
        id: sp.stateId,
        label: sp.state.label ?? sp.stateId,
        renders,
        liveRenders,
      });
    }
    return { ...p, hasLive, states };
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
    --backdrop: rgba(15, 23, 42, 0.56);
    --insp-width: 540px;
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
    --backdrop: rgba(2, 6, 12, 0.72);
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
  body.resizing { cursor: col-resize !important; user-select: none !important; }
  body.resizing * { cursor: col-resize !important; user-select: none !important; }
  body.resizing-diag { cursor: nwse-resize !important; user-select: none !important; }
  body.resizing-diag * { cursor: nwse-resize !important; user-select: none !important; }
  body.moving-node { cursor: grabbing !important; user-select: none !important; }
  body.moving-node * { cursor: grabbing !important; user-select: none !important; }

  .topbar {
    display: flex;
    align-items: center;
    gap: 8px;
    flex-wrap: wrap;
    padding: 8px 14px;
    background: var(--topbar);
    border-bottom: 1px solid var(--card-border);
    backdrop-filter: blur(8px);
    z-index: 20;
  }
  .brand {
    display: flex;
    align-items: center;
    gap: 7px;
    font-weight: 700;
    font-size: 13.5px;
    margin-right: 4px;
  }
  .brand-dot {
    width: 9px; height: 9px; border-radius: 50%; background: var(--accent);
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
    font: 600 11.5px/1 inherit;
    padding: 6px 10px;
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
  .btn.on {
    background: var(--accent-soft);
    border-color: var(--accent);
    color: var(--accent);
  }
  .btn:hover, .seg button:hover:not(.on) { filter: brightness(0.95); }
  .search {
    background: var(--chip-bg);
    border: 1px solid var(--card-border);
    color: var(--text);
    border-radius: 999px;
    padding: 5px 11px;
    font: 12px/1.2 inherit;
    width: 160px;
  }
  .spacer { flex: 1; }
  .zoom-group {
    display: inline-flex;
    align-items: center;
    gap: 4px;
  }
  .zoom-pct {
    min-width: 48px;
    text-align: center;
    font-variant-numeric: tabular-nums;
  }
  .meta-pill {
    font-size: 11px; font-weight: 600; color: var(--muted);
    background: var(--chip-bg); padding: 5px 9px; border-radius: 999px;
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
    width: 2400px;
    height: 2400px;
  }
  svg.edges {
    position: absolute;
    top: 0; left: 0;
    width: 2400px;
    height: 2400px;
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
    transition: border-color .15s, opacity .15s;
    user-select: none;
  }
  .node:hover { border-color: var(--accent); }
  .node.selected { border-color: var(--accent); box-shadow: 0 0 0 3px var(--accent-soft), var(--shadow); }
  .node.dim { opacity: 0.25; }
  .node.bare {
    width: auto;
    max-width: 320px;
    background: transparent;
    border: 0;
    border-radius: 0;
    box-shadow: none;
    overflow: visible;
    display: flex;
    flex-direction: column;
    align-items: center;
    gap: 6px;
  }
  .node.bare:hover .bare-img {
    box-shadow: 0 0 0 2px var(--accent), 0 12px 28px rgba(0, 104, 123, 0.22);
  }
  .node.bare.selected .bare-img {
    box-shadow: 0 0 0 3px var(--accent), 0 14px 32px rgba(0, 104, 123, 0.28);
  }
  .node.bare.dragging-box {
    box-shadow: none;
  }
  .node.bare.dragging-box .bare-img {
    box-shadow: 0 0 0 3px var(--accent), 0 18px 42px rgba(0, 104, 123, 0.3);
  }
  .bare-label {
    display: inline-flex;
    align-items: center;
    gap: 6px;
    max-width: 310px;
    font: 700 12px/1.2 inherit;
    color: var(--text);
    cursor: pointer;
    text-shadow: 0 1px 2px var(--canvas);
  }
  .bare-label-title {
    overflow: hidden;
    text-overflow: ellipsis;
    white-space: nowrap;
  }
  .bare-wrap {
    position: relative;
    cursor: pointer;
    display: inline-flex;
    align-items: center;
    justify-content: center;
  }
  .bare-img {
    display: block;
    width: auto;
    height: auto;
    max-width: 310px;
    max-height: 310px;
    border-radius: 10px;
    box-shadow: 0 8px 24px rgba(15, 23, 42, 0.14);
    pointer-events: none;
    transition: box-shadow .15s;
  }
  .bare-compare {
    display: flex;
    gap: 8px;
    align-items: flex-start;
  }
  .bare-compare .bare-img {
    max-width: 150px;
    max-height: 310px;
  }
  body.ctrl-move .node { cursor: move; }
  body.ctrl-move .node:not(.bare):hover { border-style: dashed; border-color: var(--accent); box-shadow: 0 0 0 3px var(--accent-soft), var(--shadow); }
  body.ctrl-move .node.bare:hover .bare-img { outline: 2px dashed var(--accent); outline-offset: 3px; }
  body.ctrl-move .node * { cursor: move; }
  body.ctrl-move .node textarea,
  body.ctrl-move .node .node-feedback { cursor: text; }
  .node.dragging-box {
    z-index: 25;
    border-color: var(--accent);
    box-shadow: 0 18px 42px rgba(0, 104, 123, 0.26), 0 0 0 3px var(--accent-soft);
  }
  .node-pos-tip {
    position: absolute;
    left: 8px;
    bottom: 8px;
    font: 600 10px/1 ui-monospace, SFMono-Regular, Menlo, monospace;
    background: rgba(0, 104, 123, 0.92);
    color: #fff;
    padding: 4px 7px;
    border-radius: 6px;
    display: none;
    pointer-events: none;
  }
  .node.dragging-box .node-pos-tip { display: block; }
  .node-head {
    display: flex;
    align-items: center;
    gap: 8px;
    padding: 9px 11px;
    border-bottom: 1px solid var(--card-border);
    cursor: pointer;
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
    pointer-events: none;
  }
  .thumb-wrap.wide img {
    object-fit: contain;
    object-position: center center;
    background: var(--canvas);
  }
  .thumb-compare {
    display: grid;
    grid-template-columns: 1fr 1fr;
    width: 100%;
    height: 100%;
    gap: 2px;
    background: var(--card-border);
  }
  .thumb-compare > div {
    position: relative;
    background: var(--canvas);
    overflow: hidden;
    display: flex;
    align-items: center;
    justify-content: center;
  }
  .live-empty {
    padding: 14px;
    text-align: center;
    font-size: 11px;
    line-height: 1.45;
    color: var(--muted);
    display: flex;
    flex-direction: column;
    align-items: center;
    justify-content: center;
    gap: 5px;
    height: 100%;
    width: 100%;
  }
  .live-empty code {
    font-size: 10px;
    background: var(--chip-bg);
    padding: 2px 6px;
    border-radius: 5px;
    border: 1px solid var(--card-border);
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
  .future-pill {
    font: 700 10px/1 inherit;
    background: rgba(46, 125, 50, 0.9);
    color: #fff;
    padding: 3px 7px;
    border-radius: 6px;
    flex: none;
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
  .live-tag {
    position: absolute;
    left: 8px;
    top: 8px;
    font: 700 10px/1 inherit;
    background: rgba(0, 104, 123, 0.92);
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
  .node-feedback {
    padding: 7px 10px 9px;
    border-top: 1px solid var(--card-border);
    background: var(--bg);
    user-select: text;
    -webkit-user-select: text;
  }
  .card-feedback {
    width: 100%;
    display: block;
    resize: vertical;
    min-height: 44px;
    max-height: 180px;
    padding: 6px 8px;
    border-radius: 8px;
    border: 1px solid var(--card-border);
    background: var(--card);
    color: var(--text);
    font: 11.5px/1.4 inherit;
    user-select: text;
    -webkit-user-select: text;
    transition: border-color .15s, background .15s;
  }
  .card-feedback::placeholder {
    color: var(--muted);
    opacity: 0.75;
  }
  .card-feedback:focus {
    outline: none;
    border-color: var(--accent);
    box-shadow: 0 0 0 2px var(--accent-soft);
  }
  .card-feedback.has-note {
    border-color: var(--accent);
    background: var(--accent-soft);
  }
  [data-theme="dark"] .card-feedback.has-note {
    background: rgba(16, 55, 66, 0.55);
  }
  .bare-feedback {
    width: 100%;
    max-width: 310px;
    min-height: 36px;
  }
  .insp-feedback {
    min-height: 88px;
    max-height: 320px;
    font-size: 12.5px;
  }
  .gallery-feedback {
    max-width: 560px;
    min-height: 44px;
  }

  /* Resizable Inspector drawer */
  .inspector {
    position: absolute;
    top: 0; right: 0; bottom: 0;
    width: clamp(340px, var(--insp-width), 94vw);
    background: var(--card);
    border-left: 1px solid var(--card-border);
    box-shadow: -8px 0 32px rgba(15, 23, 42, 0.18);
    z-index: 30;
    display: none;
    flex-direction: column;
  }
  .inspector.open { display: flex; }
  .insp-resizer {
    position: absolute;
    top: 0;
    left: -7px;
    bottom: 0;
    width: 14px;
    cursor: col-resize;
    z-index: 35;
    display: flex;
    align-items: center;
    justify-content: center;
    touch-action: none;
  }
  .insp-resizer::before {
    content: '';
    position: absolute;
    top: 0; bottom: 0; left: 6px;
    width: 2px;
    background: transparent;
    transition: background .15s;
  }
  .insp-resizer::after {
    content: '';
    width: 4px;
    height: 44px;
    border-radius: 999px;
    background: var(--card-border);
    border: 1px solid var(--card);
    box-shadow: 0 1px 4px rgba(15, 23, 42, 0.18);
    transition: background .15s, height .15s, width .15s;
  }
  .insp-resizer:hover::before,
  .insp-resizer.active::before {
    background: var(--accent);
  }
  .insp-resizer:hover::after,
  .insp-resizer.active::after {
    background: var(--accent);
    height: 64px;
    width: 5px;
  }
  .insp-width-tip {
    position: absolute;
    left: -68px;
    top: 50%;
    transform: translateY(-50%);
    background: rgba(15, 23, 42, 0.88);
    color: #fff;
    font: 600 11px/1 ui-monospace, SFMono-Regular, Menlo, monospace;
    padding: 5px 8px;
    border-radius: 6px;
    pointer-events: none;
    opacity: 0;
    transition: opacity .12s;
    white-space: nowrap;
  }
  .insp-resizer.active .insp-width-tip { opacity: 1; }
  .insp-head {
    display: flex;
    align-items: center;
    gap: 8px;
    padding: 12px 14px;
    border-bottom: 1px solid var(--card-border);
    flex-wrap: wrap;
  }
  .insp-controls {
    display: inline-flex;
    align-items: center;
    gap: 5px;
    flex: none;
  }
  .insp-body {
    flex: 1;
    overflow-y: auto;
    padding: 16px;
    display: flex;
    flex-direction: column;
    gap: 14px;
  }
  .inspector.wide .insp-body {
    display: grid;
    grid-template-columns: minmax(340px, 1.35fr) minmax(260px, 1fr);
    gap: 18px;
    overflow: hidden;
    padding: 0;
  }
  .insp-preview-col {
    display: flex;
    flex-direction: column;
    gap: 10px;
  }
  .insp-meta-col {
    display: flex;
    flex-direction: column;
    gap: 14px;
  }
  .inspector.wide .insp-preview-col {
    overflow: auto;
    padding: 16px;
    background: var(--canvas);
    border-right: 1px solid var(--card-border);
  }
  .inspector.wide .insp-meta-col {
    overflow-y: auto;
    padding: 16px;
  }
  .insp-preview-bar {
    display: flex;
    align-items: center;
    gap: 6px;
    flex-wrap: wrap;
  }
  .insp-compare-grid {
    display: grid;
    grid-template-columns: 1fr 1fr;
    gap: 10px;
  }
  .insp-img-frame {
    border-radius: 10px;
    border: 1px solid var(--card-border);
    background: var(--canvas);
    overflow: auto;
    position: relative;
  }
  .insp-img-cap {
    font: 700 10.5px/1 inherit;
    text-transform: uppercase;
    letter-spacing: 0.05em;
    color: var(--muted);
    padding: 7px 10px;
    border-bottom: 1px solid var(--card-border);
    background: var(--card);
  }
  .insp-img {
    width: 100%;
    height: auto;
    display: block;
    cursor: zoom-in;
  }
  .insp-img.actual {
    width: auto;
    max-width: none;
    cursor: zoom-out;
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

  /* Floating layout-edit bar when nodes are moved via Ctrl+drag */
  .layout-bar {
    position: absolute;
    right: 14px;
    bottom: 14px;
    display: none;
    align-items: center;
    gap: 8px;
    background: var(--topbar);
    border: 1px solid var(--accent);
    box-shadow: var(--shadow);
    padding: 7px 11px;
    border-radius: 10px;
    font-size: 11.5px;
    z-index: 25;
  }
  .layout-bar.on { display: flex; }

  /* Resizable & Zoomable Lightbox Dialog */
  .modal-backdrop {
    position: fixed;
    inset: 0;
    background: var(--backdrop);
    backdrop-filter: blur(4px);
    z-index: 60;
    display: none;
    align-items: center;
    justify-content: center;
    padding: 12px;
  }
  .modal-backdrop.open { display: flex; }
  .modal-dialog {
    position: relative;
    width: 90vw;
    height: 90vh;
    min-width: 360px;
    min-height: 280px;
    max-width: 98vw;
    max-height: 96vh;
    background: var(--card);
    border: 1px solid var(--card-border);
    border-radius: 14px;
    box-shadow: 0 24px 64px rgba(0, 0, 0, 0.38);
    display: flex;
    flex-direction: column;
    overflow: hidden;
  }
  .modal-head {
    display: flex;
    align-items: center;
    gap: 8px;
    padding: 10px 14px;
    border-bottom: 1px solid var(--card-border);
    background: var(--topbar);
    flex-wrap: wrap;
  }
  .modal-title {
    font: 700 13.5px/1.2 inherit;
    flex: 1;
    min-width: 140px;
    overflow: hidden;
    text-overflow: ellipsis;
    white-space: nowrap;
  }
  .modal-stage {
    position: relative;
    flex: 1;
    overflow: hidden;
    background-color: var(--canvas);
    background-image: radial-gradient(var(--dot) 1px, transparent 1px);
    background-size: 20px 20px;
    cursor: grab;
  }
  .modal-stage.dragging { cursor: grabbing; }
  .modal-stage img {
    position: absolute;
    top: 0; left: 0;
    transform-origin: 0 0;
    display: block;
    border-radius: 8px;
    box-shadow: var(--shadow);
    user-select: none;
    pointer-events: none;
  }
  .modal-resizer {
    position: absolute;
    right: 0;
    bottom: 0;
    width: 22px;
    height: 22px;
    cursor: nwse-resize;
    z-index: 65;
    touch-action: none;
    background:
      linear-gradient(135deg, transparent 48%, var(--muted) 48%, var(--muted) 55%, transparent 55%),
      linear-gradient(135deg, transparent 68%, var(--muted) 68%, var(--muted) 75%, transparent 75%);
    opacity: 0.65;
    border-bottom-right-radius: 14px;
  }
  .modal-resizer:hover { opacity: 1; }

  /* Boards & Layout views */
  .panel-view {
    position: absolute;
    inset: 0;
    overflow-y: auto;
    padding: 24px;
    background: var(--bg);
    display: none;
    z-index: 18;
  }
  .panel-view.on { display: block; }
  .panel-inner { max-width: 1240px; margin: 0 auto; display: flex; flex-direction: column; gap: 20px; }

  /* Cardless All Images gallery view */
  #panel-gallery {
    background: var(--canvas);
    padding: 20px 28px 64px;
  }
  .gallery-inner {
    max-width: 1840px;
    margin: 0 auto;
    display: flex;
    flex-direction: column;
    gap: 34px;
  }
  .gallery-bar {
    display: flex;
    align-items: center;
    justify-content: space-between;
    flex-wrap: wrap;
    gap: 10px;
    padding-bottom: 12px;
    border-bottom: 1px solid var(--card-border);
  }
  .gallery-section {
    display: flex;
    flex-direction: column;
    gap: 14px;
  }
  .gallery-head {
    display: flex;
    align-items: center;
    gap: 9px;
    flex-wrap: wrap;
    cursor: pointer;
  }
  .gallery-head:hover .gallery-title { color: var(--accent); }
  .gallery-title {
    font: 700 15px/1.2 inherit;
  }
  .gallery-row {
    display: flex;
    flex-wrap: wrap;
    align-items: flex-start;
    gap: 24px 20px;
  }
  .gallery-item {
    display: flex;
    flex-direction: column;
    gap: 6px;
    width: var(--gal-item-w, 260px);
    max-width: 100%;
  }
  .gallery-item.actual {
    width: auto;
    max-width: none;
  }
  .gallery-item.compare {
    width: calc(var(--gal-item-w, 260px) * 2 + 12px);
  }
  .gallery-cap {
    display: flex;
    align-items: baseline;
    justify-content: space-between;
    gap: 8px;
    font: 600 11.5px/1.2 inherit;
    color: var(--text);
  }
  .gallery-cap span:last-child {
    font: 500 10.5px/1 ui-monospace, SFMono-Regular, Menlo, monospace;
    color: var(--muted);
    white-space: nowrap;
    flex: none;
  }
  .gallery-img {
    width: 100%;
    height: auto;
    display: block;
    border-radius: 10px;
    box-shadow: 0 6px 20px rgba(15, 23, 42, 0.12);
    cursor: zoom-in;
    transition: transform .12s, box-shadow .12s;
  }
  .gallery-item.actual .gallery-img {
    width: auto;
    max-width: none;
  }
  .gallery-img:hover {
    transform: translateY(-2px);
    box-shadow: 0 10px 28px rgba(0, 104, 123, 0.2);
  }
  .gallery-compare {
    display: grid;
    grid-template-columns: 1fr 1fr;
    gap: 12px;
    align-items: start;
  }
  .gallery-missing {
    min-height: 180px;
    border: 1.5px dashed var(--card-border);
    border-radius: 10px;
    display: flex;
    flex-direction: column;
    align-items: center;
    justify-content: center;
    gap: 6px;
    padding: 16px;
    text-align: center;
    font-size: 11.5px;
    color: var(--muted);
  }
  .boards-grid { display: grid; grid-template-columns: repeat(auto-fill, minmax(460px, 1fr)); gap: 18px; }
  .board-card {
    background: var(--card);
    border: 1px solid var(--card-border);
    border-radius: 14px;
    overflow: hidden;
    box-shadow: var(--shadow);
  }
  .board-card img { width: 100%; display: block; background: var(--canvas); border-bottom: 1px solid var(--card-border); cursor: zoom-in; }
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
    align-items: center;
    background: var(--topbar);
    border: 1px solid var(--card-border);
    padding: 7px 12px;
    border-radius: 10px;
    font-size: 11.5px;
    z-index: 15;
  }
  .legend span { display: inline-flex; align-items: center; gap: 5px; font-weight: 600; }
  .legend i { width: 9px; height: 9px; border-radius: 50%; display: inline-block; }
  .legend-hint { color: var(--muted); font-weight: 500; border-left: 1px solid var(--card-border); padding-left: 10px; }
</style>
</head>
<body>
<header class="topbar">
  <div class="brand"><span class="brand-dot"></span>FoodSavr Design Map</div>
  <div class="seg" id="tab-seg" role="radiogroup" aria-label="View">
    <button type="button" role="radio" aria-checked="true" class="on" data-tab="map">PNG Flow Map</button>
    <button type="button" role="radio" aria-checked="false" data-tab="gallery">All Images</button>
    <button type="button" role="radio" aria-checked="false" data-tab="layout">Declared Layout &amp; Spec</button>
    <button type="button" role="radio" aria-checked="false" data-tab="boards">Flow Boards</button>
  </div>
  <div class="seg" id="node-style-seg" role="radiogroup" aria-label="Map node style">
    <button type="button" role="radio" aria-checked="true" class="on" data-node-style="card" title="Show map nodes as cards with state pills">Cards</button>
    <button type="button" role="radio" aria-checked="false" data-node-style="image" title="Show uncropped PNG images directly on the map outside of cards">Images</button>
  </div>
  <div class="seg" id="source-seg" role="radiogroup" aria-label="Render source">
    <button type="button" role="radio" aria-checked="true" class="on" data-source="target" title="Target PAGES mockups (design/renders/pages/)">Target</button>
    <button type="button" role="radio" aria-checked="false" data-source="live" title="Live Flutter Widgetbook goldens (design/renders/live/)">Live</button>
    <button type="button" role="radio" aria-checked="false" data-source="compare" title="Side-by-side Target vs Live Flutter">Compare</button>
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
  <div class="zoom-group">
    <button class="btn" id="copy-feedback" title="Copy card feedback JSON from localStorage (foodsavr.map.feedback)">Feedback (0)</button>
    <button class="btn" id="clear-feedback" title="Clear all saved card feedback from localStorage" style="display:none">Clear</button>
  </div>
  <div class="zoom-group">
    <button class="btn" id="zoom-out" title="Zoom out (−)">−</button>
    <button class="btn zoom-pct" id="zoom-pct" title="Reset to 100%">100%</button>
    <button class="btn" id="zoom-in" title="Zoom in (+)">+</button>
    <button class="btn" id="zoom-fit" title="Fit map to visible area (0)">Fit</button>
  </div>
  <span class="meta-pill" id="stats-pill"></span>
</header>

<main class="main">
  <div class="viewport" id="viewport">
    <div class="world" id="world">
      <svg class="edges" id="edges"></svg>
      <div id="nodes"></div>
    </div>
    <div class="legend" id="legend"></div>
    <div class="layout-bar" id="layout-bar">
      <span style="font-weight:600;color:var(--accent)">Layout edited</span>
      <button class="btn" id="copy-positions" title="Copy updated positions JSON for design/map.json">Copy positions</button>
      <button class="btn" id="reset-positions" title="Restore positions from design/map.json">Reset</button>
    </div>
  </div>

  <aside class="inspector" id="inspector" aria-label="Screen inspector">
    <div class="insp-resizer" id="insp-resizer" role="separator" aria-orientation="vertical" aria-label="Resize inspector panel (drag or double-click)" title="Drag to resize · Double-click to toggle wide">
      <span class="insp-width-tip" id="insp-width-tip">540px</span>
    </div>
    <div class="insp-head">
      <span class="badge" id="insp-badge"></span>
      <div style="flex:1;min-width:140px">
        <div id="insp-title" style="font-weight:700;font-size:15px"></div>
        <div id="insp-route" class="node-route"></div>
      </div>
      <div class="insp-controls">
        <button class="btn" id="insp-size-s" title="Compact drawer (460px)">S</button>
        <button class="btn" id="insp-size-m" title="Split drawer (820px)">Split</button>
        <button class="btn" id="insp-size-l" title="Wide drawer (88% viewport)">Wide</button>
        <button class="btn" id="insp-close" title="Close (Esc)">Close</button>
      </div>
    </div>
    <div class="insp-body" id="insp-body"></div>
  </aside>

  <section class="panel-view" id="panel-gallery">
    <div class="gallery-inner" id="gallery-inner"></div>
  </section>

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

<div class="modal-backdrop" id="modal-backdrop" role="dialog" aria-modal="true" aria-label="Resizable image preview">
  <div class="modal-dialog" id="modal-dialog">
    <div class="modal-head">
      <div class="modal-title" id="modal-title"></div>
      <div class="zoom-group">
        <button class="btn" id="modal-zoom-out">−</button>
        <button class="btn zoom-pct" id="modal-zoom-pct">100%</button>
        <button class="btn" id="modal-zoom-in">+</button>
        <button class="btn" id="modal-zoom-fit">Fit</button>
        <button class="btn" id="modal-zoom-100">100%</button>
        <a class="btn" id="modal-raw" target="_blank" style="text-decoration:none">Raw PNG</a>
        <button class="btn" id="modal-close">Close</button>
      </div>
    </div>
    <div class="modal-stage" id="modal-stage">
      <img id="modal-img" alt="">
    </div>
    <div class="modal-resizer" id="modal-resizer" title="Drag corner to resize dialog"></div>
  </div>
</div>

<script id="map-data" type="application/json">${json}</script>
<script>
const DATA = JSON.parse(document.getElementById('map-data').textContent);
const groupColor = Object.fromEntries(DATA.groups.map((g) => [g.id, g.color]));
const pageById = Object.fromEntries(DATA.pages.map((p) => [p.id, p]));
const defaultPositions = Object.fromEntries(DATA.pages.map((p) => [p.id, { x: p.pos.x, y: p.pos.y }]));

function loadSavedWidth() {
  try {
    const v = Number(localStorage.getItem('foodsavr.map.inspWidth'));
    if (v >= 340 && v <= 2400) return v;
  } catch (_) {}
  return Math.min(540, Math.round(window.innerWidth * 0.45));
}

function loadSavedPositions() {
  try {
    const raw = localStorage.getItem('foodsavr.map.positions');
    if (!raw) return false;
    const saved = JSON.parse(raw);
    let applied = false;
    for (const p of DATA.pages) {
      if (saved[p.id] && Number.isFinite(saved[p.id].x) && Number.isFinite(saved[p.id].y)) {
        p.pos.x = saved[p.id].x;
        p.pos.y = saved[p.id].y;
        applied = true;
      }
    }
    return applied;
  } catch (_) {
    return false;
  }
}

function savePositions() {
  const out = Object.fromEntries(DATA.pages.map((p) => [p.id, { x: p.pos.x, y: p.pos.y }]));
  try { localStorage.setItem('foodsavr.map.positions', JSON.stringify(out)); } catch (_) {}
  document.getElementById('layout-bar').classList.add('on');
}

const FEEDBACK_KEY = 'foodsavr.map.feedback';

function loadFeedback() {
  const out = {};
  try {
    const raw = localStorage.getItem(FEEDBACK_KEY);
    if (!raw) return out;
    const parsed = JSON.parse(raw);
    if (parsed && typeof parsed === 'object') {
      for (const [id, val] of Object.entries(parsed)) {
        const note = typeof val === 'string' ? val : (val && typeof val.note === 'string' ? val.note : '');
        if (!note.trim()) continue;
        const p = pageById[id];
        out[id] = {
          designId: (val && val.designId) || (p ? p.designId : ''),
          title: (val && val.title) || (p ? p.title : id),
          note,
          updatedAt: (val && val.updatedAt) || new Date().toISOString(),
        };
      }
    }
  } catch (_) {}
  return out;
}

const feedback = loadFeedback();

function persistFeedback() {
  try {
    if (Object.keys(feedback).length === 0) {
      localStorage.removeItem(FEEDBACK_KEY);
    } else {
      localStorage.setItem(FEEDBACK_KEY, JSON.stringify(feedback));
    }
  } catch (_) {}
  updateFeedbackUi();
}

function getCardNote(pageId) {
  return feedback[pageId] ? feedback[pageId].note : '';
}

function setCardFeedback(pageId, text, sourceEl) {
  const p = pageById[pageId];
  const hasContent = text.trim().length > 0;
  if (hasContent) {
    feedback[pageId] = {
      designId: p ? p.designId : '',
      title: p ? p.title : pageId,
      note: text,
      updatedAt: new Date().toISOString(),
    };
  } else {
    delete feedback[pageId];
  }
  persistFeedback();
  document.querySelectorAll(\`.card-feedback[data-feedback-page="\${pageId}"]\`).forEach((el) => {
    if (el !== sourceEl && el.value !== text) el.value = text;
    el.classList.toggle('has-note', hasContent);
  });
}

function updateFeedbackUi() {
  const count = Object.keys(feedback).length;
  const copyBtn = document.getElementById('copy-feedback');
  const clearBtn = document.getElementById('clear-feedback');
  if (copyBtn) {
    copyBtn.textContent = count ? \`Copy feedback (\${count})\` : 'Feedback (0)';
    copyBtn.classList.toggle('on', count > 0);
  }
  if (clearBtn) {
    clearBtn.style.display = count > 0 ? '' : 'none';
  }
}

const state = {
  tab: 'map',
  nodeStyle: 'card', // 'card' | 'image'
  source: 'target', // 'target' | 'live' | 'compare'
  size: 'compact',
  theme: 'light',
  group: 'all',
  query: '',
  selected: null,
  inspActualPx: false,
  galleryScale: 'm', // 's' | 'm' | 'l' | 'actual'
  inspWidth: loadSavedWidth(),
  activeStates: Object.fromEntries(DATA.pages.map((p) => [p.id, p.defaultState])),
  tx: 24,
  ty: 16,
  scale: 0.72,
};

const NODE_W = 310;
const NODE_H = 330;
const inspectorEl = document.getElementById('inspector');
const vp = document.getElementById('viewport');
const escAttr = (s) => String(s ?? '').replace(/&/g, '&amp;').replace(/"/g, '&quot;').replace(/</g, '&lt;').replace(/>/g, '&gt;');

if (loadSavedPositions()) {
  document.getElementById('layout-bar').classList.add('on');
}

function setInspectorWidth(px) {
  const maxW = Math.max(380, Math.round(window.innerWidth * 0.94));
  const clamped = Math.max(340, Math.min(maxW, Math.round(px)));
  state.inspWidth = clamped;
  document.documentElement.style.setProperty('--insp-width', clamped + 'px');
  inspectorEl.classList.toggle('wide', clamped >= 780);
  document.getElementById('insp-width-tip').textContent = clamped + 'px';
  document.getElementById('insp-size-s').classList.toggle('on', clamped < 680);
  document.getElementById('insp-size-m').classList.toggle('on', clamped >= 680 && clamped < Math.round(window.innerWidth * 0.78));
  document.getElementById('insp-size-l').classList.toggle('on', clamped >= Math.round(window.innerWidth * 0.78));
  try { localStorage.setItem('foodsavr.map.inspWidth', String(clamped)); } catch (_) {}
}

function visibleViewportWidth() {
  if (!state.selected || !inspectorEl.classList.contains('open')) return vp.clientWidth;
  return Math.max(240, vp.clientWidth - inspectorEl.offsetWidth);
}

function pickFromMap(renderMap) {
  if (!renderMap || Object.keys(renderMap).length === 0) return { src: '', label: 'missing' };
  const exact = \`\${state.size}-\${state.theme}\`;
  if (renderMap[exact]) return { src: renderMap[exact], label: exact };
  const sameSizeLight = \`\${state.size}-light\`;
  if (renderMap[sameSizeLight]) return { src: renderMap[sameSizeLight], label: sameSizeLight };
  const fallbacks = state.size === 'expanded'
    ? ['medium-light', 'compact-light']
    : state.size === 'medium'
      ? ['compact-light', 'expanded-light']
      : ['medium-light', 'expanded-light'];
  for (const f of fallbacks) {
    if (renderMap[f]) return { src: renderMap[f], label: f + ' (fallback)' };
  }
  const firstKey = Object.keys(renderMap)[0];
  return { src: renderMap[firstKey] || '', label: firstKey || '' };
}

function pickRender(page) {
  const stId = state.activeStates[page.id] || page.defaultState;
  const st = page.states.find((s) => s.id === stId) || page.states[0];
  if (!st) return { src: '', label: 'missing', liveSrc: '', liveLabel: '', st: null };
  const target = pickFromMap(st.renders);
  const live = pickFromMap(st.liveRenders);
  return { src: target.src, label: target.label, liveSrc: live.src, liveLabel: live.src ? live.label : '', st };
}

function visiblePage(p) {
  if (state.group !== 'all' && p.group !== state.group) return false;
  if (state.query) {
    const q = state.query.toLowerCase();
    const hay = [p.title, p.designId, p.route, p.globalMode, p.adr0008Gate, getCardNote(p.id), ...(p.content || []), ...(p.widgets || [])].join(' ').toLowerCase();
    if (!hay.includes(q)) return false;
  }
  return true;
}

function ensureWorldBounds() {
  const maxX = Math.max(2200, ...DATA.pages.map((p) => p.pos.x + NODE_W + 240));
  const maxY = Math.max(2200, ...DATA.pages.map((p) => p.pos.y + NODE_H + 240));
  const world = document.getElementById('world');
  const svg = document.getElementById('edges');
  world.style.width = maxX + 'px';
  world.style.height = maxY + 'px';
  svg.style.width = maxX + 'px';
  svg.style.height = maxY + 'px';
}

function applyTransform() {
  document.getElementById('world').style.transform = \`translate(\${state.tx}px, \${state.ty}px) scale(\${state.scale})\`;
  document.getElementById('zoom-pct').textContent = Math.round(state.scale * 100) + '%';
}

function focusNodeInVisibleArea(id) {
  const p = pageById[id];
  if (!p) return;
  const el = document.querySelector(\`.node[data-id="\${id}"]\`);
  const w = el ? el.offsetWidth : NODE_W;
  const h = el ? el.offsetHeight : NODE_H;
  const visW = visibleViewportWidth();
  const visH = vp.clientHeight;
  const cx = p.pos.x + w / 2;
  const cy = p.pos.y + h / 2;
  state.tx = visW / 2 - cx * state.scale;
  state.ty = visH / 2 - cy * state.scale;
  applyTransform();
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

function isFuturePage(p) {
  return p.status === 'future' || p.status === 'future-registry';
}

function renderThumbBody(p, pick) {
  const { src, label, liveSrc, liveLabel } = pick;
  const badge = isFuturePage(p)
    ? '<span class="future-tag">Future</span>'
    : (liveSrc ? '<span class="live-tag">Live Flutter</span>' : '');
  if (state.source === 'live') {
    if (liveSrc) {
      return \`\${badge}<img src="\${escAttr(liveSrc)}" alt="\${escAttr(p.title)} (live)"><span class="variant-tag">live · \${liveLabel}</span>\`;
    }
    return \`\${badge}<div class="live-empty"><strong>No live Flutter render yet</strong><span>Wired in PR 1 (Widgetbook)</span><code>make map-sync</code></div>\`;
  }
  if (state.source === 'compare') {
    const right = liveSrc
      ? \`<img src="\${escAttr(liveSrc)}" alt="\${escAttr(p.title)} (live)"><span class="variant-tag">Live</span>\`
      : \`<div class="live-empty"><strong>Pending live</strong><code>make map-sync</code></div>\`;
    return \`<div class="thumb-compare">
      <div><img src="\${escAttr(src)}" alt="\${escAttr(p.title)} (target)"><span class="variant-tag">Target</span></div>
      <div>\${right}</div>
    </div>\`;
  }
  return \`\${badge}<img src="\${escAttr(src)}" alt="\${escAttr(p.title)}"><span class="variant-tag">\${label}</span>\`;
}

function renderBareBody(p, pick) {
  const { src, liveSrc } = pick;
  if (state.source === 'live') {
    if (liveSrc) return \`<img class="bare-img" src="\${escAttr(liveSrc)}" alt="\${escAttr(p.title)} (live)">\`;
    return \`<div class="gallery-missing" style="width:200px;min-height:140px"><strong>No live render</strong><code>make map-sync</code></div>\`;
  }
  if (state.source === 'compare') {
    const right = liveSrc
      ? \`<img class="bare-img" src="\${escAttr(liveSrc)}" alt="\${escAttr(p.title)} (live)">\`
      : \`<div class="gallery-missing" style="width:140px;min-height:140px"><strong>Pending live</strong></div>\`;
    return \`<div class="bare-compare"><img class="bare-img" src="\${escAttr(src)}" alt="\${escAttr(p.title)} (target)">\${right}</div>\`;
  }
  return \`<img class="bare-img" src="\${escAttr(src)}" alt="\${escAttr(p.title)}">\`;
}

let edgeRaf = 0;
function scheduleEdges() {
  if (edgeRaf) return;
  edgeRaf = requestAnimationFrame(() => {
    edgeRaf = 0;
    renderEdges();
  });
}

function renderNodes() {
  ensureWorldBounds();
  const host = document.getElementById('nodes');
  host.innerHTML = '';
  let totalTargetPngs = 0;
  let totalLivePngs = 0;
  let liveScreens = 0;
  const isWideRender = state.size !== 'compact';
  const isBare = state.nodeStyle === 'image';
  for (const p of DATA.pages) {
    if (p.hasLive) liveScreens += 1;
    for (const st of p.states) {
      totalTargetPngs += Object.keys(st.renders).length;
      totalLivePngs += Object.keys(st.liveRenders || {}).length;
    }
    const vis = visiblePage(p);
    const pick = pickRender(p);
    const el = document.createElement('article');
    el.dataset.id = p.id;
    el.className = \`node \${isBare ? 'bare ' : ''}\${state.selected === p.id ? 'selected' : ''} \${vis ? '' : 'dim'}\`;
    el.style.left = p.pos.x + 'px';
    el.style.top = p.pos.y + 'px';

    const note = getCardNote(p.id);
    const hasNoteCls = note.trim() ? ' has-note' : '';
    if (isBare) {
      const lbSrc = state.source === 'live' && pick.liveSrc ? pick.liveSrc : pick.src;
      const lbTitle = \`\${p.designId} · \${p.title} (\${pick.st ? pick.st.label : ''} · \${pick.label})\`;
      el.innerHTML = \`
        <div class="bare-label" data-open="\${p.id}" title="Open spec inspector">
          <span class="badge" style="background:\${groupColor[p.group] || '#00687b'}">\${p.designId}</span>
          <span class="bare-label-title">\${p.title}</span>
          \${isFuturePage(p) ? '<span class="future-pill">Future</span>' : ''}
        </div>
        <div class="bare-wrap" data-lightbox="\${escAttr(lbSrc)}" data-lightbox-title="\${escAttr(lbTitle)}" title="Click for 90% lightbox · Click label for inspector · Ctrl+drag to move">
          \${renderBareBody(p, pick)}
          <span class="node-pos-tip">\${p.pos.x}, \${p.pos.y}</span>
        </div>
        <textarea class="card-feedback bare-feedback\${hasNoteCls}" data-feedback-page="\${p.id}" rows="2" placeholder="Feedback…" aria-label="Feedback for \${escAttr(p.title)}">\${escAttr(note)}</textarea>
      \`;
      el.querySelectorAll('img').forEach((img) => {
        if (!img.complete) img.addEventListener('load', scheduleEdges, { once: true });
      });
    } else {
      const pills = p.states
        .map((s) => \`<button class="state-pill \${pick.st && s.id === pick.st.id ? 'on' : ''}" data-page="\${p.id}" data-state="\${s.id}">\${s.label}</button>\`)
        .join('');

      el.innerHTML = \`
        <div class="node-head" data-open="\${p.id}">
          <span class="badge" style="background:\${groupColor[p.group] || '#00687b'}">\${p.designId}</span>
          <div class="node-title" title="\${escAttr(p.title)}">\${p.title}</div>
          <span class="node-route">\${p.route}</span>
        </div>
        <div class="thumb-wrap \${isWideRender ? 'wide' : ''}" data-open="\${p.id}">
          \${renderThumbBody(p, pick)}
          <span class="node-pos-tip">\${p.pos.x}, \${p.pos.y}</span>
        </div>
        <div class="node-foot">\${pills}</div>
        <div class="node-feedback">
          <textarea class="card-feedback\${hasNoteCls}" data-feedback-page="\${p.id}" rows="2" placeholder="Feedback…" aria-label="Feedback for \${escAttr(p.title)}">\${escAttr(note)}</textarea>
        </div>
      \`;
    }
    host.appendChild(el);
  }
  document.getElementById('stats-pill').textContent =
    \`\${DATA.pages.length} screens · \${DATA.edges.length} links · \${totalTargetPngs} target · \${liveScreens}/\${DATA.pages.length} live\`;
}

function openInspector(id, opts = {}) {
  state.selected = id;
  const p = pageById[id];
  if (!p) return;
  const { src, label, liveSrc, liveLabel, st } = pickRender(p);
  document.getElementById('insp-badge').textContent = p.designId;
  document.getElementById('insp-badge').style.background = groupColor[p.group] || '#00687b';
  document.getElementById('insp-title').textContent = p.title;
  document.getElementById('insp-route').textContent = \`\${p.route}  ·  mode: \${p.globalMode}  ·  pos: (\${p.pos.x}, \${p.pos.y})\`;

  const outgoing = DATA.edges.filter((e) => e.from === id);
  const incoming = DATA.edges.filter((e) => e.to === id || (e.bidirectional && e.from === id));

  const statePills = p.states
    .map((s) => \`<button class="state-pill \${st && s.id === st.id ? 'on' : ''}" data-page="\${p.id}" data-state="\${s.id}">\${s.label}</button>\`)
    .join('');

  const activeSrc = state.source === 'live' && liveSrc ? liveSrc : src;
  const activeLabel = state.source === 'live' && liveSrc ? \`live · \${liveLabel}\` : label;

  let previewHtml = '';
  if (state.source === 'compare') {
    const livePane = liveSrc
      ? \`<img class="insp-img \${state.inspActualPx ? 'actual' : ''}" src="\${escAttr(liveSrc)}" alt="\${escAttr(p.title)} (live)" data-lightbox="\${escAttr(liveSrc)}" data-lightbox-title="\${escAttr(\`\${p.designId} · \${p.title} (Live · \${liveLabel})\`)}">\`
      : \`<div class="live-empty" style="min-height:240px"><strong>No live Flutter golden yet</strong><span>Added via Widgetbook in PR 1</span><code>make map-sync</code></div>\`;
    previewHtml = \`<div class="insp-compare-grid">
      <div class="insp-img-frame">
        <div class="insp-img-cap">Target PAGE (\${label})</div>
        <img class="insp-img \${state.inspActualPx ? 'actual' : ''}" src="\${escAttr(src)}" alt="\${escAttr(p.title)} (target)" data-lightbox="\${escAttr(src)}" data-lightbox-title="\${escAttr(\`\${p.designId} · \${p.title} (Target · \${label})\`)}">
      </div>
      <div class="insp-img-frame">
        <div class="insp-img-cap">Live Flutter (\${liveLabel || 'pending'})</div>
        \${livePane}
      </div>
    </div>\`;
  } else if (state.source === 'live' && !liveSrc) {
    previewHtml = \`<div class="insp-img-frame"><div class="live-empty" style="min-height:260px"><strong>No live Flutter golden yet</strong><span>Widgetbook story key: <code>\${p.id}/\${st ? st.id : p.defaultState}</code></span><code>make map-sync</code></div></div>\`;
  } else {
    previewHtml = \`<div class="insp-img-frame">
      <img class="insp-img \${state.inspActualPx ? 'actual' : ''}" src="\${escAttr(activeSrc)}" alt="\${escAttr(p.title)}" data-lightbox="\${escAttr(activeSrc)}" data-lightbox-title="\${escAttr(\`\${p.designId} · \${p.title} (\${st ? st.label : ''} · \${activeLabel})\`)}" title="Click to open resizable lightbox">
    </div>\`;
  }

  document.getElementById('insp-body').innerHTML = \`
    <div class="insp-preview-col">
      <div style="display:flex;flex-wrap:wrap;gap:6px">\${statePills}</div>
      <div class="insp-preview-bar">
        <button class="btn \${!state.inspActualPx ? 'on' : ''}" data-insp-zoom="fit">Fit width</button>
        <button class="btn \${state.inspActualPx ? 'on' : ''}" data-insp-zoom="actual">100% px</button>
        <button class="btn" data-lightbox="\${escAttr(activeSrc)}" data-lightbox-title="\${escAttr(\`\${p.designId} · \${p.title} (\${st ? st.label : ''} · \${activeLabel})\`)}">Lightbox</button>
        <a class="btn" href="\${escAttr(activeSrc)}" target="_blank" style="text-decoration:none">Raw PNG</a>
      </div>
      \${previewHtml}
      <div style="font-size:11.5px;color:var(--muted)">Manifest key: <code>\${p.id}/\${st ? st.id : p.defaultState}</code> · PNG: <code>\${activeSrc}</code></div>
    </div>
    <div class="insp-meta-col">
      <div class="insp-sec">
        <h3>Feedback (saved to localStorage)</h3>
        <textarea class="card-feedback insp-feedback\${getCardNote(p.id).trim() ? ' has-note' : ''}" data-feedback-page="\${p.id}" rows="4" placeholder="Add feedback for \${escAttr(p.designId)} · \${escAttr(p.title)}…" aria-label="Feedback for \${escAttr(p.title)}">\${escAttr(getCardNote(p.id))}</textarea>
      </div>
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
    </div>
  \`;
  inspectorEl.classList.add('open');
  setInspectorWidth(state.inspWidth);
  renderNodes();
  renderEdges();
  if (opts.focus) focusNodeInVisibleArea(id);
}

function closeInspector() {
  state.selected = null;
  inspectorEl.classList.remove('open');
  renderNodes();
  renderEdges();
}

function fitToScreen() {
  const pad = 28;
  const visW = visibleViewportWidth();
  const minX = Math.min(...DATA.pages.map((p) => p.pos.x));
  const minY = Math.min(...DATA.pages.map((p) => p.pos.y));
  const maxX = Math.max(...DATA.pages.map((p) => p.pos.x + NODE_W));
  const maxY = Math.max(...DATA.pages.map((p) => p.pos.y + NODE_H));
  const spanX = Math.max(400, maxX - minX + 40);
  const spanY = Math.max(400, maxY - minY + 40);
  const sx = (visW - pad * 2) / spanX;
  const sy = (vp.clientHeight - pad * 2) / spanY;
  state.scale = Math.max(0.28, Math.min(1.0, Math.min(sx, sy)));
  state.tx = (visW - spanX * state.scale) / 2 - (minX - 20) * state.scale;
  state.ty = (vp.clientHeight - spanY * state.scale) / 2 - (minY - 20) * state.scale;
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
        <img src="\${escAttr(b.png)}" alt="\${escAttr(b.title)}" data-lightbox="\${escAttr(b.png)}" data-lightbox-title="\${escAttr(\`\${b.title} (\${b.stepCount} steps)\`)}" title="Click to open resizable lightbox">
        <div class="bc-body">
          <h4>\${b.title} (\${b.stepCount} steps)</h4>
          <p>\${b.description}</p>
        </div>
      </article>
    \`)
    .join('');
}

function galleryItemWidth() {
  const base = state.size === 'expanded' ? 560 : state.size === 'medium' ? 380 : 250;
  if (state.galleryScale === 's') return Math.round(base * 0.75);
  if (state.galleryScale === 'l') return Math.round(base * 1.35);
  return base;
}

function renderGallery() {
  const host = document.getElementById('gallery-inner');
  if (!host) return;
  const pages = DATA.pages.filter(visiblePage);
  const w = galleryItemWidth();
  const isActual = state.galleryScale === 'actual';
  host.style.setProperty('--gal-item-w', w + 'px');

  let imageCount = 0;
  const sections = pages.map((p) => {
    const items = p.states.map((st) => {
      const target = pickFromMap(st.renders);
      const live = pickFromMap(st.liveRenders);
      imageCount += 1;
      const cap = \`<div class="gallery-cap"><span>\${st.label}</span><span>\${state.source === 'live' ? (live.src ? live.label : 'pending') : target.label}</span></div>\`;

      if (state.source === 'compare') {
        const liveNode = live.src
          ? \`<img class="gallery-img" src="\${escAttr(live.src)}" alt="\${escAttr(p.title)} · \${escAttr(st.label)} (live)" data-lightbox="\${escAttr(live.src)}" data-lightbox-title="\${escAttr(\`\${p.designId} · \${p.title} · \${st.label} (Live · \${live.label})\`)}">\`
          : \`<div class="gallery-missing"><strong>Pending live</strong><code>make map-sync</code></div>\`;
        return \`<div class="gallery-item compare\${isActual ? ' actual' : ''}">
          \${cap}
          <div class="gallery-compare">
            <img class="gallery-img" src="\${escAttr(target.src)}" alt="\${escAttr(p.title)} · \${escAttr(st.label)} (target)" data-lightbox="\${escAttr(target.src)}" data-lightbox-title="\${escAttr(\`\${p.designId} · \${p.title} · \${st.label} (Target · \${target.label})\`)}">
            \${liveNode}
          </div>
        </div>\`;
      }
      if (state.source === 'live') {
        const body = live.src
          ? \`<img class="gallery-img" src="\${escAttr(live.src)}" alt="\${escAttr(p.title)} · \${escAttr(st.label)} (live)" data-lightbox="\${escAttr(live.src)}" data-lightbox-title="\${escAttr(\`\${p.designId} · \${p.title} · \${st.label} (Live · \${live.label})\`)}">\`
          : \`<div class="gallery-missing"><strong>No live Flutter render yet</strong><code>\${p.id}/\${st.id}</code></div>\`;
        return \`<div class="gallery-item\${isActual ? ' actual' : ''}">\${cap}\${body}</div>\`;
      }
      return \`<div class="gallery-item\${isActual ? ' actual' : ''}">
        \${cap}
        <img class="gallery-img" src="\${escAttr(target.src)}" alt="\${escAttr(p.title)} · \${escAttr(st.label)}" data-lightbox="\${escAttr(target.src)}" data-lightbox-title="\${escAttr(\`\${p.designId} · \${p.title} · \${st.label} (\${target.label})\`)}">
      </div>\`;
    }).join('');

    const note = getCardNote(p.id);
    return \`<section class="gallery-section">
      <div class="gallery-head" data-open="\${p.id}" title="Open spec inspector">
        <span class="badge" style="background:\${groupColor[p.group] || '#00687b'}">\${p.designId}</span>
        <span class="gallery-title">\${p.title}</span>
        \${isFuturePage(p) ? '<span class="future-pill">Future</span>' : ''}
        <span class="node-route">\${p.route}</span>
        <span class="meta-pill">\${p.states.length} \${p.states.length === 1 ? 'state' : 'states'}</span>
      </div>
      <textarea class="card-feedback gallery-feedback\${note.trim() ? ' has-note' : ''}" data-feedback-page="\${p.id}" rows="2" placeholder="Feedback for \${escAttr(p.designId)} · \${escAttr(p.title)}…" aria-label="Feedback for \${escAttr(p.title)}">\${escAttr(note)}</textarea>
      <div class="gallery-row">\${items}</div>
    </section>\`;
  }).join('');

  host.innerHTML = \`
    <div class="gallery-bar">
      <div style="font:600 13px/1.2 inherit">Showing \${imageCount} uncropped renders across \${pages.length} screens — click any image for 90% lightbox</div>
      <div class="seg" id="gal-scale-seg" role="radiogroup" aria-label="Image size">
        <button type="button" role="radio" aria-checked="\${state.galleryScale === 's'}" class="\${state.galleryScale === 's' ? 'on' : ''}" data-gal-scale="s">Compact</button>
        <button type="button" role="radio" aria-checked="\${state.galleryScale === 'm'}" class="\${state.galleryScale === 'm' ? 'on' : ''}" data-gal-scale="m">Medium</button>
        <button type="button" role="radio" aria-checked="\${state.galleryScale === 'l'}" class="\${state.galleryScale === 'l' ? 'on' : ''}" data-gal-scale="l">Large</button>
        <button type="button" role="radio" aria-checked="\${state.galleryScale === 'actual'}" class="\${state.galleryScale === 'actual' ? 'on' : ''}" data-gal-scale="actual">100% px</button>
      </div>
    </div>
    \${sections || '<div class="gallery-missing">No screens match the current filter.</div>'}
  \`;
}

function setTab(tab) {
  state.tab = tab;
  document.querySelectorAll('#tab-seg button').forEach((b) => {
    const on = b.dataset.tab === tab;
    b.classList.toggle('on', on);
    b.setAttribute('aria-checked', String(on));
  });
  document.getElementById('panel-gallery').classList.toggle('on', tab === 'gallery');
  document.getElementById('panel-layout').classList.toggle('on', tab === 'layout');
  document.getElementById('panel-boards').classList.toggle('on', tab === 'boards');
  if (tab === 'gallery') renderGallery();
}

function showMissingAssetHint() {
  if (document.getElementById('asset-hint')) return;
  const bar = document.createElement('div');
  bar.id = 'asset-hint';
  bar.style.cssText = 'background:#fef3c7;color:#78350f;border-bottom:1px solid #f59e0b;padding:8px 16px;font:600 12px/1.4 inherit;z-index:25';
  bar.textContent = 'Relative PNG files (renders/…) could not load from this embedded viewer. Open design/map.html directly in a browser (file://) or serve design/ with: python3 -m http.server -d design';
  document.body.insertBefore(bar, document.querySelector('.main'));
}

// Resizable & zoomable lightbox dialog
const modal = {
  backdrop: document.getElementById('modal-backdrop'),
  dialog: document.getElementById('modal-dialog'),
  stage: document.getElementById('modal-stage'),
  img: document.getElementById('modal-img'),
  title: document.getElementById('modal-title'),
  raw: document.getElementById('modal-raw'),
  pct: document.getElementById('modal-zoom-pct'),
  tx: 0,
  ty: 0,
  scale: 1,
  open: false,
};

function applyModalTransform() {
  modal.img.style.transform = \`translate(\${modal.tx}px, \${modal.ty}px) scale(\${modal.scale})\`;
  modal.pct.textContent = Math.round(modal.scale * 100) + '%';
}

function fitModalImage() {
  const nw = modal.img.naturalWidth || 800;
  const nh = modal.img.naturalHeight || 600;
  const pad = 20;
  const sw = Math.max(100, modal.stage.clientWidth - pad * 2);
  const sh = Math.max(100, modal.stage.clientHeight - pad * 2);
  modal.scale = Math.min(2.0, Math.min(sw / nw, sh / nh));
  modal.tx = Math.max(pad, (modal.stage.clientWidth - nw * modal.scale) / 2);
  modal.ty = Math.max(pad, (modal.stage.clientHeight - nh * modal.scale) / 2);
  applyModalTransform();
}

function zoomModalAt(factor, clientX, clientY) {
  const rect = modal.stage.getBoundingClientRect();
  const px = clientX - rect.left;
  const py = clientY - rect.top;
  const next = Math.max(0.15, Math.min(4.0, modal.scale * factor));
  const ratio = next / modal.scale;
  modal.tx = px - (px - modal.tx) * ratio;
  modal.ty = py - (py - modal.ty) * ratio;
  modal.scale = next;
  applyModalTransform();
}

function openLightbox(src, title) {
  if (!src) return;
  modal.title.textContent = title || src;
  modal.raw.href = src;
  modal.open = true;
  modal.backdrop.classList.add('open');
  modal.img.onload = () => requestAnimationFrame(fitModalImage);
  modal.img.src = src;
  if (modal.img.complete && modal.img.naturalWidth) requestAnimationFrame(fitModalImage);
}

function closeLightbox() {
  modal.open = false;
  modal.backdrop.classList.remove('open');
}

// Init group filter & legend
const gSeg = document.getElementById('group-seg');
gSeg.innerHTML = \`<button type="button" role="radio" aria-checked="true" class="on" data-group="all">All</button>\` + DATA.groups.map((g) => \`<button type="button" role="radio" aria-checked="false" data-group="\${g.id}">\${g.label.split(' ')[0]}</button>\`).join('');
document.getElementById('legend').innerHTML =
  DATA.groups.map((g) => \`<span><i style="background:\${g.color}"></i>\${g.label}</span>\`).join('') +
  \`<span class="legend-hint">Ctrl + drag box to move</span>\`;

// Detect broken relative image loads (e.g. single-file sandboxed preview)
document.addEventListener('error', (ev) => {
  if (ev.target && ev.target.tagName === 'IMG') showMissingAssetHint();
}, true);

function setNodeStyle(style) {
  state.nodeStyle = style;
  document.querySelectorAll('#node-style-seg button').forEach((b) => {
    const on = b.dataset.nodeStyle === style;
    b.classList.toggle('on', on);
    b.setAttribute('aria-checked', String(on));
  });
  if (state.tab !== 'map') setTab('map');
  renderNodes();
  scheduleEdges();
}

// Toolbar events
document.getElementById('tab-seg').addEventListener('click', (ev) => {
  const btn = ev.target.closest('button'); if (!btn) return;
  setTab(btn.dataset.tab);
});
document.getElementById('node-style-seg').addEventListener('click', (ev) => {
  const btn = ev.target.closest('button'); if (!btn) return;
  setNodeStyle(btn.dataset.nodeStyle);
});
document.getElementById('source-seg').addEventListener('click', (ev) => {
  const btn = ev.target.closest('button'); if (!btn) return;
  state.source = btn.dataset.source;
  document.querySelectorAll('#source-seg button').forEach((b) => {
    const on = b === btn;
    b.classList.toggle('on', on);
    b.setAttribute('aria-checked', String(on));
  });
  if (state.tab !== 'map' && state.tab !== 'gallery') setTab('map');
  renderNodes();
  renderEdges();
  if (state.tab === 'gallery') renderGallery();
  if (state.selected) openInspector(state.selected);
});
document.getElementById('size-seg').addEventListener('click', (ev) => {
  const btn = ev.target.closest('button'); if (!btn) return;
  state.size = btn.dataset.size;
  document.querySelectorAll('#size-seg button').forEach((b) => {
    const on = b === btn;
    b.classList.toggle('on', on);
    b.setAttribute('aria-checked', String(on));
  });
  if (state.tab !== 'map' && state.tab !== 'gallery') setTab('map');
  renderNodes();
  renderEdges();
  if (state.tab === 'gallery') renderGallery();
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
  if (state.tab === 'gallery') renderGallery();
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
  if (state.tab !== 'map' && state.tab !== 'gallery') setTab('map');
  renderNodes(); renderEdges();
  if (state.tab === 'gallery') renderGallery();
});
document.getElementById('search').addEventListener('input', (ev) => {
  state.query = ev.target.value.trim();
  if (state.query && state.tab !== 'map' && state.tab !== 'gallery') setTab('map');
  renderNodes(); renderEdges();
  if (state.tab === 'gallery') renderGallery();
});

// Layout positions export & reset
document.getElementById('copy-positions').addEventListener('click', async () => {
  const out = Object.fromEntries(DATA.pages.map((p) => [p.id, { x: p.pos.x, y: p.pos.y }]));
  const text = JSON.stringify(out, null, 2);
  const btn = document.getElementById('copy-positions');
  try {
    await navigator.clipboard.writeText(text);
    btn.textContent = 'Copied!';
    setTimeout(() => { btn.textContent = 'Copy positions'; }, 1600);
  } catch (_) {
    window.prompt('Copy positions JSON (apply with: node design/src/tools/check-map.mjs --apply-positions):', text);
  }
});
document.getElementById('reset-positions').addEventListener('click', () => {
  for (const p of DATA.pages) {
    p.pos.x = defaultPositions[p.id].x;
    p.pos.y = defaultPositions[p.id].y;
  }
  try { localStorage.removeItem('foodsavr.map.positions'); } catch (_) {}
  document.getElementById('layout-bar').classList.remove('on');
  renderNodes();
  renderEdges();
  fitToScreen();
});

// Per-card feedback persistence, copy, clear & cross-tab sync
document.body.addEventListener('input', (ev) => {
  const ta = ev.target.closest('.card-feedback');
  if (!ta || !ta.dataset.feedbackPage) return;
  setCardFeedback(ta.dataset.feedbackPage, ta.value, ta);
});
document.getElementById('copy-feedback').addEventListener('click', async () => {
  const btn = document.getElementById('copy-feedback');
  const count = Object.keys(feedback).length;
  if (!count) {
    btn.textContent = 'No feedback yet';
    setTimeout(updateFeedbackUi, 1400);
    return;
  }
  const text = JSON.stringify(feedback, null, 2);
  try {
    await navigator.clipboard.writeText(text);
    btn.textContent = 'Copied!';
    setTimeout(updateFeedbackUi, 1600);
  } catch (_) {
    window.prompt('Copy feedback JSON (localStorage key: foodsavr.map.feedback):', text);
  }
});
document.getElementById('clear-feedback').addEventListener('click', () => {
  const count = Object.keys(feedback).length;
  if (!count) return;
  if (!window.confirm(\`Clear saved feedback on \${count} \${count === 1 ? 'card' : 'cards'}?\`)) return;
  for (const key of Object.keys(feedback)) delete feedback[key];
  persistFeedback();
  document.querySelectorAll('.card-feedback').forEach((el) => {
    el.value = '';
    el.classList.remove('has-note');
  });
});
window.addEventListener('storage', (ev) => {
  if (ev.key !== FEEDBACK_KEY) return;
  const fresh = loadFeedback();
  for (const key of Object.keys(feedback)) delete feedback[key];
  Object.assign(feedback, fresh);
  document.querySelectorAll('.card-feedback').forEach((el) => {
    const id = el.dataset.feedbackPage;
    const note = getCardNote(id);
    if (el.value !== note) el.value = note;
    el.classList.toggle('has-note', note.trim().length > 0);
  });
  updateFeedbackUi();
});

document.getElementById('insp-close').addEventListener('click', closeInspector);
document.getElementById('insp-size-s').addEventListener('click', () => setInspectorWidth(460));
document.getElementById('insp-size-m').addEventListener('click', () => setInspectorWidth(Math.min(860, Math.round(window.innerWidth * 0.62))));
document.getElementById('insp-size-l').addEventListener('click', () => setInspectorWidth(Math.round(window.innerWidth * 0.88)));

// Inspector left-edge drag resizer
const inspResizer = document.getElementById('insp-resizer');
let inspResize = null;
inspResizer.addEventListener('pointerdown', (ev) => {
  ev.preventDefault();
  inspResize = { pointerId: ev.pointerId };
  inspResizer.setPointerCapture(ev.pointerId);
  inspResizer.classList.add('active');
  document.body.classList.add('resizing');
});
inspResizer.addEventListener('pointermove', (ev) => {
  if (!inspResize) return;
  setInspectorWidth(window.innerWidth - ev.clientX);
});
function endInspResize() {
  if (!inspResize) return;
  inspResize = null;
  inspResizer.classList.remove('active');
  document.body.classList.remove('resizing');
}
inspResizer.addEventListener('pointerup', endInspResize);
inspResizer.addEventListener('pointercancel', endInspResize);
inspResizer.addEventListener('dblclick', () => {
  setInspectorWidth(state.inspWidth >= 780 ? 480 : Math.round(window.innerWidth * 0.72));
});

// Modal dialog corner resizer + pan/zoom
const modalResizer = document.getElementById('modal-resizer');
let modalResize = null;
modalResizer.addEventListener('pointerdown', (ev) => {
  ev.preventDefault();
  ev.stopPropagation();
  const r = modal.dialog.getBoundingClientRect();
  modalResize = { startX: ev.clientX, startY: ev.clientY, startW: r.width, startH: r.height };
  modalResizer.setPointerCapture(ev.pointerId);
  document.body.classList.add('resizing-diag');
});
modalResizer.addEventListener('pointermove', (ev) => {
  if (!modalResize) return;
  const dw = (ev.clientX - modalResize.startX) * 2;
  const dh = (ev.clientY - modalResize.startY) * 2;
  const nw = Math.max(360, Math.min(window.innerWidth * 0.98, modalResize.startW + dw));
  const nh = Math.max(280, Math.min(window.innerHeight * 0.96, modalResize.startH + dh));
  modal.dialog.style.width = Math.round(nw) + 'px';
  modal.dialog.style.height = Math.round(nh) + 'px';
});
function endModalResize() {
  if (!modalResize) return;
  modalResize = null;
  document.body.classList.remove('resizing-diag');
}
modalResizer.addEventListener('pointerup', endModalResize);
modalResizer.addEventListener('pointercancel', endModalResize);
modalResizer.addEventListener('dblclick', () => {
  modal.dialog.style.width = '90vw';
  modal.dialog.style.height = '90vh';
  requestAnimationFrame(fitModalImage);
});

let modalDrag = null;
modal.stage.addEventListener('pointerdown', (ev) => {
  ev.preventDefault();
  modalDrag = { x: ev.clientX - modal.tx, y: ev.clientY - modal.ty };
  modal.stage.setPointerCapture(ev.pointerId);
  modal.stage.classList.add('dragging');
});
modal.stage.addEventListener('pointermove', (ev) => {
  if (!modalDrag) return;
  modal.tx = ev.clientX - modalDrag.x;
  modal.ty = ev.clientY - modalDrag.y;
  applyModalTransform();
});
modal.stage.addEventListener('pointerup', () => { modalDrag = null; modal.stage.classList.remove('dragging'); });
modal.stage.addEventListener('pointercancel', () => { modalDrag = null; modal.stage.classList.remove('dragging'); });
function wheelZoomFactor(ev) {
  const raw = ev.deltaMode === 1 ? ev.deltaY * 20 : ev.deltaMode === 2 ? ev.deltaY * 240 : ev.deltaY;
  const dy = Math.max(-120, Math.min(120, raw));
  const speed = ev.ctrlKey ? 0.0025 : 0.0008;
  return Math.exp(-dy * speed);
}

modal.stage.addEventListener('wheel', (ev) => {
  ev.preventDefault();
  zoomModalAt(wheelZoomFactor(ev), ev.clientX, ev.clientY);
}, { passive: false });
document.getElementById('modal-zoom-in').addEventListener('click', () => {
  const r = modal.stage.getBoundingClientRect();
  zoomModalAt(1.12, r.left + r.width / 2, r.top + r.height / 2);
});
document.getElementById('modal-zoom-out').addEventListener('click', () => {
  const r = modal.stage.getBoundingClientRect();
  zoomModalAt(1 / 1.12, r.left + r.width / 2, r.top + r.height / 2);
});
document.getElementById('modal-zoom-fit').addEventListener('click', fitModalImage);
document.getElementById('modal-zoom-100').addEventListener('click', () => {
  const r = modal.stage.getBoundingClientRect();
  zoomModalAt(1 / modal.scale, r.left + r.width / 2, r.top + r.height / 2);
});
document.getElementById('modal-close').addEventListener('click', closeLightbox);
modal.backdrop.addEventListener('click', (ev) => {
  if (ev.target === modal.backdrop) closeLightbox();
});

// Delegated clicks (suppressed right after a drag-pan or Ctrl+drag box move)
let suppressNextClick = false;
document.body.addEventListener('click', (ev) => {
  if (suppressNextClick) { suppressNextClick = false; return; }
  if (ev.ctrlKey || ev.metaKey) return;
  if (ev.target.closest('textarea, input, .node-feedback')) return;
  const lb = ev.target.closest('[data-lightbox]');
  if (lb) {
    ev.stopPropagation();
    openLightbox(lb.dataset.lightbox, lb.dataset.lightboxTitle || '');
    return;
  }
  const iz = ev.target.closest('[data-insp-zoom]');
  if (iz) {
    state.inspActualPx = iz.dataset.inspZoom === 'actual';
    if (state.selected) openInspector(state.selected);
    return;
  }
  const gs = ev.target.closest('[data-gal-scale]');
  if (gs) {
    state.galleryScale = gs.dataset.galScale;
    renderGallery();
    return;
  }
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
  if (jump) { openInspector(jump.dataset.jump, { focus: true }); return; }
});

// Pan, Ctrl+hold+move node box, & cursor-anchored zoom
function zoomAt(factor, clientX, clientY) {
  const rect = vp.getBoundingClientRect();
  const px = clientX - rect.left;
  const py = clientY - rect.top;
  const next = Math.max(0.28, Math.min(2.2, state.scale * factor));
  const ratio = next / state.scale;
  state.tx = px - (px - state.tx) * ratio;
  state.ty = py - (py - state.ty) * ratio;
  state.scale = next;
  applyTransform();
}

let drag = null;
let nodeMove = null;
vp.addEventListener('mousedown', (ev) => {
  if (ev.button !== 0) return;
  if (ev.target.closest('.legend') || ev.target.closest('.layout-bar')) return;
  if (ev.target.closest('textarea, input, .node-feedback')) return;

  // Ctrl (or Cmd) + hold on a node card -> move map box in world coordinates
  const nodeEl = ev.target.closest('.node');
  if (nodeEl && (ev.ctrlKey || ev.metaKey)) {
    ev.preventDefault();
    const page = pageById[nodeEl.dataset.id];
    if (!page) return;
    nodeMove = {
      id: page.id,
      page,
      el: nodeEl,
      tip: nodeEl.querySelector('.node-pos-tip'),
      startClientX: ev.clientX,
      startClientY: ev.clientY,
      startX: page.pos.x,
      startY: page.pos.y,
      moved: false,
    };
    nodeEl.classList.add('dragging-box');
    document.body.classList.add('moving-node');
    return;
  }

  if (ev.target.closest('button')) return;
  drag = { startX: ev.clientX, startY: ev.clientY, x: ev.clientX - state.tx, y: ev.clientY - state.ty, moved: false };
});
window.addEventListener('mousemove', (ev) => {
  if (nodeMove) {
    const rawX = nodeMove.startX + (ev.clientX - nodeMove.startClientX) / state.scale;
    const rawY = nodeMove.startY + (ev.clientY - nodeMove.startClientY) / state.scale;
    const snap = ev.shiftKey ? 1 : 10;
    const nx = Math.max(10, Math.round(rawX / snap) * snap);
    const ny = Math.max(10, Math.round(rawY / snap) * snap);
    if (nx !== nodeMove.page.pos.x || ny !== nodeMove.page.pos.y) {
      nodeMove.moved = true;
      nodeMove.page.pos.x = nx;
      nodeMove.page.pos.y = ny;
      nodeMove.el.style.left = nx + 'px';
      nodeMove.el.style.top = ny + 'px';
      if (nodeMove.tip) nodeMove.tip.textContent = \`\${nx}, \${ny}\`;
      ensureWorldBounds();
      renderEdges();
    }
    return;
  }
  if (!drag) return;
  if (!drag.moved && Math.hypot(ev.clientX - drag.startX, ev.clientY - drag.startY) > 5) {
    drag.moved = true;
    vp.classList.add('dragging');
  }
  if (!drag.moved) return;
  state.tx = ev.clientX - drag.x;
  state.ty = ev.clientY - drag.y;
  applyTransform();
});
window.addEventListener('mouseup', (ev) => {
  if (ev.target && ev.target.closest && ev.target.closest('.card-feedback')) {
    scheduleEdges();
  }
  if (nodeMove) {
    nodeMove.el.classList.remove('dragging-box');
    document.body.classList.remove('moving-node');
    if (nodeMove.moved) {
      savePositions();
      if (state.selected === nodeMove.id) {
        const p = nodeMove.page;
        document.getElementById('insp-route').textContent = \`\${p.route}  ·  mode: \${p.globalMode}  ·  pos: (\${p.pos.x}, \${p.pos.y})\`;
      }
      suppressNextClick = true;
      setTimeout(() => { suppressNextClick = false; }, 0);
    }
    nodeMove = null;
  }
  if (drag && drag.moved) {
    suppressNextClick = true;
    setTimeout(() => { suppressNextClick = false; }, 0);
  }
  drag = null;
  vp.classList.remove('dragging');
});
vp.addEventListener('wheel', (ev) => {
  const ta = ev.target && ev.target.closest && ev.target.closest('textarea');
  if (ta && (document.activeElement === ta || ta.scrollHeight > ta.clientHeight)) return;
  ev.preventDefault();
  zoomAt(wheelZoomFactor(ev), ev.clientX, ev.clientY);
}, { passive: false });

document.getElementById('zoom-in').addEventListener('click', () => {
  const r = vp.getBoundingClientRect();
  zoomAt(1.12, r.left + visibleViewportWidth() / 2, r.top + r.height / 2);
});
document.getElementById('zoom-out').addEventListener('click', () => {
  const r = vp.getBoundingClientRect();
  zoomAt(1 / 1.12, r.left + visibleViewportWidth() / 2, r.top + r.height / 2);
});
document.getElementById('zoom-pct').addEventListener('click', () => {
  const r = vp.getBoundingClientRect();
  zoomAt(1 / state.scale, r.left + visibleViewportWidth() / 2, r.top + r.height / 2);
});
document.getElementById('zoom-fit').addEventListener('click', fitToScreen);

// Visual Ctrl-held cue + keyboard shortcuts
function syncCtrlCursor(ev) {
  document.body.classList.toggle('ctrl-move', Boolean(ev.ctrlKey || ev.metaKey));
}
window.addEventListener('keydown', (ev) => {
  syncCtrlCursor(ev);
  if (ev.target && ['INPUT', 'TEXTAREA'].includes(ev.target.tagName)) {
    if (ev.key === 'Escape' && ev.target.classList.contains('card-feedback')) ev.target.blur();
    return;
  }
  if (ev.key === 'Escape') {
    if (modal.open) closeLightbox();
    else if (state.selected) closeInspector();
  } else if (ev.key === '+' || ev.key === '=') {
    const r = vp.getBoundingClientRect();
    zoomAt(1.12, r.left + visibleViewportWidth() / 2, r.top + r.height / 2);
  } else if (ev.key === '-') {
    const r = vp.getBoundingClientRect();
    zoomAt(1 / 1.12, r.left + visibleViewportWidth() / 2, r.top + r.height / 2);
  } else if (ev.key === '0') {
    fitToScreen();
  } else if (ev.key === '[' && state.selected) {
    setInspectorWidth(state.inspWidth - 80);
  } else if (ev.key === ']' && state.selected) {
    setInspectorWidth(state.inspWidth + 80);
  }
});
window.addEventListener('keyup', syncCtrlCursor);
window.addEventListener('blur', () => document.body.classList.remove('ctrl-move'));

window.addEventListener('resize', () => {
  if (state.selected) setInspectorWidth(state.inspWidth);
});

setInspectorWidth(state.inspWidth);
updateFeedbackUi();
renderStaticPanels();
renderNodes();
renderEdges();
fitToScreen();
if (location.hash === '#gallery') setTab('gallery');
else if (location.hash === '#images') setNodeStyle('image');
</script>
</body>
</html>
`;

  fs.writeFileSync(path.join(designRoot, 'map.html'), html);
}
