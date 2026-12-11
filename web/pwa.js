// App updates. Only release builds contain the precache manifest, so
// development stays free of caches.
//
// A new release installs in the background and then waits. The app shows
// "Update available" (or a blocking "Update required" when the release is
// marked force), and applies a waiting update by itself the next time it is
// opened. States: idle, checking, available, updating, current, unavailable.
const bedspaceUpdate = { state: 'idle', current: null, available: null };
let bedspaceUpdateListener = null;
let bedspaceRegistration = null;
let bedspaceApplying = false;

function bedspacePublishUpdate() {
  try { bedspaceUpdateListener?.(JSON.stringify(bedspaceUpdate)); } catch (_) { /* App not ready. */ }
}
window.bedspaceUpdateState = () => JSON.stringify(bedspaceUpdate);
window.bedspaceOnUpdate = (listener) => {
  bedspaceUpdateListener = listener;
  bedspacePublishUpdate();
};

/// The release a service worker holds, or null (older workers do not answer).
function bedspaceReleaseOf(worker) {
  if (!worker) return Promise.resolve(null);
  return new Promise((resolve) => {
    const channel = new MessageChannel();
    const timer = setTimeout(() => resolve(null), 3000);
    channel.port1.onmessage = (event) => { clearTimeout(timer); resolve(event.data || null); };
    try { worker.postMessage({ type: 'GET_RELEASE' }, [channel.port2]); } catch (_) { clearTimeout(timer); resolve(null); }
  });
}

async function bedspaceLatestRelease() {
  try {
    const response = await fetch(new URL('pwa-precache.json', document.baseURI), { cache: 'no-store' });
    if (!response.ok) return null;
    const { version, app_version: appVersion, force, notes } = await response.json();
    return { version, app_version: appVersion || '', force: force === true, notes: Array.isArray(notes) ? notes : [] };
  } catch (_) { return null; }
}

async function bedspaceAnnounceWaiting(registration) {
  if (!registration.waiting || !navigator.serviceWorker.controller) return false;
  bedspaceUpdate.available = await bedspaceReleaseOf(registration.waiting) ||
    await bedspaceLatestRelease() || { version: '', app_version: '', force: false, notes: [] };
  bedspaceUpdate.state = 'available';
  bedspacePublishUpdate();
  return true;
}

/// Resolves once [registration] has no worker installing (or after a minute).
function bedspaceInstalled(registration) {
  const worker = registration.installing;
  if (!worker) return Promise.resolve();
  return new Promise((resolve) => {
    const timer = setTimeout(resolve, 60000);
    worker.addEventListener('statechange', () => {
      if (worker.state !== 'installing') { clearTimeout(timer); resolve(); }
    });
  });
}

if ('serviceWorker' in navigator && window.isSecureContext) {
  let controlled = Boolean(navigator.serviceWorker.controller);
  navigator.serviceWorker.addEventListener('controllerchange', () => {
    // Initial installation needs no reload. An applied update replaces the
    // entire running build so it cannot keep requesting old assets.
    if (controlled && !bedspaceApplying) {
      bedspaceApplying = true;
      window.location.reload();
    }
    controlled = true;
  });
  window.addEventListener('load', async () => {
    try {
      const manifest = await fetch(new URL('pwa-precache.json', document.baseURI), { cache: 'no-store' });
      if (!manifest.ok || !manifest.headers.get('content-type')?.includes('json')) {
        bedspaceUpdate.state = 'unavailable';
        bedspacePublishUpdate();
        return;
      }
      await manifest.json();
      const registration = await navigator.serviceWorker.register(new URL('pwa-sw.js', document.baseURI), {
        scope: new URL('./', document.baseURI).href, updateViaCache: 'none' });
      bedspaceRegistration = registration;
      // Opening the app is the safest moment to update: nothing is typed yet.
      if (registration.waiting && navigator.serviceWorker.controller) {
        bedspaceApplying = true;
        bedspaceUpdate.state = 'updating';
        bedspacePublishUpdate();
        registration.waiting.postMessage({ type: 'SKIP_WAITING' });
        return;
      }
      bedspaceUpdate.current = await bedspaceReleaseOf(navigator.serviceWorker.controller || registration.active);
      bedspacePublishUpdate();
      registration.addEventListener('updatefound', () => {
        const worker = registration.installing;
        worker?.addEventListener('statechange', () => {
          if (worker.state === 'installed') bedspaceAnnounceWaiting(registration);
        });
      });
      const checkUpdate = () => registration.update().catch(() => {});
      await checkUpdate();
      window.addEventListener('online', checkUpdate);
      document.addEventListener('visibilitychange', () => {
        if (document.visibilityState === 'visible') checkUpdate();
      });
      window.setInterval(checkUpdate, 60000);
    } catch (error) {
      console.warn('Offline installation unavailable. The app can still run online.', error);
    }
  });
}

/// Asks the server for a newer release. Returns available, latest, offline,
/// unavailable or failed.
async function bedspaceFindRegistration() {
  if (bedspaceRegistration) return bedspaceRegistration;
  try {
    return await navigator.serviceWorker?.getRegistration(new URL('./', document.baseURI).href) || null;
  } catch (_) { return null; }
}

window.bedspaceCheckForUpdate = async () => {
  const registration = await bedspaceFindRegistration();
  if (!registration) return 'unavailable';
  if (!navigator.onLine) return 'offline';
  if (bedspaceUpdate.state === 'available') return 'available';
  bedspaceUpdate.state = 'checking';
  bedspacePublishUpdate();
  try {
    await registration.update();
    await bedspaceInstalled(registration);
    if (await bedspaceAnnounceWaiting(registration)) return 'available';
    bedspaceUpdate.state = 'current';
    bedspacePublishUpdate();
    return 'latest';
  } catch (_) {
    bedspaceUpdate.state = 'idle';
    bedspacePublishUpdate();
    return 'failed';
  }
};

/// Switches to the waiting release; the page reloads when it takes over.
window.bedspaceApplyUpdate = async () => {
  const registration = await bedspaceFindRegistration();
  bedspaceApplying = true;
  bedspaceUpdate.state = 'updating';
  bedspacePublishUpdate();
  if (registration?.waiting) {
    registration.waiting.postMessage({ type: 'SKIP_WAITING' });
    // If the takeover stalls, a reload still lands on the newest release.
    setTimeout(() => window.location.reload(), 10000);
  } else {
    window.location.reload();
  }
  return 'updating';
};

// Original contract, kept for older app code: check for a release and
// reload onto the newest one. Returns updating, or failed when offline or
// unavailable. Offline data is never cleared.
window.bedspaceForceUpdate = async () => {
  if (!navigator.onLine || !navigator.serviceWorker) return 'failed';
  const registration = await bedspaceFindRegistration();
  if (!registration) { window.location.reload(); return 'updating'; }
  try {
    await registration.update();
    if (registration.waiting) return window.bedspaceApplyUpdate();
    if (registration.installing) return 'updating';
    window.location.reload();
    return 'updating';
  } catch (_) { return 'failed'; }
};

// Capture the browser's install event before Flutter starts.
let bedspaceInstallPrompt = null;
window.addEventListener('beforeinstallprompt', (event) => {
  event.preventDefault();
  bedspaceInstallPrompt = event;
});
window.addEventListener('appinstalled', () => { bedspaceInstallPrompt = null; });
window.bedspaceIsInstalled = () => window.matchMedia('(display-mode: standalone)').matches || navigator.standalone === true;
window.bedspaceInstallApp = async () => {
  if (window.bedspaceIsInstalled()) return 'installed';
  if (bedspaceInstallPrompt) {
    const prompt = bedspaceInstallPrompt;
    bedspaceInstallPrompt = null;
    await prompt.prompt();
    return (await prompt.userChoice).outcome === 'accepted' ? 'accepted' : 'dismissed';
  }
  return /iPad|iPhone|iPod/.test(navigator.userAgent) ||
    (navigator.platform === 'MacIntel' && navigator.maxTouchPoints > 1) ? 'manual_ios' : 'manual_browser';
};

// Push notifications. States: on, off, denied, install (iPhone/iPad: add to
// Home Screen first), unsupported.
const bedspaceScope = () => new URL('./', document.baseURI).href;
window.bedspacePushState = async () => {
  const ios = /iPad|iPhone|iPod/.test(navigator.userAgent) ||
    (navigator.platform === 'MacIntel' && navigator.maxTouchPoints > 1);
  if (!('serviceWorker' in navigator) || !('PushManager' in window) || !('Notification' in window)) {
    return ios && !window.bedspaceIsInstalled() ? 'install' : 'unsupported';
  }
  if (Notification.permission === 'denied') return 'denied';
  const registration = await navigator.serviceWorker.getRegistration(bedspaceScope());
  if (!registration) return 'unsupported';
  return (await registration.pushManager.getSubscription()) ? 'on' : 'off';
};
window.bedspaceEnablePush = async (publicKey) => {
  if ((await Notification.requestPermission()) !== 'granted') return '';
  const registration = await navigator.serviceWorker.getRegistration(bedspaceScope()) ||
    await navigator.serviceWorker.ready;
  const base64 = publicKey.replace(/-/g, '+').replace(/_/g, '/');
  const padded = base64 + '='.repeat((4 - (base64.length % 4)) % 4);
  const key = Uint8Array.from(atob(padded), (c) => c.charCodeAt(0));
  const subscription = await registration.pushManager.getSubscription() ||
    await registration.pushManager.subscribe({ userVisibleOnly: true, applicationServerKey: key });
  return JSON.stringify(subscription.toJSON());
};
window.bedspaceDisablePush = async () => {
  const registration = await navigator.serviceWorker.getRegistration(bedspaceScope());
  const subscription = await registration?.pushManager.getSubscription();
  if (!subscription) return '';
  const endpoint = subscription.endpoint;
  await subscription.unsubscribe();
  return endpoint;
};
window.bedspaceTimeZone = () => Intl.DateTimeFormat().resolvedOptions().timeZone || 'Asia/Dubai';
