import { useId, useRef, useState, type FormEvent } from 'react';
import type { CustomerFields } from '../../data/customers';
import { t } from '../../i18n';

type Props = {
  title: string;
  submitLabel: string;
  initial: CustomerFields;
  busy: boolean;
  error: string | null;
  heading?: 'h2' | 'h3';
  withStartingBalance?: boolean;
  onSubmit: (fields: CustomerFields, startingBalance: number | null) => void;
  onCancel?: () => void;
};

const NAME_MAX = 80;

function orNull(value: string): string | null {
  const trimmed = value.trim();
  return trimmed === '' ? null : trimmed;
}

export function CustomerFieldsForm({
  title,
  submitLabel,
  initial,
  busy,
  error,
  heading: Heading = 'h2',
  withStartingBalance = false,
  onSubmit,
  onCancel,
}: Props) {
  const [firstName, setFirstName] = useState(initial.firstName);
  const [surname, setSurname] = useState(initial.surname);
  const [phone, setPhone] = useState(initial.phone ?? '');
  const [email, setEmail] = useState(initial.email ?? '');
  const [starting, setStarting] = useState('');
  const startingHintId = useId();
  const startingInput = useRef<HTMLInputElement>(null);
  const [invalid, setInvalid] = useState<string | null>(null);

  function submit(event: FormEvent) {
    event.preventDefault();
    if (firstName.trim() === '') return setInvalid(t.customers.nameRequired);
    if (firstName.trim().length > NAME_MAX) return setInvalid(t.customers.firstNameTooLong);
    if (surname.trim().length > NAME_MAX) return setInvalid(t.customers.surnameTooLong);
    const startingBalance = starting.trim() === '' ? null : Number(starting);
    const unreadable = startingInput.current?.validity.badInput === true;
    if (unreadable || (startingBalance !== null && !Number.isInteger(startingBalance))) {
      return setInvalid(t.customers.startingInvalid);
    }
    setInvalid(null);
    onSubmit(
      {
        firstName: firstName.trim(),
        surname: surname.trim(),
        phone: orNull(phone),
        email: orNull(email),
      },
      startingBalance,
    );
  }

  return (
    <form className="form card" onSubmit={submit} aria-label={title}>
      <Heading>{title}</Heading>
      <label>
        {t.customers.firstName}
        <input
          autoComplete="off"
          value={firstName}
          onChange={(e) => setFirstName(e.target.value)}
        />
      </label>
      <label>
        {t.customers.surname}
        <input autoComplete="off" value={surname} onChange={(e) => setSurname(e.target.value)} />
      </label>
      <label>
        {t.customers.phone}
        <input
          type="tel"
          autoComplete="off"
          value={phone}
          onChange={(e) => setPhone(e.target.value)}
        />
      </label>
      <label>
        {t.customers.email}
        <input
          type="email"
          autoComplete="off"
          value={email}
          onChange={(e) => setEmail(e.target.value)}
        />
      </label>
      {withStartingBalance && (
        <div>
          <label>
            {t.customers.startingBalance}
            <input
              type="number"
              step="1"
              autoComplete="off"
              ref={startingInput}
              aria-describedby={startingHintId}
              value={starting}
              onChange={(e) => setStarting(e.target.value)}
            />
          </label>
          <p id={startingHintId} className="detail">
            {t.customers.startingHint}
          </p>
        </div>
      )}
      {invalid !== null && (
        <p role="alert" className="error">
          {invalid}
        </p>
      )}
      {error !== null && (
        <p role="alert" className="error">
          {error}
        </p>
      )}
      <div className="actions">
        <button type="submit" className="button" disabled={busy}>
          {submitLabel}
        </button>
        {onCancel !== undefined && (
          <button type="button" className="button secondary" disabled={busy} onClick={onCancel}>
            {t.common.cancel}
          </button>
        )}
      </div>
    </form>
  );
}
