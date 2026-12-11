-- Invited employees get a Bedspace account with a temporary password, which
-- the owner shares with them. The employee must replace it at first sign-in;
-- the temporary password is then cleared. Only the workspace-employees
-- function (service role) can read these columns.
alter table public.workspace_employees
  add column if not exists temp_password text,
  add column if not exists account_id uuid references auth.users(id) on delete set null,
  add column if not exists account_created boolean not null default false;

notify pgrst, 'reload schema';
