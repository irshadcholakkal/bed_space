import test from 'node:test';
import assert from 'node:assert/strict';
import {
  billingCycle, cycleOfInvoice, idOf, LIVE_STATUSES, paidThrough, PRICE_LOOKUP_KEYS,
  subscriptionState, trialEndFor, webhookAction,
} from '../supabase/functions/_shared/stripe-billing.mjs';

const now = Date.parse('2026-11-30T10:00:00Z');

test('only monthly and annual plans exist', () => {
  assert.equal(billingCycle('monthly'), 'monthly');
  assert.equal(billingCycle('annual'), 'annual');
  assert.throws(() => billingCycle('weekly'));
  assert.deepEqual(PRICE_LOOKUP_KEYS, { monthly: 'bedspace_monthly', annual: 'bedspace_annual' });
});

test('subscribing during the free trial keeps the remaining days', () => {
  const tenDays = new Date(now + 10 * 86400_000).toISOString();
  assert.equal(trialEndFor(tenDays, now), Math.floor(Date.parse(tenDays) / 1000));
  // Under 48 hours left (Stripe's minimum) or already over: charge now.
  assert.equal(trialEndFor(new Date(now + 47 * 3600_000).toISOString(), now), undefined);
  assert.equal(trialEndFor(new Date(now - 86400_000).toISOString(), now), undefined);
  assert.equal(trialEndFor(null, now), undefined);
});

test('subscription state keeps status, plan and cancellation', () => {
  const state = subscriptionState({
    id: 'sub_1', status: 'active', cancel_at_period_end: true,
    items: { data: [{ price: { recurring: { interval: 'year' } } }] },
  });
  assert.deepEqual(state, {
    subscription_id: 'sub_1', status: 'active', billing_cycle: 'annual', cancel_at_period_end: true,
  });
  assert.ok(LIVE_STATUSES.includes('past_due'));
  assert.ok(!LIVE_STATUSES.includes('canceled'));
});

test('a paid invoice covers access to its latest period end', () => {
  const invoice = { lines: { data: [
    { period: { end: 1767225600 }, price: { recurring: { interval: 'month' } } },
    { period: { end: 1769904000 } },
  ] } };
  assert.equal(paidThrough(invoice), new Date(1769904000 * 1000).toISOString());
  assert.equal(cycleOfInvoice(invoice), 'monthly');
  assert.equal(paidThrough({ lines: { data: [] } }), undefined);
});

test('webhook events map to the right change', () => {
  assert.deepEqual(webhookAction({ type: 'checkout.session.completed', data: { object: {
    mode: 'subscription', client_reference_id: 'user-1', customer: 'cus_1', subscription: { id: 'sub_1' },
  } } }), { kind: 'link', user_id: 'user-1', customer: 'cus_1', subscription: 'sub_1' });

  assert.deepEqual(webhookAction({ type: 'customer.subscription.deleted', data: { object: {
    id: 'sub_1', customer: 'cus_1',
  } } }), { kind: 'sync', customer: 'cus_1', subscription: 'sub_1' });

  const paid = webhookAction({ type: 'invoice.paid', livemode: false, data: { object: {
    id: 'in_1', customer: 'cus_1', amount_paid: 5000, currency: 'aed',
    lines: { data: [{ period: { end: 1767225600 }, price: { recurring: { interval: 'month' } } }] },
  } } });
  assert.deepEqual(paid, {
    kind: 'paid', customer: 'cus_1', invoice: 'in_1', amount_cents: 5000, currency: 'AED',
    billing_cycle: 'monthly', paid_until: new Date(1767225600 * 1000).toISOString(), mode: 'test',
  });

  // A free trial's AED 0 invoice does not count as a payment.
  assert.equal(webhookAction({ type: 'invoice.paid', data: { object: {
    id: 'in_0', customer: 'cus_1', amount_paid: 0, currency: 'aed',
    lines: { data: [{ period: { end: 1767225600 } }] },
  } } }), null);

  assert.deepEqual(webhookAction({ type: 'charge.refunded', data: { object: {
    refunded: true, invoice: 'in_1', customer: 'cus_1',
  } } }), { kind: 'refund', invoice: 'in_1', customer: 'cus_1' });
  assert.equal(webhookAction({ type: 'charge.refunded', data: { object: { refunded: false } } }), null);

  // One-off payments and unrelated events are ignored.
  assert.equal(webhookAction({ type: 'checkout.session.completed', data: { object: { mode: 'payment' } } }), null);
  assert.equal(webhookAction({ type: 'customer.created', data: { object: {} } }), null);
});

test('expanded or plain Stripe IDs are read the same way', () => {
  assert.equal(idOf('cus_1'), 'cus_1');
  assert.equal(idOf({ id: 'cus_1' }), 'cus_1');
  assert.equal(idOf(null), undefined);
});

test('monthly subscribers can move to annual; the year starts today', async () => {
  const { planSwitch, PlanSwitchError, switchQuote, switchOutcome, ANNUAL_SAVING_CENTS } =
    await import('../supabase/functions/_shared/stripe-billing.mjs');
  const monthly = (extra = {}) => ({
    status: 'active', cancel_at_period_end: false,
    items: { data: [{ id: 'si_1', price: { recurring: { interval: 'month' } } }] }, ...extra,
  });
  assert.equal(ANNUAL_SAVING_CENTS, 6000);
  assert.deepEqual(planSwitch(monthly(), 'annual'), {
    item: 'si_1', trialing: false,
    update: { proration_behavior: 'always_invoice', billing_cycle_anchor: 'now',
      payment_behavior: 'pending_if_incomplete' },
  });
  // In the free trial nothing is charged now.
  assert.deepEqual(planSwitch(monthly({ status: 'trialing' }), 'annual').update,
    { proration_behavior: 'none' });
  for (const [sub, target] of [
    [monthly(), 'monthly'],
    [monthly({ status: 'past_due' }), 'annual'],
    [monthly({ status: 'canceled' }), 'annual'],
    [monthly({ cancel_at_period_end: true }), 'annual'],
    [monthly({ items: { data: [{ id: 'si_1', price: { recurring: { interval: 'year' } } }] } }), 'annual'],
  ]) {
    assert.throws(() => planSwitch(sub, target), PlanSwitchError);
  }

  assert.deepEqual(switchQuote({
    amount_due: 51450, currency: 'aed',
    lines: { data: [{ amount: -3000 }, { amount: 54000 }] },
    total_tax_amounts: [{ amount: 2450 }],
  }), { amount_due_cents: 51450, credit_cents: 3000, tax_cents: 2450, currency: 'AED' });

  assert.equal(switchOutcome({}, { status: 'paid', amount_due: 51450 }), 'switched');
  assert.equal(switchOutcome({}, null), 'switched');
  assert.equal(switchOutcome({ pending_update: {} },
    { status: 'open', amount_due: 1, payment_intent: { status: 'requires_action' } }), 'requires_action');
  assert.equal(switchOutcome({ pending_update: {} },
    { status: 'open', amount_due: 1, payment_intent: { status: 'requires_payment_method' } }), 'failed');
});
