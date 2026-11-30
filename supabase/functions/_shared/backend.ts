export function required(name: string): string {
  const value = Deno.env.get(name);
  if (!value) throw new Error(`Missing server setting: ${name}`);
  return value;
}

export async function database(path: string, options: RequestInit = {}) {
  const key = required('SUPABASE_SERVICE_ROLE_KEY');
  const response = await fetch(`${required('SUPABASE_URL')}/rest/v1/${path}`, {
    ...options,
    headers: { apikey: key, Authorization: `Bearer ${key}`, 'Content-Type': 'application/json',
      Prefer: 'return=representation', ...options.headers },
  });
  if (!response.ok) {
    // Logged for the function logs; callers show a general message.
    const detail = (await response.text().catch(() => '')).slice(0, 300);
    console.error(`Database request failed (${response.status}) ${path.split('?')[0]}: ${detail}`);
    throw new Error(`Database request failed (${response.status})`);
  }
  const text = await response.text();
  return text ? JSON.parse(text) : null;
}
