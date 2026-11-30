/// The backup decisions, kept free of Deno and database details so they can be
/// tested on their own. index.ts supplies Google access, the copy step and the
/// row update.

export const WEEK = 7 * 24 * 60 * 60 * 1000;

/// A backup that started this recently is treated as still running.
export const RUNNING_WINDOW = 10 * 60 * 1000;

export const RECONNECT =
  'Google access has expired. Reconnect Google in Settings, then choose Back up now.';
export const COPY_FAILED =
  'Google Drive did not accept the backup. Bedspace will try again within an hour.';
export const SERVER_SETUP =
  'Backups are not configured correctly on the server (Google OAuth client or token key). Reconnecting will not help; check the workspace-backups function logs.';

/// Errors that are a server setup problem rather than expired access.
const setupErrors = new Set(['GoogleClientError', 'VaultKeyError']);

/// True while a run started within [RUNNING_WINDOW] has not finished.
export function isRunning(backup, now = Date.now()) {
  if (!backup?.dispatched_at) return false;
  const started = Date.parse(backup.dispatched_at);
  return Number.isFinite(started) && now - started < RUNNING_WINDOW;
}

/// What the app shows. A backup for a different spreadsheet or Google account
/// (the owner switched workspace) counts as off until it is turned on again.
export function backupStatus(backup, binding, now = Date.now()) {
  const current = !!backup && !!binding &&
    backup.spreadsheet_id === binding.spreadsheet_id &&
    backup.google_email === binding.google_email;
  if (!current) {
    return { enabled: false, workspace_changed: !!backup && !!binding };
  }
  return {
    enabled: true,
    running: isRunning(backup, now),
    next_backup_at: backup.due_at,
    last_backup_at: backup.last_backup_at,
    last_file_id: backup.last_file_id,
    last_error: backup.last_error,
  };
}

/// Copy the workspace into the owner's Backup spreadsheet once.
///
/// - getAccess(email) returns a Google access token, or throws when the
///   owner must reconnect.
/// - copy(token) writes the Backup spreadsheet and returns its file id.
/// - save(fields) updates the backup row.
///
/// On failure `dispatched_at` is left set, so the scheduler retries after
/// its one-hour window; the previous Backup spreadsheet stays untouched.
export async function runBackup({ backup, getAccess, copy, save, now = Date.now }) {
  let token;
  try {
    token = await getAccess(backup.google_email);
  } catch (error) {
    console.error('Backup: Google access failed', error);
    if (setupErrors.has(error?.constructor?.name)) {
      await save({ last_error: SERVER_SETUP });
      return { ok: false, error: SERVER_SETUP };
    }
    await save({ last_error: RECONNECT });
    return { ok: false, error: RECONNECT, reconnect: true };
  }
  try {
    const file = await copy(token);
    const finished = now();
    const fields = {
      last_backup_at: new Date(finished).toISOString(),
      last_file_id: file,
      last_error: null,
      due_at: new Date(finished + WEEK).toISOString(),
      dispatched_at: null,
    };
    await save(fields);
    return { ok: true, ...fields };
  } catch (error) {
    console.error('Backup: copying to the Backup spreadsheet failed', error);
    // Messages from the copy step that are written for people are kept.
    const message = error?.readable ? error.message : COPY_FAILED;
    await save({ last_error: message });
    return { ok: false, error: message };
  }
}
