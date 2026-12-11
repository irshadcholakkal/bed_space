import test from 'node:test';
import assert from 'node:assert/strict';
import {
  dailyDigest, localHour, localToday, records, rentForMonth, workspaceReminders,
} from '../supabase/functions/_shared/reminders.mjs';

const tenantHeader = ['tenant_id', 'tenant_name', 'phone', 'building_id', 'room_id', 'bed_id',
  'rent_amount', 'advance_amount', 'joining_date', 'rent_due_day', 'active', 'checkout_date'];
const tenant = (id, name, due, extra = {}) => {
  const row = { tenant_id: id, tenant_name: name, rent_amount: 1000, joining_date: '2026-01-01',
    rent_due_day: due, active: 'TRUE', checkout_date: '', ...extra };
  return tenantHeader.map((h) => row[h] ?? '');
};
const payment = (tenantId, amount, month) => ['p' + Math.random(), tenantId, amount, month, '2026-11-02'];

const tabs = (tenants, payments = [], bookings = []) => ({
  Tenants: [tenantHeader, ...tenants],
  Payments: [['payment_id', 'tenant_id', 'amount', 'payment_month', 'paid_date'], ...payments],
  Bookings: [['booking_id', 'tenant_name', 'move_in_date', 'status'], ...bookings],
});

test('rows become records by header', () => {
  assert.deepEqual(records([['a', 'b'], [1, 2], [3]]), [{ a: 1, b: 2 }, { a: 3, b: '' }]);
  assert.deepEqual(records([['a']]), []);
});

test('rent is prorated like the app and never above the rent', () => {
  const t = { rent_amount: 1000, joining_date: '2026-12-01' };
  assert.equal(rentForMonth(t, 2026, 12), 1000); // 31-day month, full rent
  assert.equal(Math.round(rentForMonth({ ...t, joining_date: '2026-11-16' }, 2026, 11)), 500);
  assert.equal(rentForMonth({ ...t, checkout_date: '2026-10-31' }, 2026, 11), 0);
});

test('overdue, partly paid, due today and due soon are told apart', () => {
  const reminders = workspaceReminders({
    tabs: tabs([
      tenant('a', 'Ali', 5),
      tenant('b', 'Bea', 5),
      tenant('c', 'Cem', 20),
      tenant('d', 'Dev', 22),
      tenant('e', 'Eve', 28), // not due for a while
      tenant('f', 'Fay', 5),
    ], [
      payment('b', 400, '2026-11'),
      payment('f', 1000, '2026-11'),
      payment('a', 1000, '2026-10'), payment('b', 1000, '2026-10'),
      payment('c', 1000, '2026-10'), payment('d', 1000, '2026-10'),
      payment('e', 1000, '2026-10'),
      // Fay never paid October.
    ]),
    today: [2026, 11, 20],
  });
  const kinds = reminders.map((r) => `${r.kind}:${r.tenant}:${r.month}`).sort();
  assert.deepEqual(kinds, [
    'rent_due_soon:Dev:2026-11',
    'rent_due_today:Cem:2026-11',
    'rent_overdue:Ali:2026-11',
    'rent_overdue:Fay:2026-10',
    'rent_partial:Bea:2026-11',
  ].sort());
  assert.equal(reminders.find((r) => r.tenant === 'Bea').balance, 600);
});

test('bookings and the membership are included', () => {
  const reminders = workspaceReminders({
    tabs: tabs([], [], [
      ['b1', 'Moe', '2026-11-21', 'reserved'],
      ['b2', 'Lin', '2026-11-10', 'reserved'],
      ['b3', 'Old', '2026-11-10', 'checkedIn'],
    ]),
    account: { in_grace: true, grace_until: '2026-11-25T00:00:00Z' },
    today: [2026, 11, 20],
  });
  assert.deepEqual(reminders.map((r) => r.kind).sort(),
    ['move_in', 'move_in_passed', 'payment_failed']);
});

test('the daily summary leads with what is most urgent', () => {
  const digest = dailyDigest([
    { kind: 'rent_overdue', tenant: 'Ali', balance: 1000 },
    { kind: 'rent_partial', tenant: 'Bea', balance: 600 },
    { kind: 'rent_due_soon', tenant: 'Dev', balance: 1000, days: 2 },
  ]);
  assert.equal(digest.title, '2 rents overdue · AED 1,600');
  assert.match(digest.body, /Overdue: Ali, Bea/);
  assert.match(digest.body, /Due in the next few days: Dev/);
  assert.equal(digest.url, 'notifications');
  assert.equal(dailyDigest([]), null);
  assert.equal(dailyDigest([{ kind: 'trial_ending', days: 1 }]).url, 'billing');
});

test('local time follows the owner time zone', () => {
  const now = new Date('2026-11-30T21:30:00Z'); // 01:30 on 1 Dec in Dubai
  assert.deepEqual(localToday(now, 'Asia/Dubai'), [2026, 12, 1]);
  assert.equal(localHour(now, 'Asia/Dubai'), 1);
});

test('monthly and one-off discounts lower what reminders ask for', () => {
  assert.equal(rentForMonth({ rent_amount: 1000, monthly_discount: 100, joining_date: '2026-01-01' }, 2026, 11), 900);
  const header = ['payment_id', 'tenant_id', 'amount', 'payment_month', 'paid_date', 'discount'];
  const reminders = workspaceReminders({
    tabs: {
      Tenants: [[...tenantHeader, 'monthly_discount'],
        [...tenant('a', 'Ali', 5), 200], [...tenant('b', 'Bea', 5), ''], [...tenant('c', 'Cem', 5), '']],
      Payments: [header,
        ['p1', 'a', 500, '2026-11', '2026-11-02', ''],
        ['p2', 'b', 900, '2026-11', '2026-11-02', 100], // settled with a discount
        ['p3', 'c', 500, '2026-11', '2026-11-02', 100]],
      Bookings: [['booking_id']],
    },
    today: [2026, 11, 20],
  }).filter((r) => r.month === '2026-11');
  assert.deepEqual(reminders.map((r) => [r.tenant, r.balance]).sort(), [['Ali', 300], ['Cem', 400]]);
});

test('extra payments (with a label) never count as rent', () => {
  const header = ['payment_id', 'tenant_id', 'amount', 'payment_month', 'paid_date',
    'discount', 'label'];
  const reminders = workspaceReminders({
    tabs: {
      Tenants: [tenantHeader, tenant('a', 'Ali', 5), tenant('b', 'Bea', 5)],
      Payments: [header,
        ['p1', 'a', 1000, '2026-11', '2026-11-02', 0, 'Parking'],
        ['p2', 'b', 1000, '2026-11', '2026-11-02', 0, '']],
      Bookings: [['booking_id']],
    },
    account: null,
    today: [2026, 11, 20],
  });
  const overdue = reminders.filter((r) => r.month === '2026-11').map((r) => r.tenant);
  assert.deepEqual(overdue, ['Ali']);
});

test('daily summary uses the owner currency', () => {
  const digest = dailyDigest([
    { kind: 'rent_overdue', level: 'urgent', tenant: 'Ali', balance: 1250 },
  ], { currency: 'SAR' });
  assert.match(digest.title, /SAR 1,250/);
  assert.doesNotMatch(digest.title, /AED/);
});
