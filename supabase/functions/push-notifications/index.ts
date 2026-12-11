import { timingSafeEqual } from "node:crypto";
import webpush from "npm:web-push@3.6.7";
import { database, required } from "../_shared/backend.ts";
import { renewGoogleAccess } from "../_shared/google-vault.mjs";
import { googleVault } from "../_shared/google-vault-store.ts";
import {
  dailyDigest,
  localHour,
  localToday,
  workspaceReminders,
} from "../_shared/reminders.mjs";
import { readTabs } from "../workspace-backups/workbook.ts";

/// Push notifications for owners.
///
/// From the app (signed in): "config" (public key + settings), "subscribe",
/// "unsubscribe", "settings" and "test".
/// From pg_cron (x-notifications-secret): "send_due" sends each owner one
/// daily summary at their chosen local hour, if anything needs attention.

type Settings = {
  owner_id: string;
  enabled: boolean;
  days_before: number;
  send_hour: number;
  time_zone: string;
  last_sent_on: string | null;
};
type PushRow = { endpoint: string; owner_id: string; p256dh: string; auth: string };
type Message = { title: string; body: string; url: string; tag: string };

const encoder = new TextEncoder();
const LIVE = ["active", "trialing", "past_due", "incomplete", "unpaid"];
const eq = (value: string) => `eq.${value}`;
const query = (table: string, filters: Record<string, string>) =>
  `${table}?${new URLSearchParams(filters)}`;

function vapid() {
  webpush.setVapidDetails(
    // A contact for push services; the app's address avoids sharing an email.
    Deno.env.get("VAPID_SUBJECT") || required("APP_URL"),
    required("VAPID_PUBLIC_KEY"),
    required("VAPID_PRIVATE_KEY"),
  );
}

function validZone(zone: unknown): zone is string {
  if (typeof zone !== "string" || zone.length > 64) return false;
  try {
    new Intl.DateTimeFormat("en", { timeZone: zone });
    return true;
  } catch {
    return false;
  }
}

/// Sends [message] to every device of [owner]. Devices the push service
/// says are gone (404/410) are removed. Returns how many received it.
async function sendTo(owner: string, message: Message) {
  vapid();
  const rows: PushRow[] = await database(query("push_subscriptions", { owner_id: eq(owner) }));
  let delivered = 0;
  for (const row of rows) {
    try {
      await webpush.sendNotification(
        { endpoint: row.endpoint, keys: { p256dh: row.p256dh, auth: row.auth } },
        JSON.stringify(message),
        { TTL: 12 * 60 * 60, urgency: "normal" },
      );
      delivered++;
      await database(query("push_subscriptions", { endpoint: eq(row.endpoint) }), {
        method: "PATCH",
        body: JSON.stringify({ last_success_at: new Date().toISOString() }),
      });
    } catch (error) {
      const status = (error as { statusCode?: number }).statusCode;
      if (status === 404 || status === 410) {
        await database(query("push_subscriptions", { endpoint: eq(row.endpoint) }), {
          method: "DELETE",
        });
      }
    }
  }
  return delivered;
}

/// Membership facts for the reminders, like account_access() in SQL.
async function account(owner: string) {
  const [row] = await database(query("subscriptions", { user_id: eq(owner) }));
  if (!row) return undefined;
  const now = Date.now();
  const time = (value: string | null) => value ? Date.parse(value) : 0;
  const paidOrTrial = Math.max(time(row.trial_ends_at), time(row.paid_until));
  const until = Math.max(paidOrTrial, time(row.grace_until));
  return {
    access_until: new Date(until).toISOString(),
    paid_until: row.paid_until,
    grace_until: row.grace_until,
    in_grace: !!row.grace_until && time(row.grace_until) > now && paidOrTrial <= now,
    subscribed: LIVE.includes(row.stripe_status),
    cancel_at_period_end: row.cancel_at_period_end === true,
  };
}

/// Today's summary for one owner, or null when nothing needs attention.
async function digestFor(settings: Settings, today: [number, number, number]) {
  const [binding] = await database(
    query("storage_bindings", { user_id: eq(settings.owner_id) }),
  );
  let tabs = { Tenants: [], Payments: [], Bookings: [] } as Record<string, unknown[][]>;
  let googleProblem = false;
  let googleError: string | null = null;
  if (binding?.spreadsheet_id) {
    try {
      tabs = await readWorkspace(settings.owner_id, binding);
    } catch (error) {
      // Still send membership reminders, and say why rent ones are missing.
      // Keep the reason: "reconnect Google" alone hides server setup errors.
      googleProblem = true;
      googleError = `${(error as Error)?.name ?? "Error"}: ${
        String((error as Error)?.message ?? error)
      }`.slice(0, 200);
      console.error("push-notifications google", settings.owner_id, googleError);
    }
  }
  const [profile] = await database(
    query("profiles", { user_id: eq(settings.owner_id), select: "currency" }),
  ).catch(() => []);
  const digest = dailyDigest(workspaceReminders({
    tabs,
    account: await account(settings.owner_id),
    today,
    daysBefore: settings.days_before,
    googleProblem,
  }), { currency: profile?.currency ?? "AED" });
  return { digest, googleError };
}

async function readWorkspace(
  owner: string,
  binding: { spreadsheet_id: string; google_email: string },
) {
    const { access_token } = await renewGoogleAccess({
      owner,
      email: binding.google_email,
      key: await googleVault.key(),
      load: googleVault.load,
      save: googleVault.save,
      clientId: required("GOOGLE_OAUTH_CLIENT_ID"),
      clientSecret: required("GOOGLE_OAUTH_CLIENT_SECRET"),
    });
    return await readTabs(binding.spreadsheet_id, access_token) as Record<string, unknown[][]>;
}

/// Owners whose local send hour has come and who have not had today's.
async function sendDue() {
  const owners: Settings[] = await database(
    query("notification_settings", { enabled: "is.true", select: "*" }),
  );
  const now = new Date();
  let sent = 0;
  for (const settings of owners) {
    const zone = validZone(settings.time_zone) ? settings.time_zone : "Asia/Dubai";
    const today = localToday(now, zone) as [number, number, number];
    const date = today.map((part, i) => i ? String(part).padStart(2, "0") : part).join("-");
    if (settings.last_sent_on === date || localHour(now, zone) < settings.send_hour) continue;
    const path = query("notification_settings", { owner_id: eq(settings.owner_id) });
    // Claim today first, so an overlapping run cannot send it twice.
    await database(path, {
      method: "PATCH",
      body: JSON.stringify({ last_sent_on: date }),
    });
    try {
      const { digest, googleError } = await digestFor(settings, today);
      if (digest) sent += await sendTo(settings.owner_id, digest) > 0 ? 1 : 0;
      await database(path, {
        method: "PATCH",
        body: JSON.stringify({ last_error: googleError }),
      });
    } catch (error) {
      // Logged on the row; the owner still sees everything in the app.
      await database(path, {
        method: "PATCH",
        body: JSON.stringify({
          last_error: String((error as Error)?.message ?? error).slice(0, 200),
        }),
      });
    }
  }
  return { owners: owners.length, sent };
}

Deno.serve(async (request) => {
  const headers = {
    "Access-Control-Allow-Origin": "*",
    "Access-Control-Allow-Headers":
      "authorization, apikey, content-type, x-client-info",
    "Access-Control-Allow-Methods": "POST, OPTIONS",
    "Cache-Control": "no-store",
  };
  const reply = (body: object, status = 200) =>
    Response.json(body, { status, headers });
  if (request.method === "OPTIONS") return new Response(null, { headers });
  if (request.method !== "POST") return reply({ error: "Method not allowed" }, 405);

  try {
    const cron = request.headers.get("x-notifications-secret");
    if (cron !== null) {
      const provided = encoder.encode(cron);
      const expected = encoder.encode(required("NOTIFICATIONS_CRON_SECRET"));
      if (provided.length !== expected.length || !timingSafeEqual(provided, expected)) {
        return reply({ error: "Unauthorized" }, 401);
      }
      return reply(await sendDue());
    }

    const auth = await fetch(`${required("SUPABASE_URL")}/auth/v1/user`, {
      headers: {
        apikey: required("SUPABASE_ANON_KEY"),
        Authorization: request.headers.get("Authorization") ?? "",
      },
      signal: AbortSignal.timeout(10000),
    });
    if (!auth.ok) return reply({ error: "Sign in to manage notifications." }, 401);
    const user = await auth.json();
    const input = await request.json().catch(() => ({}));
    const settingsPath = query("notification_settings", { owner_id: eq(user.id) });
    const [current]: Settings[] = await database(settingsPath);

    switch (input.action) {
      case "config": {
        const devices: PushRow[] = await database(
          query("push_subscriptions", { owner_id: eq(user.id), select: "endpoint" }),
        );
        return reply({
          public_key: required("VAPID_PUBLIC_KEY"),
          enabled: current?.enabled ?? false,
          days_before: current?.days_before ?? 3,
          send_hour: current?.send_hour ?? 9,
          devices: devices.length,
        });
      }
      case "subscribe": {
        const sub = input.subscription;
        const endpoint = sub?.endpoint;
        const keys = sub?.keys;
        if (
          typeof endpoint !== "string" || !endpoint.startsWith("https://") ||
          endpoint.length > 2048 || typeof keys?.p256dh !== "string" ||
          typeof keys?.auth !== "string" || keys.p256dh.length > 256 ||
          keys.auth.length > 64
        ) {
          return reply({ error: "This browser sent an invalid subscription." }, 400);
        }
        await database("push_subscriptions?on_conflict=endpoint", {
          method: "POST",
          headers: { Prefer: "resolution=merge-duplicates,return=minimal" },
          body: JSON.stringify({
            endpoint,
            owner_id: user.id,
            p256dh: keys.p256dh,
            auth: keys.auth,
            user_agent: String(request.headers.get("user-agent") ?? "").slice(0, 200),
          }),
        });
        await database("notification_settings?on_conflict=owner_id", {
          method: "POST",
          headers: { Prefer: "resolution=merge-duplicates,return=minimal" },
          body: JSON.stringify({
            owner_id: user.id,
            enabled: true,
            ...(validZone(input.time_zone) && { time_zone: input.time_zone }),
            ...(Number.isInteger(input.days_before) && input.days_before >= 0 &&
              input.days_before <= 14 && { days_before: input.days_before }),
            updated_at: new Date().toISOString(),
          }),
        });
        return reply({ enabled: true });
      }
      case "unsubscribe": {
        if (typeof input.endpoint === "string") {
          await database(
            query("push_subscriptions", { endpoint: eq(input.endpoint), owner_id: eq(user.id) }),
            { method: "DELETE" },
          );
        }
        const left: PushRow[] = await database(
          query("push_subscriptions", { owner_id: eq(user.id), select: "endpoint" }),
        );
        if (!left.length && current) {
          await database(settingsPath, {
            method: "PATCH",
            body: JSON.stringify({ enabled: false, updated_at: new Date().toISOString() }),
          });
        }
        return reply({ enabled: left.length > 0 });
      }
      case "settings": {
        const days = input.days_before;
        const hour = input.send_hour;
        if (
          (days !== undefined && !(Number.isInteger(days) && days >= 0 && days <= 14)) ||
          (hour !== undefined && !(Number.isInteger(hour) && hour >= 0 && hour <= 23))
        ) {
          return reply({ error: "Choose a valid reminder setting." }, 400);
        }
        if (current) {
          await database(settingsPath, {
            method: "PATCH",
            body: JSON.stringify({
              ...(days !== undefined && { days_before: days }),
              ...(hour !== undefined && { send_hour: hour }),
              ...(validZone(input.time_zone) && { time_zone: input.time_zone }),
              updated_at: new Date().toISOString(),
            }),
          });
        }
        return reply({ ok: true });
      }
      case "test": {
        const delivered = await sendTo(user.id, {
          title: "Notifications are on",
          body: "You will get a daily summary of rent due, overdue rent, " +
            "bookings and membership reminders.",
          url: "notifications",
          tag: "test",
        });
        if (!delivered) {
          return reply({ error: "No device received it. Turn notifications off and on again." }, 409);
        }
        return reply({ delivered });
      }
      default:
        return reply({ error: "Unknown action" }, 400);
    }
  } catch (error) {
    console.error("push-notifications", error);
    return reply({ error: "Notifications are temporarily unavailable." }, 503);
  }
});
