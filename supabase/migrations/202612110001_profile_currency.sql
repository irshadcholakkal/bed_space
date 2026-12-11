-- The currency the owner keeps their books in (rent, payments, expenses,
-- receipts and reminders). ISO 4217 code; existing workspaces stay in AED.
-- Bedspace's own membership prices are unaffected.
alter table public.profiles
  add column if not exists currency text not null default 'AED'
  check (currency ~ '^[A-Z]{3}$');

notify pgrst, 'reload schema';
