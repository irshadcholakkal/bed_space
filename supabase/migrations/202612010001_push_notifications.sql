-- Push notifications: daily reminders (rent due/overdue, bookings, membership)
-- sent to the owner's phones and computers, even when the app is closed.
-- Only the push-notifications Edge Function (service role) reads or writes
-- these tables; the app talks to the function.

create table if not exists public.push_subscriptions (
  endpoint text primary key,
  owner_id uuid not null references auth.users(id) on delete cascade,
  p256dh text not null,
  auth text not null,
  user_agent text,
  created_at timestamptz not null default now(),
  last_success_at timestamptz
);
create index if not exists push_subscriptions_owner on public.push_subscriptions(owner_id);

create table if not exists public.notification_settings (
  owner_id uuid primary key references auth.users(id) on delete cascade,
  enabled boolean not null default true,
  -- Start reminding this many days before a rent is due.
  days_before integer not null default 3 check (days_before between 0 and 14),
  -- Local hour (0-23) for the daily summary, in time_zone.
  send_hour integer not null default 9 check (send_hour between 0 and 23),
  time_zone text not null default 'Asia/Dubai',
  -- Local date of the last summary, so each owner gets at most one a day.
  last_sent_on date,
  last_error text,
  updated_at timestamptz not null default now()
);

alter table public.push_subscriptions enable row level security;
alter table public.notification_settings enable row level security;
revoke all on public.push_subscriptions, public.notification_settings from public, anon, authenticated;
grant select, insert, update, delete on public.push_subscriptions, public.notification_settings to service_role;

create extension if not exists pg_cron;
create extension if not exists pg_net;

-- Every hour, ask the function to send the summaries that are due. It needs
-- two Vault secrets: notifications_cron_secret (same value as the
-- NOTIFICATIONS_CRON_SECRET function secret) and a project URL, either
-- notifications_project_url or the backups' workspace_backup_project_url.
select cron.unschedule('push-notifications')
  where exists (select 1 from cron.job where jobname = 'push-notifications');
select cron.schedule('push-notifications', '5 * * * *', $job$
  with settings as (
    select
      coalesce(
        (select decrypted_secret from vault.decrypted_secrets where name = 'notifications_project_url'),
        (select decrypted_secret from vault.decrypted_secrets where name = 'workspace_backup_project_url')
      ) as project_url,
      (select decrypted_secret from vault.decrypted_secrets
       where name = 'notifications_cron_secret') as secret
  )
  select net.http_post(
    url := rtrim(s.project_url, '/') || '/functions/v1/push-notifications',
    headers := jsonb_build_object('Content-Type', 'application/json', 'x-notifications-secret', s.secret),
    body := jsonb_build_object('action', 'send_due'),
    timeout_milliseconds := 140000
  )
  from settings s
  where s.project_url is not null and s.secret is not null;
$job$);

notify pgrst, 'reload schema';
