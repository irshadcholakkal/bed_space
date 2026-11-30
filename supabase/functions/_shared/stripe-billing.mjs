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

/// Monthly price × 12 minus the annual price, in fils, for the upgrade offer.
export const ANNUAL_SAVING_CENTS = 50_00 * 12 - 540_00;

/// An error whose message is written for the owner and can be shown as is.
export class PlanSwitchError extends Error {}

/// Checks that a subscription can move to [target] and returns how to update
/// it. Only monthly → annual is offered in the app; the other way round
/// happens at renewal through the Stripe portal.
///
/// - During the free trial the price is swapped with nothing charged; the
///   first annual payment is taken when the trial ends.
/// - Otherwise the annual year starts today: the unused part of the month is
///   credited and the difference charged now. If the card fails the
///   subscription stays monthly (pending_if_incomplete).
export function planSwitch(subscription, target) {
  if (target !== 'annual') {
    throw new PlanSwitchError('To move to monthly billing, use Manage subscription.');
  }
  const status = subscription?.status;
  if (status === 'past_due' || status === 'unpaid' || status === 'incomplete') {
    throw new PlanSwitchError('Update your payment method first, then switch plans.');
  }
  if (status !== 'active' && status !== 'trialing') {
    throw new PlanSwitchError('Subscribe first to choose a plan.');
  }
  if (subscription.cancel_at_period_end) {
    throw new PlanSwitchError('Your plan is set to cancel. Renew it in Manage subscription first.');
  }
  const item = subscription?.items?.data?.[0];
  if (!item?.id) throw new PlanSwitchError('Your subscription could not be read. Contact support.');
  if (cycleOfPrice(item.price) === 'annual') {
    throw new PlanSwitchError('You are already on the annual plan.');
  }
  const trialing = status === 'trialing';
  return {
    item: item.id,
    trialing,
    update: trialing
      ? { proration_behavior: 'none' }
      : {
        proration_behavior: 'always_invoice',
        billing_cycle_anchor: 'now',
        payment_behavior: 'pending_if_incomplete',
      },
  };
}

/// What an upgrade preview invoice means for the owner, in fils.
export function switchQuote(invoice) {
  const lines = invoice?.lines?.data ?? [];
  const credit = lines
    .filter((line) => Number(line?.amount) < 0)
    .reduce((sum, line) => sum - Number(line.amount), 0);
  const tax = (invoice?.total_tax_amounts ?? [])
    .reduce((sum, t) => sum + Number(t?.amount || 0), 0);
  return {
    amount_due_cents: Math.max(0, Number(invoice?.amount_due) || 0),
    credit_cents: credit,
    tax_cents: tax,
    currency: String(invoice?.currency || 'aed').toUpperCase(),
  };
}

/// The result of an upgrade: 'switched' once the new price applies and the
/// invoice (if any) is paid, 'requires_action' when the bank wants the owner
/// to confirm, otherwise 'failed' (the plan stays monthly).
export function switchOutcome(subscription, invoice) {
  const paid = !invoice || invoice.status === 'paid' || Number(invoice.amount_due) === 0;
  if (!subscription?.pending_update && paid) return 'switched';
  const intent = invoice?.payment_intent;
  if (intent && typeof intent === 'object' && intent.status === 'requires_action') {
    return 'requires_action';
  }
  return 'failed';
}
