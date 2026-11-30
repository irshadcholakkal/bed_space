# Stripe membership billing

Owners pay for Bedspace with a Stripe subscription: AED 50/month or
AED 540/year. Stripe Checkout takes the first payment, the Stripe Customer
Portal handles plan changes, card updates, invoices and cancellation, and a
signed webhook keeps `subscriptions.paid_until` in step. Access rules are
unchanged: `account_access()` still opens the workspace while the trial or
paid period lasts.

## How it fits together

| Piece | What it does |
|---|---|
| `supabase/functions/stripe-billing` | Called by the app. `checkout` opens Stripe Checkout; `portal` (or `checkout` for someone already subscribed) opens the Customer Portal. |
| `supabase/functions/stripe-webhook` | Called by Stripe. Verifies the signature, then links the customer, syncs subscription status and records paid invoices. |
| `supabase/functions/_shared/stripe-billing.mjs` | The decisions (plan, trial carry-over, paid-through date, which events matter). Tested in `test/stripe_billing.test.mjs`. |
| `supabase/migrations/202611300002_stripe_billing.sql` | Stripe columns and the service-role functions the webhook calls. |

Rules worth knowing:

- Subscribing during the free trial keeps the remaining trial days. The first
  charge happens when the Bedspace trial ends (Stripe needs at least 48 hours;
  otherwise the charge is immediate).
- Access is extended only by a **paid invoice** (`invoice.paid`), to the end
  of the period that invoice covers.
- A failed renewal (`past_due`) starts a **7-day grace period** (`grace_until`, migration `202611300003_payment_grace.sql`): the workspace stays open with a red "Payment failed" banner and an **Update card** button. A paid invoice ends it; after 7 days unpaid the workspace pauses until the card is fixed. Data in Google Sheets is untouched.
- Cancelling keeps access until the paid period ends.
- A fully refunded invoice pauses the account for review, as with Paymob.
- An owner with a live subscription cannot start a second checkout; they are
  sent to the portal instead.

## Stripe objects (already created in the test sandbox `acct_1UhGgqBWDogRPFdB`)

| Object | Test ID |
|---|---|
| Product "Bedspace membership", tax code `txcd_10103001` (SaaS, business use) | `prod_ViiA4Gj8Hk6W4g` |
| Monthly price, lookup key `bedspace_monthly`, AED 50.00 | `price_1UhGkRBWDogRPFdB21uLCmSm` |
| Annual price, lookup key `bedspace_annual`, AED 540.00 | `price_1UhGkSBWDogRPFdBT6jHqFfm` |
| Customer Portal configuration (default) | `bpc_1UhGkTBWDogRPFdBk6lEnIpL` |

The functions find prices by **lookup key**, so no price IDs are configured.
Prices are tax-exclusive: with Stripe Tax on, VAT is added at checkout.

For live mode, create the same objects in the live account (same lookup
keys) with the Stripe CLI, for example:

```sh
stripe products create --live --name="Bedspace membership" --tax-code=txcd_10103001
stripe prices create --live --product=prod_… --currency=aed --unit-amount=5000 \
  -d "recurring[interval]=month" --lookup-key=bedspace_monthly --tax-behavior=exclusive
stripe prices create --live --product=prod_… --currency=aed --unit-amount=54000 \
  -d "recurring[interval]=year" --lookup-key=bedspace_annual --tax-behavior=exclusive
```

and set up the Customer Portal in Dashboard → Settings → Billing → Customer
portal (allow switching between the two prices, card updates, invoice history
and cancellation at period end).

## Deploy

1. Apply `supabase/migrations/202611300002_stripe_billing.sql`, then `202611300003_payment_grace.sql`.
2. Set Edge Function secrets:

   ```sh
   supabase secrets set STRIPE_SECRET_KEY=sk_test_… --project-ref YOUR_PROJECT_REF
   ```

   Stripe Tax is **on by default**: Checkout collects the billing address and
   any tax ID, and Stripe works out VAT. It needs Tax set up in the account
   (Dashboard → Tax → Settings, origin address); in the test sandbox it
   already is. VAT is only charged after you add your UAE registration
   (Dashboard → Tax → Registrations, with your TRN); until then tax is 0.
   Set `STRIPE_AUTOMATIC_TAX=false` to turn Stripe Tax off.
3. Deploy both functions:

   ```sh
   supabase functions deploy stripe-billing stripe-webhook --project-ref YOUR_PROJECT_REF
   ```

4. Create the webhook endpoint and save its signing secret:

   ```sh
   stripe webhook_endpoints create \
     --url=https://YOUR_PROJECT_REF.supabase.co/functions/v1/stripe-webhook \
     -d "enabled_events[]=checkout.session.completed" \
     -d "enabled_events[]=customer.subscription.created" \
     -d "enabled_events[]=customer.subscription.updated" \
     -d "enabled_events[]=customer.subscription.deleted" \
     -d "enabled_events[]=customer.subscription.paused" \
     -d "enabled_events[]=customer.subscription.resumed" \
     -d "enabled_events[]=invoice.paid" \
     -d "enabled_events[]=charge.refunded" \
     -d "api_version=2025-02-24.acacia"
   supabase secrets set STRIPE_WEBHOOK_SECRET=whsec_… --project-ref YOUR_PROJECT_REF
   ```

   The webhook API version must match `STRIPE_API_VERSION` in
   `supabase/functions/_shared/stripe.ts`.

## Invoices and receipts

Every subscription payment creates a Stripe invoice, which owners can view and
download in the Customer Portal (**Manage subscription and invoices**). To
email them too, turn on Dashboard → Settings → Customer emails →
"Successful payments" and "Finalized invoices", and add your business details
and logo under Settings → Business → Branding (shown on invoices and
Checkout). With a UAE VAT registration, invoices show the VAT line and the
customer's tax ID.

## Test locally

```sh
supabase functions serve --env-file supabase/functions/.env
stripe listen --forward-to http://127.0.0.1:54321/functions/v1/stripe-webhook
```

Copy the `whsec_…` that `stripe listen` prints into
`supabase/functions/.env` (gitignored). Pay with card `4242 4242 4242 4242`,
any future date and CVC. Useful checks:

- `4000 0000 0000 0341` attaches but fails on renewal → status `past_due`.
- `stripe trigger invoice.paid` sends a sample event (it belongs to a
  throwaway customer, so the webhook replies 500 "Unknown Stripe customer";
  that shows the signature check passed).

## Retiring Paymob

The app no longer calls `create-paymob-checkout`. Keep the Paymob functions
deployed until Stripe is live in production and any in-flight Paymob
payments have settled, then delete `supabase/functions/create-paymob-checkout`,
`supabase/functions/paymob-webhook`, `supabase/functions/_shared/paymob.mjs`,
their tests, their `config.toml` entries and the `PAYMOB_*` secrets. Past
Paymob payments stay in `billing_orders` (`payment_source = 'paymob'`).
