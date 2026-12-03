import { describe, expect, it } from 'vitest';
import { compareCustomers } from './customerOrder';

type Person = { firstName: string; surname: string };

const person = (firstName: string, surname: string): Person => ({ firstName, surname });
const label = (p: Person) => `${p.firstName} ${p.surname}`.trim();

function sorted(people: Person[]): string[] {
  return [...people].sort(compareCustomers).map(label);
}

describe('compareCustomers', () => {
  it('puts Č after C and before D', () => {
    const cerar = person('Ana', 'Cerar');
    const cuk = person('Bor', 'Čuk');
    const dolenc = person('Cene', 'Dolenc');
    expect(sorted([dolenc, cuk, cerar])).toEqual([cerar, cuk, dolenc].map(label));
  });

  it('puts Ž after Z', () => {
    const zupan = person('Ana', 'Zupan');
    const zagar = person('Bor', 'Žagar');
    expect(sorted([zagar, zupan])).toEqual([zupan, zagar].map(label));
  });

  it('sorts people with one surname by first name', () => {
    const ana = person('Ana', 'Novak');
    const bor = person('Bor', 'Novak');
    const cene = person('Cene', 'Novak');
    expect(sorted([cene, ana, bor])).toEqual([ana, bor, cene].map(label));
  });

  it('places a one-word name by that word, as a surname would be', () => {
    const cerar = person('Zala', 'Cerar');
    const dora = person('Dora', '');
    const novak = person('Ana', 'Novak');
    expect(sorted([novak, dora, cerar])).toEqual([cerar, dora, novak].map(label));
  });

  it('compares the surname before the first name', () => {
    const first = person('Maja', 'Ana');
    const second = person('Ana', 'Maja');
    expect(sorted([second, first])).toEqual([first, second].map(label));
  });
});
