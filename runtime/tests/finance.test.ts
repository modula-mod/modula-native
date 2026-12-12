import test from 'node:test';
import assert from 'node:assert/strict';
import {
  EDITOR_BESIDE_MIN_WIDTH, Intent, activityDetailRows, activitySourceLabel, confirmedMoment, countUpFrames, editorLayout,
  destructiveConfirmation, displayMoney, financeError,
  formatMoney, invoiceStatusLabel, monthBars, monthBreakdownRows, keypadPress, parseAmount, parseQuantity, parseTaxBps,
  invoiceDraftFrom, invoiceDraftPreview, paymentsSwitchedOn, preferencesLoadFailed, preferencesLoaded, previewTotals, shareSheetNotice,
  slideConfirmProgress, slideConfirmRelease, switchEditorPresentation, SLIDE_CONFIRM_THRESHOLD,
  type ActivityItem, type CreatorSummary,
} from '../src/modules/finance/model';

test('money formatting is minor units, en-GB, zero-decimal aware', () => {
  assert.equal(formatMoney(1250, 'GBP'), '£12.50');
  assert.equal(formatMoney(0, 'GBP'), '£0.00');
  assert.equal(formatMoney(-1250, 'GBP'), '-£12.50');
  assert.match(formatMoney(1250, 'JPY'), /1,250$/); // zero-decimal: no fraction
  assert.doesNotMatch(formatMoney(1250, 'JPY'), /\./);
  assert.match(formatMoney(1234, 'KWD'), /1\.234$/); // three minor digits
  assert.equal(formatMoney(12.5, 'GBP'), '—');
  assert.equal(formatMoney(100, 'gbp'), '—');
  assert.equal(displayMoney(1250, 'GBP', true), '••••');
});

test('keypad shifts minor units, caps at the server cap, deletes', () => {
  let state = {minor: 0};
  for (const key of ['1', '2', '5', '0']) state = keypadPress(state, key);
  assert.equal(state.minor, 1250);
  assert.equal(keypadPress(state, 'delete').minor, 125);
  assert.equal(keypadPress({minor: 12}, '00').minor, 1200);
  assert.equal(keypadPress({minor: 100_000_000}, '1').minor, 100_000_000);
  assert.equal(keypadPress({minor: 5}, 'x').minor, 5);
  assert.equal(keypadPress({minor: 5}, 'clear').minor, 0);
});

test('typed amounts, quantities and tax never become floats', () => {
  assert.equal(parseAmount('12.50', 'GBP'), 1250);
  assert.equal(parseAmount('12.5', 'GBP'), 1250);
  assert.equal(parseAmount('1250', 'JPY'), 1250);
  assert.equal(parseAmount('12.50', 'JPY'), null);
  assert.equal(parseAmount('1.234', 'GBP'), null);
  assert.equal(parseAmount('-5', 'GBP'), null);
  assert.equal(parseAmount('9999999', 'GBP'), null);
  assert.equal(parseQuantity('1.5'), 1500);
  assert.equal(parseQuantity('0'), null);
  assert.equal(parseTaxBps('20'), 2000);
  assert.equal(parseTaxBps('7.5'), 750);
  assert.equal(parseTaxBps('101'), null);
});

test('invoice preview mirrors server half-up rounding', () => {
  assert.deepEqual(previewTotals([{quantityThousandths: 1500, unitPriceMinor: 10000}], 2000, 0),
    {subtotalMinor: 15000, taxMinor: 3000, totalMinor: 18000});
  // 1.005 x 100 = 100.5 minor, half-up to 101.
  assert.equal(previewTotals([{quantityThousandths: 1005, unitPriceMinor: 100}], 0, 0).subtotalMinor, 101);
  assert.equal(previewTotals([{quantityThousandths: 1000, unitPriceMinor: 500}], 2000, 500).totalMinor, 0);
});

const item = (patch: Partial<ActivityItem>): ActivityItem => ({
  id: 'fin_1', source: 'manual', kind: 'expense', direction: 'out', amountMinor: -100,
  currency: 'GBP', occurredOn: '2026-12-10', occurredAt: null, title: 'Train', counterparty: null,
  category: null, invoiceId: null, invoiceNumber: null, ledgerSource: null, receipt: null,
  manual: true, ...patch});

test('source labels never claim arrival or confirmation they do not have', () => {
  assert.equal(activitySourceLabel(item({})), 'Recorded by you');
  assert.equal(activitySourceLabel(item({source: 'invoice_payment'})), 'Recorded by you');
  assert.equal(activitySourceLabel(item({source: 'creator_ledger', kind: 'earning', manual: false})), 'Confirmed by Modula');
  assert.equal(activitySourceLabel(item({source: 'creator_ledger', kind: 'payout', manual: false})), 'Sent by provider');
});

test('invoice labels cover all six server states', () => {
  assert.equal(invoiceStatusLabel({status: 'draft', isOverdue: false}), 'Draft');
  assert.equal(invoiceStatusLabel({status: 'sent', isOverdue: false}), 'Sent');
  assert.equal(invoiceStatusLabel({status: 'partially_paid', isOverdue: true}), 'Part-paid · overdue');
  assert.equal(invoiceStatusLabel({status: 'overdue', isOverdue: true}), 'Overdue');
  assert.equal(invoiceStatusLabel({status: 'paid', isOverdue: false}), 'Paid');
  assert.equal(invoiceStatusLabel({status: 'void', isOverdue: false}), 'Void');
});

test('provider off is off, and pending never counts up', () => {
  const creator = {monetisationEnabled: true, providerConfigured: false} as CreatorSummary;
  assert.equal(paymentsSwitchedOn(creator), false);
  assert.equal(paymentsSwitchedOn({...creator, providerConfigured: true}), true);
  assert.equal(confirmedMoment('Pending', 500, 'GBP', '', false), null);
  assert.ok(confirmedMoment('Recorded', 500, 'GBP', '', true));
  assert.deepEqual(countUpFrames(500, true), [500]);
  assert.equal(countUpFrames(500, false).at(-1), 500);
  assert.deepEqual(countUpFrames(0, false), [0]);
});

test('a failure is an error message, never a zero', () => {
  assert.match(financeError({code: 'NETWORK_UNAVAILABLE'}), /offline/);
  assert.match(financeError({code: 'BACKEND_CONFLICT'}), /changed elsewhere/);
  assert.doesNotMatch(financeError(new Error('boom')), /£0/);
});

test('retry reuses the idempotency key; finishing mints a new one', () => {
  const intent = new Intent();
  const first = intent.key;
  assert.match(first, /^[A-Za-z0-9._:-]{8,200}$/);
  assert.equal(intent.key, first);
  intent.finish();
  assert.notEqual(intent.key, first);
});

test('the Face ID lock fails closed: a preferences read failure never unlocks', () => {
  const failed = preferencesLoadFailed();
  // No invented requireBiometrics false, no invented visible amounts.
  assert.equal(failed.prefs, null);
  assert.equal(failed.unlocked, false);
  assert.match(failed.error ?? '', /stays locked/);
  // Only the host's stored preferences decide, and a set lock stays locked.
  assert.equal(preferencesLoaded({hideAmounts: true, requireBiometrics: true}).unlocked, false);
  assert.deepEqual(preferencesLoaded({hideAmounts: false, requireBiometrics: false}),
    {prefs: {hideAmounts: false, requireBiometrics: false}, unlocked: true, error: null});
});

test('share reporting says presented or not, never shared', () => {
  assert.equal(shareSheetNotice({presented: true, linkUpdated: true, expiresAt: '2027-01-01'}), null);
  // Sheet refused before the request: any previous link is untouched.
  assert.match(shareSheetNotice({presented: false, linkUpdated: false, expiresAt: null}) ?? '',
    /no link was created or replaced/);
  // Server rotated first, sheet could not open: the new link is named.
  assert.match(shareSheetNotice({presented: false, linkUpdated: true, expiresAt: '2027-01-01'}) ?? '',
    /new share link was created/);
});

test('destructive confirmations name the record, move no money, admit no undo', () => {
  const payment = destructiveConfirmation('voidPayment', '£12.50 paid 2026-12-10');
  assert.equal(payment.confirmLabel, 'Void this payment');
  assert.match(payment.body, /£12\.50 paid 2026-12-10/);
  assert.match(payment.body, /No money moves/);
  assert.match(payment.body, /no undo/);
  const draft = destructiveConfirmation('deleteDraft', 'Ada · £40.00');
  assert.equal(draft.confirmLabel, 'Delete draft');
  assert.match(draft.body, /never numbered or sent/);
  const invoice = destructiveConfirmation('voidInvoice', 'INV-1 · £40.00');
  assert.equal(invoice.confirmLabel, 'Void invoice');
  assert.match(invoice.body, /marked void/);
  // Every action has both routes: a slide label and a standard button label.
  for (const copy of [payment, draft, invoice]) {
    assert.match(copy.slideLabel, /^Slide to /);
    assert.ok(copy.confirmLabel.length > 0);
    assert.doesNotMatch(`${copy.title} ${copy.body}`, /Send|Top up|arrived|settled/);
  }
});

test('a slide confirms only past the threshold; short, unmeasured and wild drags never do', () => {
  // Track 320, thumb 56: 264 of travel.
  assert.equal(slideConfirmProgress(0, 320, 56), 0);
  assert.equal(slideConfirmProgress(132, 320, 56), 0.5);
  assert.equal(slideConfirmProgress(264, 320, 56), 1);
  assert.equal(slideConfirmProgress(9999, 320, 56), 1); // clamped, not beyond
  assert.equal(slideConfirmProgress(-80, 320, 56), 0); // backwards is nothing
  assert.equal(slideConfirmProgress(200, 0, 56), 0); // unmeasured track
  assert.equal(slideConfirmProgress(200, 56, 56), 0); // no travel
  assert.equal(slideConfirmProgress(Number.NaN, 320, 56), 0);
  assert.equal(slideConfirmProgress(Number.POSITIVE_INFINITY, 320, 56), 0);
  assert.equal(slideConfirmRelease(SLIDE_CONFIRM_THRESHOLD), 'confirm');
  assert.equal(slideConfirmRelease(SLIDE_CONFIRM_THRESHOLD - 0.001), 'reset');
  assert.equal(slideConfirmRelease(0), 'reset');
  assert.equal(slideConfirmRelease(Number.NaN), 'reset');
});

test('in-place receipt detail is only what the server sent, and hidden stays hidden', () => {
  const full = item({counterparty: 'Ada', category: 'Travel', invoiceNumber: 'INV-1',
    amountMinor: 1250, receipt: {attachmentId: 'a1', kind: 'receipt', mimeType: 'image/png',
      filename: 'train.png', byteSize: 10, contentUrl: '/x', thumbnailUrl: null}});
  const rows = activityDetailRows(full, false);
  assert.deepEqual(rows.map(row => row.label),
    ['Amount', 'Source', 'Date', 'Kind', 'Who', 'Category', 'Invoice', 'Receipt']);
  assert.equal(rows[0]?.value, '£12.50');
  assert.equal(rows.at(-1)?.value, 'train.png');
  // Expanding a row is not a way around hide-amounts.
  assert.equal(activityDetailRows(full, true)[0]?.value, '••••');
  // Missing fields are omitted, never invented; source honesty is kept.
  const bare = activityDetailRows(item({source: 'creator_ledger', kind: 'payout', manual: false}), false);
  assert.deepEqual(bare.map(row => row.label), ['Amount', 'Source', 'Date', 'Kind']);
  assert.equal(bare[1]?.value, 'Sent by provider');
});

test('month chart is server totals per currency, with words, and hides fully', () => {
  const row = {currency: 'GBP', moneyInMinor: 20000, moneyOutMinor: 5000,
    inBreakdown: {manualIncomeMinor: 10000, invoicePaymentsMinor: 4000, creatorEarningsMinor: 6000},
    outBreakdown: {expensesMinor: 5000},
    invoicesDue: {count: 0, amountMinor: 0, overdueCount: 0, overdueAmountMinor: 0}};
  assert.deepEqual(monthBars(row, false).map(bar => [bar.label, bar.fraction]),
    [['In', 1], ['Out', 0.25]]);
  assert.deepEqual(monthBreakdownRows(row, false).map(part => part.value),
    ['£100.00', '£40.00', '£60.00', '£50.00']);
  // A proportion leaks, so hidden means no bars and no rows.
  assert.deepEqual(monthBars(row, true), []);
  assert.deepEqual(monthBreakdownRows(row, true), []);
  // Empty month: no chart. Signed creator month: no bar, truthful words.
  const empty = {...row, moneyInMinor: 0, moneyOutMinor: 0,
    inBreakdown: {manualIncomeMinor: 0, invoicePaymentsMinor: 0, creatorEarningsMinor: 0},
    outBreakdown: {expensesMinor: 0}};
  assert.deepEqual(monthBars(empty, false), []);
  const refunds = {...empty, moneyInMinor: -1500,
    inBreakdown: {manualIncomeMinor: 0, invoicePaymentsMinor: 0, creatorEarningsMinor: -1500}};
  assert.deepEqual(monthBars(refunds, false), []);
  assert.equal(monthBreakdownRows(refunds, false)[0]?.value, '-£15.00');
});

test('find 385: switching presentation never moves the draft', () => {
  const draft = {...invoiceDraftFrom(null, 'GBP', '2026-12-12'),
    clientName: '  Ada  ', notes: 'Half typed',
    lines: [{description: 'Work', quantity: '1.5', price: '12.50'},
      {description: '', quantity: '1', price: ''}]};
  let state: {draft: typeof draft; presentation: 'fields' | 'both' | 'preview'} = {draft, presentation: 'fields'};
  for (const next of ['both', 'preview', 'fields', 'preview', 'both'] as const) {
    state = switchEditorPresentation(state, next);
    // The same object, not a re-seeded copy: untrimmed text and the
    // half-typed second line survive every switch exactly.
    assert.equal(state.draft, draft);
  }
  assert.equal(state.draft.clientName, '  Ada  ');
  assert.equal(state.draft.lines.length, 2);
  // A blank draft is blank, dated from today, and an existing invoice
  // comes back as its own typed text (minor units, thousandths, bps).
  assert.equal(invoiceDraftFrom(null, 'GBP', '2026-12-12').dueDate, '2026-12-26');
  const seeded = invoiceDraftFrom({clientName: 'Ada', clientEmail: null, currency: 'GBP',
    issueDate: '2026-12-01', dueDate: '2026-12-15', taxRateBps: 750, discountMinor: 500,
    notes: null, lines: [{id: 'l1', description: 'Work', quantityThousandths: 1500,
      unitPriceMinor: 1250, lineTotalMinor: 1875}]} as never, 'EUR', '2026-12-12');
  assert.deepEqual([seeded.currency, seeded.tax, seeded.discount, seeded.lines[0]],
    ['GBP', '7.5', '5.00', {description: 'Work', quantity: '1.5', price: '12.50'}]);
});

test('find 385: both is beside only where two columns fit, stacked otherwise', () => {
  assert.deepEqual(editorLayout('fields', 1200),
    {showFields: true, showPreview: false, beside: false});
  assert.deepEqual(editorLayout('preview', 1200),
    {showFields: false, showPreview: true, beside: false});
  assert.equal(editorLayout('both', EDITOR_BESIDE_MIN_WIDTH).beside, true);
  assert.equal(editorLayout('both', EDITOR_BESIDE_MIN_WIDTH - 1).beside, false);
  assert.equal(editorLayout('both', 390).beside, false); // a phone stacks
  assert.equal(editorLayout('both', Number.NaN).beside, false);
  assert.deepEqual([editorLayout('both', 390).showFields, editorLayout('both', 390).showPreview],
    [true, true]);
});

test('find 385: preview is the typed draft only, incomplete says so, totals are a preview', () => {
  const base = invoiceDraftFrom(null, 'GBP', '2026-12-12');
  const blank = invoiceDraftPreview(base);
  assert.equal(blank.title, 'Client not named yet');
  assert.deepEqual(blank.totalRows, []); // no invented total
  assert.equal(blank.lineRows[0]?.value, 'Not complete yet');
  const full = invoiceDraftPreview({...base, clientName: 'Ada', tax: '20', discount: '5.00',
    notes: 'Thank you', lines: [{description: 'Work', quantity: '2', price: '50.00'}]});
  assert.deepEqual(full.lineRows, [{label: 'Work × 2', value: '£100.00'}]);
  assert.deepEqual(full.totalRows.map(row => [row.label, row.value]),
    [['Subtotal', '£100.00'], ['Discount', '-£5.00'], ['Tax (20%)', '£19.00'],
     ['Preview total', '£114.00']]);
  assert.equal(full.notes, 'Thank you');
  // A discount beyond the subtotal is shown as applied, capped, never
  // as money back; one incomplete line removes the total entirely.
  const capped = invoiceDraftPreview({...base, clientName: 'Ada', discount: '500.00',
    lines: [{description: 'Work', quantity: '1', price: '10.00'}]});
  assert.deepEqual(capped.totalRows.map(row => row.value), ['£10.00', '-£10.00', '£0.00']);
  const partial = invoiceDraftPreview({...base, clientName: 'Ada',
    lines: [{description: 'Work', quantity: '1', price: '10.00'},
      {description: 'Later', quantity: '1', price: ''}]});
  assert.deepEqual(partial.totalRows, []);
  assert.equal(partial.lineRows[1]?.value, 'Not complete yet');
  // A currency that is not an ISO code yet shows no figures at all.
  assert.deepEqual(invoiceDraftPreview({...base, currency: 'GB', clientName: 'Ada',
    lines: [{description: 'Work', quantity: '1', price: '10.00'}]}).totalRows, []);
});
