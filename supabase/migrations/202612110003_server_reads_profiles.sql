-- Server functions read owner and employee profiles: the workspace name an
-- employee sees, employee names on receipts and activity, and the owner's
-- currency (workspace-employees, push-notifications). Projects whose
-- service_role lost its default table privileges answer "permission denied
-- for table profiles". Read access is enough: people update their own
-- profile from the app.
grant select on public.profiles to service_role;

notify pgrst, 'reload schema';
