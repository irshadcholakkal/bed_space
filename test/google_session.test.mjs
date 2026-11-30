import test from 'node:test';
import assert from 'node:assert/strict';
import { refreshGoogleAccess, GoogleRevoked, GoogleClientError } from '../supabase/functions/_shared/google-session.mjs';
const scope = 'https://www.googleapis.com/auth/spreadsheets https://www.googleapis.com/auth/drive.file';
const base = { refreshToken: 'saved-refresh', email: 'owner@example.com', clientId: 'client-id', clientSecret: 'server-secret' };
function fixture(overrides = {}, fail = false) {
  let calls = 0;
  return async (url, options) => {
    calls++;
    if (calls === 1) {
      assert.equal(String(url), 'https://oauth2.googleapis.com/token');
      assert.equal(options.body.get('grant_type'), 'refresh_token');
      assert.equal(options.body.get('refresh_token'), 'saved-refresh');
      assert.equal(options.body.get('client_secret'), 'server-secret');
      return Response.json(fail ? { error: 'invalid_grant' } : { access_token: 'renewed', refresh_token: 'rotated' }, { status: fail ? 400 : 200 });
    }
    assert.equal(new URL(url).searchParams.get('access_token'), 'renewed');
    return Response.json({ email: 'owner@example.com', aud: 'client-id', expires_in: '3500', scope, ...overrides });
  };
}
test('Renews access and returns only tokens, after validating owner and scopes', async () => {
  assert.deepEqual(await refreshGoogleAccess({ ...base, fetcher: fixture() }), { access_token: 'renewed', refresh_token: 'rotated' });
});
for (const [label, info] of [
  ['different account', { email: 'other@example.com' }],
  ['different client', { aud: 'other-client' }],
  ['missing scope', { scope: 'openid email' }],
  ['expired token', { expires_in: '30' }],
  ['missing expiry', { expires_in: undefined }],
]) {
  test(`Rejects ${label}`, async () => {
    await assert.rejects(refreshGoogleAccess({ ...base, fetcher: fixture(info) }));
  });
}
test('Revoked Google consent requires reconnection', async () => {
  await assert.rejects(refreshGoogleAccess({ ...base, fetcher: fixture({}, true) }), GoogleRevoked);
});
test('A Google outage is not reported as revoked, so the app retries', async () => {
  const fetcher = async () => Response.json({ error: 'backend_error' }, { status: 503 });
  await assert.rejects(refreshGoogleAccess({ ...base, fetcher }), (error) => !(error instanceof GoogleRevoked));
});
test('A wrong server OAuth client is reported as a setup problem with its code', async () => {
  for (const code of ['invalid_client', 'unauthorized_client']) {
    const fetcher = async () => Response.json({ error: code }, { status: 401 });
    await assert.rejects(refreshGoogleAccess({ ...base, fetcher }),
      (error) => error instanceof GoogleClientError && error.message.includes(code));
  }
});
test('Other Google failures name the status and code for the logs', async () => {
  const fetcher = async () => Response.json({ error: 'invalid_request' }, { status: 400 });
  await assert.rejects(refreshGoogleAccess({ ...base, fetcher }), /HTTP 400, invalid_request/);
});
