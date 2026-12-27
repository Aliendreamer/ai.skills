const PATTERNS: [string, RegExp][] = [
  ['EMAIL', /[\w.+-]+@[\w-]+\.[\w.]+/g],
  ['IBAN', /\b[A-Z]{2}\d{2}(?: ?[A-Z0-9]{4}){3,7}\b/g],
  ['CARD', /\b(?:\d[ -]?){13,19}\b/g],
  ['SSN', /\b\d{3}-\d{2}-\d{4}\b/g],
  ['PHONE', /\+?\d[\d ()/-]{7,}\d/g],
];

/** Replaces personal data in data whose fields are known. Free text goes through deidentify. */
export function mask(value: unknown): string {
  const text = typeof value === 'string' ? value : JSON.stringify(value);
  return PATTERNS.reduce((result, [name, pattern]) => result.replace(pattern, `[${name}]`), text);
}

/** Free text, through our own DLP service, which also finds names, addresses and dates. If it fails, so does the run. */
export async function deidentify(text: string): Promise<string> {
  const headers = { 'Content-Type': 'application/json' };
  const init = { method: 'POST', headers, body: JSON.stringify({ text }), signal: AbortSignal.timeout(5_000) };
  const answer = await fetch(`${process.env.DLP_URL}/anonymize`, init);
  if (!answer.ok) throw new Error(`the DLP service said ${answer.status}`);
  const { text: clean } = (await answer.json()) as { text?: unknown };
  if (typeof clean !== 'string') throw new Error('the DLP service sent no text');
  return mask(clean);
}

/** Names, addresses and birthdays never leave the back office. */
export function customerView(customer: Record<string, unknown>) {
  const { id, plan, status } = customer;
  const openOrders = Number(customer.openOrders);
  if (!Number.isInteger(openOrders)) throw new Error('unexpected customer record');
  return { id: String(id), plan: String(plan), status: String(status), openOrders };
}
