import test from 'node:test';
import assert from 'node:assert/strict';
import {
  open, renewGoogleAccess, seal, savedRefreshToken, VaultEmpty, vaultKey, VaultKeyError,
} from '../supabase/functions/_shared/google-vault.mjs';

const owner = '00000000-0000-0000-0000-000000000001';
const scope = 'https://www.googleapis.com/auth/spreadsheets https://www.googleapis.com/auth/drive.file';
const keyText = btoa('01234567890123456789012345678901');

function google({ rotate } = {}) {
  const used = [];
  const fetcher = async (url, options) => {
    if (String(url) === 'https://oauth2.googleapis.com/token') {
      used.push(options.body.get('refresh_token'));
      return Response.json({ access_token: 'access', ...(rotate ? { refresh_token: rotate } : {}) });
    }
    return Response.json({ email: 'owner@example.com', aud: 'client', expires_in: '3500', scope });
  };
  return { used, fetcher };
}

function vault(initial) {
  const rows = new Map(initial ? [[owner, initial]] : []);
  return { rows, load: async (id) => rows.get(id), save: async (row) => { rows.set(row.owner_id, row); } };
}

async function renew(store, key, extra) {
  return renewGoogleAccess({ owner, email: 'Owner@example.com', key, load: store.load, save: store.save,
    clientId: 'client', clientSecret: 'secret', ...extra });
}

test('sealed tokens open only for their owner', async () => {
  const key = await vaultKey(keyText);
  const sealed = await seal('refresh', owner, key);
  assert.ok(!sealed.includes('refresh'));
  assert.equal(await open(sealed, owner, key), 'refresh');
  await assert.rejects(open(sealed, 'someone-else', key));
  await assert.rejects(vaultKey(btoa('short')), VaultKeyError);
  // A hex key (the wrong format) is rejected with a clear reason.
  await assert.rejects(vaultKey('ab'.repeat(32)), /decodes to 48 bytes/);
  // A key with a trailing newline from copy and paste still works.
  await vaultKey(btoa(String.fromCharCode(...new Uint8Array(32))) + '\n');
});

test('a token handed over after consent is saved and never returned', async () => {
  const key = await vaultKey(keyText);
  const store = vault();
  const { fetcher } = google();
  const result = await renew(store, key, { refreshToken: 'from-consent', fetcher });
  assert.deepEqual(result, { access_token: 'access', stored: true });
  const row = store.rows.get(owner);
  assert.equal(row.google_email, 'owner@example.com');
  assert.equal(await savedRefreshToken({ owner, key, load: store.load }), 'from-consent');
});

test('later renewals use the saved token and keep a rotated one', async () => {
  const key = await vaultKey(keyText);
  const store = vault({ encrypted_refresh_token: await seal('saved', owner, key) });
  const { used, fetcher } = google({ rotate: 'rotated' });
  const result = await renew(store, key, { fetcher });
  assert.deepEqual(result, { access_token: 'access', stored: true });
  assert.deepEqual(used, ['saved']);
  assert.equal(await savedRefreshToken({ owner, key, load: store.load }), 'rotated');
});

test('renewing without a saved token asks the owner to reconnect', async () => {
  const key = await vaultKey(keyText);
  await assert.rejects(renew(vault(), key, { fetcher: google().fetcher }), VaultEmpty);
});

test('a rejected token is not saved', async () => {
  const key = await vaultKey(keyText);
  const store = vault();
  const fetcher = async () => Response.json({ error: 'invalid_grant' }, { status: 400 });
  await assert.rejects(renew(store, key, { refreshToken: 'bad', fetcher }));
  assert.equal(store.rows.size, 0);
});
