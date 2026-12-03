# 0023. Customers book when the trainer turns it on

Status: Accepted
Date: 2026-12-03

## Context

The trainer asked that customers book and cancel sessions on their own. ADR 0018 built that
feature and switched it off for the first release. The setting `settings.customer_booking_enabled`
had no screen, so only a SQL statement could change it (issue #36).

The trainer now decides when customers book. The setting has a switch on the trainer's Settings
screen (Nastavitve, tab **Odpoved**). The default stays off. The trainer turns it on in the live
app, and nobody writes to the hosted database by hand. The switch needs no database change:
`book()` and `cancel()` stay as built.

The owner answered the five open questions of issue #36 with "rules as built". Each answer
below is what the SQL does, checked in the migrations.

## Decision

- The trainer's switch writes `settings.customer_booking_enabled`. This replaces the decision
  in ADR 0018 that the setting has no UI and changes by SQL only. The rest of ADR 0018 stands:
  the setting defaults to false, `book()` refuses customers while it is false, and the trainer
  and `materialize_recurring` do not read it.
- Customers book and cancel on their own while the switch is on. The rules are the ones already
  in the database:

1. **The cutoff.** The 8-hour rule (`settings.late_cancel_hours`) applies to a self-booked
   session exactly as it does to a fixed appointment. `cancel()` does not read the appointment's
   `source`. It cancels for free when `now() < starts_at - cutoff`. Otherwise it sets
   `cancelled_late` and writes one `late_cancel` transaction of -1
   (`20261024221416_trainer_cancel_reason.sql`, the newest `cancel()`).
2. **What a customer may book.** There is no limit per week and no credit check. `book()` makes
   these checks for a customer, and no others
   (`20261119123322_customer_booking_switch.sql`, the newest `book()`):
   - the caller books only for themselves;
   - the switch is on (`AMRAP_BOOKING_DISABLED`; a missing settings row is
     `AMRAP_SETTINGS_MISSING`);
   - a slot template is given, and it exists and is active;
   - the start is in the future (`AMRAP_IN_PAST`);
   - the start is an exact occurrence of the template, in the gym's timezone;
   - the session does not overlap a blocked period;
   - the slot has capacity left (live `booked` and `charged` appointments are fewer than
     `capacity`);
   - the customer has no live booking at the same start (`AMRAP_ALREADY_BOOKED`).

   `book()` never reads `customer_balances`. A customer with a zero or negative balance can
   book. Negative balances are allowed everywhere in the app and are shown, never blocked.
   `book()` also sets no limit on how far ahead a customer books, and it does not check
   whether the customer has another session at an overlapping time on a different template.
3. **A session that starts in less than 8 hours.** A customer can book it: the only time check
   is that the start is in the future. The session is already inside the cutoff, so a cancel
   of it is late: `cancelled_late` and -1 credit. The cancel is charged at once, even if the
   customer books and cancels one minute later. If the session starts before `now()`, `cancel()`
   refuses with `AMRAP_NOT_CANCELLABLE`. A session left booked is charged when it starts.
4. **Fixed appointments.** Recurring rules keep working next to self-booked sessions. The
   nightly `materialize_recurring` still books the fixed appointments (`source = 'recurring'`)
   and does not read the switch. Self-booked sessions have `source = 'self_booked'`. Both kinds
   count towards the capacity of a slot, and both cancel and charge by the same rules.
5. **Notifications to the trainer.** A self-booked session sends the trainer
   `booking_created`: the trigger `appointments_notify_booking_created` fires only when
   `source = 'self_booked'` (`20261023215339_event_notifications.sql`). The trainer gets
   `booking_cancelled` for every customer cancel, self-booked or fixed, with a `late` flag for
   a late cancel. The trainer gets `booking_restored` when a customer undoes a free cancel
   (`20261119131643_booking_restored_notification.sql`). All three are best effort and go to
   one trainer with a device. A customer's own booking sends the customer no notification. The
   customer's `cutoff_reminder` covers every `booked` appointment, whatever its source.

## Consequences

- The trainer turns customer booking on or off in the live app. No SQL, no deploy. The SQL
  statement in the [runbook](../runbook.md#turn-customer-booking-on) stays only as a fallback.
- The app keeps both text states. With the switch off, the calendar is view only and the text
  says to agree a free session with the trainer. With the switch on, the calendar has book
  buttons and the text matches booking. A customer sees a change the next time the screen
  loads.
- The registration intro is neutral ("Ustvarite račun za ogled terminov in kreditov."). A
  signed-out visitor cannot read `settings`, so the screen cannot know which state applies.
- With the switch on, a customer may book a session inside the cutoff and be charged for the
  cancel at once. The owner accepted this as "rules as built". A guard, such as a minimum lead
  time or a credit check, needs a new decision and a new migration.
- With the switch on, the trainer gets a `booking_created` push for each customer booking.
- Turning the switch off keeps the bookings that exist. Customers cancel them as before.
- This replaces ADR 0018 in part: its decision that the setting has no UI. ADR 0004 says
  customers self-book open slots; that holds again while the switch is on.
