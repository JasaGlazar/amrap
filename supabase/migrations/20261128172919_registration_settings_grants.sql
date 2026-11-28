-- Explicit table grants. The hosted project does not give new tables to the API roles by
-- default, so registration_settings had no select for authenticated, and service_role relied
-- on default privileges for every table. Reference: docs/schema.md "Grants".

grant select on public.registration_settings to authenticated;

grant select, insert, update, delete on
  public.customers,
  public.slot_templates,
  public.recurring_rules,
  public.appointments,
  public.credit_transactions,
  public.blocked_periods,
  public.settings,
  public.push_subscriptions,
  public.notifications,
  public.registration_settings
to service_role;

grant select on public.customer_balances, public.slot_occupancy to service_role;
