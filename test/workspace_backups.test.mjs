import test from 'node:test';
import assert from 'node:assert/strict';
import {
  backupStatus, COPY_FAILED, isRunning, RECONNECT, runBackup, RUNNING_WINDOW, WEEK,
} from '../supabase/functions/workspace-backups/backup-runner.mjs';

const binding = { spreadsheet_id: 'sheet', google_email: 'owner@example.com' };
const backup = {
  ...binding, due_at: '2026-11-30T00:00:00.000Z', dispatched_at: null,
  last_backup_at: null, last_file_id: null, last_error: null,
};

test('a successful run records the file and schedules the next week', async () => {
  const saved = [];
  const now = Date.parse('2026-11-30T10:00:00.000Z');
  const result = await runBackup({
    backup,
    getAccess: async (email) => { assert.equal(email, 'owner@example.com'); return 'token'; },
    copy: async (token) => { assert.equal(token, 'token'); return 'backup-file'; },
    save: async (fields) => saved.push(fields),
    now: () => now,
  });
  assert.equal(result.ok, true);
  assert.deepEqual(saved, [{
    last_backup_at: new Date(now).toISOString(),
    last_file_id: 'backup-file',
    last_error: null,
    due_at: new Date(now + WEEK).toISOString(),
    dispatched_at: null,
  }]);
});

test('expired Google access asks the owner to reconnect and copies nothing', async () => {
  const saved = [];
  let copied = false;
  const result = await runBackup({
    backup,
    getAccess: async () => { throw new Error('invalid_grant'); },
    copy: async () => { copied = true; },
    save: async (fields) => saved.push(fields),
  });
  assert.equal(result.ok, false);
  assert.equal(result.reconnect, true);
  assert.equal(copied, false);
  assert.deepEqual(saved, [{ last_error: RECONNECT }]);
});

test('a failed copy keeps the retry window and hides Google internals', async () => {
  const saved = [];
  const result = await runBackup({
    backup,
    getAccess: async () => 'token',
    copy: async () => { throw new Error('Google request failed (500) {"secret":1}'); },
    save: async (fields) => saved.push(fields),
  });
  assert.equal(result.error, COPY_FAILED);
  assert.deepEqual(saved, [{ last_error: COPY_FAILED }]);
  assert.ok(!('dispatched_at' in saved[0]), 'scheduler retries after its window');

  const readable = Object.assign(new Error('The backup cannot be the live workspace.'), { readable: true });
  const second = await runBackup({
    backup, getAccess: async () => 'token', copy: async () => { throw readable; }, save: async () => {},
  });
  assert.equal(second.error, 'The backup cannot be the live workspace.');
});

test('status reports the current workspace only', () => {
  const now = Date.parse('2026-11-30T10:00:00.000Z');
  assert.deepEqual(backupStatus(undefined, binding), { enabled: false, workspace_changed: false });
  assert.deepEqual(backupStatus({ ...backup, spreadsheet_id: 'old' }, binding),
    { enabled: false, workspace_changed: true });
  const status = backupStatus(
    { ...backup, dispatched_at: new Date(now - 60_000).toISOString() }, binding, now);
  assert.equal(status.enabled, true);
  assert.equal(status.running, true);
  assert.equal(status.next_backup_at, backup.due_at);
});

test('a run is only considered in progress for a short window', () => {
  const now = Date.parse('2026-11-30T10:00:00.000Z');
  assert.equal(isRunning({ dispatched_at: null }, now), false);
  assert.equal(isRunning({ dispatched_at: new Date(now - RUNNING_WINDOW + 1000).toISOString() }, now), true);
  assert.equal(isRunning({ dispatched_at: new Date(now - RUNNING_WINDOW - 1000).toISOString() }, now), false);
});
