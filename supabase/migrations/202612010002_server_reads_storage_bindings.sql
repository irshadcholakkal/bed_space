-- Server functions (workspace-backups, push-notifications, workspace-employees)
-- look up which spreadsheet is the owner's workspace. Projects whose
-- service_role lost its default table privileges answer
-- "permission denied for table storage_bindings". Read access is enough:
-- only the owner's app writes this table.
grant select on public.storage_bindings to service_role;

notify pgrst, 'reload schema';
