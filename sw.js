/* WebMPP offline-first PWA Service Worker */
const CACHE = 'webmpp-v1.0.0';
const CORE_ASSETS = [
  './',
  './index.html',
  './app-icon.png',
  './manifest.webmanifest',
  './assets/styles.css',
  './assets/core.js',
  './assets/parser.js',
  './assets/views.js',
  './assets/interactions.js',
  './assets/export.js',
  './assets/bridge.js',
  './assets/app.js',
  './assets/wasm-worker.js',
  './assets/vendor/wasi/index.js',
  './assets/vendor/wasi/wasi.js',
  './assets/vendor/wasi/wasi_defs.js',
  './assets/vendor/wasi/fs_mem.js',
  './assets/vendor/wasi/fs_opfs.js',
  './assets/vendor/wasi/fd.js',
  './assets/vendor/wasi/debug.js',
  './assets/vendor/wasi/strace.js',
  './samples/Mobile-App-Launch.xml',
  './wasm/xml2mpp.wasm'
];

self.addEventListener('install', (event) => {
  event.waitUntil(
    caches.open(CACHE)
      .then((cache) => Promise.allSettled(CORE_ASSETS.map((u) => cache.add(u))))
      .then(() => self.skipWaiting())
  );
});

self.addEventListener('activate', (event) => {
  event.waitUntil(
    caches.keys()
      .then((keys) => Promise.all(keys.filter((k) => k !== CACHE).map((k) => caches.delete(k))))
      .then(() => self.clients.claim())
  );
});

self.addEventListener('fetch', (event) => {
  if (event.request.method !== 'GET') return;
  event.respondWith(
    caches.match(event.request).then((cached) => {
      const network = fetch(event.request).then((resp) => {
        if (resp && resp.ok && resp.type === 'basic') {
          const clone = resp.clone();
          caches.open(CACHE).then((c) => c.put(event.request, clone)).catch(() => {});
        }
        return resp;
      }).catch(() => cached);
      return cached || network;
    })
  );
});
