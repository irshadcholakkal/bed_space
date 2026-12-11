import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { runInNewContext } from 'node:vm';

const shell = () => new Response('<html><script src="flutter_bootstrap.js"></script></html>',
  { headers: { 'Content-Type': 'text/html' } });
function worker(fetcher, cached, scope = '/', cacheUnavailable = false) {
  const events = {};
  const stored = new Map(cached ? [[`https://example.com${scope}index.html`, cached]] : []);
  const cache = { match: async (url) => stored.get(url), put: async (url, value) => stored.set(url, value) };
  runInNewContext(readFileSync(new URL('../web/pwa-sw.js', import.meta.url), 'utf8')
    .replace('__PWA_VERSION__', 'test'), {
    self: { skipWaiting: async () => {}, location: { href: `https://example.com${scope}pwa-sw.js` },
      addEventListener: (name, callback) => { events[name] = callback; } },
    URL, Response, Headers, fetch: fetcher, caches: { open: async () => {
      if (cacheUnavailable) throw new Error('Cache storage unavailable');
      return cache;
    } },
  });
  return {
    stored,
    install() { let result; events.install({ waitUntil: (p) => { result = p; } }); return result; },
    navigate(url = 'https://example.com/auth/callback?code=example') {
      let result;
      events.fetch({ request: { url, method: 'GET', mode: 'navigate' },
        respondWith: (p) => { result = p; } });
      return result;
    },
  };
}

test('Navigation uses the cached release shell without a network request', async () => {
  const w = worker(() => { throw new Error('Unexpected network'); }, shell());
  assert.equal((await w.navigate()).status, 200);
});
test('Redirected cached HTML becomes a fresh navigation response', async () => {
  const cached = shell();
  Object.defineProperty(cached, 'redirected', { value: true });
  const w = worker(() => { throw new Error('Unexpected network'); }, cached);
  const response = await w.navigate();
  assert.equal(response.status, 200);
  assert.equal(response.redirected, false);
  assert.notEqual(response, cached);
  assert.equal(response.headers.get('cache-control'), 'no-store');
  assert.match(await response.text(), /flutter_bootstrap/);
});
test('Unavailable cache storage does not reject callback navigation', async () => {
  const w = worker(async () => shell(), null, '/app/', true);
  const response = await w.navigate('https://example.com/app/?error=server_error');
  assert.equal(response.status, 200);
  assert.match(await response.text(), /flutter_bootstrap/);
});
test('Evicted cache fetches the root shell instead of a missing callback route', async () => {
  const requested = [];
  const w = worker(async (url) => { requested.push(String(url)); return shell(); });
  assert.equal((await w.navigate()).status, 200);
  assert.deepEqual(requested, ['https://example.com/']);
});
test('Cached error page is ignored and recovered online', async () => {
  const w = worker(async () => shell(), new Response('Not Found', { status: 404 }));
  assert.equal((await w.navigate()).status, 200);
});
test('Offline cache loss returns a helpful uncached response', async () => {
  const w = worker(async () => { throw new Error('offline'); });
  const response = await w.navigate();
  assert.equal(response.status, 503);
  assert.match(await response.text(), /Reconnect and reload/);
  assert.equal(response.headers.get('cache-control'), 'no-store');
});
test('A deployment race cannot install another release manifest', async () => {
  const w = worker(async () => Response.json({ version: 'other', files: [] }));
  await assert.rejects(w.install(), /Release changed/);
  assert.equal(w.stored.size, 0);
});
test('A missing JS asset served as HTML cannot poison the release cache', async () => {
  const w = worker(async (url) => String(url).endsWith('pwa-precache.json')
    ? Response.json({ version: 'test', files: ['index.html', 'main.dart.js'] }) : shell());
  await assert.rejects(w.install(), /Invalid release asset: main.dart.js/);
  assert.equal(w.stored.size, 0);
});
test('A complete valid release is cached', async () => {
  const w = worker(async (url) => String(url).endsWith('pwa-precache.json')
    ? Response.json({ version: 'test', files: ['index.html', 'main.dart.js'] })
    : String(url).endsWith('index.html') ? shell()
    : new Response('app()', { headers: { 'Content-Type': 'text/javascript' } }));
  await w.install();
  // Both app files, plus the release details the app shows in Settings.
  assert.equal(w.stored.size, 3);
  const release = [...w.stored.entries()]
    .find(([url]) => String(url).endsWith('__bedspace_release__'));
  assert.ok(release, 'release details are saved');
  assert.equal((await release[1].clone().json()).version, 'test');
});
test('App cache loss fetches /app/ rather than the Next landing page', async () => {
  const requested = [];
  const w = worker(async url => { requested.push(String(url)); return shell(); }, null, '/app/');
  assert.equal((await w.navigate('https://example.com/app/rooms?code=example')).status, 200);
  assert.deepEqual(requested, ['https://example.com/app/']);
});
test('App release installation uses the app scope', async () => {
  const requested = [];
  const w = worker(async url => {
    requested.push(String(url));
    return String(url).endsWith('pwa-precache.json')
      ? Response.json({ version: 'test', files: ['index.html'] }) : shell();
  }, null, '/app/');
  await w.install();
  assert.deepEqual(requested, ['https://example.com/app/pwa-precache.json', 'https://example.com/app/index.html']);
});
