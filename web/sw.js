// Stamped with the bundle digest at deploy time so every build installs a new
// worker and removes the previous cache on activate.
const CACHE_NAME = 'foodsavr-pwa-__BUILD_ID__';
const APP_SHELL = [
  './',
  'index.html',
  'manifest.json',
  'favicon.png',
  'icons/Icon-192.png',
  'icons/Icon-512.png',
  'icons/Icon-maskable-192.png',
  'icons/Icon-maskable-512.png',
];

self.addEventListener('install', (event) => {
  event.waitUntil(
    caches
      .open(CACHE_NAME)
      .then((cache) =>
        Promise.allSettled(
          APP_SHELL.map((asset) =>
            fetch(new Request(asset, { cache: 'reload' })).then((response) => {
              if (response.ok) return cache.put(asset, response);
            }),
          ),
        ),
      ),
  );
});

// A new worker waits until the page asks it to take over, so the update lands
// when the user accepts the in-app Refresh banner. A Flutter release bundle
// cannot swap itself in place, so activating early would leave the open tab
// running the previous bundle against the new assets.
self.addEventListener('message', (event) => {
  if (event.data && event.data.type === 'SKIP_WAITING') {
    self.skipWaiting();
  }
});

self.addEventListener('activate', (event) => {
  event.waitUntil(
    caches
      .keys()
      .then((keys) =>
        Promise.all(
          keys
            .filter((key) => key.startsWith('foodsavr-pwa-') && key !== CACHE_NAME)
            .map((key) => caches.delete(key)),
        ),
      )
      .then(() => self.clients.claim()),
  );
});

function shouldCache(request, response) {
  if (!response || response.status !== 200 || response.type !== 'basic') {
    return false;
  }
  const url = new URL(request.url);
  // A query string is a cache buster: the release poll adds ?check=<epoch>
  // every 30 s, and caching each variant grows the cache without bound (#973).
  if (url.search) {
    return false;
  }
  const contentType = (response.headers.get('content-type') || '').toLowerCase();
  const path = url.pathname;
  const isScript =
    request.destination === 'script' ||
    request.destination === 'worker' ||
    /\.(m?js|wasm)$/i.test(path);
  // Hosting rewrites unknown paths to index.html with HTTP 200. Caching that
  // HTML as a script leaves the next visit with no Flutter root (#705).
  if (isScript) {
    return (
      !contentType.includes('text/html') &&
      (contentType.includes('javascript') ||
        contentType.includes('ecmascript') ||
        contentType.includes('wasm') ||
        contentType.includes('octet-stream') ||
        contentType === '')
    );
  }
  return true;
}

function isChannelDesignSurface(pathname) {
  return (
    pathname === '/design' ||
    pathname.startsWith('/design/') ||
    pathname === '/widgetbook' ||
    pathname.startsWith('/widgetbook/')
  );
}

self.addEventListener('fetch', (event) => {
  const { request } = event;
  if (request.method !== 'GET') return;

  const url = new URL(request.url);
  if (url.origin !== self.location.origin) return;
  // Design pages and the static Widgetbook catalog are not part of the app shell.
  if (isChannelDesignSurface(url.pathname)) return;

  event.respondWith(
    fetch(request, { cache: 'no-cache' })
      .then((response) => {
        if (shouldCache(request, response)) {
          const clone = response.clone();
          caches.open(CACHE_NAME).then((cache) => cache.put(request, clone));
        }
        return response;
      })
      .catch(async () => {
        const cached = await caches.match(request);
        if (cached) return cached;
        if (request.mode === 'navigate') {
          return (
            (await caches.match('index.html')) || (await caches.match('./'))
          );
        }
        return Response.error();
      }),
  );
});
