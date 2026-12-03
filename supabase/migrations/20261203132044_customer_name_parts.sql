-- Customers get a first name and a surname; name stays, derived from them (issue #37).
-- Reference: docs/schema.md, docs/rpcs.md; decision: docs/adr/0024-customers-have-a-first-name-and-a-surname.md.

-- Split rule -------------------------------------------------------------------------------

create function public.split_customer_name(p_name text, out first_name text, out surname text)
language sql
immutable
set search_path = ''
as $$
  select case when position(' ' in n.v) = 0 then n.v else regexp_replace(n.v, ' [^ ]*$', '') end,
         case when position(' ' in n.v) = 0 then '' else regexp_replace(n.v, '^.* ', '') end
  from (select btrim(regexp_replace(p_name, E'[ \t\r\n]+', ' ', 'g'), ' ') as v) n;
$$;

-- Columns and backfill ---------------------------------------------------------------------

alter table public.customers add column first_name text not null default '';
alter table public.customers add column surname text not null default '';

update public.customers c
set first_name = s.first_name,
    surname = s.surname,
    name = s.first_name || case when s.surname = '' then '' else ' ' || s.surname end
from (select c2.id, p.first_name, p.surname
      from public.customers c2, public.split_customer_name(c2.name) p) s
where s.id = c.id;

-- Keep name, first_name and surname equal ------------------------------------------------

create function public.sync_customer_name()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_parts record;
begin
  if (tg_op = 'INSERT' and coalesce(btrim(new.first_name, E' \t\r\n'), '') <> '')
     or (tg_op = 'UPDATE' and (new.first_name is distinct from old.first_name
                               or new.surname is distinct from old.surname)) then
    new.first_name := btrim(regexp_replace(new.first_name, E'[ \t\r\n]+', ' ', 'g'), ' ');
    new.surname := coalesce(btrim(regexp_replace(new.surname, E'[ \t\r\n]+', ' ', 'g'), ' '), '');
  elsif tg_op = 'INSERT' or new.name is distinct from old.name then
    v_parts := public.split_customer_name(new.name);
    new.first_name := v_parts.first_name;
    new.surname := coalesce(v_parts.surname, '');
  else
    return new;
  end if;

  if coalesce(new.first_name, '') = '' then
    raise exception 'AMRAP_INVALID_ARGUMENT: a customer needs a name or a first name' using errcode = 'P0001';
  end if;
  new.name := new.first_name || case when new.surname = '' then '' else ' ' || new.surname end;
  return new;
end;
$$;

create trigger customers_sync_name
  before insert or update on public.customers
  for each row execute function public.sync_customer_name();

-- Registration with the two parts ----------------------------------------------------------

create function public.register_customer(p_first_name text, p_surname text, p_phone text, p_code text)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_code text;
  v_first_name text := btrim(p_first_name, E' \t\r\n');
  v_surname text := btrim(p_surname, E' \t\r\n');
  v_phone text := btrim(p_phone, E' \t\r\n');
  v_email text;
  v_id uuid;
begin
  if auth.uid() is null then
    raise exception 'AMRAP_FORBIDDEN: registering needs a signed-in user' using errcode = 'P0001';
  end if;
  if public.current_customer_id() is not null then
    raise exception 'AMRAP_ALREADY_LINKED: this user is already linked to a customer' using errcode = 'P0001';
  end if;

  select r.code into v_code from public.registration_settings r where r.id = 1;
  if v_code is null or p_code is distinct from v_code then
    raise exception 'AMRAP_REGISTRATION_CLOSED: registration is closed or the code is wrong'
      using errcode = 'P0001';
  end if;

  if coalesce(char_length(v_first_name), 0) not between 1 and 40 then
    raise exception 'AMRAP_INVALID_ARGUMENT: the first name must be 1 to 40 characters' using errcode = 'P0001';
  end if;
  if coalesce(char_length(v_surname), 0) not between 1 and 40 then
    raise exception 'AMRAP_INVALID_ARGUMENT: the surname must be 1 to 40 characters' using errcode = 'P0001';
  end if;
  if coalesce(char_length(v_phone), 0) not between 6 and 30 then
    raise exception 'AMRAP_INVALID_ARGUMENT: the phone must be 6 to 30 characters' using errcode = 'P0001';
  end if;

  select u.email into v_email from auth.users u where u.id = auth.uid();

  -- Two concurrent calls by the same user both pass the linked check above.
  begin
    insert into public.customers (first_name, surname, phone, email, role, auth_user_id, registered_at)
    values (v_first_name, v_surname, v_phone, v_email, 'customer', auth.uid(), now())
    returning id into v_id;
  exception when unique_violation then
    raise exception 'AMRAP_ALREADY_LINKED: this user is already linked to a customer' using errcode = 'P0001';
  end;

  return v_id;
end;
$$;

-- Grants -----------------------------------------------------------------------------------

revoke execute on function public.split_customer_name(text) from public, anon, authenticated, service_role;
revoke execute on function public.sync_customer_name() from public, anon, authenticated, service_role;
revoke execute on function public.register_customer(text, text, text, text) from public, anon;
grant execute on function public.register_customer(text, text, text, text) to authenticated, service_role;
