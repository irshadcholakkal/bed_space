// Replaced with a content-derived version by scripts/prepare_pwa.mjs.
const ROOT = new URL('./', self.location.href);
const CACHE_PREFIX = ROOT.pathname === '/' ? 'bed-space-' : 'bed-space-app-';
const CACHE = `${CACHE_PREFIX}__PWA_VERSION__`;
const SHELL = new URL('index.html', ROOT).href;
// This release's version, app version, notes and "required" flag, saved at
// install so the app can show what it is running and what an update brings.
const RELEASE = new URL('__bedspace_release__', ROOT).href;
self.addEventListener('message', (event) => {
  if (event.data?.type === 'SKIP_WAITING') self.skipWaiting();
  if (event.data?.type === 'GET_RELEASE' && event.ports?.[0]) {
    event.waitUntil((async () => {
      let release = null;
      try {
        const saved = await (await caches.open(CACHE)).match(RELEASE);
        release = saved ? await saved.json() : null;
      } catch (_) { /* Answer without details when storage is unavailable. */ }
      event.ports[0].postMessage(release);
    })());
  }
});

async function isAppShell(response) {
  return response?.ok &&
    response.headers.get('content-type')?.includes('text/html') &&
    (await response.clone().text()).includes('flutter_bootstrap.js');
}

function navigationShell(response) {
  // Cached index.html may have followed a host canonical redirect. Returning
  // that response directly to a manual-redirect navigation can cause ERR_FAILED.
  const headers = new Headers(response.headers);
  headers.delete('content-encoding');
  headers.delete('content-length');
  headers.set('Cache-Control', 'no-store');
  return new Response(response.body, { status: 200, headers });
}

self.addEventListener('install', (event) => {
  event.waitUntil((async () => {
    const response = await fetch(new URL('pwa-precache.json', ROOT), { cache: 'no-store' });
    if (!response.ok) throw new Error('Missing release precache manifest');
    const manifest = await response.json();
    const { version, files } = manifest;
    if (CACHE !== `${CACHE_PREFIX}${version}`) throw new Error('Release changed during installation; retry later');
    // Download and validate everything before writing the new release cache.
    // SPA hosts can return HTML with status 200 for a missing JS/WASM asset.
    const entries = await Promise.all(files.map(async (file) => {
      const url = new URL(file, ROOT).href;
      const asset = await fetch(url, { cache: 'no-store' });
      if (!asset.ok ||
          (file === 'index.html' && !(await isAppShell(asset))) ||
          (!file.endsWith('.html') && asset.headers.get('content-type')?.includes('text/html'))) {
        throw new Error(`Invalid release asset: ${file}`);
      }
      return [url, asset];
    }));
    const cache = await caches.open(CACHE);
    await Promise.all(entries.map(([url, asset]) => cache.put(url, asset)));
    await cache.put(RELEASE, new Response(JSON.stringify({
      version,
      app_version: manifest.app_version || '',
      force: manifest.force === true,
      notes: Array.isArray(manifest.notes) ? manifest.notes : [],
    }), { headers: { 'Content-Type': 'application/json' } }));
    // A first install starts straight away. An update waits until the person
    // chooses "Update" (or the release is required), so nobody loses a form
    // they are filling in to a sudden reload. The app applies a waiting
    // update by itself the next time it is opened.
    if (!self.registration?.active) await self.skipWaiting();
  })());
});

self.addEventListener('activate', (event) => {
  event.waitUntil((async () => {
    const names = await caches.keys();
    await Promise.all(names.filter((name) => name.startsWith(CACHE_PREFIX) && name !== CACHE)
      .map((name) => caches.delete(name)));
    await self.clients.claim();
  })());
});

self.addEventListener('fetch', (event) => {
  const url = new URL(event.request.url);
  // Cache only the public app files listed by the build, never Google API data.
  if (event.request.method !== 'GET' || url.origin !== ROOT.origin ||
      !url.pathname.startsWith(ROOT.pathname)) return;
  event.respondWith((async () => {
    if (event.request.mode === 'navigate') {
      try {
        const cache = await caches.open(CACHE);
        const cached = await cache.match(SHELL);
        if (await isAppShell(cached)) return navigationShell(cached);
      } catch (_) { /* Storage may be unavailable in private/restricted browsers. */ }
      // Keep the browser's callback URL intact, but fetch the root shell when
      // the local cache was evicted. Deep URLs need not exist on the host.
      try {
        const shell = await fetch(new URL('./', ROOT), { cache: 'no-store' });
        if (await isAppShell(shell)) return navigationShell(shell);
      } catch (_) { /* Offer a useful response when the device is offline. */ }
      return new Response('Bedspace is unavailable offline. Reconnect and reload to open your workspace.',
        { status: 503, headers: { 'Content-Type': 'text/plain; charset=utf-8', 'Cache-Control': 'no-store' } });
    }
    try {
      const cache = await caches.open(CACHE);
      const cached = await cache.match(event.request);
      if (cached) return cached;
    } catch (_) { /* A cache failure must not block online app assets. */ }
    return fetch(event.request);
  })());
});

// Push notifications: daily reminders sent by the push-notifications function.
self.addEventListener('push', (event) => {
  let message = {};
  try {
    message = event.data ? event.data.json() : {};
  } catch (_) {
    message = { body: event.data ? event.data.text() : '' };
  }
  const url = new URL(message.url || 'notifications', ROOT).href;
  event.waitUntil(self.registration.showNotification(message.title || 'Bedspace', {
    body: message.body || 'You have reminders waiting.',
    icon: new URL('icons/Icon-192.png', ROOT).href,
    badge: new URL('icons/Icon-maskable-192.png', ROOT).href,
    tag: message.tag || 'bedspace',
    renotify: true,
    data: { url },
  }));
});

// Tapping a notification opens the app (or the open tab) at its page.
self.addEventListener('notificationclick', (event) => {
  event.notification.close();
  const url = event.notification.data?.url || ROOT.href;
  event.waitUntil((async () => {
    const windows = await self.clients.matchAll({ type: 'window', includeUncontrolled: true });
    for (const client of windows) {
      if (new URL(client.url).origin !== ROOT.origin) continue;
      await client.focus();
      if ('navigate' in client) await client.navigate(url).catch(() => {});
      return;
    }
    await self.clients.openWindow(url);
  })());
});
