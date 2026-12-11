/// Daily reminder summary for push notifications, worked out on the server
/// from the owner's workspace spreadsheet. The rules match the app's
/// notification centre (lib/data/models/app_reminders.dart) and Financials
/// (lib/data/models/month_financials.dart).

const DAY = 24 * 60 * 60 * 1000;

/// Rows of a tab (header row first) as objects keyed by header.
export function records(rows) {
  if (!Array.isArray(rows) || rows.length < 2) return [];
  const [header, ...body] = rows;
  return body.map((row) =>
    Object.fromEntries(header.map((name, i) => [String(name), row?.[i] ?? ''])));
}

const money = (value) => Math.round(value * 100) / 100;
const text = (value) => String(value ?? '').trim();
const number = (value) => {
  const parsed = Number.parseFloat(String(value ?? ''));
  return Number.isFinite(parsed) ? parsed : 0;
};

/// A calendar day as [year, month (1-12), day], or null.
function dateOf(value) {
  const match = /^(\d{4})-(\d{2})-(\d{2})/.exec(text(value));
  return match ? [Number(match[1]), Number(match[2]), Number(match[3])] : null;
}
const dayNumber = ([y, m, d]) => Date.UTC(y, m - 1, d) / DAY;
const daysInMonth = (y, m) => new Date(Date.UTC(y, m, 0)).getUTCDate();
const monthKey = (y, m) => `${y}-${String(m).padStart(2, '0')}`;

/// Rent owed for a month after the tenant's monthly discount, which is
/// prorated with the rent in move-in and check-out months.
export function rentForMonth(tenant, y, m) {
  const full = fullRentForMonth(tenant, y, m);
  const rent = number(tenant.rent_amount);
  const discount = Math.max(0, number(tenant.monthly_discount));
  if (discount <= 0 || rent <= 0) return full;
  return Math.max(0, full - discount * (full / rent));
}

/// Rent owed for a month before discounts: prorated (rent / 30 per day,
/// never above the rent) in the move-in and check-out months.
export function fullRentForMonth(tenant, y, m) {
  const rent = number(tenant.rent_amount);
  const join = dateOf(tenant.joining_date);
  if (!join) return 0;
  const leave = dateOf(tenant.checkout_date);
  const last = daysInMonth(y, m);
  const start = dayNumber([y, m, 1]);
  const end = dayNumber([y, m, last]);
  if (dayNumber(join) > end || (leave && dayNumber(leave) < start)) return 0;
  const joinsNow = join[0] === y && join[1] === m;
  const leavesNow = leave && leave[0] === y && leave[1] === m;
  if (!joinsNow && !leavesNow) return rent;
  const from = joinsNow ? join[2] : 1;
  const to = leavesNow ? leave[2] : last;
  if (from === 1 && to === last) return rent;
  return Math.min(rent, (rent / 30) * Math.max(0, to - from + 1));
}

/// Today's date where the owner lives, as [y, m, d].
export function localToday(now, timeZone) {
  const parts = new Intl.DateTimeFormat('en-CA', {
    timeZone, year: 'numeric', month: '2-digit', day: '2-digit',
  }).format(now);
  return dateOf(parts);
}

/// The current hour (0-23) where the owner lives.
export function localHour(now, timeZone) {
  return Number(new Intl.DateTimeFormat('en-GB', {
    timeZone, hour: '2-digit', hourCycle: 'h23',
  }).format(now));
}

/// Reminders for one owner: rent (this month and last), bookings and the
/// membership. Each has a level: urgent, soon or info.
export function workspaceReminders({ tabs, account, today, daysBefore = 3, googleProblem = false }) {
  const tenants = records(tabs.Tenants);
  const payments = records(tabs.Payments);
  const bookings = records(tabs.Bookings);
  const todayNumber = dayNumber(today);
  const out = [];
  if (googleProblem) out.push({ kind: 'google_reconnect', level: 'urgent' });

  for (const offset of [-1, 0]) {
    const date = new Date(Date.UTC(today[0], today[1] - 1 + offset, 1));
    const y = date.getUTCFullYear();
    const m = date.getUTCMonth() + 1;
    const month = monthKey(y, m);
    for (const tenant of tenants) {
      const id = text(tenant.tenant_id);
      if (!id) continue;
      const rent = money(rentForMonth(tenant, y, m));
      const paid = money(payments
        // Labelled payments are extras (e.g. parking), never rent.
        .filter((p) => text(p.tenant_id) === id && text(p.payment_month) === month
          && !text(p.label))
        // A discount given with a payment settles rent like money does.
        .reduce((sum, p) => sum + number(p.amount) + Math.max(0, number(p.discount)), 0));
      if (rent <= 0 || paid >= rent) continue;
      const dueDay = Math.min(Math.max(1, Math.trunc(number(tenant.rent_due_day)) || 1),
        daysInMonth(y, m));
      const daysLeft = dayNumber([y, m, dueDay]) - todayNumber;
      const balance = money(rent - paid);
      const base = { tenant: text(tenant.tenant_name) || 'A tenant', balance, month };
      if (daysLeft < 0) {
        out.push({ ...base, kind: paid > 0 ? 'rent_partial' : 'rent_overdue', level: 'urgent' });
      } else if (offset === 0 && daysLeft <= daysBefore) {
        out.push({ ...base, kind: daysLeft === 0 ? 'rent_due_today' : 'rent_due_soon',
          level: daysLeft === 0 ? 'soon' : 'info', days: daysLeft });
      }
    }
  }

  for (const booking of bookings) {
    if (text(booking.status) !== 'reserved') continue;
    const moveIn = dateOf(booking.move_in_date);
    if (!moveIn) continue;
    const days = dayNumber(moveIn) - todayNumber;
    const name = text(booking.tenant_name) || 'A tenant';
    if (days < 0) out.push({ kind: 'move_in_passed', level: 'soon', tenant: name });
    else if (days <= 1) out.push({ kind: 'move_in', level: 'info', tenant: name, days });
  }

  if (account) {
    const until = dateOf(account.access_until);
    const left = until ? dayNumber(until) - todayNumber : null;
    if (account.in_grace) {
      out.push({ kind: 'payment_failed', level: 'urgent', until: account.grace_until });
    } else if (!account.subscribed && !account.paid_until && left !== null && left >= 0 && left <= 3) {
      out.push({ kind: 'trial_ending', level: 'soon', days: left });
    } else if ((account.cancel_at_period_end || !account.subscribed) && account.paid_until &&
        left !== null && left >= 0 && left <= 7) {
      out.push({ kind: 'plan_ending', level: 'soon', days: left });
    }
  }
  return out;
}

/// "AED 1,250" in the owner's currency (an ISO code such as AED, SAR, USD).
const amount = (value, currency = 'AED') => `${/^[A-Z]{3}$/.test(currency) ? currency : 'AED'} ${value.toLocaleString('en-US', {
  minimumFractionDigits: value % 1 ? 2 : 0, maximumFractionDigits: 2 })}`;
const plural = (count, one, many) => `${count} ${count === 1 ? one : many}`;
const names = (items) => {
  const shown = items.slice(0, 3).map((item) => item.tenant);
  return items.length > 3 ? `${shown.join(', ')} and ${items.length - 3} more` : shown.join(', ');
};

/// One short notification summing up the day, or null when nothing needs
/// attention. Urgent items lead the title.
export function dailyDigest(reminders, { currency = 'AED' } = {}) {
  if (!reminders.length) return null;
  const late = reminders.filter((r) => r.kind === 'rent_overdue' || r.kind === 'rent_partial');
  const today = reminders.filter((r) => r.kind === 'rent_due_today');
  const soon = reminders.filter((r) => r.kind === 'rent_due_soon');
  const moving = reminders.filter((r) => r.kind === 'move_in' || r.kind === 'move_in_passed');
  const account = reminders.find((r) => ['payment_failed', 'trial_ending', 'plan_ending'].includes(r.kind));
  const lines = [];
  let title;
  if (account?.kind === 'payment_failed') title = 'Membership payment failed: update your card';
  if (reminders.some((r) => r.kind === 'google_reconnect')) {
    title ??= 'Reconnect Google';
    lines.push('Reconnect Google in Settings so sync and rent reminders keep working.');
  }
  if (late.length) {
    const total = late.reduce((sum, r) => sum + r.balance, 0);
    title ??= `${plural(late.length, 'rent', 'rents')} overdue · ${amount(money(total), currency)}`;
    lines.push(`Overdue: ${names(late)}`);
  }
  if (today.length) {
    title ??= `${plural(today.length, 'rent', 'rents')} due today`;
    lines.push(`Due today: ${names(today)}`);
  }
  if (soon.length) {
    title ??= `${plural(soon.length, 'rent', 'rents')} due soon`;
    lines.push(`Due in the next few days: ${names(soon)}`);
  }
  if (moving.length) {
    title ??= 'Booking reminder';
    lines.push(moving.map((r) => r.kind === 'move_in'
      ? `${r.tenant} moves in ${r.days === 0 ? 'today' : 'tomorrow'}`
      : `${r.tenant}'s booking is not checked in`).join(' · '));
  }
  if (account && account.kind !== 'payment_failed') {
    const when = account.days === 0 ? 'today' : `in ${plural(account.days, 'day', 'days')}`;
    title ??= account.kind === 'trial_ending' ? `Free trial ends ${when}` : `Membership ends ${when}`;
    lines.push(account.kind === 'trial_ending'
      ? `Free trial ends ${when}: subscribe to keep your workspace.`
      : `Membership ends ${when} and will not renew.`);
  }
  if (account?.kind === 'payment_failed') {
    lines.unshift('Update your card to keep the workspace open.');
  }
  return {
    title,
    body: lines.join('\n'),
    url: account && !late.length && !today.length && !soon.length ? 'billing' : 'notifications',
    tag: 'daily-reminders',
  };
}
