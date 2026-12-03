-- customers.first_name and customers.surname: the split rule of split_customer_name(), the
-- backfill invariant over every row, and the sync_customer_name() trigger on insert and update
-- (issue #37, ADR 0024).
begin;

select plan(44);

-- Fixtures ---------------------------------------------------------------------------------

create temp table fx (key text primary key, id uuid not null) on commit drop;

insert into fx (key, id) values
  ('trainer_user', tests.create_user('names-trainer@test.local'));

with c as (
  insert into public.customers (name, role, auth_user_id)
  select 'Names Trainer', 'trainer', id from fx where key = 'trainer_user'
  returning id
) insert into fx select 'trainer', id from c;

grant select, insert on fx to authenticated, service_role;

-- Shape ------------------------------------------------------------------------------------

select col_type_is('public', 'customers', 'first_name', 'text', 'customers.first_name is text');
select col_not_null('public', 'customers', 'first_name', 'customers.first_name is not null');
select col_default_is('public', 'customers', 'first_name', '', 'customers.first_name defaults to an empty string');
select col_type_is('public', 'customers', 'surname', 'text', 'customers.surname is text');
select col_not_null('public', 'customers', 'surname', 'customers.surname is not null');
select col_default_is('public', 'customers', 'surname', '', 'customers.surname defaults to an empty string');
select col_type_is('public', 'customers', 'name', 'text', 'customers.name stays a text column');

select has_trigger('public', 'customers', 'customers_sync_name', 'customers has the name trigger');
select is(
  array(select p.proname::text || ':' || p.prosecdef::text || ':' || array_to_string(p.proconfig, ',')
        from pg_proc p
        where p.pronamespace = 'public'::regnamespace
          and p.proname in ('split_customer_name', 'sync_customer_name')
        order by 1),
  array['split_customer_name:false:search_path=""', 'sync_customer_name:true:search_path=""'],
  'split_customer_name is invoker and sync_customer_name is definer, both with an empty search_path');
select ok(not has_function_privilege('anon', 'public.split_customer_name(text)', 'EXECUTE')
          and not has_function_privilege('authenticated', 'public.split_customer_name(text)', 'EXECUTE')
          and not has_function_privilege('service_role', 'public.split_customer_name(text)', 'EXECUTE'),
  'no API role can execute split_customer_name');
select ok(not has_function_privilege('anon', 'public.sync_customer_name()', 'EXECUTE')
          and not has_function_privilege('authenticated', 'public.sync_customer_name()', 'EXECUTE')
          and not has_function_privilege('service_role', 'public.sync_customer_name()', 'EXECUTE'),
  'no API role can execute sync_customer_name');

-- The split rule ---------------------------------------------------------------------------

select results_eq($$select * from public.split_customer_name('Ana Novak')$$,
  $$values ('Ana'::text, 'Novak'::text)$$, 'two words split into first name and surname');
select results_eq($$select * from public.split_customer_name('Ana Marija Novak')$$,
  $$values ('Ana Marija'::text, 'Novak'::text)$$, 'three words: the last word is the surname');
select results_eq($$select * from public.split_customer_name('Ana')$$,
  $$values ('Ana'::text, ''::text)$$, 'one word is the first name and the surname is empty');
select results_eq($$select * from public.split_customer_name(E'  Ana \t  Marija\n Novak  ')$$,
  $$values ('Ana Marija'::text, 'Novak'::text)$$,
  'leading, trailing and repeated spaces, tabs and newlines collapse before the split');
select results_eq($$select * from public.split_customer_name('  Ana  ')$$,
  $$values ('Ana'::text, ''::text)$$, 'one word with spaces around it has an empty surname');
select results_eq($$select * from public.split_customer_name('Žiga Čeh Šušteršič')$$,
  $$values ('Žiga Čeh'::text, 'Šušteršič'::text)$$, 'names with č, š and ž split the same way');
select results_eq($$select * from public.split_customer_name('   ')$$,
  $$values (''::text, ''::text)$$, 'only spaces give two empty parts');
select results_eq($$select * from public.split_customer_name(null)$$,
  $$values (null::text, null::text)$$, 'null gives two null parts');

-- The joined-name invariant over every row in the database --------------------------------

select is_empty(
  $$select c.id from public.customers c
    where c.name is distinct from c.first_name || case when c.surname = '' then '' else ' ' || c.surname end$$,
  'every row has name equal to first_name and surname joined');

-- Insert as the trainer through RLS, the columns the old app writes ------------------------

select tests.authenticate_as((select id from fx where key = 'trainer_user'));
with c as (
  insert into public.customers (name, phone, email)
  values ('  Ana   Marija Novak ', '040123456', 'ana@test.local')
  returning id
) insert into fx select 'old_app', id from c;
with c as (
  insert into public.customers (name, phone, email) values ('Cher', null, null) returning id
) insert into fx select 'one_word', id from c;
with c as (
  insert into public.customers (first_name, surname, phone) values ('  Žiga ', ' Šušteršič ', '040123456')
  returning id
) insert into fx select 'parts', id from c;
with c as (
  insert into public.customers (first_name) values ('Mojca') returning id
) insert into fx select 'first_only', id from c;
with c as (
  insert into public.customers (name, first_name, surname) values ('Ignored Name', 'Petra', 'Kos') returning id
) insert into fx select 'both_on_insert', id from c;
with c as (
  insert into public.customers (name, first_name, surname) values ('Rok Bizjak', '  ', 'Ignored') returning id
) insert into fx select 'blank_first', id from c;
select throws_matching($$insert into public.customers (name) values ('   ')$$,
  '^AMRAP_INVALID_ARGUMENT:', 'an insert with a blank name and no first name is refused');
select throws_matching($$insert into public.customers (name, first_name) values ('', '  ')$$,
  '^AMRAP_INVALID_ARGUMENT:', 'an insert with a blank name and a blank first name is refused');
select throws_matching($$insert into public.customers (surname) values ('Novak')$$,
  '^AMRAP_INVALID_ARGUMENT:', 'an insert with neither a name nor a first name is refused');
select tests.clear_authentication();

select results_eq(
  $$select name, first_name, surname from public.customers where id = (select id from fx where key = 'old_app')$$,
  $$values ('Ana Marija Novak'::text, 'Ana Marija'::text, 'Novak'::text)$$,
  'an insert of name only (the old app, as the trainer) splits the name and normalizes it');
select results_eq(
  $$select name, first_name, surname from public.customers where id = (select id from fx where key = 'one_word')$$,
  $$values ('Cher'::text, 'Cher'::text, ''::text)$$,
  'an insert of a one-word name leaves the surname empty');
select results_eq(
  $$select name, first_name, surname from public.customers where id = (select id from fx where key = 'parts')$$,
  $$values ('Žiga Šušteršič'::text, 'Žiga'::text, 'Šušteršič'::text)$$,
  'an insert of first_name and surname builds name from the trimmed parts');
select results_eq(
  $$select name, first_name, surname from public.customers where id = (select id from fx where key = 'first_only')$$,
  $$values ('Mojca'::text, 'Mojca'::text, ''::text)$$,
  'an insert of first_name only builds name with no trailing space');
select results_eq(
  $$select name, first_name, surname from public.customers where id = (select id from fx where key = 'both_on_insert')$$,
  $$values ('Petra Kos'::text, 'Petra'::text, 'Kos'::text)$$,
  'an insert with name and first_name takes the parts');
select results_eq(
  $$select name, first_name, surname from public.customers where id = (select id from fx where key = 'blank_first')$$,
  $$values ('Rok Bizjak'::text, 'Rok'::text, 'Bizjak'::text)$$,
  'an insert with a blank first_name splits the parts from name');

select tests.authenticate_as_service_role();
with c as (
  insert into public.customers (name, email) values ('Service Role Person', 'sr@test.local') returning id
) insert into fx select 'service', id from c;
select tests.clear_authentication();

select results_eq(
  $$select name, first_name, surname from public.customers where id = (select id from fx where key = 'service')$$,
  $$values ('Service Role Person'::text, 'Service Role'::text, 'Person'::text)$$,
  'an insert of name only as service_role (the browser-test fixtures) splits the name');

set local role anon;
set local request.jwt.claims = '{"role":"anon"}';
select throws_ok($$insert into public.customers (first_name, surname) values ('Anon', 'Person')$$, '42501', null,
  'anon still cannot insert customers');
select tests.clear_authentication();

-- Update as the trainer --------------------------------------------------------------------

select tests.authenticate_as((select id from fx where key = 'trainer_user'));
update public.customers set name = 'Ana Kovač' where id = (select id from fx where key = 'old_app');
select results_eq(
  $$select name, first_name, surname from public.customers where id = (select id from fx where key = 'old_app')$$,
  $$values ('Ana Kovač'::text, 'Ana'::text, 'Kovač'::text)$$,
  'an update of name only splits the parts again');

update public.customers set surname = 'Horvat' where id = (select id from fx where key = 'old_app');
select results_eq(
  $$select name, first_name, surname from public.customers where id = (select id from fx where key = 'old_app')$$,
  $$values ('Ana Horvat'::text, 'Ana'::text, 'Horvat'::text)$$,
  'an update of surname only rebuilds name');

update public.customers set first_name = 'Ana Marija' where id = (select id from fx where key = 'old_app');
select results_eq(
  $$select name, first_name, surname from public.customers where id = (select id from fx where key = 'old_app')$$,
  $$values ('Ana Marija Horvat'::text, 'Ana Marija'::text, 'Horvat'::text)$$,
  'an update of first_name only rebuilds name');

update public.customers set name = 'Something Else', first_name = 'Maja', surname = 'Zupan'
  where id = (select id from fx where key = 'old_app');
select results_eq(
  $$select name, first_name, surname from public.customers where id = (select id from fx where key = 'old_app')$$,
  $$values ('Maja Zupan'::text, 'Maja'::text, 'Zupan'::text)$$,
  'an update of name and the parts in one statement keeps the parts');

select throws_matching(
  $$update public.customers set first_name = '  ' where id = (select id from fx where key = 'old_app')$$,
  '^AMRAP_INVALID_ARGUMENT:', 'an update to a blank first_name is refused');
select throws_matching(
  $$update public.customers set name = '' where id = (select id from fx where key = 'old_app')$$,
  '^AMRAP_INVALID_ARGUMENT:', 'an update to a blank name is refused');

update public.customers set surname = '' where id = (select id from fx where key = 'old_app');
select results_eq(
  $$select name, first_name, surname from public.customers where id = (select id from fx where key = 'old_app')$$,
  $$values ('Maja'::text, 'Maja'::text, ''::text)$$,
  'clearing the surname leaves name without a trailing space');

-- Parts that splitting the name would not give back: a two-word surname.
update public.customers set first_name = 'Ana', surname = 'van der Berg'
  where id = (select id from fx where key = 'old_app');
update public.customers set phone = '041999999' where id = (select id from fx where key = 'old_app');
select results_eq(
  $$select name, first_name, surname from public.customers where id = (select id from fx where key = 'old_app')$$,
  $$values ('Ana van der Berg'::text, 'Ana'::text, 'van der Berg'::text)$$,
  'an update of other columns keeps parts that a split of name would not give');

update public.customers set name = 'Ana van der Berg', phone = '041111111'
  where id = (select id from fx where key = 'old_app');
select results_eq(
  $$select name, first_name, surname from public.customers where id = (select id from fx where key = 'old_app')$$,
  $$values ('Ana van der Berg'::text, 'Ana'::text, 'van der Berg'::text)$$,
  'resending an unchanged name (the old app edit form) keeps parts that a split would not give');
select tests.clear_authentication();

-- A legacy row with a blank name (from before the trigger) ---------------------------------

alter table public.customers disable trigger customers_sync_name;
with c as (insert into public.customers (name) values ('') returning id)
  insert into fx select 'legacy_blank', id from c;
alter table public.customers enable trigger customers_sync_name;
insert into fx values ('legacy_user', tests.create_user('names-legacy@test.local'));

select lives_ok(
  $$update public.customers
    set invite_token = 'names-legacy-token', invite_expires_at = now() + interval '7 days',
        auth_user_id = (select id from fx where key = 'legacy_user')
    where id = (select id from fx where key = 'legacy_blank')$$,
  'an update of other columns on a legacy blank row (invite, accept, relink) succeeds');
select results_eq(
  $$select name, first_name, surname, invite_token from public.customers where id = (select id from fx where key = 'legacy_blank')$$,
  $$values (''::text, ''::text, ''::text, 'names-legacy-token'::text)$$,
  'that update was stored and left the blank name columns alone');
select throws_matching(
  $$update public.customers set surname = 'Novak' where id = (select id from fx where key = 'legacy_blank')$$,
  '^AMRAP_INVALID_ARGUMENT:', 'a surname-only update on a legacy blank row is refused');

-- A customer reads their own new columns ---------------------------------------------------

insert into fx values ('customer_user', tests.create_user('names-customer@test.local'));
with c as (
  insert into public.customers (name, auth_user_id)
  select 'Own Row Reader', id from fx where key = 'customer_user'
  returning id
) insert into fx select 'customer', id from c;

select tests.authenticate_as((select id from fx where key = 'customer_user'));
select results_eq($$select first_name, surname from public.customers$$,
  $$values ('Own Row'::text, 'Reader'::text)$$,
  'a customer reads first_name and surname of their own row only');
select tests.clear_authentication();

select * from finish();
rollback;
