import { beforeEach, describe, expect, it } from 'vitest';
import { t } from '../i18n';
import { db, fakeSupabase, makeCustomer, resetFake } from '../test/fakeSupabase';
import { book } from './appointments';
import type { Client } from './client';
import { adjust, allBalances, topUp } from './credits';
import {
  createCustomer,
  createInvite,
  deleteCustomer,
  getCustomer,
  inviteStatus,
  listCustomers,
  updateCustomer,
  type Customer,
} from './customers';
import { getRegistrationCode, setRegistrationCode } from './registration';
import { addRule, deactivateRule } from './rules';
import { setLateCancelHours } from './settings';
import { deleteBlocked, saveBlocked, upcomingBlocked } from './slots';

const client = fakeSupabase as unknown as Client;
const now = new Date('2026-10-23T10:00:00Z');
const trainer = makeCustomer({ id: 'trainer-1', role: 'trainer', auth_user_id: 'user-t' });

beforeEach(() => {
  resetFake({ customer: trainer });
  db.tables.customers = [
    makeCustomer({ id: 'c-b', name: 'Bojan', auth_user_id: null }),
    makeCustomer({ id: 'c-a', name: 'Ana', auth_user_id: 'user-a' }),
  ];
});

describe('customers', () => {
  it('lists customer records by surname, then first name, without the trainer', async () => {
    db.tables.customers = [
      makeCustomer({ id: 'c-z', name: 'Ana Žagar' }),
      makeCustomer({ id: 'c-d', name: 'Bor Dolenc' }),
      makeCustomer({ id: 'c-c', name: 'Cene Čuk' }),
      makeCustomer({ id: 'c-e', name: 'Dora Cerar' }),
      makeCustomer({ id: 'c-o', name: 'Eva' }),
    ];
    const expected = ['c-e', 'c-c', 'c-d', 'c-o', 'c-z'];
    expect((await listCustomers(client)).map((row) => row.id)).toEqual(expected);
  });

  it('reads the first name and the surname next to the shown name', async () => {
    db.tables.customers = [makeCustomer({ id: 'c-n', name: 'Ana Marija Novak' })];
    expect(await listCustomers(client)).toMatchObject([
      { name: 'Ana Marija Novak', firstName: 'Ana Marija', surname: 'Novak' },
    ]);
  });

  it('reads when a customer registered and whether any rule exists, a stopped one included', async () => {
    const registeredAt = '2026-10-20T08:00:00+00:00';
    db.tables.customers.push(
      makeCustomer({ id: 'c-c', name: 'Cene', registered_at: registeredAt }),
      makeCustomer({ id: 'c-d', name: 'Dora', registered_at: registeredAt }),
    );
    db.tables.recurring_rules = [
      { id: 'r1', customer_id: 'c-a', slot_template_id: 't', active: true },
      { id: 'r2', customer_id: 'c-d', slot_template_id: 't', active: false },
    ];
    const byId = new Map((await listCustomers(client)).map((row) => [row.id, row]));
    expect(byId.get('c-c')).toMatchObject({
      registeredAt: new Date(registeredAt),
      hasRules: false,
    });
    expect(byId.get('c-d')).toMatchObject({ registeredAt: new Date(registeredAt), hasRules: true });
    expect(byId.get('c-a')).toMatchObject({ registeredAt: null, hasRules: true });
    expect(byId.get('c-b')).toMatchObject({ registeredAt: null, hasRules: false });
  });

  it('reads the same fields for one customer', async () => {
    db.tables.recurring_rules = [
      { id: 'r1', customer_id: 'c-a', slot_template_id: 't', active: false },
    ];
    expect(await getCustomer(client, 'c-a')).toMatchObject({ registeredAt: null, hasRules: true });
  });

  it('derives the invite status', () => {
    const base: Customer = {
      id: 'x',
      name: 'X',
      firstName: 'X',
      surname: '',
      phone: null,
      email: null,
      linked: false,
      inviteToken: null,
      inviteExpiresAt: null,
      registeredAt: null,
      hasRules: false,
    };
    const later = new Date(now.getTime() + 60_000);
    const earlier = new Date(now.getTime() - 60_000);
    expect(inviteStatus({ ...base, linked: true }, now)).toBe('linked');
    expect(inviteStatus({ ...base, inviteToken: 't', inviteExpiresAt: later }, now)).toBe(
      'pending',
    );
    expect(inviteStatus({ ...base, inviteToken: 't', inviteExpiresAt: earlier }, now)).toBe('none');
    expect(inviteStatus(base, now)).toBe('none');
  });

  it('creates a customer and returns its id', async () => {
    const result = await createCustomer(client, {
      firstName: 'Cene',
      surname: 'Kos',
      phone: null,
      email: null,
    });
    expect(result.ok && result.data?.id).toBe(
      db.tables.customers.find((row) => row.name === 'Cene Kos')?.id,
    );
  });

  it('writes the parts and not the name when it creates and updates a customer', async () => {
    const inserts: Record<string, unknown>[] = [];
    const updates: Record<string, unknown>[] = [];
    const spied = {
      from: (table: string) => {
        const query = fakeSupabase.from(table);
        const { insert, update } = query;
        query.insert = (values: Parameters<typeof insert>[0]) => {
          inserts.push(values as unknown as Record<string, unknown>);
          return insert(values);
        };
        query.update = (values: Parameters<typeof update>[0]) => {
          updates.push(values as unknown as Record<string, unknown>);
          return update(values);
        };
        return query;
      },
    } as unknown as Client;
    const fields = { firstName: 'Cene', surname: 'Kos', phone: null, email: null };
    await createCustomer(spied, fields);
    await updateCustomer(spied, 'c-a', { ...fields, surname: '' });
    expect(inserts).toEqual([{ first_name: 'Cene', surname: 'Kos', phone: null, email: null }]);
    expect(updates).toEqual([{ first_name: 'Cene', surname: '', phone: null, email: null }]);
    expect(db.tables.customers.find((row) => row.id === 'c-a')?.name).toBe('Cene');
  });

  describe('the fake client copies the customers_sync_name trigger', () => {
    const insert = (values: Record<string, unknown>) =>
      fakeSupabase.from('customers').insert(values).select('id').single();

    it('collapses blanks in the parts and joins them with one space', async () => {
      const { data } = await insert({ first_name: ' Ana \t Marija ', surname: ' Novak ' });
      expect(db.tables.customers.find((row) => row.id === data.id)).toMatchObject({
        first_name: 'Ana Marija',
        surname: 'Novak',
        name: 'Ana Marija Novak',
      });
    });

    it('splits a name written alone at the last space', async () => {
      const { data } = await insert({ name: ' Ana   Marija  Novak ' });
      expect(db.tables.customers.find((row) => row.id === data.id)).toMatchObject({
        first_name: 'Ana Marija',
        surname: 'Novak',
        name: 'Ana Marija Novak',
      });
    });

    it.each([
      ['a blank first name', { first_name: ' \t ', surname: 'Novak' }],
      ['neither parts nor a name', { phone: null }],
    ])('refuses an insert with %s and stores nothing', async (_case, values) => {
      const before = db.tables.customers.length;
      const { error } = await insert(values);
      expect(error?.message).toMatch(/^AMRAP_INVALID_ARGUMENT/);
      expect(db.tables.customers).toHaveLength(before);
    });

    it('refuses an update to a blank first name and keeps the row', async () => {
      const row = db.tables.customers.find((candidate) => candidate.id === 'c-a');
      const kept = { ...row };
      const { error } = await fakeSupabase
        .from('customers')
        .update({ first_name: '  ' })
        .eq('id', 'c-a');
      expect(error?.message).toMatch(/^AMRAP_INVALID_ARGUMENT/);
      expect(db.tables.customers.find((candidate) => candidate.id === 'c-a')).toEqual(kept);
    });
  });

  it('returns the invite token from create_invite', async () => {
    const result = await createInvite(client, 'c-b');
    expect(result).toEqual({
      ok: true,
      data: db.tables.customers.find((row) => row.id === 'c-b')?.invite_token,
    });
  });

  it('deletes a record through delete_customer', async () => {
    expect(await deleteCustomer(client, 'c-b')).toEqual({ ok: true, data: null });
    expect(fakeSupabase.rpc).toHaveBeenCalledWith('delete_customer', { p_customer_id: 'c-b' });
    expect(db.tables.customers.some((row) => row.id === 'c-b')).toBe(false);
  });

  it('turns a refused delete into its copy', async () => {
    fakeSupabase.rpc.mockResolvedValueOnce({
      data: null,
      error: { message: 'AMRAP_NOT_DELETABLE: customer c-a has appointments' },
    });
    expect(await deleteCustomer(client, 'c-a')).toEqual({
      ok: false,
      message: t.errors.AMRAP_NOT_DELETABLE,
    });
  });
});

describe('registration code', () => {
  it('reads the gym code, or null while registration is closed', async () => {
    expect(await getRegistrationCode(client)).toBeNull();
    db.registrationCode = 'gym-code-1234';
    expect(await getRegistrationCode(client)).toBe(db.registrationCode);
  });

  it('sets the gym code through set_registration_code', async () => {
    expect(await setRegistrationCode(client, 'gym-code-1234')).toEqual({ ok: true, data: null });
    expect(fakeSupabase.rpc).toHaveBeenCalledWith('set_registration_code', {
      p_code: 'gym-code-1234',
    });
    expect(db.registrationCode).toBe('gym-code-1234');
  });

  it('clears the gym code with null', async () => {
    db.registrationCode = 'gym-code-1234';
    expect(await setRegistrationCode(client, null)).toEqual({ ok: true, data: null });
    expect(fakeSupabase.rpc).toHaveBeenCalledWith('set_registration_code', { p_code: null });
    expect(db.registrationCode).toBeNull();
  });

  it('turns a refused code into its copy', async () => {
    expect(await setRegistrationCode(client, 'short')).toEqual({
      ok: false,
      message: t.errors.AMRAP_INVALID_ARGUMENT,
    });
  });
});

describe('credits', () => {
  it('reads every balance', async () => {
    db.tables.customer_balances = [
      { customer_id: 'c-a', balance: 3 },
      { customer_id: 'c-b', balance: -2 },
    ];
    const balances = await allBalances(client);
    for (const row of db.tables.customer_balances) {
      expect(balances.get(String(row.customer_id))).toBe(row.balance);
    }
  });

  it('tops up and adjusts through the RPCs', async () => {
    await topUp(client, 'c-a', 10, 'Gotovina');
    await adjust(client, 'c-a', -1, null);
    expect(fakeSupabase.rpc).toHaveBeenCalledWith('top_up', {
      p_customer_id: 'c-a',
      p_amount: 10,
      p_note: 'Gotovina',
    });
    expect(fakeSupabase.rpc).toHaveBeenCalledWith('adjust', {
      p_customer_id: 'c-a',
      p_amount: -1,
      p_note: undefined,
    });
  });
});

describe('ad-hoc booking', () => {
  it('sends the end and no template', async () => {
    const startsAt = new Date('2026-10-26T15:00:00Z');
    const endsAt = new Date('2026-10-26T16:30:00Z');
    await book(client, { customerId: 'c-a', startsAt, endsAt });
    expect(fakeSupabase.rpc).toHaveBeenCalledWith('book', {
      p_customer_id: 'c-a',
      p_starts_at: startsAt.toISOString(),
      p_ends_at: endsAt.toISOString(),
    });
  });
});

describe('rules', () => {
  it('inserts a rule and activates it', async () => {
    await addRule(client, 'c-a', 'tpl-1');
    const rule = db.tables.recurring_rules.find((row) => row.customer_id === 'c-a');
    expect(rule?.slot_template_id).toBe('tpl-1');
    expect(fakeSupabase.rpc).toHaveBeenCalledWith('activate_rule', { p_rule_id: rule?.id });
  });

  it('deactivates through the RPC', async () => {
    db.tables.recurring_rules = [
      { id: 'r1', customer_id: 'c-a', slot_template_id: 't', active: true },
    ];
    await deactivateRule(client, 'r1');
    expect(fakeSupabase.rpc).toHaveBeenCalledWith('deactivate_rule', { p_rule_id: 'r1' });
  });
});

describe('settings and blocked periods', () => {
  it('updates the cutoff hours', async () => {
    await setLateCancelHours(client, 12);
    expect(db.settings.late_cancel_hours).toBe(12);
  });

  it('creates, lists and deletes a blocked period', async () => {
    const startsAt = new Date('2026-12-24T00:00:00Z');
    const endsAt = new Date('2026-12-27T00:00:00Z');
    await saveBlocked(client, null, { startsAt, endsAt, reason: 'Prazniki' });
    const [stored] = await upcomingBlocked(client, now);
    expect(stored).toMatchObject({ startsAt, endsAt, reason: 'Prazniki' });
    await deleteBlocked(client, stored.id);
    expect(await upcomingBlocked(client, now)).toEqual([]);
  });
});
