import { required } from '../_shared/backend.ts';
import { renewGoogleAccess, VaultEmpty, VaultKeyError } from '../_shared/google-vault.mjs';
import { googleVault } from '../_shared/google-vault-store.ts';
import { GoogleClientError, GoogleRevoked } from '../_shared/google-session.mjs';

Deno.serve(async (request: Request) => {
  const origin = new URL(Deno.env.get('APP_URL') || 'https://bedspace.thepercentagecompany.com').origin;
  const headers = { 'Access-Control-Allow-Origin': origin,
    'Access-Control-Allow-Headers': 'authorization, apikey, content-type, x-client-info',
    'Access-Control-Allow-Methods': 'POST, OPTIONS', 'Content-Type': 'application/json', 'Cache-Control': 'no-store' };
  const reply = (body: unknown, status = 200) => new Response(JSON.stringify(body), { status, headers });
  if (request.method === 'OPTIONS') return new Response(null, { headers });
  if (request.method !== 'POST') return reply({ error: 'Method not allowed' }, 405);
  if (request.headers.get('origin') && request.headers.get('origin') !== origin) return reply({ error: 'Origin not allowed' }, 403);
  try {
    const auth = await fetch(`${required('SUPABASE_URL')}/auth/v1/user`, {
      headers: { apikey: required('SUPABASE_ANON_KEY'), Authorization: request.headers.get('authorization') || '' },
      signal: AbortSignal.timeout(10000),
    });
    if (!auth.ok) return reply({ error: 'Sign in to restore your Google connection.' }, 401);
    const user = await auth.json();
    if (!user.email || !user.email_confirmed_at) return reply({ error: 'A verified account is required.' }, 403);
    const clientId = Deno.env.get('GOOGLE_OAUTH_CLIENT_ID');
    const clientSecret = Deno.env.get('GOOGLE_OAUTH_CLIENT_SECRET');
    if (!clientId || !clientSecret) return reply({ error: 'Automatic Google reconnection has not been configured.' }, 503);
    const input = await request.json().catch(() => ({}));
    const supplied = input.refresh_token;
    if (supplied !== undefined && (typeof supplied !== 'string' || !supplied || supplied.length > 4096)) {
      return reply({ error: 'Reconnect Google and try again.' }, 400);
    }
    // A token is only sent once, right after Google consent (or by an older
    // app version); it is saved here and never returned to the browser.
    return reply(await renewGoogleAccess({ owner: user.id, email: user.email, refreshToken: supplied,
      key: await googleVault.key(), load: googleVault.load, save: googleVault.save, clientId, clientSecret }));
  } catch (error) {
    // The reason goes to the function logs (never tokens or secrets).
    console.error('refresh-google-session failed:', (error as Error)?.message ?? error);
    if (error instanceof VaultKeyError || error instanceof GoogleClientError) {
      return reply({ error: 'Automatic Google renewal is not configured correctly on the server.', code: 'config' }, 503);
    }
    if (error instanceof VaultEmpty) return reply({ error: error.message, code: 'google_reconnect' }, 400);
    // Google refused the saved token: only reconnecting helps.
    if (error instanceof GoogleRevoked) return reply({ error: error.message, code: 'google_reconnect' }, 410);
    // Temporary (Google or network trouble): the app retries on its own.
    // Never return Google response bodies, client secrets or refresh tokens.
    return reply({ error: 'Could not renew Google access right now.', code: 'retry' }, 502);
  }
});
