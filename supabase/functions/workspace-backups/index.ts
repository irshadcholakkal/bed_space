import { timingSafeEqual } from "node:crypto";
import { database, required } from "../_shared/backend.ts";
import { renewGoogleAccess } from "../_shared/google-vault.mjs";
import { googleVault } from "../_shared/google-vault-store.ts";
import { backupStatus, isRunning, runBackup } from "./backup-runner.mjs";

import {
  counts,
  findBackup,
  readRecoveryFile,
  readTabs,
  RecoveryError,
  recoveryFile,
  refreshBackup,
  replaceTabs,
} from "./workbook.ts";

type Binding = { spreadsheet_id: string; google_email: string };
type Backup = Binding & {
  due_at: string;
  dispatched_at: string | null;
  last_backup_at: string | null;
  last_file_id: string | null;
  last_error: string | null;
};

const encoder = new TextEncoder();

function scope(table: string, column: string, id: string) {
  return `${table}?${new URLSearchParams({ [column]: `eq.${id}` })}`;
}

function update(path: string, body: object) {
  return database(path, { method: "PATCH", body: JSON.stringify(body) });
}

/// Google access for the owner from the shared server vault. A refresh token
/// handed over right after Google consent is validated and saved first.
async function googleAccess(owner: string, email: string, supplied?: string) {
  const { access_token } = await renewGoogleAccess({
    owner,
    email,
    refreshToken: supplied,
    key: await googleVault.key(),
    load: googleVault.load,
    save: googleVault.save,
    clientId: required("GOOGLE_OAUTH_CLIENT_ID"),
    clientSecret: required("GOOGLE_OAUTH_CLIENT_SECRET"),
  });
  return access_token as string;
}

async function binding(owner: string): Promise<Binding | undefined> {
  const [result] = await database(scope("storage_bindings", "user_id", owner));
  return result;
}

/// Mark the row as running (so the scheduler leaves it alone), copy once,
/// and record the outcome on the row.
async function backUp(owner: string, backup: Backup, supplied?: string) {
  const path = scope("workspace_backups", "owner_id", owner);
  const startedAt = new Date().toISOString();
  await update(path, { dispatched_at: startedAt });
  return runBackup({
    backup,
    getAccess: (email: string) => googleAccess(owner, email, supplied),
    copy: (token: string) =>
      refreshBackup(owner, backup.spreadsheet_id, token),
    save: (fields: object) => update(path, fields),
  });
}

/// Scheduled run, dispatched by pg_cron for a row whose week is up.
async function scheduled(owner: string, dispatchedAt: string) {
  const path = scope("workspace_backups", "owner_id", owner) + "&" +
    new URLSearchParams({ dispatched_at: `eq.${dispatchedAt}` });
  const [backup]: Backup[] = await database(path);
  if (!backup) return { ok: true };
  const current = await binding(owner);
  if (!backupStatus(backup, current).enabled) {
    // The owner switched workspace; stop backing up the old one.
    await database(path, { method: "DELETE" });
    return { ok: true };
  }
  return await runBackup({
    backup,
    getAccess: (email: string) => googleAccess(owner, email),
    copy: (token: string) =>
      refreshBackup(owner, backup.spreadsheet_id, token),
    save: (fields: object) => update(path, fields),
  });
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
  if (request.method !== "POST") {
    return reply({ error: "Method not allowed" }, 405);
  }

  try {
    const cronHeader = request.headers.get("x-backup-secret");
    if (cronHeader !== null) {
      const provided = encoder.encode(cronHeader);
      const expected = encoder.encode(required("BACKUP_CRON_SECRET"));
      if (
        provided.length !== expected.length ||
        !timingSafeEqual(provided, expected)
      ) {
        return reply({ error: "Unauthorized" }, 401);
      }
      const { owner_id, dispatched_at } = await request.json();
      if (
        typeof owner_id !== "string" || !/^[0-9a-f-]{36}$/i.test(owner_id) ||
        typeof dispatched_at !== "string" ||
        !Number.isFinite(Date.parse(dispatched_at))
      ) {
        return reply({ error: "Invalid scheduled backup" }, 400);
      }
      const result = await scheduled(owner_id, dispatched_at);
      // A failed run is recorded on the row; the status code shows in logs.
      return reply({ ok: result.ok }, result.ok ? 200 : 502);
    }

    const auth = await fetch(`${required("SUPABASE_URL")}/auth/v1/user`, {
      headers: {
        apikey: required("SUPABASE_ANON_KEY"),
        Authorization: request.headers.get("Authorization") ?? "",
      },
      signal: AbortSignal.timeout(10000),
    });
    if (!auth.ok) return reply({ error: "Sign in to manage backups." }, 401);
    const user = await auth.json();
    if (!user.email_confirmed_at) {
      return reply({ error: "Verify your account first." }, 403);
    }

    const input = await request.json();
    const path = scope("workspace_backups", "owner_id", user.id);
    if (input.action === "disable") {
      await database(path, { method: "DELETE" });
      return reply({ enabled: false });
    }

    const current = await binding(user.id);
    if (
      ["report", "recovery_file", "preview_restore", "restore"].includes(
        input.action,
      )
    ) {
      if (!current) {
        return reply({ error: "Connect your workspace first." }, 409);
      }
      if (
        typeof input.access_token !== "string" || !input.access_token ||
        input.access_token.length > 4096
      ) {
        return reply({ error: "Reconnect Google and try again." }, 400);
      }

      if (input.spreadsheet_id !== current.spreadsheet_id) {
        return reply({
          error: "The workspace changed. Preview the recovery file again.",
        }, 409);
      }
      const token = input.access_token;
      if (input.action === "report") {
        return reply({ tabs: await readTabs(current.spreadsheet_id, token) });
      }
      if (input.action === "recovery_file") {
        const source = input.from_weekly_backup
          ? await findBackup(user.id, token)
          : current.spreadsheet_id;
        if (!source) {
          return reply({ error: "The first weekly backup is pending." }, 409);
        }
        return reply(recoveryFile(user.id, await readTabs(source, token)));
      }

      const tabs = readRecoveryFile(user.id, input.file);
      if (input.action === "preview_restore") {
        return reply({
          counts: counts(tabs),
          spreadsheet_id: current.spreadsheet_id,
        });
      }
      await replaceTabs(current.spreadsheet_id, token, tabs);
      return reply({ restored: true });
    }

    const [existing]: Backup[] = await database(path);
    if (input.action === "status") {
      return reply(backupStatus(existing, current));
    }
    if (input.action !== "enable" && input.action !== "backup_now") {
      return reply({ error: "Unknown action" }, 400);
    }
    if (!current) return reply({ error: "Connect your workspace first." }, 409);

    const supplied = input.refresh_token;
    if (
      supplied !== undefined &&
      (typeof supplied !== "string" || !supplied || supplied.length > 4096)
    ) {
      return reply({ error: "Reconnect Google and try again." }, 400);
    }

    let backup = backupStatus(existing, current).enabled ? existing : undefined;
    if (!backup) {
      if (input.action === "backup_now") {
        return reply({ error: "Turn on automatic backups first." }, 409);
      }
      // Turning backups on (or on again after switching workspace).
      const row = {
        owner_id: user.id,
        spreadsheet_id: current.spreadsheet_id,
        google_email: current.google_email,
        due_at: new Date().toISOString(),
        dispatched_at: null,
        last_backup_at: null,
        last_file_id: null,
        last_error: null,
        // Unused since backups read the shared Google vault. Set so a
        // database that still requires the old column accepts the row.
        encrypted_refresh_token: "",
      };
      await database("workspace_backups?on_conflict=owner_id", {
        method: "POST",
        headers: { Prefer: "resolution=merge-duplicates,return=minimal" },
        body: JSON.stringify(row),
      });
      backup = row;
    } else if (isRunning(backup)) {
      return reply(backupStatus(backup, current));
    }

    // Run now, so the owner sees the first backup (or the reason it failed)
    // straight away instead of waiting for the scheduler. Copying every tab
    // can take a while, so it finishes in the background and the app polls
    // "status"; a browser kept waiting would lose the reply.
    const job = backUp(user.id, backup, supplied);
    const runtime = (globalThis as unknown as {
      EdgeRuntime?: { waitUntil(promise: Promise<unknown>): void };
    }).EdgeRuntime;
    if (runtime?.waitUntil) {
      runtime.waitUntil(job.catch(() => undefined));
      // backUp marks the row as running before it starts copying.
      await new Promise((resolve) => setTimeout(resolve, 300));
      const [started]: Backup[] = await database(path);
      return reply({ ...backupStatus(started, current), running: true });
    }
    const result = await job;
    const [saved]: Backup[] = await database(path);
    return reply({ ...backupStatus(saved, current), ran: result.ok });
  } catch (error) {
    if (error instanceof RecoveryError) {
      return reply({ error: error.message }, 422);
    }
    // Details go to the function logs only (Supabase > Edge Functions > Logs).
    console.error("workspace-backups failed", error);
    return reply(
      { error: "Workspace data is temporarily unavailable." },
      503,
    );
  }
});
