import { database, required } from '../_shared/backend.ts';
import { stripeClient } from '../_shared/stripe.ts';
import {
  billingCycle, LIVE_STATUSES, PRICE_LOOKUP_KEYS, trialEndFor,
} from '../_shared/stripe-billing.mjs';

/// Starts a Stripe Checkout for a Bedspace membership, or opens the Stripe
/// Customer Portal for an owner who already subscribes.
///
/// POST { action: 'checkout', billing_cycle: 'monthly' | 'annual' }
/// POST { action: 'portal' }
/// Replies { url } to open in the browser.
Deno.serve(async (request: Request) => {
  const appUrl = Deno.env.get('APP_URL') || 'https://bedspace.thepercentagecompany.com';
  const origin = new URL(appUrl).origin;
  const headers = {
    'Access-Control-Allow-Origin': origin,
    'Access-Control-Allow-Headers': 'authorization, apikey, content-type, x-client-info',
    'Access-Control-Allow-Methods': 'POST, OPTIONS',
    'Content-Type': 'application/json',
    'Cache-Control': 'no-store',
  };
  const reply = (body: unknown, status = 200) =>
    new Response(JSON.stringify(body), { status, headers });
  if (request.method === 'OPTIONS') return new Response(null, { headers });
  if (request.method !== 'POST') return reply({ error: 'Method not allowed' }, 405);
  if (request.headers.get('origin') && request.headers.get('origin') !== origin) {
    return reply({ error: 'Origin not allowed' }, 403);
  }

  try {
    const auth = await fetch(`${required('SUPABASE_URL')}/auth/v1/user`, {
      headers: {
        apikey: required('SUPABASE_ANON_KEY'),
        Authorization: request.headers.get('authorization') || '',
      },
      signal: AbortSignal.timeout(10000),
    });
    if (!auth.ok) return reply({ error: 'Sign in before continuing to payment.' }, 401);
    const user = await auth.json();
    if (!user.email || !user.email_confirmed_at) {
      return reply({ error: 'Confirm your email before paying.' }, 403);
    }

    const input = await request.json().catch(() => ({}));
    const [member] = await database(
      `subscriptions?user_id=eq.${user.id}&select=trial_ends_at,suspended,admin_blocked,stripe_customer_id,stripe_status`,
    );
    if (!member) return reply({ error: 'Your membership has not been set up yet. Contact support.' }, 409);
    if (member.suspended || member.admin_blocked) {
      return reply({ error: 'Please contact support to review your account before making another payment.' }, 403);
    }

    const stripe = stripeClient();
    const billingUrl = `${origin}/billing`;

    // Owners who already subscribe manage everything in the portal: change
    // plan, update card, download invoices or cancel. This also prevents a
    // second subscription being started by accident.
    const subscribed = LIVE_STATUSES.includes(member.stripe_status);
    if (input.action === 'portal' || (input.action === 'checkout' && subscribed)) {
      if (!member.stripe_customer_id) {
        return reply({ error: 'You do not have a subscription to manage yet.' }, 409);
      }
      const portal = await stripe.billingPortal.sessions.create({
        customer: member.stripe_customer_id,
        return_url: billingUrl,
      });
      return reply({ url: portal.url, portal: true });
    }
    if (input.action !== 'checkout') return reply({ error: 'Unknown action' }, 400);

    let cycle: string;
    try {
      cycle = billingCycle(input.billing_cycle);
    } catch (error) {
      return reply({ error: (error as Error).message }, 400);
    }

    let customer = member.stripe_customer_id as string | null;
    if (!customer) {
      const created = await stripe.customers.create(
        { email: user.email, metadata: { user_id: user.id } },
        // Retried or double-clicked requests reuse the same customer.
        { idempotencyKey: `bedspace-customer-${user.id}` },
      );
      customer = created.id;
      await database('rpc/stripe_link_customer', {
        method: 'POST',
        body: JSON.stringify({ p_user_id: user.id, p_customer: customer }),
      });
    }

    const lookupKey = PRICE_LOOKUP_KEYS[cycle as keyof typeof PRICE_LOOKUP_KEYS];
    const prices = await stripe.prices.list({ lookup_keys: [lookupKey], active: true, limit: 1 });
    const price = prices.data[0];
    if (!price) throw new Error(`Stripe price ${lookupKey} is missing`);

    // Stripe Tax is on unless turned off; it needs Tax set up in the account
    // (Dashboard → Tax). VAT is charged once a UAE registration is added.
    const tax = Deno.env.get('STRIPE_AUTOMATIC_TAX') !== 'false';
    const trialEnd = trialEndFor(member.trial_ends_at);
    const session = await stripe.checkout.sessions.create({
      mode: 'subscription',
      customer,
      client_reference_id: user.id,
      line_items: [{ price: price.id, quantity: 1 }],
      subscription_data: {
        metadata: { user_id: user.id },
        // Subscribing during the free trial keeps the remaining trial days.
        ...(trialEnd ? { trial_end: trialEnd } : {}),
      },
      ...(tax
        ? {
          automatic_tax: { enabled: true },
          tax_id_collection: { enabled: true },
          customer_update: { address: 'auto', name: 'auto' },
          billing_address_collection: 'required' as const,
        }
        : {}),
      success_url: `${billingUrl}?checkout=success`,
      cancel_url: `${billingUrl}?checkout=cancelled`,
    });
    return reply({
      url: session.url,
      mode: session.livemode ? 'live' : 'test',
      trial_until: trialEnd ? new Date(trialEnd * 1000).toISOString() : null,
    });
  } catch (_) {
    // Never return Stripe error bodies or keys to the browser.
    return reply({ error: 'Payment is unavailable right now. Please try again later or contact support.' }, 503);
  }
});
