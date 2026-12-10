-- Employees can now be allowed to edit tenant details (name and phone) and
-- to record and view expenses.
alter table public.workspace_employees
  drop constraint if exists workspace_employees_permissions_check;
alter table public.workspace_employees
  add constraint workspace_employees_permissions_check check (
    cardinality(permissions) > 0 and permissions <@
    array['occupancy', 'bookings', 'collect_rent', 'payment_history',
      'void_payments', 'edit_tenants', 'expenses']::text[]
    and (not ('void_payments' = any(permissions)) or 'payment_history' = any(permissions))
  );
