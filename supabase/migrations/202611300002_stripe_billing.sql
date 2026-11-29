-- Stripe Billing for Bedspace memberships. Run after
-- 202611100002_billing_administration.sql.
--
-- Access still comes from subscriptions.paid_until (see account_access()).
-- Only the signature-verified stripe-webhook function changes it, through the
-- service-role functions below. Browser redirects never grant access.

alter table public.subscriptions
  add column stripe_customer_id text unique,
  add column stripe_subscription_id text,
  add column stripe_status text,
  add column cancel_at_period_end boolean not null default false;

alter table public.billing_orders drop constraint if exists billing_orders_payment_source_check;
alter table public.billing_orders add constraint billing_orders_payment_source_check
  check (payment_source in ('paymob', 'manual', 'stripe'));

create or replace function public.account_access() returns jsonb
language sql stable security invoker set search_path = '' as $$
  select jsonb_build_object(
    'allowed', not suspended and not admin_blocked and greatest(trial_ends_at,coalesce(paid_until,trial_ends_at))>now(),
    'trial_ends_at',trial_ends_at,'paid_until',paid_until,
    'access_until',greatest(trial_ends_at,coalesce(paid_until,trial_ends_at)),
    'server_now',now(),'suspended',suspended or admin_blocked,'billing_cycle',billing_cycle,
    'subscription_status',stripe_status,
    'cancel_at_period_end',cancel_at_period_end,
    'can_manage_billing',stripe_customer_id is not null)
  from public.subscriptions where user_id=(select auth.uid());
$$;

-- Remember which Stripe customer belongs to an account. Never re-points an
-- account that already has a different customer.
create function public.stripe_link_customer(p_user_id uuid, p_customer text)
returns void language plpgsql security definer set search_path = '' as $$
begin
  update public.subscriptions set stripe_customer_id = p_customer, updated_at = now()
    where user_id = p_user_id and (stripe_customer_id is null or stripe_customer_id = p_customer);
  if not found then raise exception 'Membership missing or linked to another customer'; end if;
end;
$$;

-- Save the subscription's current state (re-read from Stripe by the webhook).
create function public.stripe_sync_subscription(p_customer text, p_subscription text,
  p_status text, p_billing_cycle text, p_cancel_at_period_end boolean)
returns void language plpgsql security definer set search_path = '' as $$
begin
  if p_billing_cycle not in ('monthly','annual') then raise exception 'Invalid cycle'; end if;
  update public.subscriptions set
    stripe_subscription_id = p_subscription,
    stripe_status = p_status,
    billing_cycle = p_billing_cycle,
    cancel_at_period_end = coalesce(p_cancel_at_period_end, false),
    updated_at = now()
  where stripe_customer_id = p_customer
    -- An older subscription's late event must not overwrite a newer one.
    and (stripe_subscription_id is null or stripe_subscription_id = p_subscription
         or stripe_status is null or stripe_status not in ('active','trialing','past_due'));
end;
$$;

-- A paid invoice: record it once and extend access to the period it covers.
create function public.stripe_record_invoice(p_customer text, p_invoice text,
  p_amount_cents integer, p_currency text, p_billing_cycle text,
  p_paid_until timestamptz, p_mode text)
returns text language plpgsql security definer set search_path = '' as $$
declare member public.subscriptions%rowtype;
begin
  if p_billing_cycle not in ('monthly','annual') or p_mode not in ('test','live')
     or p_amount_cents is null or p_amount_cents <= 0 or p_currency <> 'AED' then
    raise exception 'Invalid invoice';
  end if;
  select * into member from public.subscriptions where stripe_customer_id = p_customer for update;
  if not found then raise exception 'Unknown Stripe customer'; end if;
  if exists(select 1 from public.billing_orders
            where payment_source = 'stripe' and payment_reference = p_invoice) then
    return 'already_recorded';
  end if;
  insert into public.billing_orders(user_id, billing_cycle, amount_cents, currency, mode,
      status, payment_source, payment_reference, paid_at)
    values(member.user_id, p_billing_cycle, p_amount_cents, p_currency, p_mode,
      'paid', 'stripe', p_invoice, now());
  update public.subscriptions set
    paid_until = greatest(coalesce(paid_until, p_paid_until), p_paid_until),
    billing_cycle = p_billing_cycle, suspended = false, updated_at = now()
    where user_id = member.user_id;
  return 'access_extended';
end;
$$;

-- A fully refunded invoice: mark it and pause the account for review, the
-- same rule the Paymob integration used.
create function public.stripe_refund_invoice(p_invoice text)
returns text language plpgsql security definer set search_path = '' as $$
declare target public.billing_orders%rowtype;
begin
  select * into target from public.billing_orders
    where payment_source = 'stripe' and payment_reference = p_invoice for update;
  if not found then return 'unknown_invoice'; end if;
  if target.status = 'refunded' then return 'already_processed'; end if;
  update public.billing_orders set status = 'refunded' where id = target.id;
  update public.subscriptions set suspended = true, updated_at = now() where user_id = target.user_id;
  return 'refund_recorded';
end;
$$;

revoke all on function public.stripe_link_customer(uuid,text),
  public.stripe_sync_subscription(text,text,text,text,boolean),
  public.stripe_record_invoice(text,text,integer,text,text,timestamptz,text),
  public.stripe_refund_invoice(text) from public, anon, authenticated;
grant execute on function public.stripe_link_customer(uuid,text),
  public.stripe_sync_subscription(text,text,text,text,boolean),
  public.stripe_record_invoice(text,text,integer,text,text,timestamptz,text),
  public.stripe_refund_invoice(text) to service_role;

notify pgrst, 'reload schema';
