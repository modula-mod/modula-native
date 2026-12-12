/**
 * Modula Finance model — Finance, not Bank.
 *
 * GreenField is the money authority: totals, invoice state, numbering and
 * provider settlement all come from the server DTOs under /v1/me/finance.
 * This file only formats, labels and validates what the person types.
 * Nothing here invents a balance, converts a currency, or treats pending
 * provider money as settled. Modula holds no client money in v1; manual
 * records are labelled as recorded by the person.
 */

export type InvoiceStatus = 'draft' | 'sent' | 'partially_paid' | 'overdue' | 'paid' | 'void';
export type PaymentMethod = 'bank_transfer' | 'cash' | 'card' | 'other';

export type ActivityItem = {
  id: string; source: 'manual' | 'invoice_payment' | 'creator_ledger';
  kind: string; direction: 'in' | 'out'; amountMinor: number; currency: string;
  occurredOn: string; occurredAt: string | null; title: string;
  counterparty: string | null; category: string | null;
  invoiceId: string | null; invoiceNumber: string | null; ledgerSource: string | null;
  receipt: {attachmentId: string; kind: string; mimeType: string; filename: string;
    byteSize: number; contentUrl: string; thumbnailUrl: string | null} | null;
  manual: boolean;
};
export type CursorPage<T> = {items: T[]; nextCursor: string | null; hasMore: boolean};
export type CreatorSummary = {
  monetisationEnabled: boolean; providerConfigured: boolean; payoutsEnabled: boolean;
  payoutsReason: string | null; creatorEnabled: boolean; payoutAccountConnected: boolean;
  creatorShare: number; currency: string;
  balances: {currency: string; amountMinor: number}[];
  pending: {currency: string; amountMinor: number; count: number}[];
};
export type Overview = {
  month: string; defaultCurrency: string; creator: CreatorSummary;
  currencies: {
    currency: string; moneyInMinor: number; moneyOutMinor: number;
    inBreakdown: {manualIncomeMinor: number; invoicePaymentsMinor: number; creatorEarningsMinor: number};
    outBreakdown: {expensesMinor: number};
    invoicesDue: {count: number; amountMinor: number; overdueCount: number; overdueAmountMinor: number};
  }[];
  recent: ActivityItem[];
};
export type InvoiceLine = {id: string; description: string; quantityThousandths: number;
  unitPriceMinor: number; lineTotalMinor: number};
export type InvoicePayment = {id: string; amountMinor: number; paidOn: string;
  method: PaymentMethod; reference: string | null; voidedAt: string | null; createdAt: string};
export type Invoice = {
  id: string; number: string | null; status: InvoiceStatus; isOverdue: boolean; currency: string;
  clientName: string; clientEmail: string | null; clientAddress: string | null;
  issueDate: string | null; dueDate: string | null; taxRateBps: number; discountMinor: number;
  notes: string | null; internalNote?: string | null; lines?: InvoiceLine[]; lineCount?: number;
  subtotalMinor: number; taxMinor: number; totalMinor: number; paidMinor: number; remainingMinor: number;
  payments?: InvoicePayment[];
  issuer: {businessName: string | null; businessEmail: string | null;
    businessAddress: string | null; taxId: string | null} | null;
  share: {active: boolean; expiresAt: string | null};
  sentAt: string | null; voidedAt: string | null; version: number; createdAt: string; updatedAt: string;
};
export type FinanceSettings = {
  defaultCurrency: string | null; businessName: string | null; businessEmail: string | null;
  businessAddress: string | null; taxId: string | null; invoicePrefix: string;
  nextInvoiceNumber?: number;
};
export type DevicePreferences = {hideAmounts: boolean; requireBiometrics: boolean};

export const MAX_MINOR = 100_000_000;

/** Minor-unit digits for a currency (GBP 2, JPY 0, KWD 3), from Intl, never assumed. */
export function currencyDigits(currency: string): number {
  try {
    return new Intl.NumberFormat('en-GB', {style: 'currency', currency})
      .resolvedOptions().maximumFractionDigits ?? 2;
  } catch { return 2; }
}

/** The one money formatter. Integer minor units in, en-GB out; no conversion, ever. */
export function formatMoney(minor: number, currency: string): string {
  if (!Number.isSafeInteger(minor) || !/^[A-Z]{3}$/.test(currency)) return '—';
  const digits = currencyDigits(currency);
  try {
    return new Intl.NumberFormat('en-GB', {style: 'currency', currency})
      .format(minor / 10 ** digits);
  } catch { return `${currency} ${(minor / 10 ** digits).toFixed(digits)}`; }
}
export function displayMoney(minor: number, currency: string, hidden: boolean): string {
  return hidden ? '••••' : formatMoney(minor, currency);
}

/**
 * Amount-first keypad model: digits shift minor units, so 1-2-5-0 in GBP is
 * £12.50 and in JPY is ¥1,250. Capped at the server single-entry cap.
 */
export type KeypadState = {minor: number};
export function keypadPress(state: KeypadState, key: string): KeypadState {
  if (key === 'delete') return {minor: Math.floor(state.minor / 10)};
  if (key === 'clear') return {minor: 0};
  if (!/^[0-9]{1,2}$/.test(key)) return state;
  const next = state.minor * 10 ** key.length + Number(key);
  return next <= MAX_MINOR ? {minor: next} : state;
}
/** Text-field alternative to the keypad (VoiceOver/switch): "12.50" → minor, or null. */
export function parseAmount(text: string, currency: string): number | null {
  const digits = currencyDigits(currency);
  const match = /^([0-9]{1,9})(?:\.([0-9]{1,3}))?$/.exec(text.trim());
  if (!match || (match[2]?.length ?? 0) > digits) return null;
  const minor = Number(match[1]) * 10 ** digits + Number((match[2] ?? '').padEnd(digits, '0') || 0);
  return minor <= MAX_MINOR ? minor : null;
}
export function amountText(minor: number, currency: string): string {
  const digits = currencyDigits(currency);
  return digits ? (minor / 10 ** digits).toFixed(digits) : String(minor);
}
/** "1.5" → 1500 thousandths; no floats reach the server. */
export function parseQuantity(text: string): number | null {
  const match = /^([0-9]{1,4})(?:\.([0-9]{1,3}))?$/.exec(text.trim());
  if (!match) return null;
  const value = Number(match[1]) * 1000 + Number((match[2] ?? '').padEnd(3, '0') || 0);
  return value >= 1 && value <= 1_000_000 ? value : null;
}
/** "20" or "7.5" per cent → basis points. */
export function parseTaxBps(text: string): number | null {
  const match = /^([0-9]{1,3})(?:\.([0-9]{1,2}))?$/.exec(text.trim());
  if (!match) return null;
  const bps = Number(match[1]) * 100 + Number((match[2] ?? '').padEnd(2, '0') || 0);
  return bps <= 10_000 ? bps : null;
}

/**
 * Client preview of invoice totals, mirroring the server rounding
 * (half-up, BigInt). Clearly a preview: the saved DTO's totals are the truth.
 */
export function previewTotals(
  lines: {quantityThousandths: number; unitPriceMinor: number}[],
  taxRateBps: number, discountMinor: number,
): {subtotalMinor: number; taxMinor: number; totalMinor: number} {
  const halfUp = (value: bigint, divisor: bigint) => (value + divisor / 2n) / divisor;
  const subtotal = lines.reduce((sum, line) =>
    sum + halfUp(BigInt(line.quantityThousandths) * BigInt(line.unitPriceMinor), 1000n), 0n);
  const discount = BigInt(Math.min(discountMinor, Number(subtotal)));
  const tax = halfUp((subtotal - discount) * BigInt(taxRateBps), 10_000n);
  return {subtotalMinor: Number(subtotal), taxMinor: Number(tax),
    totalMinor: Number(subtotal - discount + tax)};
}

export function invoiceStatusLabel(invoice: Pick<Invoice, 'status' | 'isOverdue'>): string {
  switch (invoice.status) {
    case 'draft': return 'Draft';
    case 'sent': return 'Sent';
    case 'partially_paid': return invoice.isOverdue ? 'Part-paid · overdue' : 'Part-paid';
    case 'overdue': return 'Overdue';
    case 'paid': return 'Paid';
    case 'void': return 'Void';
  }
}
/** Source honesty: provider rows are confirmed by Modula, the rest is the person's record. */
export function activitySourceLabel(item: ActivityItem): string {
  if (item.source === 'creator_ledger') {
    return item.kind === 'payout' ? 'Sent by provider' : 'Confirmed by Modula';
  }
  return 'Recorded by you';
}
export function paymentsSwitchedOn(creator: CreatorSummary): boolean {
  return creator.monetisationEnabled && creator.providerConfigured;
}

/**
 * The confirmation moment may only follow a server-confirmed write response.
 * Pending provider money, optimistic rows and sheet dismissals never count up.
 */
export type ConfirmedMoment = {title: string; minor: number; currency: string; detail: string};
export function confirmedMoment(title: string, minor: number, currency: string, detail: string,
                                serverConfirmed: boolean): ConfirmedMoment | null {
  return serverConfirmed && Number.isSafeInteger(minor) ? {title, minor, currency, detail} : null;
}
/** Count-up frames; Reduce Motion (or a zero) shows the figure still. */
export function countUpFrames(minor: number, reduceMotion: boolean, steps = 12): number[] {
  if (reduceMotion || minor === 0) return [minor];
  return Array.from({length: steps}, (_, i) => Math.round(minor * (i + 1) / steps));
}

/**
 * One idempotency key per exact user intent, reused on retry, replaced only
 * when the intent succeeds or is abandoned. Not a security token.
 */
export function newIdempotencyKey(random = Math.random, now = Date.now): string {
  const hex = (n: number) => Array.from({length: n}, () => Math.floor(random() * 16).toString(16)).join('');
  return `${now().toString(16)}-${hex(4)}-4${hex(3)}-${hex(4)}-${hex(12)}`;
}
export class Intent {
  key = newIdempotencyKey();
  /** Retry of the same intent keeps the key; a finished intent mints a new one. */
  finish() { this.key = newIdempotencyKey(); }
}

export function localToday(date = new Date()): string {
  const pad = (n: number) => String(n).padStart(2, '0');
  return `${date.getFullYear()}-${pad(date.getMonth() + 1)}-${pad(date.getDate())}`;
}
export function localMonth(date = new Date()): string { return localToday(date).slice(0, 7); }
export function localTimeZone(): string {
  try { return Intl.DateTimeFormat().resolvedOptions().timeZone || 'UTC'; } catch { return 'UTC'; }
}
export function addDays(dateOnly: string, days: number): string {
  const date = new Date(`${dateOnly}T12:00:00`);
  date.setDate(date.getDate() + days);
  return localToday(date);
}
export const DATE_ONLY = /^[0-9]{4}-(0[1-9]|1[0-2])-(0[1-9]|[12][0-9]|3[01])$/;

/** Fixed host codes to plain copy; backend text never reaches the screen. A failure is never £0.00. */
export function financeError(error: unknown): string {
  const code = (error as {code?: string} | null)?.code;
  switch (code) {
    case 'BACKEND_CONFLICT': return 'This changed elsewhere, or that step is no longer allowed. Reload and try again.';
    case 'BACKEND_VALIDATION_FAILED': return 'The server rejected this change. Check the amounts and dates.';
    case 'BACKEND_NOT_FOUND': return 'That item no longer exists.';
    case 'BACKEND_RATE_LIMITED': return 'Too many requests. Try again shortly.';
    case 'NETWORK_UNAVAILABLE': return 'You appear to be offline. Nothing was saved.';
    case 'PERMISSION_DENIED': case 'BACKEND_FORBIDDEN': return 'Finance doesn’t have permission for that on this installation.';
    case 'BACKEND_UNAUTHENTICATED': return 'Your session couldn’t be confirmed.';
    default: return 'Couldn’t load Finance. Try again.';
  }
}

/**
 * The Face ID device lock fails closed. Until the host actually returns the
 * stored preferences there are no preferences to show and Finance is locked:
 * a read failure never invents requireBiometrics false (or visible amounts),
 * it only offers a retry. Only a loaded preference set can unlock, and only
 * when it says the lock is off.
 */
export type PreferencesState = {prefs: DevicePreferences | null; unlocked: boolean;
  error: string | null};
export function preferencesLoaded(prefs: DevicePreferences): PreferencesState {
  return {prefs, unlocked: !prefs.requireBiometrics, error: null};
}
export function preferencesLoadFailed(): PreferencesState {
  return {prefs: null, unlocked: false,
    error: 'Couldn’t check your Finance lock on this iPhone, so Finance stays locked.'};
}

/**
 * What the host actually knows about invoice sharing: whether the system
 * sheet was presented (the person may cancel it, so never "shared") and
 * whether the server link was created or replaced. The server rotates the
 * link before the host presents it, so a sheet that could not open after
 * the request still left a new link behind; a sheet the host knew it could
 * not present is refused before the request, leaving any link untouched.
 */
export type ShareSheetResult = {presented: boolean; linkUpdated: boolean; expiresAt: string | null};
export function shareSheetNotice(result: ShareSheetResult): string | null {
  if (result.presented) return null;
  return result.linkUpdated
    ? 'A new share link was created, but the share sheet couldn’t open. Share again to open it — that replaces this link.'
    : 'The share sheet couldn’t open, so no link was created or replaced.';
}

/**
 * Destructive Finance actions are deliberate, never a single tap. These are
 * the only three: each already exists as a versioned server mutation, and
 * the confirmation adds no new capability — it only stands between the tap
 * and that same mutation. Copy states what the server record becomes and
 * nothing more: no money moves (Modula collects nothing), and Finance has
 * no undo for any of them, so the sheet says so before, not after.
 */
export type FinanceDestructiveAction = 'voidPayment' | 'deleteDraft' | 'voidInvoice';
export type DestructiveConfirmation = {title: string; body: string;
  confirmLabel: string; slideLabel: string};
export function destructiveConfirmation(action: FinanceDestructiveAction,
                                        subject: string): DestructiveConfirmation {
  switch (action) {
    case 'voidPayment': return {
      title: 'Void this payment?',
      body: `${subject}. The payment you recorded will be marked void. No money moves — Modula collects nothing — and there is no undo in Finance.`,
      confirmLabel: 'Void this payment', slideLabel: 'Slide to void this payment'};
    case 'deleteDraft': return {
      title: 'Delete this draft?',
      body: `${subject}. The draft will be deleted. It was never numbered or sent, and there is no undo in Finance.`,
      confirmLabel: 'Delete draft', slideLabel: 'Slide to delete this draft'};
    case 'voidInvoice': return {
      title: 'Void this invoice?',
      body: `${subject}. The invoice will be marked void. No money moves — Modula collects nothing — and there is no undo in Finance.`,
      confirmLabel: 'Void invoice', slideLabel: 'Slide to void this invoice'};
  }
}

/**
 * Slide-to-confirm is an accelerator for deliberateness, never the only
 * route: the sheet always shows a standard confirm button too. Progress is
 * the thumb's travel as a fraction of the track it can actually move in,
 * clamped at both ends; an unmeasured track or a non-finite drag is zero,
 * never a confirmation. Only a release past the threshold confirms — a
 * drag that falls short, however close, resets and does nothing.
 */
export const SLIDE_CONFIRM_THRESHOLD = 0.85;
export function slideConfirmProgress(dragX: number, trackWidth: number, thumbSize: number): number {
  const travel = trackWidth - thumbSize;
  if (!Number.isFinite(dragX) || !Number.isFinite(travel) || travel <= 0) return 0;
  return Math.min(1, Math.max(0, dragX / travel));
}
export function slideConfirmRelease(progress: number): 'confirm' | 'reset' {
  return Number.isFinite(progress) && progress >= SLIDE_CONFIRM_THRESHOLD ? 'confirm' : 'reset';
}

/**
 * The in-place receipt detail: only fields the server already sent on the
 * activity row, labelled with the same source honesty as the row itself.
 * Hidden amounts stay hidden here too — expanding a row is not a way
 * around the preference — and a missing field is omitted, never filled in.
 */
export function activityDetailRows(item: ActivityItem,
                                   hidden: boolean): {label: string; value: string}[] {
  return [
    {label: 'Amount', value: displayMoney(item.amountMinor, item.currency, hidden)},
    {label: 'Source', value: activitySourceLabel(item)},
    {label: 'Date', value: item.occurredOn},
    {label: 'Kind', value: item.kind.replace(/_/g, ' ')},
    ...(item.counterparty ? [{label: 'Who', value: item.counterparty}] : []),
    ...(item.category ? [{label: 'Category', value: item.category}] : []),
    ...(item.invoiceNumber ? [{label: 'Invoice', value: item.invoiceNumber}] : []),
    ...(item.receipt ? [{label: 'Receipt', value: item.receipt.filename}] : []),
  ];
}

export type CurrencyMonth = Overview['currencies'][number];

/**
 * Find 36: this month as two bars, from the server totals only. No cash
 * position is invented (Modula holds no client money and knows no bank
 * balance), currencies are never combined, and a signed creator month
 * (refunds or fees above earnings) gets no bar at all rather than a
 * misleading one — its text rows still tell the truth. Hidden amounts
 * return nothing: a proportion is still a disclosure.
 */
export function monthBars(row: CurrencyMonth, hidden: boolean):
  {label: 'In' | 'Out'; minor: number; fraction: number}[] {
  if (hidden || row.moneyInMinor < 0 || row.moneyOutMinor < 0) return [];
  const max = Math.max(row.moneyInMinor, row.moneyOutMinor);
  if (max <= 0) return [];
  return [
    {label: 'In', minor: row.moneyInMinor, fraction: row.moneyInMinor / max},
    {label: 'Out', minor: row.moneyOutMinor, fraction: row.moneyOutMinor / max},
  ];
}

/** The chart in words: every non-zero part the server sent, source named. */
export function monthBreakdownRows(row: CurrencyMonth, hidden: boolean):
  {label: string; value: string}[] {
  if (hidden) return [];
  const parts = [
    {label: 'Income recorded by you', minor: row.inBreakdown.manualIncomeMinor},
    {label: 'Invoice payments recorded by you', minor: row.inBreakdown.invoicePaymentsMinor},
    {label: 'Creator earnings, refunds and fees in the Modula ledger',
      minor: row.inBreakdown.creatorEarningsMinor},
    {label: 'Expenses recorded by you', minor: row.outBreakdown.expensesMinor},
  ];
  return parts.filter(part => part.minor !== 0)
    .map(part => ({label: part.label, value: formatMoney(part.minor, row.currency)}));
}

/**
 * Find 385: one invoice draft, three presentations. The draft is the exact
 * text the person typed (amounts stay strings until the existing parsers
 * and the server judge them); presentation is a separate field, so
 * switching between fields, both and preview can never re-seed, trim,
 * reorder or otherwise move the draft. There is no PDF route in Finance,
 * so the preview never calls itself one, and nothing in it is sent,
 * numbered or saved.
 */
export type InvoiceLineDraft = {description: string; quantity: string; price: string};
export type InvoiceDraft = {
  clientName: string; clientEmail: string; currency: string;
  issueDate: string; dueDate: string; tax: string; discount: string;
  notes: string; lines: InvoiceLineDraft[];
};
export type EditorPresentation = 'fields' | 'both' | 'preview';
export type InvoiceEditorState = {draft: InvoiceDraft; presentation: EditorPresentation};

/** The starting draft: the server invoice as typed text, or a blank draft. */
export function invoiceDraftFrom(invoice: Invoice | null | undefined,
                                 currency: string, today: string): InvoiceDraft {
  return {
    clientName: invoice?.clientName ?? '',
    clientEmail: invoice?.clientEmail ?? '',
    currency: invoice?.currency ?? currency,
    issueDate: invoice?.issueDate ?? today,
    dueDate: invoice?.dueDate ?? addDays(today, 14),
    tax: invoice ? String(invoice.taxRateBps / 100) : '0',
    discount: invoice ? amountText(invoice.discountMinor, invoice.currency) : '0',
    notes: invoice?.notes ?? '',
    lines: invoice?.lines?.length
      ? invoice.lines.map(line => ({description: line.description,
          quantity: String(line.quantityThousandths / 1000),
          price: amountText(line.unitPriceMinor, invoice.currency)}))
      : [{description: '', quantity: '1', price: ''}],
  };
}

/** Switching presentation returns the same draft object, untouched. */
export function switchEditorPresentation(state: InvoiceEditorState,
                                         presentation: EditorPresentation): InvoiceEditorState {
  return {draft: state.draft, presentation};
}

/**
 * What a presentation shows at a given width. "Both" puts the preview
 * beside the fields only where two usable columns fit; on a phone it
 * stacks them in reading order rather than squeezing either. An
 * unmeasured or non-finite width stacks, never guesses a wide screen.
 */
export const EDITOR_BESIDE_MIN_WIDTH = 720;
export function editorLayout(presentation: EditorPresentation, width: number):
  {showFields: boolean; showPreview: boolean; beside: boolean} {
  return {
    showFields: presentation !== 'preview',
    showPreview: presentation !== 'fields',
    beside: presentation === 'both' && Number.isFinite(width) && width >= EDITOR_BESIDE_MIN_WIDTH,
  };
}

export type InvoiceDraftPreview = {
  title: string;
  detailRows: {label: string; value: string}[];
  lineRows: {label: string; value: string}[];
  totalRows: {label: string; value: string}[];
  notes: string | null;
};

/**
 * The draft as the client would read it, derived only from the typed
 * draft. Incomplete lines say so instead of showing a figure, totals
 * appear only when every line, the tax, the discount and the currency
 * parse (through the same preview rounding the editor already used, and
 * labelled a preview — the server computes the real total on save), and
 * a discount larger than the subtotal is shown capped, as it is applied.
 */
export function invoiceDraftPreview(draft: InvoiceDraft): InvoiceDraftPreview {
  const parsed = draft.lines.map(line => ({
    description: line.description.trim(),
    quantityThousandths: parseQuantity(line.quantity),
    unitPriceMinor: parseAmount(line.price, draft.currency),
  }));
  const taxBps = parseTaxBps(draft.tax);
  const discountMinor = parseAmount(draft.discount, draft.currency);
  const linesParse = parsed.length > 0 && parsed.every(line =>
    line.description && line.quantityThousandths !== null && line.unitPriceMinor !== null);
  const totals = linesParse && taxBps !== null && discountMinor !== null
      && /^[A-Z]{3}$/.test(draft.currency)
    ? previewTotals(parsed.map(line => ({quantityThousandths: line.quantityThousandths!,
        unitPriceMinor: line.unitPriceMinor!})), taxBps, discountMinor)
    : null;
  const appliedDiscount = totals && discountMinor !== null
    ? Math.min(discountMinor, totals.subtotalMinor) : 0;
  return {
    title: draft.clientName.trim() || 'Client not named yet',
    detailRows: [
      ...(draft.clientEmail.trim() ? [{label: 'Client email', value: draft.clientEmail.trim()}] : []),
      ...(draft.issueDate ? [{label: 'Issue date', value: draft.issueDate}] : []),
      ...(draft.dueDate ? [{label: 'Due date', value: draft.dueDate}] : []),
    ],
    lineRows: parsed.map((line, index) => {
      const complete = Boolean(line.description) && line.quantityThousandths !== null
        && line.unitPriceMinor !== null && /^[A-Z]{3}$/.test(draft.currency);
      return {
        label: (line.description || `Line ${index + 1}`)
          + (line.quantityThousandths !== null ? ` × ${line.quantityThousandths / 1000}` : ''),
        value: complete
          ? formatMoney(previewTotals([{quantityThousandths: line.quantityThousandths!,
              unitPriceMinor: line.unitPriceMinor!}], 0, 0).subtotalMinor, draft.currency)
          : 'Not complete yet',
      };
    }),
    totalRows: totals ? [
      {label: 'Subtotal', value: formatMoney(totals.subtotalMinor, draft.currency)},
      ...(appliedDiscount ? [{label: 'Discount',
        value: formatMoney(-appliedDiscount, draft.currency)}] : []),
      ...(totals.taxMinor ? [{label: `Tax (${(taxBps ?? 0) / 100}%)`,
        value: formatMoney(totals.taxMinor, draft.currency)}] : []),
      {label: 'Preview total', value: formatMoney(totals.totalMinor, draft.currency)},
    ] : [],
    notes: draft.notes.trim() || null,
  };
}
