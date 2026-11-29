/// Bedspace membership billing on Stripe: plain functions shared by the
/// stripe-billing and stripe-webhook functions, kept free of Deno and network
/// details so they can be tested on their own.

/// Price lookup keys, created once in Stripe (see docs/STRIPE_SETUP.md).
export const PRICE_LOOKUP_KEYS = {
  monthly: 'bedspace_monthly',
  annual: 'bedspace_annual',
};

/// Subscription states in which Stripe is still collecting payment. A new
/// checkout is refused while one of these exists, so nobody pays twice.
export const LIVE_STATUSES = ['active', 'trialing', 'past_due', 'incomplete', 'unpaid'];

/// Stripe Checkout needs a trial end at least 48 hours away.
const MIN_TRIAL_SECONDS = 48 * 60 * 60;

export function billingCycle(value) {
  if (value !== 'monthly' && value !== 'annual') {
    throw new Error('Choose monthly or annual billing.');
  }
  return value;
}

/// Keeps the remaining free trial when someone subscribes early: the first
/// charge happens when the Bedspace trial ends. Returns Unix seconds, or
/// undefined to charge straight away.
export function trialEndFor(trialEndsAt, nowMs = Date.now()) {
  const end = Date.parse(trialEndsAt ?? '');
  if (!Number.isFinite(end)) return undefined;
  const seconds = Math.floor(end / 1000);
  return seconds - Math.floor(nowMs / 1000) >= MIN_TRIAL_SECONDS ? seconds : undefined;
}

/// "annual" or "monthly" from a Stripe price's recurring interval.
export function cycleOfPrice(price) {
  return price?.recurring?.interval === 'year' ? 'annual' : 'monthly';
}

/// The fields Bedspace keeps from a Stripe subscription.
export function subscriptionState(subscription) {
  const item = subscription?.items?.data?.[0];
  return {
    subscription_id: subscription.id,
    status: subscription.status,
    billing_cycle: cycleOfPrice(item?.price),
    cancel_at_period_end: subscription.cancel_at_period_end === true,
  };
}

/// The date a paid invoice covers access until: the latest period end of its
/// subscription lines. Undefined for invoices that do not pay for access.
export function paidThrough(invoice) {
  const ends = (invoice?.lines?.data ?? [])
    .map((line) => line?.period?.end)
    .filter((end) => Number.isFinite(end));
  if (ends.length === 0) return undefined;
  return new Date(Math.max(...ends) * 1000).toISOString();
}

/// The billing cycle an invoice paid for, from its first priced line.
export function cycleOfInvoice(invoice) {
  const line = (invoice?.lines?.data ?? []).find((value) => value?.price || value?.pricing);
  const interval = line?.price?.recurring?.interval ??
    line?.pricing?.price_details?.recurring?.interval;
  return interval === 'year' ? 'annual' : 'monthly';
}

/// The Stripe ID behind a field that may be expanded or not.
export const idOf = (value) => (typeof value === 'string' ? value : value?.id);

/// Decides what a webhook event changes. Returns one action, or null for
/// events Bedspace does not act on.
export function webhookAction(event) {
  const object = event?.data?.object;
  const mode = event?.livemode ? 'live' : 'test';
  switch (event?.type) {
    case 'checkout.session.completed':
      if (object.mode !== 'subscription' || !object.client_reference_id) return null;
      return {
        kind: 'link',
        user_id: object.client_reference_id,
        customer: idOf(object.customer),
        subscription: idOf(object.subscription),
      };
    case 'customer.subscription.created':
    case 'customer.subscription.updated':
    case 'customer.subscription.deleted':
    case 'customer.subscription.paused':
    case 'customer.subscription.resumed':
      // Re-read from Stripe before saving: events can arrive out of order.
      return { kind: 'sync', customer: idOf(object.customer), subscription: object.id };
    case 'invoice.paid': {
      const until = paidThrough(object);
      if (!object.amount_paid || object.amount_paid <= 0 || !until) return null;
      return {
        kind: 'paid',
        customer: idOf(object.customer),
        invoice: object.id,
        amount_cents: object.amount_paid,
        currency: String(object.currency).toUpperCase(),
        billing_cycle: cycleOfInvoice(object),
        paid_until: until,
        mode,
      };
    }
    case 'charge.refunded':
      // Only a full refund takes access away; partial refunds are goodwill.
      if (!object.refunded) return null;
      return { kind: 'refund', invoice: idOf(object.invoice), customer: idOf(object.customer) };
    default:
      return null;
  }
}
