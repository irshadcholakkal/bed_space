import { refreshGoogleAccess } from './google-session.mjs';

/// Google refresh tokens live only on the server, sealed with AES-GCM and bound
/// to their owner so a copied row cannot be opened for another account.
const text = new TextEncoder();
const encode = (bytes) => btoa(String.fromCharCode(...bytes));
const decode = (value) => Uint8Array.from(atob(value), (c) => c.charCodeAt(0));

/// GOOGLE_TOKEN_KEY is missing or not 32 bytes of base64 (a server setup
/// problem, not something the owner can fix by reconnecting).
export class VaultKeyError extends Error {}

export async function vaultKey(base64) {
  let bytes;
  try {
    bytes = decode(String(base64 || '').trim());
  } catch {
    bytes = new Uint8Array();
  }
  if (bytes.length !== 32) {
    throw new VaultKeyError(
      `GOOGLE_TOKEN_KEY must be 32 bytes in base64 (44 characters); this one decodes to ${bytes.length} bytes.`);
  }
  return crypto.subtle.importKey('raw', bytes, 'AES-GCM', false, ['encrypt', 'decrypt']);
}

export async function seal(token, owner, key) {
  const iv = crypto.getRandomValues(new Uint8Array(12));
  const cipher = await crypto.subtle.encrypt(
    { name: 'AES-GCM', iv, additionalData: text.encode(owner) }, key, text.encode(token));
  return `${encode(iv)}.${encode(new Uint8Array(cipher))}`;
}

export async function open(sealed, owner, key) {
  const [iv, cipher] = String(sealed).split('.');
  const plain = await crypto.subtle.decrypt(
    { name: 'AES-GCM', iv: decode(iv), additionalData: text.encode(owner) }, key, decode(cipher));
  return new TextDecoder().decode(plain);
}

export class VaultEmpty extends Error {}

/// The owner's saved refresh token, or VaultEmpty when none was handed over.
export async function savedRefreshToken({ owner, key, load }) {
  const row = await load(owner);
  if (!row?.encrypted_refresh_token) throw new VaultEmpty('Reconnect Google once to enable automatic renewal.');
  return open(row.encrypted_refresh_token, owner, key);
}

/// Renew Google access for the signed-in owner. A `refreshToken` from the
/// client (just after Google consent) is validated, then saved; otherwise the
/// saved one is used. Returns only a short-lived access token, never the
/// refresh token, so the browser has nothing long-lived to keep.
export async function renewGoogleAccess({
  owner, email, refreshToken, key, load, save, clientId, clientSecret, fetcher,
}) {
  const supplied = typeof refreshToken === 'string' && refreshToken.length > 0;
  const current = supplied ? refreshToken : await savedRefreshToken({ owner, key, load });
  const tokens = await refreshGoogleAccess({ refreshToken: current, email, clientId, clientSecret, fetcher });
  const keep = tokens.refresh_token ?? current;
  if (supplied || keep !== current) {
    await save({ owner_id: owner, google_email: email.toLowerCase(),
      encrypted_refresh_token: await seal(keep, owner, key), updated_at: new Date().toISOString() });
  }
  return { access_token: tokens.access_token, stored: true };
}
