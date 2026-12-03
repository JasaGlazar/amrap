const collator = new Intl.Collator('sl');

type Named = { id: string; firstName: string; surname: string };

function surnameOrFirstName(customer: Named): string {
  return customer.surname === '' ? customer.firstName : customer.surname;
}

export function compareCustomers(a: Named, b: Named): number {
  return (
    collator.compare(surnameOrFirstName(a), surnameOrFirstName(b)) ||
    collator.compare(a.firstName, b.firstName) ||
    (a.id < b.id ? -1 : a.id > b.id ? 1 : 0)
  );
}
