import { database, required } from './backend.ts';
import { savedRefreshToken, vaultKey } from './google-vault.mjs';

type Connection = { owner_id: string; google_email: string; encrypted_refresh_token: string; updated_at: string };

export const googleVault = {
  key: () => vaultKey(required('GOOGLE_TOKEN_KEY')),
  async load(owner: string): Promise<Connection | undefined> {
    const [row] = await database(`google_connections?${new URLSearchParams({ owner_id: `eq.${owner}` })}`);
    return row;
  },
  async save(row: Connection) {
    await database('google_connections?on_conflict=owner_id', {
      method: 'POST', body: JSON.stringify(row),
      headers: { Prefer: 'resolution=merge-duplicates,return=minimal' },
    });
  },
};

/// The owner's server-held refresh token, for functions that act on their behalf.
export async function ownerRefreshToken(owner: string): Promise<string> {
  return savedRefreshToken({ owner, key: await googleVault.key(), load: googleVault.load });
}
