# 0024. Customers have a first name and a surname

Status: Accepted
Date: 2026-12-03

## Context

A customer record has one `name` column. The trainer wants a first name and a surname kept
apart, for registration and for the customer list (issue #37).

A merge to `main` deploys the database and the app on their own, in no fixed order (ADR 0022).
Installed phones keep running a cached old app for days. The live app reads and writes only
`name` and calls `register_customer(p_name, p_phone, p_code)`. It must keep working while the
database changes under it.

## Decision

- `customers` gets two columns: `first_name text not null default ''` and `surname text not
  null default ''`. `surname` is `''` for a one-word name.
- `name` stays for good as the shown name. It is always `first_name` and `surname` joined with
  one space, and only `first_name` when `surname` is `''`. Push messages, rosters and views
  keep reading `name` and need no change.
- One function, `split_customer_name()`, holds the split rule: collapse whitespace and trim,
  then split at the last space. Everything before it is the first name; the last word is the
  surname. The migration's backfill and the trigger both use it.
- A before trigger keeps the three columns equal. A write of the parts builds `name`. A write
  of `name` alone splits it. If both change in one statement, the parts win. `name` is always
  rewritten as the joined parts, so it never keeps extra spaces. A blank first name is refused
  with `AMRAP_INVALID_ARGUMENT`.
- `first_name` has the default `''` and not null. With no default, the generated `Insert` type
  would require `first_name`, and the live app's insert of `name` only would no longer
  typecheck. On insert the trigger treats a blank `first_name` as not given.
- A new `register_customer(p_first_name, p_surname, p_phone, p_code)` sits next to the old
  three-argument form. It has the same checks in the same order, with each part trimmed and 1
  to 40 characters. The old form stays unchanged and is deprecated.
- The change ships in three releases:
  1. The database only, additive (this decision): the columns, the trigger and the new RPC.
  2. The app writes and shows the two fields and calls the new RPC.
  3. Once no installed app calls it, a migration drops the three-argument `register_customer`.

## Consequences

- The live app keeps working with no change. Its inserts and edits of `name` fill the parts
  through the trigger, and its registration through the old form fills them too.
- The backfill rewrote existing names with extra spaces, and every later write normalizes
  `name` the same way.
- The split at the last space is a guess for existing names. A two-word surname (for example
  "van Dijk") is split wrongly until the trainer corrects the parts in the next release's form.
- A direct write that leaves a blank name now fails with `AMRAP_INVALID_ARGUMENT` instead of
  being stored. The app's form and both registration forms already refuse a blank name.
- Old paths can store parts that the new RPC's rules refuse. The old RPC and the trainer's form
  accept a name of up to 80 characters, so `first_name` can have up to 79 characters, and a
  one-word name gives `surname = ''`. The new RPC wants each part 1 to 40 characters. The
  release 2 edit form must therefore accept existing rows as they are.
- The old trainer form had no maximum length, so a row the trainer made can hold a part longer
  than 80 characters. The release 2 edit form asks the trainer to shorten a part over 80
  characters before it saves.
- While cached old apps are still in use, a name edit from one of them splits the name again
  and undoes a surname the trainer corrected in the new form (for example "van der Berg"
  becomes "Berg").
- Release 3 needs its own migration and must wait until old cached apps are gone.
