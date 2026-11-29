import { database, required } from '../_shared/backend.ts';
import { cryptoProvider, stripeClient } from '../_shared/stripe.ts';
import { subscriptionState, webhookAction } from '../_shared/stripe-billing.mjs';

/// Stripe → Bedspace. The only place membership access changes for Stripe
/// payments. Every event is signature-checked; subscription state is re-read
/// from Stripe so out-of-order deliveries cannot roll it back.
function rpc(name: string, body: object) {
  return database(`rpc/${name}`, { method: 'POST', body: JSON.stringify(body) });
}

Deno.serve(async (request: Request) => {
  if (request.method !== 'POST') return new Response('Method not allowed', { status: 405 });
  const signature = request.headers.get('stripe-signature');
  if (!signature) return new Response('Missing signature', { status: 400 });

  const stripe = stripeClient();
  let event;
  try {
    event = await stripe.webhooks.constructEventAsync(
      await request.text(), signature, required('STRIPE_WEBHOOK_SECRET'),
      undefined, cryptoProvider,
    );
  } catch (_) {
    return new Response('Invalid signature', { status: 400 });
  }

  try {
    const action = webhookAction(event);
    if (!action) return new Response('Ignored', { status: 200 });

    if (action.kind === 'link') {
      await rpc('stripe_link_customer', { p_user_id: action.user_id, p_customer: action.customer });
      if (action.subscription) {
        const subscription = await stripe.subscriptions.retrieve(action.subscription);
        const state = subscriptionState(subscription);
        await rpc('stripe_sync_subscription', {
          p_customer: action.customer, p_subscription: state.subscription_id,
          p_status: state.status, p_billing_cycle: state.billing_cycle,
          p_cancel_at_period_end: state.cancel_at_period_end,
        });
      }
    } else if (action.kind === 'sync') {
      const subscription = await stripe.subscriptions.retrieve(action.subscription);
      const state = subscriptionState(subscription);
      await rpc('stripe_sync_subscription', {
        p_customer: action.customer, p_subscription: state.subscription_id,
        p_status: state.status, p_billing_cycle: state.billing_cycle,
        p_cancel_at_period_end: state.cancel_at_period_end,
      });
    } else if (action.kind === 'paid') {
      await rpc('stripe_record_invoice', {
        p_customer: action.customer, p_invoice: action.invoice,
        p_amount_cents: action.amount_cents, p_currency: action.currency,
        p_billing_cycle: action.billing_cycle, p_paid_until: action.paid_until,
        p_mode: action.mode,
      });
    } else if (action.kind === 'refund' && action.invoice) {
      await rpc('stripe_refund_invoice', { p_invoice: action.invoice });
    }
    return new Response('Received', { status: 200 });
  } catch (_) {
    // A non-2xx reply makes Stripe retry. Never log payment payloads.
    return new Response('Event could not be processed', { status: 500 });
  }
});
