-- 7-day grace period for failed renewals. Run after 202611300002_stripe_billing.sql.
--
-- When Stripe reports a subscription as past_due (a renewal charge failed),
-- the workspace stays open for 7 more days while Stripe retries the card.
-- A paid invoice ends the grace period; so does any other status.

alter table public.subscriptions add column if not exists grace_until timestamptz;

create or replace function public.account_access() returns jsonb
language sql stable security invoker set search_path = '' as $$
  select jsonb_build_object(
    'allowed', not suspended and not admin_blocked and greatest(
        trial_ends_at, coalesce(paid_until, trial_ends_at), coalesce(grace_until, trial_ends_at)) > now(),
    'trial_ends_at', trial_ends_at, 'paid_until', paid_until,
    'access_until', greatest(
        trial_ends_at, coalesce(paid_until, trial_ends_at), coalesce(grace_until, trial_ends_at)),
    'grace_until', grace_until,
    -- Open only because of the grace period: paid time has run out.
    'in_grace', grace_until is not null and grace_until > now()
        and greatest(trial_ends_at, coalesce(paid_until, trial_ends_at)) <= now(),
    'server_now', now(), 'suspended', suspended or admin_blocked, 'billing_cycle', billing_cycle,
    'subscription_status', stripe_status,
    'cancel_at_period_end', cancel_at_period_end,
    'can_manage_billing', stripe_customer_id is not null)
  from public.subscriptions where user_id = (select auth.uid());
$$;

create or replace function public.stripe_sync_subscription(p_customer text, p_subscription text,
  p_status text, p_billing_cycle text, p_cancel_at_period_end boolean)
returns void language plpgsql security definer set search_path = '' as $$
begin
  if p_billing_cycle not in ('monthly','annual') then raise exception 'Invalid cycle'; end if;
  update public.subscriptions set
    stripe_subscription_id = p_subscription,
    stripe_status = p_status,
    billing_cycle = p_billing_cycle,
    cancel_at_period_end = coalesce(p_cancel_at_period_end, false),
    -- Start the grace period once, when the renewal first fails. It runs for
    -- 7 days from the end of the paid period (or from now if that is later).
    grace_until = case
      when p_status = 'past_due'
        then coalesce(grace_until, greatest(now(), coalesce(paid_until, now())) + interval '7 days')
      else null end,
    updated_at = now()
  where stripe_customer_id = p_customer
    -- An older subscription's late event must not overwrite a newer one.
    and (stripe_subscription_id is null or stripe_subscription_id = p_subscription
         or stripe_status is null or stripe_status not in ('active','trialing','past_due'));
end;
$$;

create or replace function public.stripe_record_invoice(p_customer text, p_invoice text,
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
    billing_cycle = p_billing_cycle, suspended = false,
    grace_until = null,
    updated_at = now()
    where user_id = member.user_id;
  return 'access_extended';
end;
$$;

notify pgrst, 'reload schema';
