import test from 'node:test';
import assert from 'node:assert/strict';
import {
  Intent, activitySourceLabel, confirmedMoment, countUpFrames, displayMoney, financeError,
  formatMoney, invoiceStatusLabel, keypadPress, parseAmount, parseQuantity, parseTaxBps,
  paymentsSwitchedOn, preferencesLoadFailed, preferencesLoaded, previewTotals, shareSheetNotice,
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
