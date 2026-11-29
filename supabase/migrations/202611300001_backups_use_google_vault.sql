-- Backups now use the owner's Google connection in public.google_connections
-- (the shared server vault) instead of keeping their own copy of the token.
-- The column stays for older function versions but is no longer required,
-- and existing copies are removed.
alter table public.workspace_backups
  alter column encrypted_refresh_token drop not null;

update public.workspace_backups set encrypted_refresh_token = null;
