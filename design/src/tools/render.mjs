// PNG renders with a local headless Chromium. Two passes per page: dump the
// DOM to read the measured height (tools/measure.js), then screenshot at
// that height so the full screen is visible.
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { execFile } from 'node:child_process';
import { pathToFileURL } from 'node:url';

export function findChrome() {
  if (process.env.CHROME && fs.existsSync(process.env.CHROME)) return process.env.CHROME;
  const pw = path.join(os.homedir(), '.cache', 'ms-playwright');
  if (fs.existsSync(pw)) {
    for (const d of fs.readdirSync(pw).sort().reverse()) {
      for (const rel of ['chrome-linux/headless_shell', 'chrome-headless-shell-linux64/chrome-headless-shell', 'chrome-linux/chrome', 'chrome-linux64/chrome']) {
        const f = path.join(pw, d, rel);
        if (fs.existsSync(f)) return f;
      }
    }
  }
  for (const name of ['chromium', 'chromium-browser', 'google-chrome', 'google-chrome-stable']) {
    for (const dir of (process.env.PATH ?? '').split(path.delimiter)) {
      const f = path.join(dir, name);
      if (fs.existsSync(f)) return f;
    }
  }
  return null;
}

function run(chrome, args) {
  return new Promise((resolve, reject) => {
    execFile(chrome, args, { maxBuffer: 64 * 1024 * 1024, timeout: 60000 }, (err, stdout, stderr) => {
      if (err) reject(new Error(`${err.message}\n${stderr}`));
      else resolve(stdout);
    });
  });
}

const BASE = ['--headless', '--no-sandbox', '--disable-gpu', '--hide-scrollbars', '--force-device-scale-factor=1', '--allow-file-access-from-files', '--run-all-compositor-stages-before-draw', '--virtual-time-budget=4000'];

async function renderOne(chrome, dist, job, tmp) {
  const url = pathToFileURL(path.join(dist, job.html)).href;
  let height = job.height;
  if (!job.fit) {
    const dom = await run(chrome, [...BASE, `--user-data-dir=${tmp}`, `--window-size=${job.width},${job.height}`, '--dump-dom', url]);
    const m = dom.match(/data-render-height="(\d+)"/);
    if (m) height = Math.max(job.height, Math.min(Number(m[1]), 8000));
  }
  const out = path.isAbsolute(job.png) ? job.png : path.join(dist, job.png);
  fs.mkdirSync(path.dirname(out), { recursive: true });
  await run(chrome, [...BASE, `--user-data-dir=${tmp}`, `--window-size=${job.width},${height}`, `--screenshot=${out}`, url]);
}

export async function renderAll(chrome, dist, jobs, parallel = Math.max(2, Math.min(6, os.cpus().length - 1))) {
  const queue = [...jobs];
  const workers = Array.from({ length: parallel }, async (_, i) => {
    const tmp = fs.mkdtempSync(path.join(os.tmpdir(), `stitch-render-${i}-`));
    try {
      while (queue.length) {
        const job = queue.shift();
        try {
          await renderOne(chrome, dist, job, tmp);
        } catch (e) {
          console.error(`render: ${job.html}: ${e.message.split('\n')[0]}`);
          process.exitCode = 1;
        }
      }
    } finally {
      fs.rmSync(tmp, { recursive: true, force: true });
    }
  });
  await Promise.all(workers);
}
