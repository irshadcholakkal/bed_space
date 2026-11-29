# Bed Space Management App

A Flutter application for managing shared accommodation / bed spaces using Google Sign-In and Google Sheets as the database.

The public landing page is a lightweight Next.js static export at `/`.
The Flutter workspace and Supabase account screens live at `/app/`. Each customer connects their own Google Sheets and Drive for business
records. Follow [SaaS setup](docs/SAAS_SETUP.md) to apply the account schema and
configure the public build variables. The backend migration described in
`ARCHITECTURE.md` remains planned; the accommodation API is still client-side.

Membership: one calendar month free, then AED 50/month + other charges, or AED
540/year + other charges. [Paymob setup](docs/PAYMOB_SETUP.md) documents the
subscription migration, server-only keys, test checkout and webhook endpoints.

## Installable web app (PWA)

Build with `./scripts/build_pwa.ps1`. The combined output is `build/site`:
Next.js at `/`, Flutter at `/app/`. Only entering the workspace downloads Flutter.
For Cloudflare Workers, set **Build command** to `bash scripts/cloudflare-build.sh`
and **Deploy command** to `npx wrangler deploy` in **Settings > Builds**.
Wrangler serves `build/site` and routes app refreshes to the Flutter shell.
See [PWA setup](docs/PWA.md) for OAuth callbacks, installation and deployment,
and [landing development](landing/README.md) for the Next.js source.

## ⚠️ IMPORTANT DISCLAIMER

**This app:**
- Uses **Supabase Auth** for SaaS customer accounts
- Uses Google Sign-In to connect customer-owned storage
- Uses Google Sheets API directly as database
- **Does NOT guarantee uniqueness across devices**
- **Is NOT suitable for high-security financial data**
- **Is designed for internal / prototype usage only**

**One Google user → one Google Sheet per device**
- Sheet ID is stored locally in SharedPreferences
- On app reinstall, a new sheet may be created
- No global synchronization across devices

## Features

- 🔐 **Google Sign-In Authentication** - Secure login with Google account
- 📊 **Dashboard** - Overview of buildings, rooms, beds, and financials
- 🏢 **Rooms Management** - View buildings and rooms with vacancy status
- 💰 **Financials** - Track tenant payments by month
- 🔔 **Rent Reminders** - Local notifications 3 days before rent due date
- ⚙️ **Settings** - Account info, sheet sync, and logout

## Architecture

- **Clean Architecture** - Separated into data, domain, and presentation layers
- **BLoC Pattern** - State management using flutter_bloc
- **Pastel UI** - Minimalist design with soft, calming colors

## Setup Instructions

### 1. Google Cloud Console Setup

1. Go to [Google Cloud Console](https://console.cloud.google.com/)
2. Create a new project or select an existing one
3. Enable the following APIs:
   - Google Sheets API
   - Google Drive API
4. Create OAuth 2.0 Credentials:
   - Go to **APIs & Services** > **Credentials**
   - Click **Create Credentials** > **OAuth client ID**
   - Application type: **Android** and **iOS** (create separate credentials for each)
   - For Android: Add your package name and SHA-1 fingerprint
   - For iOS: Add your bundle ID
   - Download the configuration files

### 2. Android Setup

1. Place your `google-services.json` in `android/app/`
2. Update `android/app/build.gradle.kts`:
   ```kotlin
   minSdk = 21  // Minimum required for Google Sign-In
   ```

3. The app already includes required permissions in `AndroidManifest.xml`:
   - Internet permission
   - Notification permissions

### 3. iOS Setup

1. Update `ios/Runner/Info.plist`:
   - Replace `REVERSE_CLIENT_ID` in the URL scheme with your actual reverse client ID from Google Services
   - The reverse client ID format is: `com.googleusercontent.apps.YOUR_CLIENT_ID`

2. Add your Google Services configuration:
   - Add `GoogleService-Info.plist` to `ios/Runner/`

### 4. Install Dependencies

```bash
flutter pub get
```

### 5. Run the App

```bash
flutter run
```

## Project Structure

```
lib/
├── data/
│   ├── models/           # Data models (Building, Room, Bed, Tenant, Payment)
│   ├── repositories/     # Sheet repository for local storage
│   └── services/         # Google Auth & Sheets API services
├── presentation/
│   ├── blocs/           # BLoC state management
│   │   ├── auth/
│   │   ├── dashboard/
│   │   ├── financial/
│   │   ├── notification/
│   │   ├── room/
│   │   └── sheet/
│   ├── screens/         # UI screens
│   ├── theme/           # App theme with pastel colors
│   └── widgets/         # Reusable widgets
└── main.dart            # App entry point
```

## Google Sheets Structure

The app automatically creates a Google Sheet with the following tabs:

### Buildings
- `building_id`, `building_name`, `address`, `total_rooms`

### Rooms
- `room_id`, `building_id`, `room_number`, `total_capacity`, `lower_beds_count`, `upper_beds_count`, `lower_bed_rent`, `upper_bed_rent`, `utility_cost_monthly`

### Beds
- `bed_id`, `room_id`, `bed_type` (LOWER/UPPER), `status` (VACANT/OCCUPIED)

### Tenants
- `tenant_id`, `tenant_name`, `phone`, `building_id`, `room_id`, `bed_id`, `rent_amount`, `joining_date`, `rent_due_day`, `active`

### Payments
- `payment_id`, `tenant_id`, `amount`, `payment_month`, `paid_date`

## Usage

### WhatsApp, invoices and receipts

- **Financials:** use the share icon on any paid, partial or unpaid tenant row
  for the selected month's payment message, reminder, invoice and receipts.
- **Tenants:** choose **WhatsApp, invoice & receipts** from the tenant menu.
  The monthly balance cards also have a share action for historical invoices.
- **Payment history:** tap the receipt icon to download/share or print the
  receipt for that individual payment.
- **Vacant Beds:** use the share icon to prepare a vacancy message with the
  building, room/subroom, bed type and monthly rent.

Messages can be edited and copied before opening WhatsApp. A recipient may be
changed or left blank to choose a chat. WhatsApp requires the final Send action;
PDF attachments must be shared or attached separately. On the web, PDF Share
downloads the file. Printing uses the device/browser print dialog. These are
rent invoices and payment acknowledgements; deposits and refunds remain separate.

### Rooms with subrooms

In **Manage Rooms**, use the **Add Subroom** icon on a main room, or choose
**Inside room (optional)** while adding a room. Each subroom has its own beds,
rent, tenants and expenses. For example, `Room 101 / Subroom A` and
`Room 102 / Subroom A` are separate spaces. Use zero capacity and zero beds for
a main room that only contains subrooms. Existing room beds are not moved when
you add a subroom. To change the parent later, open the room's finance screen
and choose **Edit**. Remove subrooms before deleting their parent.

The app supports one level of subrooms. Existing rooms stay as main rooms;
the local database upgrades automatically and Google Sheets stores the parent
link in column K (`parent_room_id`) of the Rooms tab.

1. **Sign In**: Click "Sign in with Google" on the login screen
2. **First Time**: The app will automatically create a Google Sheet named `BedSpace_<your_email>`
3. **Dashboard**: View overview statistics and current month financials
4. **Rooms**: Browse buildings and rooms, see vacancy status
5. **Financials**: Track payments by month, see paid/unpaid tenants
6. **Settings**: View account info, sync sheet, or logout

## Limitations

- **Last write wins**: Two people editing the same record at once are not
  merged; the later change to that row is kept. New rows are appended, so
  simultaneous additions do not overwrite each other.
- **Offline changes wait for a connection**: Edits are saved locally and
  queued. A change Google Sheets keeps rejecting is set aside after 5 attempts
  (in the device's `failed_mutations` table) so later changes still sync;
  the app does not show these yet.
- **Legacy mode (no Supabase configured)**: The spreadsheet is remembered per
  device only, so a reinstall or another device may create a new sheet, and
  validation is client-side only. With Supabase, the spreadsheet is linked to
  the account and every device opens the same one.

## Development Notes

- All business logic is in BLoC classes
- Google Sheets service uses direct HTTP calls to Sheets API
- Local notifications use flutter_local_notifications
- State persistence uses SharedPreferences

## Dependencies

- `flutter_bloc` - State management
- `google_sign_in` - Google authentication
- `googleapis` - Google Sheets API
- `http` - HTTP requests
- `shared_preferences` - Local storage
- `flutter_local_notifications` - Local notifications
- `intl` - Date formatting
- `timezone` - Timezone support for notifications

## License

Internal use only - Not for distribution

## Single Google sign-in (Supabase deployments)

The sign-in and signup buttons both use **Continue with Google**. Supabase
creates or signs in the customer account while Google grants Sheets and Drive
access in the same OAuth flow. After subscription access is granted, the app
opens the saved workspace or automatically creates its sheet and document folder.

Before deploying this flow:

1. Enable **Google** under Supabase Authentication / Sign In / Providers and
   configure its Google web OAuth client ID and secret. Keep the secret in
   Supabase; never put it in Flutter build variables.
2. Add the callback URL shown by Supabase
   (`https://<project-ref>.supabase.co/auth/v1/callback`) to the Google OAuth
   client's authorized redirect URIs.
3. Set the app's public origin as the Supabase Site URL and add the app's root
   callback URL to Authentication / URL Configuration / Redirect URLs. Include
   the localhost root callback when developing locally.
4. Enable the Google Sheets and Drive APIs in that Google Cloud project. Configure
   its consent screen for `openid`, `email`, `profile`,
   `https://www.googleapis.com/auth/spreadsheets`, and
   `https://www.googleapis.com/auth/drive.file`. Add test users while Google OAuth
   is in testing mode. Users must grant both storage permissions.
5. Keep the existing `SUPABASE_URL` and `SUPABASE_ANON_KEY` build variables.
   Supabase web OAuth does not require the Flutter `GOOGLE_CLIENT_ID` variable.
   For native builds, also set `SUPABASE_AUTH_REDIRECT_URL` to an app deep link,
   register that scheme in the platform app, and allow it in Supabase Redirect URLs.

Existing password users should choose the same verified Google email to let
Supabase link matching identities under its normal identity-linking rules. Do
not create a different Google account when accessing an existing workspace.
The existing account/profile/membership triggers still provision new accounts.
No database migration is required by this UI change.

Supabase does not refresh Google's access tokens. Restored provider tokens are
checked for expiry and required scopes before opening the workspace. When access
expires or is revoked, use the Google connection button to authorize again; this
uses the same Supabase OAuth flow. Fully unattended Google token renewal would
require a separate server-side refresh-token implementation.

### Keep Google-connected accounts signed in

Supabase persists the app login. Google Sheets and Drive use a separate access
 token that expires; automatic renewal requires the `refresh-google-session`
Edge Function.

1. In Supabase Dashboard > Edge Functions > Secrets, set
   `GOOGLE_OAUTH_CLIENT_ID` and `GOOGLE_OAUTH_CLIENT_SECRET` to the same Google
   Web OAuth credentials used by Supabase Auth > Google. Keep the secret out of
   Flutter build variables and the repository.
2. Deploy the function to the app's Supabase project:
   `supabase functions deploy refresh-google-session --project-ref YOUR_PROJECT_REF`.
3. Build/restart the updated app and connect Google once. The consent request
   now includes offline access. Subsequent launches renew expired Google access
   without another sign-in while the authorization remains valid. Explicit
   logout removes the saved Google access and refresh tokens for that account.

The renewal endpoint verifies the Supabase user, then checks the renewed Google
 token's owner, OAuth client, expiry, and Sheets/Drive permissions. Revoked Google
consent still requires reconnection; an unavailable renewal endpoint does not
sign the Supabase account out.
