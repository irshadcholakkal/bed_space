-- Each owner's Google refresh token, sealed by the edge functions with
-- GOOGLE_TOKEN_KEY. Browsers only ever receive short-lived access tokens.
create table public.google_connections (
  owner_id uuid primary key references auth.users(id) on delete cascade,
  google_email text not null,
  encrypted_refresh_token text not null,
  updated_at timestamptz not null default now()
);

alter table public.google_connections enable row level security;
revoke all on public.google_connections from public, anon, authenticated;
grant select, insert, update, delete on public.google_connections to service_role;
