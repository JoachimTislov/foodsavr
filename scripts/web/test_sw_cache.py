#!/usr/bin/env python3
"""Behavioral tests for the cache decisions of web/sw.js (#973).

The worker runs in Node with mocked caches and fetch, and the fetch handler is
driven the way a browser drives it, so the release poll's query string is
proven to add no cache entry per poll.
"""

from __future__ import annotations

import json
import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
SW = ROOT / "web" / "sw.js"

ORIGIN = "https://example.test"

HARNESS = r"""
'use strict';
const fs = require('fs');
const vm = require('vm');

// One exchange per line of stdin JSON: {request: {...}, response: {...}}.
const exchanges = JSON.parse(fs.readFileSync(0, 'utf8'));
const source = fs.readFileSync(process.argv[2], 'utf8');

const puts = [];
const cache = {
  put: (request) => {
    puts.push(typeof request === 'string' ? request : request.url);
    return Promise.resolve();
  },
  match: () => Promise.resolve(undefined),
};
const caches = {
  open: () => Promise.resolve(cache),
  keys: () => Promise.resolve([]),
  delete: () => Promise.resolve(true),
  match: () => Promise.resolve(undefined),
};

const listeners = {};
const self = {
  addEventListener: (type, listener) => {
    listeners[type] = listener;
  },
  location: { origin: exchanges[0].origin },
  skipWaiting: () => Promise.resolve(),
  clients: { claim: () => Promise.resolve() },
};

let nextResponse = null;
const fetch = () => Promise.resolve(nextResponse);

function makeResponse(spec) {
  return {
    status: spec.status === undefined ? 200 : spec.status,
    type: spec.type || 'basic',
    headers: {
      get: (name) => (name.toLowerCase() === 'content-type' ? spec.contentType || '' : null),
    },
    clone: () => makeResponse(spec),
  };
}

const sandbox = {
  self,
  caches,
  fetch,
  URL,
  Promise,
  console,
  Request: function Request() {},
  Response: { error: () => ({}) },
};
vm.runInNewContext(source, sandbox);

(async () => {
  const results = [];
  for (const exchange of exchanges) {
    nextResponse = makeResponse(exchange.response);
    const request = {
      url: exchange.request.url,
      method: exchange.request.method || 'GET',
      destination: exchange.request.destination || '',
      mode: exchange.request.mode || 'same-origin',
      headers: { get: () => null },
    };
    let responded = null;
    puts.length = 0;
    listeners.fetch({ request, respondWith: (promise) => { responded = promise; } });
    if (responded) await responded;
    // The cache put hangs off an unawaited caches.open() chain; let it settle.
    await new Promise((resolve) => setImmediate(resolve));
    await new Promise((resolve) => setImmediate(resolve));
    results.push({ url: request.url, cached: puts.slice(), handled: responded !== null });
  }
  process.stdout.write(JSON.stringify(results));
})().catch((error) => {
  console.error(error);
  process.exit(1);
});
"""


@unittest.skipUnless(shutil.which("node"), "node is required to execute web/sw.js")
class ServiceWorkerCacheTest(unittest.TestCase):
    maxDiff = None

    def run_worker(self, exchanges):
        """Drive sw.js's fetch handler over the exchanges; report per-request cache puts."""
        for exchange in exchanges:
            exchange.setdefault("origin", ORIGIN)
        with tempfile.TemporaryDirectory() as tmp:
            harness = Path(tmp) / "harness.js"
            harness.write_text(HARNESS)
            result = subprocess.run(
                ["env", "-u", "LD_LIBRARY_PATH", shutil.which("node"), str(harness), str(SW)],
                input=json.dumps(exchanges),
                text=True,
                capture_output=True,
                timeout=60,
                check=False,
            )
        self.assertEqual(result.returncode, 0, result.stderr)
        return json.loads(result.stdout)

    def poll(self, path, epoch, content_type="application/json"):
        return {
            "request": {"url": f"{ORIGIN}{path}?check={epoch}"},
            "response": {"status": 200, "type": "basic", "contentType": content_type},
        }

    def test_release_poll_query_string_adds_no_cache_entry(self):
        # The update monitor polls /release.json?check=<epoch> every 30 s; each
        # distinct query string must not become a cache entry (#973).
        exchanges = [self.poll("/app/release.json", epoch) for epoch in range(1, 11)]
        results = self.run_worker(exchanges)
        self.assertEqual([entry["cached"] for entry in results], [[]] * 10)

    def test_query_string_request_is_not_cached_even_for_scripts(self):
        exchanges = [
            {
                "request": {
                    "url": f"{ORIGIN}/app/main.dart.js?check=1",
                    "destination": "script",
                },
                "response": {"status": 200, "type": "basic", "contentType": "application/javascript"},
            },
        ]
        results = self.run_worker(exchanges)
        self.assertEqual(results[0]["cached"], [])

    def test_queryless_script_is_still_cached(self):
        # Control: the harness detects caching, so the poll test above is not
        # vacuously green because shouldCache refuses everything.
        url = f"{ORIGIN}/app/main.dart.js"
        exchanges = [
            {
                "request": {"url": url, "destination": "script"},
                "response": {"status": 200, "type": "basic", "contentType": "application/javascript"},
            },
        ]
        results = self.run_worker(exchanges)
        self.assertEqual(results[0]["cached"], [url])

    def test_queryless_navigation_is_still_cached(self):
        url = f"{ORIGIN}/app/"
        exchanges = [
            {
                "request": {"url": url, "mode": "navigate"},
                "response": {"status": 200, "type": "basic", "contentType": "text/html"},
            },
        ]
        results = self.run_worker(exchanges)
        self.assertEqual(results[0]["cached"], [url])

    def test_channel_design_and_widgetbook_are_not_handled_by_the_app_worker(self):
        exchanges = [
            {
                "request": {"url": f"{ORIGIN}/design/map.html", "mode": "navigate"},
                "response": {"status": 200, "type": "basic", "contentType": "text/html"},
            },
            {
                "request": {"url": f"{ORIGIN}/widgetbook/", "mode": "navigate"},
                "response": {"status": 200, "type": "basic", "contentType": "text/html"},
            },
        ]
        results = self.run_worker(exchanges)
        self.assertEqual([entry["cached"] for entry in results], [[], []])
        self.assertEqual([entry["handled"] for entry in results], [False, False])


if __name__ == "__main__":
    unittest.main()
