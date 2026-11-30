# SaaS account setup

The public Next.js landing page is at `/`; Flutter account screens and the
workspace are at `/app/`. Customers sign in with Google or create an email
account in Supabase and connect Google Sheets and Drive. Both are published
in the same Cloudflare deployment.

For one-month trials, AED 50 monthly / AED 540 annual pricing, membership access
and Paymob test payments, also follow [Paymob setup](PAYMOB_SETUP.md).
Apply its subscription migration before deploying the updated app.

## Supabase

1. Create a Supabase project. In its SQL editor, run
   `supabase/migrations/202611090001_accounts.sql` once before accepting signups.
   Start at [Supabase](https://supabase.com/dashboard). Supabase's
   [Flutter account guide](https://supabase.com/docs/guides/getting-started/tutorials/with-flutter)
   explains project keys, email redirects and row-level security.
2. Enable the email authentication provider and email confirmation. Configure
   production SMTP for customer email delivery.
3. Set the Auth Site URL to `https://bedspace.thepercentagecompany.com/app/` and
   allow that exact URL as a redirect. Keep the old root URL allowed for old
   email links; Next.js forwards those callbacks to the app. Add
   `http://127.0.0.1:4173/app/` for combined local preview.
4. Add the following public build variables to `.env` locally and to Cloudflare
   **Builds > Variables and secrets** for production:

   ```dotenv
   SUPABASE_URL=https://YOUR_PROJECT.supabase.co
   SUPABASE_ANON_KEY=YOUR_PUBLIC_PUBLISHABLE_OR_ANON_KEY
   GOOGLE_CLIENT_ID=YOUR_WEB_CLIENT_ID.apps.googleusercontent.com
   ```

   Never use a Supabase service-role/secret key or Google client secret.
5. Rebuild and deploy using the existing Cloudflare commands. Without Supabase
   configuration the landing page loads, but registration is disabled.

## Data boundaries

- Supabase Auth stores login identities and manages passwords and sessions.
- `profiles` stores the customer's name and business name, created by an Auth
  trigger even when email confirmation is required.
- `storage_bindings` stores the connected Google email, spreadsheet ID and
  document folder ID. Row-level security restricts rows to their account owner.
- A customer-owned spreadsheet holds buildings, rooms, beds, tenants, payments
  and expenses. New SaaS spreadsheet names include the Supabase user ID.
- A private Google Drive folder is created for documents. Invoice and receipt
  screens offer **Save copy to Drive**, alongside local download and printing.
  Each click creates a new PDF copy; there is no automatic upload or deduplication.
- New spreadsheets are no longer automatically shared with the developer.
  Previously granted Google permissions must be reviewed manually in Drive.
- SQLite caches are separated by Supabase user and spreadsheet. Legacy local
  data is not automatically imported. Google access tokens stay in memory in
  SaaS mode; Google reconnection may be needed after reloading or expiry.

## Verify before opening registration

### Verification link says Page unavailable

Check that `https://bedspace.thepercentagecompany.com/` opens without any query
parameters first. A DNS `NXDOMAIN` response means the custom hostname is missing;
the app and Supabase callback code cannot run until that hostname is restored.
In Cloudflare, open **Workers & Pages > bed-space > Settings > Domains & Routes**
and add `bedspace.thepercentagecompany.com` as a **Custom Domain**. Cloudflare
manages its DNS record and certificate. `wrangler.json` also declares the custom
domain so future deployments retain the binding; the deployment token needs
permission to manage it. The `workers.dev` fallback remains enabled.

Keep the Supabase Auth Site URL and allowed redirect URL set to
`https://bedspace.thepercentagecompany.com/`. A callback containing `?code=...` is
normal for PKCE and is handled by the Flutter SDK. Open the link in the browser
used for registration, since the code verifier is stored there. Do not clear
site storage during this step. After fixing DNS, try signing in normally; if
verification is still required, request a fresh link rather than reusing an old
or consumed code.

### Membership cannot be verified

The landing page and registration can work before the billing schema exists,
but membership validation also requires `public.subscriptions`,
`public.account_access()` and the trial trigger. Run
`supabase/check_membership_setup.sql` in Supabase SQL Editor for a read-only
check. If these are missing, apply
`supabase/migrations/202611100001_subscriptions.sql` after the accounts migration.
Do not rerun an already-applied migration blindly. The subscriptions migration
creates trial records for existing registered users as well as future signups.
If all setup checks pass but the API still reports a missing function, run
`notify pgrst, 'reload schema';` in SQL Editor to refresh the API schema cache.

The app distinguishes `MEMBERSHIP_SETUP` (missing database setup/permissions),
`MEMBERSHIP_RECORD` (no visible customer membership), `MEMBERSHIP_SESSION`
(sign-in needs renewal), and `MEMBERSHIP_CONNECTION` (lookup unavailable).
Membership is never granted locally when verification fails.

### Account isolation checks

Register two separate customer accounts, confirm their emails, and connect
different Google accounts. Verify each profile and storage binding can only be
read by its owner; test unauthenticated and cross-account requests using the
public key. Confirm both spreadsheets and folders are private in Google Drive.
Sign out and switch accounts in the same browser to check workspace isolation.
Reload and reconnect Google to verify the existing spreadsheet is reused.

This is the initial owner-only SaaS flow. Paymob checkout and subscription access
are prepared separately in `PAYMOB_SETUP.md`. Automatic card debits, staff invitations, account
deletion, password recovery UI, backend Google refresh-token management and
automatic Drive document uploads remain follow-up work. The direct Google API
path remains client-side; this does not implement the full backend architecture
in `ARCHITECTURE.md`. Supabase credentials and a live project are required for
end-to-end validation; no database changes are applied by the Flutter build.

## Google sign-in: redirect_uri_mismatch

For this project, the Google authorization request currently uses OAuth client
`70192161390-94371ulkmu9qt4i26d01vp89220rsiia.apps.googleusercontent.com` and this
exact Google callback:

```text
https://wyojharbgdxtiobwxvbf.supabase.co/auth/v1/callback
```

In Google Cloud Console > Google Auth Platform > Clients (or APIs & Services >
Credentials), open that **Web application** OAuth client and add the callback
above under **Authorized redirect URIs**, then save. The client ID and secret
in Supabase Authentication > Sign In / Providers > Google must belong to that
same client. If using a custom Supabase Auth domain, copy its actual callback
from Supabase instead.

Set `https://bedspace.thepercentagecompany.com` under Google's **Authorized
JavaScript origins**. In Supabase Authentication > URL Configuration, use
`https://bedspace.thepercentagecompany.com/` for Site URL and allowed Redirect
URLs. These are different settings: Google returns to Supabase, then Supabase
returns to Bedspace. Changing `android/app/google-services.json` cannot fix the
Supabase web OAuth callback mismatch.

After saving, start a fresh sign-in. If it still fails, Google error details
show the actual `redirect_uri` and client ID to compare exactly. See
[Supabase Google setup](https://supabase.com/docs/guides/auth/social-sign-in/auth-google).

## Google callback: Unable to exchange external code

This error means Supabase received Google's authorization code but its
server-side token exchange failed. It is separate from app hosting and occurs
before new-user profile/trial triggers. The underlying Google token-endpoint
error appears in Supabase Authentication logs for `/callback`.

1. In Google Cloud Console > Google Auth Platform > Clients, open the **Web
   application** client used by Supabase. The last inspected live request used
   `70192161390-94371ulkmu9qt4i26d01vp89220rsiia.apps.googleusercontent.com`.
2. In Supabase Authentication > Sign In / Providers > Google, verify the client
   ID and re-enter an active **client secret from that same Web client**. A
   Firebase API key, Android OAuth client, Supabase key or client ID is not a
   Google client secret. Keep this secret only in Supabase.
3. Keep the exact Google authorized redirect URI:
   `https://wyojharbgdxtiobwxvbf.supabase.co/auth/v1/callback`.
4. Save, open the plain Bedspace home URL, and start a fresh Google sign-in.
   Do not reload or reuse the failed callback URL; codes are short-lived and
   single-use. No Flutter rebuild is needed just to update the provider secret.
5. If the problem continues, inspect the failed `/callback` Auth log for
   Google's response: `invalid_client` points to client credentials;
   `invalid_grant` calls for checking code reuse/expiry and redirect consistency.
   Network or provider failures need to be resolved from that log's specific
   error. Share only the error category, without codes, tokens or secrets.

The app now recognizes error callbacks at startup and shows a retryable sign-in
screen instead of silently returning to the landing page. This improves error
handling but cannot repair Google/Supabase server credentials.

## Google connection vault

Google refresh tokens are kept only on the server, never in the browser. The
app hands the token to `refresh-google-session` right after Google consent; the
function seals it with AES-GCM in `public.google_connections`, and from then on
the browser only receives short-lived access tokens.

Deploy in this order, before shipping a PWA build that relies on it:

1. Apply `supabase/migrations/202611290001_google_connections.sql`.
2. Set the `GOOGLE_TOKEN_KEY` Edge Function secret to a random 32-byte key in
   standard Base64 (`openssl rand -base64 32`). Keep it stable; if it changes,
   each owner must reconnect Google.
3. Redeploy `refresh-google-session`, `workspace-employees` and
   `workspace-backups`, which all read the vault.

Older app versions keep working: the functions still accept a refresh token in
the request and save it to the vault. Devices that stored one locally hand it
over on their next Google renewal and then delete it.

## Employee access

Use the Supabase project that matches `SUPABASE_URL` in `.env`. Apply the
accounts and subscriptions migrations if the membership setup check reports
missing prerequisites, then apply
`supabase/migrations/202611230001_workspace_employees.sql` if the employee
schema has not been installed.

Set `EMPLOYEE_TOKEN_KEY` to a random 32-byte key encoded as standard Base64
in Supabase Edge Function secrets. Use the same Google OAuth client settings
as `refresh-google-session` and set `APP_URL` to the PWA origin. Keep the
encryption key stable between releases. If the key changes, each owner must
reconnect Google from the Employees page.

Deploy from the repository root with a Supabase account that can deploy
Edge Functions to the project.

```sh
supabase functions deploy workspace-employees --project-ref YOUR_PROJECT_REF --use-api
```

A `404 NOT_FOUND` response from `/functions/v1/workspace-employees` with
the message `Requested function was not found` means the project is missing
the Edge Function. Applying the SQL migration creates the employee tables.
The deploy command publishes the function separately.

In the PWA, an owner opens **Settings → Employees**, connects Google for
employees, and creates an invitation with the desired permissions. Use
**Copy invitation link** and share it with the employee. The employee signs
in with the invited email and selects **Join**. Employees use the owner's
membership and private spreadsheet through the Edge Function.

To verify a release, invite a test employee with **Collect rent** only.
Record a partial payment against a test tenant, verify the receipt and the
payment in Sheets, then revoke the invitation and verify that the employee
can no longer refresh the workspace. Use the owner's activity list to check
who recorded the payment.

Employees should open their workspace once while signed in and online. The
PWA can then show its last downloaded data and save changes on the device
while offline. Reopen the workspace or leave it open when the connection
returns to sync. Sheets permissions and conflicts are checked again during
sync. The PWA surfaces rejected changes and offers receipts only for confirmed
payments. Invitations and employee administration require a connection.

## Weekly workspace backups

Open SQL Editor in the Supabase project that matches `SUPABASE_URL` in
`.env`. If the backup migration reports that `public.storage_bindings` is
missing, check the account schema first.

```sql
select to_regclass('public.profiles') as profiles,
       to_regclass('public.storage_bindings') as storage_bindings;
```

On a new project where both results are `null`, run
`supabase/migrations/202611090001_accounts.sql` first. If exactly one result
is `null`, the account schema is incomplete. Inspect the existing schema
before rerunning the accounts migration, which creates tables and policies.

Once both tables exist, and the Google connection vault from
`202611290001_google_connections.sql` is in place, apply in order:

1. `supabase/migrations/202611230002_workspace_backups.sql`
2. `supabase/migrations/202611300001_backups_use_google_vault.sql`

Then deploy
`supabase functions deploy workspace-backups --project-ref YOUR_PROJECT_REF`.

Backups use the owner's Google connection in the shared vault, so the
function needs the same `GOOGLE_OAUTH_CLIENT_ID`,
`GOOGLE_OAUTH_CLIENT_SECRET` and `GOOGLE_TOKEN_KEY` as
`refresh-google-session`. `BACKUP_TOKEN_KEY` is no longer used and can be
deleted. For the weekly schedule, also set:

- `BACKUP_CRON_SECRET`, a random secret shared with Supabase Vault.

In Supabase Vault, create `workspace_backup_cron_secret` with the same value
as `BACKUP_CRON_SECRET` and `workspace_backup_project_url` with the project URL.
The migration schedules a check every 15 minutes. A failed copy is eligible
for retry after an hour. Cron run history and the Edge Function logs are
available in the Supabase dashboard. Without these Vault values, backups still
run when an owner turns them on or taps **Back up now**, but not weekly.

Owners turn backups on with the switch in **Settings > Automatic backups**
after connecting their Google workspace. The first backup runs immediately
and creates a spreadsheet named **Backup** in My Drive; the row then shows
when it finished. Later runs replace its workspace tab values every seven
days while keeping the same spreadsheet link. **Back up now** runs one at any
time. A failed run leaves the previous snapshot in place, shows the reason in
Settings, and is retried by the scheduler.

**Settings > Download and restore data** offers readable CSV, Excel, PDF, and
Word reports from the live Google Sheet, and **Download recovery file** for an
uploadable JSON copy that keeps the links between records. Owners can restore
from a recovery file made with their account, or directly from the weekly
Backup. The app shows record counts now and after the restore, and replaces
the workspace tabs in one Sheets request only after the owner confirms.

All of this runs in the app with the owner's own Google access; it needs no
Edge Function. (The `report`, `recovery_file`, `preview_restore` and
`restore` actions of `workspace-backups` remain only for older app versions.)

These workflows cover synced data in the seven app tabs, including links to
room media. Separate Drive files and Supabase account or billing records are
outside this scope. The backup captures cell values. Spreadsheet formatting
and formulas are outside the data recovery format.

## Notifications

Owners see reminders in the app (the bell on Dashboard and Financials):
rent overdue, partly paid, due today or within the chosen number of days,
bookings moving in or not checked in, membership trial or plan ending, a
failed card payment, and Google needing to be reconnected. These are worked
out on the device and need no server setup.

**Phone notifications** (web push) send one daily summary at 9 AM in the
owner's time zone, even when the app is closed. They need:

1. Apply `supabase/migrations/202612010001_push_notifications.sql`.
2. Create VAPID keys once (`npx web-push generate-vapid-keys`) and set the
   function secrets `VAPID_PUBLIC_KEY` and `VAPID_PRIVATE_KEY`. Keep the
   same keys afterwards: new keys stop every existing device subscription.
3. Set `NOTIFICATIONS_CRON_SECRET` (a random value) as a function secret, and
   create the Vault secret `notifications_cron_secret` with the same value.
   The project URL is read from Vault `notifications_project_url`, or from
   `workspace_backup_project_url` when backups are already set up.
4. Deploy: `supabase functions deploy push-notifications`. It reads the
   workspace with the owner's Google connection from the vault, so it needs
   the same Google secrets and `GOOGLE_TOKEN_KEY` as `refresh-google-session`.
5. Rebuild and deploy the web app (the service worker shows the
   notifications).

Owners turn it on in **Settings > Notifications > Phone notifications** or
from the Notifications page. On iPhone and iPad, web push works only after
**Share > Add to Home Screen** (iOS 16.4 or later). The hourly job in
`cron.job` (`push-notifications`) sends at most one summary a day per owner;
`notification_settings.last_error` shows why one failed.
