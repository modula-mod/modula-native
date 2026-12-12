import React, {useCallback, useEffect, useMemo, useRef, useState, type ReactNode} from 'react';
import {Image, Modal, PanResponder, Pressable, ScrollView, StyleSheet, Text, View, useWindowDimensions} from 'react-native';
import type {Host, ModuleContext} from '@modula/module-sdk';
import {moduleTheme, type ModuleTheme} from '../../ui/theme';
import {LoadingRow, ModuleButton, ModuleCard, ThemedText} from '../../ui/components';
import {Badge, InlineNotice, SearchField, SegmentedControl, ToggleRow} from '../../ui/kit';
import {FormField, KeyValueList, Section} from '../../ui/records';
import {useAlive, useDebounced} from '../../ui/hooks';
import {
  DATE_ONLY, Intent, activityDetailRows, activitySourceLabel, amountText, confirmedMoment, editorLayout,
  countUpFrames, destructiveConfirmation, displayMoney, financeError, formatMoney, invoiceStatusLabel,
  keypadPress, localMonth, monthBars, monthBreakdownRows, localTimeZone, localToday, parseAmount, parseQuantity, parseTaxBps,
  invoiceDraftFrom, invoiceDraftPreview, paymentsSwitchedOn, preferencesLoadFailed, preferencesLoaded, shareSheetNotice,
  slideConfirmProgress, slideConfirmRelease, switchEditorPresentation, type ActivityItem, type ConfirmedMoment, type CursorPage,
  type DevicePreferences, type EditorPresentation, type FinanceDestructiveAction, type FinanceSettings, type Invoice, type InvoiceDraft,
  type Overview, type PaymentMethod, type ShareSheetResult,
} from './model';

/**
 * Modula Finance — Finance, not Bank. A bundled first-party module opened
 * through the real ModuleHost; the host gate decides installation, this
 * screen never fakes one. Every figure is a server DTO figure: creator
 * earnings the server already ledgers, plus the person's own bookkeeping,
 * labelled as such. No Send, no Top up, no held funds, no demo data.
 * Money only counts up after the server confirms a write.
 */
// Same artwork as the iOS SproutFinance asset; RN cannot require an asset catalogue.
const sprout = require('./assets/sprout-finance.png');

type Tab = 'overview' | 'activity' | 'invoices' | 'settings';
type Screen =
  | {name: 'home'}
  | {name: 'entry'}
  | {name: 'invoiceEditor'; invoice?: Invoice}
  | {name: 'invoice'; id: string}
  | {name: 'payment'; invoice: Invoice}
  | {name: 'receipt'; item: ActivityItem}
  | {name: 'confirmed'; moment: ConfirmedMoment; next: Screen};

type Props = {theme: ModuleTheme; host: Host; prefs: DevicePreferences;
  setPrefs: (p: DevicePreferences) => void; go: (s: Screen) => void; currency: string};

function Page({theme, title, onBack, children}: {theme: ModuleTheme; title: string;
  onBack?: () => void; children: ReactNode}) {
  return <ScrollView style={{flex: 1, backgroundColor: theme.colors.canvas}}
    contentContainerStyle={{padding: theme.spacing.md, gap: theme.spacing.md, paddingBottom: theme.spacing.xl}}
    keyboardShouldPersistTaps="handled">
    <View style={[styles.row, {gap: theme.spacing.sm}]}>
      {onBack ? <Pressable accessibilityRole="button" accessibilityLabel="Back" onPress={onBack} hitSlop={8}
        style={{minHeight: theme.minimumTouchTarget, justifyContent: 'center'}}>
        <Text style={{color: theme.colors.accent, fontSize: theme.type.title}}>‹</Text></Pressable> : null}
      <ThemedText theme={theme} role="largeTitle" accessibilityRole="header">{title}</ThemedText>
    </View>
    {children}
  </ScrollView>;
}

function Empty({theme, message, action}: {theme: ModuleTheme; message: string;
  action?: {title: string; onPress: () => void}}) {
  return <ModuleCard theme={theme}>
    <View style={{alignItems: 'center', gap: theme.spacing.sm, paddingVertical: theme.spacing.sm}}>
      <Image source={sprout} accessible={false} style={{width: 72, height: 72}} resizeMode="contain"/>
      <ThemedText theme={theme} secondary style={{textAlign: 'center'}}>{message}</ThemedText>
      {action ? <ModuleButton theme={theme} title={action.title} variant="secondary" onPress={action.onPress}/> : null}
    </View>
  </ModuleCard>;
}

function ActivityRow({theme, item, hidden, onPress}: {theme: ModuleTheme; item: ActivityItem;
  hidden: boolean; onPress: () => void}) {
  const amount = displayMoney(item.amountMinor, item.currency, hidden);
  const [expanded, setExpanded] = useState(false);
  // The chevron reveals the receipt detail the server already sent, in
  // place; the row itself still opens the full page, so nothing is only
  // reachable through the expansion. A tap, not a pull: these rows live
  // in a ScrollView and a second drag would fight it.
  return <View style={{backgroundColor: theme.colors.surface, borderRadius: theme.radius.card,
      borderWidth: StyleSheet.hairlineWidth, borderColor: theme.colors.border, padding: theme.spacing.md}}>
    <View style={[styles.row, {gap: theme.spacing.sm, minHeight: theme.minimumTouchTarget}]}>
      <Pressable accessibilityRole="button" onPress={onPress}
        accessibilityLabel={`${item.title}, ${hidden ? 'amount hidden' : amount}, ${activitySourceLabel(item)}`}
        style={({pressed}) => [styles.row, {flex: 1, gap: theme.spacing.sm,
          opacity: pressed && !theme.reduceMotion ? 0.85 : 1}]}>
        <View style={{flex: 1, gap: 2}}>
          <ThemedText theme={theme} role="headline" numberOfLines={1}>{item.title}</ThemedText>
          <ThemedText theme={theme} role="caption" secondary>
            {item.occurredOn} · {activitySourceLabel(item)}{item.receipt ? ' · Receipt' : ''}</ThemedText>
        </View>
        <ThemedText theme={theme} role="headline"
          style={{color: item.direction === 'in' ? theme.colors.accent : theme.colors.text}}>{amount}</ThemedText>
      </Pressable>
      <Pressable accessibilityRole="button" onPress={() => setExpanded(value => !value)}
        accessibilityLabel={expanded ? `Hide details for ${item.title}` : `Show details for ${item.title}`}
        accessibilityState={{expanded}} hitSlop={8}
        style={{minWidth: theme.minimumTouchTarget, minHeight: theme.minimumTouchTarget,
          alignItems: 'center', justifyContent: 'center'}}>
        <Text style={{color: theme.colors.accent, fontSize: theme.type.headline}}>{expanded ? '⌃' : '⌄'}</Text>
      </Pressable>
    </View>
    {expanded ? <View style={{gap: theme.spacing.xs, paddingTop: theme.spacing.sm,
        borderTopWidth: StyleSheet.hairlineWidth, borderTopColor: theme.colors.border}}>
      {activityDetailRows(item, hidden).map(row =>
        <View key={row.label} accessible accessibilityLabel={`${row.label}, ${row.value}`}
          style={[styles.row, {gap: theme.spacing.sm}]}>
          <ThemedText theme={theme} role="caption" secondary style={{flex: 1}}>{row.label}</ThemedText>
          <ThemedText theme={theme} role="caption">{row.value}</ThemedText>
        </View>)}
      {item.source === 'creator_ledger' && item.kind === 'payout'
        ? <ThemedText theme={theme} role="caption" secondary>Sent by the provider — arrival at your bank is the provider’s to confirm, not Modula’s to claim.</ThemedText> : null}
      <ModuleButton theme={theme} title="Open" variant="secondary" onPress={onPress}/>
    </View> : null}
  </View>;
}

/** Amount-first keypad: real buttons, haptic per key, text field always available too. */
function AmountKeypad({theme, host, minor, currency, onChange}: {theme: ModuleTheme; host: Host;
  minor: number; currency: string; onChange: (minor: number) => void}) {
  const [typing, setTyping] = useState(false);
  const [text, setText] = useState('');
  const press = (key: string) => {
    void host.request('haptics.selection').catch(() => {});
    onChange(keypadPress({minor}, key).minor);
  };
  return <View style={{gap: theme.spacing.sm}}>
    <Text accessible accessibilityLabel={`Amount ${formatMoney(minor, currency)}`}
      allowFontScaling maxFontSizeMultiplier={theme.maxFontSizeMultiplier}
      style={{color: theme.colors.text, fontSize: 44, fontWeight: '700', textAlign: 'center'}}>
      {formatMoney(minor, currency)}</Text>
    {typing ? <>
      <FormField theme={theme} label={`Amount in ${currency}`} value={text} keyboardType="numeric"
        onChangeText={value => { setText(value); const parsed = parseAmount(value, currency); if (parsed !== null) onChange(parsed); }}/>
      <ModuleButton theme={theme} title="Use keypad" variant="secondary" onPress={() => setTyping(false)}/>
    </> : <>
      {['123', '456', '789'].map(row => <View key={row} style={[styles.row, {gap: theme.spacing.sm}]}>
        {row.split('').map(key => <Key key={key} theme={theme} label={key} onPress={() => press(key)}/>)}
      </View>)}
      <View style={[styles.row, {gap: theme.spacing.sm}]}>
        <Key theme={theme} label="00" onPress={() => press('00')}/>
        <Key theme={theme} label="0" onPress={() => press('0')}/>
        <Key theme={theme} label="⌫" accessibilityLabel="Delete last digit" onPress={() => press('delete')}/>
      </View>
      <ModuleButton theme={theme} title="Type the amount instead" variant="secondary"
        onPress={() => { setText(amountText(minor, currency)); setTyping(true); }}/>
    </>}
  </View>;
}
function Key({theme, label, accessibilityLabel, onPress}: {theme: ModuleTheme; label: string;
  accessibilityLabel?: string; onPress: () => void}) {
  return <Pressable accessibilityRole="button" accessibilityLabel={accessibilityLabel ?? label} onPress={onPress}
    style={({pressed}) => ({flex: 1, minHeight: 56, alignItems: 'center', justifyContent: 'center',
      borderRadius: theme.radius.control, backgroundColor: theme.colors.surface,
      borderWidth: StyleSheet.hairlineWidth, borderColor: theme.colors.border,
      opacity: pressed && !theme.reduceMotion ? 0.7 : 1})}>
    <Text allowFontScaling maxFontSizeMultiplier={theme.maxFontSizeMultiplier}
      style={{color: theme.colors.text, fontSize: 24, fontWeight: '600'}}>{label}</Text>
  </Pressable>;
}

/** One quiet count-up to a server-confirmed figure, one haptic, a receipt. Still under Reduce Motion. */
function Confirmed({theme, host, moment, onDone}: {theme: ModuleTheme; host: Host;
  moment: ConfirmedMoment; onDone: () => void}) {
  const frames = useMemo(() => countUpFrames(moment.minor, theme.reduceMotion), [moment, theme.reduceMotion]);
  const [index, setIndex] = useState(0);
  useEffect(() => {
    void host.request('haptics.confirmation').catch(() => {});
    if (frames.length < 2) return;
    const timer = setInterval(() => setIndex(i => {
      if (i + 1 >= frames.length) { clearInterval(timer); return i; }
      return i + 1;
    }), 45);
    return () => clearInterval(timer);
  }, [host, frames]);
  return <Page theme={theme} title={moment.title}>
    <ModuleCard theme={theme}>
      <View style={{alignItems: 'center', gap: theme.spacing.sm, paddingVertical: theme.spacing.md}}>
        <Image source={sprout} accessible={false} style={{width: 64, height: 64}} resizeMode="contain"/>
        <Text accessible accessibilityLabel={formatMoney(moment.minor, moment.currency)}
          allowFontScaling maxFontSizeMultiplier={theme.maxFontSizeMultiplier}
          style={{color: theme.colors.text, fontSize: 40, fontWeight: '700'}}>
          {formatMoney(frames[index] ?? moment.minor, moment.currency)}</Text>
        <ThemedText theme={theme} secondary style={{textAlign: 'center'}}>{moment.detail}</ThemedText>
      </View>
    </ModuleCard>
    <ModuleButton theme={theme} title="Done" onPress={onDone}/>
  </Page>;
}

function OverviewTab({theme, host, prefs, setPrefs, go, onCurrency}: Props & {onCurrency: (c: string) => void}) {
  const alive = useAlive();
  const [data, setData] = useState<Overview | null>(null);
  const [error, setError] = useState<string | null>(null);
  const [seed, setSeed] = useState(0);
  useEffect(() => {
    setError(null);
    host.request<Overview>('finance.overview',
      {month: localMonth(), timeZone: localTimeZone(), today: localToday()})
      .then(value => { if (alive.current) { setData(value); onCurrency(value.defaultCurrency);
        void host.request('diagnostics.dataReady').catch(() => {}); } })
      .catch(e => { if (alive.current) setError(financeError(e)); });
  }, [host, seed]); // eslint-disable-line react-hooks/exhaustive-deps
  if (error) return <InlineNotice theme={theme} message={error}
    action={{title: 'Retry', onPress: () => setSeed(s => s + 1)}}/>;
  if (!data) return <LoadingRow theme={theme} label="Loading Finance"/>;
  const hidden = prefs.hideAmounts;
  const toggleHidden = () => {
    const next = {...prefs, hideAmounts: !hidden};
    setPrefs(next);
    void host.request('finance.preferences.update', {...next}).catch(() => setPrefs(prefs));
  };
  const creator = data.creator;
  const balance = creator.balances.find(b => b.currency === creator.currency) ?? creator.balances[0];
  return <>
    <Section theme={theme} title="Earnings">
    <ModuleCard theme={theme}>
      <ThemedText theme={theme} role="caption" secondary>Creator earnings</ThemedText>
      {paymentsSwitchedOn(creator) && balance ? <>
        <Pressable accessibilityRole="button" onPress={toggleHidden}
          accessibilityLabel={hidden ? 'Earnings hidden. Show amounts' : `Earnings ${formatMoney(balance.amountMinor, balance.currency)}. Hide amounts`}
          style={{minHeight: theme.minimumTouchTarget, justifyContent: 'center'}}>
          <Text allowFontScaling maxFontSizeMultiplier={theme.maxFontSizeMultiplier}
            style={{color: theme.colors.text, fontSize: 36, fontWeight: '700'}}>
            {displayMoney(balance.amountMinor, balance.currency, hidden)}</Text>
        </Pressable>
        <ThemedText theme={theme} role="caption" secondary>
          Confirmed by Modula · tap the figure to {hidden ? 'show' : 'hide'} amounts</ThemedText>
        {creator.balances.filter(b => b !== balance).map(b =>
          <ThemedText key={b.currency} theme={theme} secondary>{displayMoney(b.amountMinor, b.currency, hidden)}</ThemedText>)}
        {creator.pending.filter(p => p.count > 0).map(p =>
          <ThemedText key={p.currency} theme={theme} role="caption" secondary>
            Pending, not yet confirmed: {displayMoney(p.amountMinor, p.currency, hidden)} ({p.count})</ThemedText>)}
        {!creator.payoutsEnabled && creator.payoutsReason
          ? <ThemedText theme={theme} role="caption" secondary>{creator.payoutsReason}</ThemedText> : null}
      </> : <ThemedText theme={theme} secondary>
        Creator payments aren’t switched on yet. Your invoices and expenses below work in full.</ThemedText>}
    </ModuleCard>
    </Section>
    <View style={[styles.row, {gap: theme.spacing.sm}]}>
      <View style={{flex: 1}}><ModuleButton theme={theme} title="New invoice" onPress={() => go({name: 'invoiceEditor'})}/></View>
      <View style={{flex: 1}}><ModuleButton theme={theme} title="Add expense" variant="secondary" onPress={() => go({name: 'entry'})}/></View>
    </View>
    <Section theme={theme} title="This month"
      footer="Your bookkeeping and the Modula creator ledger, per currency. Not a bank balance: Modula holds no client money.">
    {data.currencies.length === 0
      ? <Empty theme={theme} message="Nothing recorded yet. Sprout is ready when you are."/>
      : data.currencies.map(row => <ModuleCard key={row.currency} theme={theme}>
          <ThemedText theme={theme} role="caption" secondary>{row.currency} · this month</ThemedText>
          <View style={[styles.row, {gap: theme.spacing.lg}]}>
            <View style={{flex: 1}}>
              <ThemedText theme={theme} role="caption" secondary>In</ThemedText>
              <ThemedText theme={theme} role="title">{displayMoney(row.moneyInMinor, row.currency, hidden)}</ThemedText>
            </View>
            <View style={{flex: 1}}>
              <ThemedText theme={theme} role="caption" secondary>Out</ThemedText>
              <ThemedText theme={theme} role="title">{displayMoney(row.moneyOutMinor, row.currency, hidden)}</ThemedText>
            </View>
          </View>
          {monthBars(row, hidden).map(bar =>
            <View key={bar.label} accessible
              accessibilityLabel={`${bar.label} this month, ${formatMoney(bar.minor, row.currency)}`}
              style={{gap: 2}}>
              <ThemedText theme={theme} role="caption" secondary>{bar.label}</ThemedText>
              <View style={{height: 10, borderRadius: 5, backgroundColor: theme.colors.surfaceRaised}}>
                <View style={{height: 10, borderRadius: 5, width: `${Math.round(bar.fraction * 100)}%`,
                  backgroundColor: bar.label === 'In' ? theme.colors.accent : theme.colors.textSecondary}}/>
              </View>
            </View>)}
          {monthBreakdownRows(row, hidden).map(part =>
            <View key={part.label} accessible accessibilityLabel={`${part.label}, ${part.value}`}
              style={[styles.row, {gap: theme.spacing.sm}]}>
              <ThemedText theme={theme} role="caption" secondary style={{flex: 1}}>{part.label}</ThemedText>
              <ThemedText theme={theme} role="caption">{part.value}</ThemedText>
            </View>)}
          {hidden ? <ThemedText theme={theme} role="caption" secondary>
            Amounts and chart hidden.</ThemedText> : null}
          <ThemedText theme={theme} role="caption" secondary>
            {row.invoicesDue.count === 0 ? 'No invoices due'
              : `Invoices due: ${row.invoicesDue.count} · ${displayMoney(row.invoicesDue.amountMinor, row.currency, hidden)}`}
            {row.invoicesDue.overdueCount > 0
              ? ` · ${row.invoicesDue.overdueCount} overdue (${displayMoney(row.invoicesDue.overdueAmountMinor, row.currency, hidden)})` : ''}
          </ThemedText>
        </ModuleCard>)}
    </Section>
    <Section theme={theme} title="Recent activity">
      {data.recent.length === 0
        ? <ThemedText theme={theme} secondary>No activity yet.</ThemedText>
        : data.recent.map(item => <ActivityRow key={item.id} theme={theme} item={item} hidden={hidden}
            onPress={() => go(item.invoiceId ? {name: 'invoice', id: item.invoiceId} : {name: 'receipt', item})}/>)}
    </Section>
  </>;
}

function ActivityTab({theme, host, prefs, go}: Props) {
  const alive = useAlive();
  const [query, setQuery] = useState('');
  const debounced = useDebounced(query);
  const [kind, setKind] = useState('all');
  const [page, setPage] = useState<CursorPage<ActivityItem> | null>(null);
  const [error, setError] = useState<string | null>(null);
  const [seed, setSeed] = useState(0);
  const load = useCallback((cursor?: string) => {
    setError(null);
    host.request<CursorPage<ActivityItem>>('finance.activity.list',
      {kind, limit: 50, timeZone: localTimeZone(), ...(debounced ? {q: debounced} : {}),
       ...(cursor ? {cursor} : {})})
      .then(value => { if (alive.current) setPage(old => cursor && old
        ? {...value, items: [...old.items, ...value.items]} : value); })
      .catch(e => { if (alive.current) setError(financeError(e)); });
  }, [host, kind, debounced]); // eslint-disable-line react-hooks/exhaustive-deps
  useEffect(() => { setPage(null); load(); }, [load, seed]);
  return <>
    <SearchField theme={theme} value={query} onChangeText={setQuery} label="Search activity" placeholder="Search activity and receipts"/>
    <SegmentedControl theme={theme} label="Activity filter" value={kind} onChange={setKind}
      options={[{value: 'all', label: 'All'}, {value: 'income', label: 'In'}, {value: 'expense', label: 'Out'},
        {value: 'invoices', label: 'Invoices'}, {value: 'creator', label: 'Earnings'}, {value: 'receipts', label: 'Receipts'}]}/>
    {error ? <InlineNotice theme={theme} message={error} action={{title: 'Retry', onPress: () => setSeed(s => s + 1)}}/>
      : !page ? <LoadingRow theme={theme} label="Loading activity"/>
      : page.items.length === 0 ? <Empty theme={theme} message="Nothing here yet — no rows are invented to fill the space."/>
      : <>
          {page.items.map(item => <ActivityRow key={item.id} theme={theme} item={item} hidden={prefs.hideAmounts}
            onPress={() => go(item.invoiceId ? {name: 'invoice', id: item.invoiceId} : {name: 'receipt', item})}/>)}
          {page.hasMore && page.nextCursor
            ? <ModuleButton theme={theme} title="Load more" variant="secondary" onPress={() => load(page.nextCursor!)}/> : null}
        </>}
  </>;
}

function Receipt({theme, item, go}: {theme: ModuleTheme; item: ActivityItem; go: (s: Screen) => void}) {
  return <Page theme={theme} title="Receipt" onBack={() => go({name: 'home'})}>
    <ModuleCard theme={theme}>
      <ThemedText theme={theme} role="title">{item.title}</ThemedText>
      <Text allowFontScaling maxFontSizeMultiplier={theme.maxFontSizeMultiplier}
        style={{color: theme.colors.text, fontSize: 32, fontWeight: '700'}}>{formatMoney(item.amountMinor, item.currency)}</Text>
      <Badge theme={theme} label={activitySourceLabel(item)} tone={item.manual ? 'neutral' : 'success'}/>
    </ModuleCard>
    <KeyValueList theme={theme} items={[
      {label: 'Date', value: item.occurredOn},
      {label: 'Kind', value: item.kind.replace(/_/g, ' ')},
      ...(item.counterparty ? [{label: 'Who', value: item.counterparty}] : []),
      ...(item.category ? [{label: 'Category', value: item.category}] : []),
      ...(item.invoiceNumber ? [{label: 'Invoice', value: item.invoiceNumber}] : []),
      ...(item.receipt ? [{label: 'Attachment', value: `${item.receipt.filename} · ${item.receipt.mimeType}`}] : []),
    ]}/>
    {item.source === 'creator_ledger' && item.kind === 'payout'
      ? <ThemedText theme={theme} role="caption" secondary>Sent by the provider — arrival at your bank is the provider’s to confirm, not Modula’s to claim.</ThemedText> : null}
  </Page>;
}

function EntryEditor({theme, host, go, currency: initial}: Props) {
  const intent = useRef(new Intent()).current;
  const [minor, setMinor] = useState(0);
  const [kind, setKind] = useState<'expense' | 'income'>('expense');
  const [currency, setCurrency] = useState(initial);
  const [title, setTitle] = useState('');
  const [counterparty, setCounterparty] = useState('');
  const [category, setCategory] = useState('');
  const [note, setNote] = useState('');
  const [occurredOn, setOccurredOn] = useState(localToday());
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const valid = minor > 0 && title.trim().length > 0 && /^[A-Z]{3}$/.test(currency) && DATE_ONLY.test(occurredOn);
  const save = async () => {
    setBusy(true); setError(null);
    try {
      const saved = await host.request<{amountMinor: number; currency: string; title: string}>(
        'finance.entries.create', {idempotencyKey: intent.key, kind, amountMinor: minor, currency,
          occurredOn, title: title.trim(), counterparty: counterparty.trim() || null,
          category: category.trim() || null, note: note.trim() || null, receiptAttachmentId: null});
      intent.finish();
      const moment = confirmedMoment(kind === 'expense' ? 'Expense recorded' : 'Income recorded',
        saved.amountMinor, saved.currency, `${saved.title} · recorded by you`, true);
      go(moment ? {name: 'confirmed', moment, next: {name: 'home'}} : {name: 'home'});
    } catch (e) { setError(financeError(e)); setBusy(false); } // same intent key on retry
  };
  return <Page theme={theme} title={kind === 'expense' ? 'Add expense' : 'Add income'} onBack={() => go({name: 'home'})}>
    <SegmentedControl theme={theme} label="Kind" value={kind} onChange={setKind}
      options={[{value: 'expense', label: 'Expense'}, {value: 'income', label: 'Income'}]}/>
    <AmountKeypad theme={theme} host={host} minor={minor} currency={/^[A-Z]{3}$/.test(currency) ? currency : initial} onChange={setMinor}/>
    <FormField theme={theme} label="What was it?" value={title} onChangeText={setTitle}/>
    <FormField theme={theme} label="Currency (ISO code)" value={currency} onChangeText={v => setCurrency(v.toUpperCase().slice(0, 3))}/>
    <FormField theme={theme} label="Date (YYYY-MM-DD)" value={occurredOn} onChangeText={setOccurredOn}
      error={DATE_ONLY.test(occurredOn) ? undefined : 'Use YYYY-MM-DD'}/>
    <FormField theme={theme} label="Who (optional)" value={counterparty} onChangeText={setCounterparty}/>
    <FormField theme={theme} label="Category (optional)" value={category} onChangeText={setCategory}/>
    <FormField theme={theme} label="Note (optional)" value={note} onChangeText={setNote} multiline/>
    {kind === 'income' ? <ThemedText theme={theme} role="caption" secondary>
      Don’t re-record a Modula payout here — creator earnings are already counted when the server confirms them.</ThemedText> : null}
    {error ? <InlineNotice theme={theme} message={error}/> : null}
    <ModuleButton theme={theme} title={busy ? 'Saving…' : 'Save'} disabled={!valid || busy} onPress={() => void save()}/>
  </Page>;
}

function InvoicesTab({theme, host, prefs, go}: Props) {
  const alive = useAlive();
  const [status, setStatus] = useState('all');
  const [page, setPage] = useState<CursorPage<Invoice> | null>(null);
  const [error, setError] = useState<string | null>(null);
  const [seed, setSeed] = useState(0);
  useEffect(() => {
    setPage(null); setError(null);
    host.request<CursorPage<Invoice>>('finance.invoices.list',
      {today: localToday(), limit: 50, ...(status !== 'all' ? {status} : {})})
      .then(value => { if (alive.current) setPage(value); })
      .catch(e => { if (alive.current) setError(financeError(e)); });
  }, [host, status, seed]); // eslint-disable-line react-hooks/exhaustive-deps
  return <>
    <SegmentedControl theme={theme} label="Invoice status" value={status} onChange={setStatus}
      options={[{value: 'all', label: 'All'}, {value: 'draft', label: 'Draft'}, {value: 'sent', label: 'Sent'},
        {value: 'partially_paid', label: 'Part-paid'}, {value: 'overdue', label: 'Overdue'},
        {value: 'paid', label: 'Paid'}, {value: 'void', label: 'Void'}]}/>
    <ModuleButton theme={theme} title="New invoice" onPress={() => go({name: 'invoiceEditor'})}/>
    {error ? <InlineNotice theme={theme} message={error} action={{title: 'Retry', onPress: () => setSeed(s => s + 1)}}/>
      : !page ? <LoadingRow theme={theme} label="Loading invoices"/>
      : page.items.length === 0 ? <Empty theme={theme} message="No invoices here yet."/>
      : page.items.map(invoice => <Pressable key={invoice.id} accessibilityRole="button"
          accessibilityLabel={`${invoice.clientName}, ${invoiceStatusLabel(invoice)}`}
          onPress={() => go({name: 'invoice', id: invoice.id})}
          style={({pressed}) => [styles.row, {backgroundColor: theme.colors.surface, borderRadius: theme.radius.card,
            borderWidth: StyleSheet.hairlineWidth, borderColor: theme.colors.border, padding: theme.spacing.md,
            gap: theme.spacing.sm, minHeight: 68, opacity: pressed && !theme.reduceMotion ? 0.85 : 1}]}>
          <View style={{flex: 1, gap: 2}}>
            <ThemedText theme={theme} role="headline" numberOfLines={1}>{invoice.clientName}</ThemedText>
            <ThemedText theme={theme} role="caption" secondary>
              {invoice.number ?? 'Not numbered yet'}{invoice.dueDate ? ` · due ${invoice.dueDate}` : ''}</ThemedText>
            <Badge theme={theme} label={invoiceStatusLabel(invoice)}
              tone={invoice.status === 'overdue' ? 'danger' : invoice.status === 'paid' ? 'success' : 'neutral'}/>
          </View>
          <ThemedText theme={theme} role="headline">
            {displayMoney(invoice.status === 'draft' ? invoice.totalMinor : invoice.remainingMinor,
              invoice.currency, prefs.hideAmounts)}</ThemedText>
        </Pressable>)}
  </>;
}

type PendingDestructive = {action: FinanceDestructiveAction; subject: string;
  run: () => Promise<unknown>; after?: (value: Invoice) => void};

/**
 * The deliberate step in front of a destructive Finance mutation. A slide
 * pill for the hand, a standard confirm button that is always visible for
 * everyone else — VoiceOver, Switch Control, anyone who would rather tap —
 * and a plain Cancel. The slide track is hidden from accessibility because
 * it decides nothing the button does not. Confirmation fires once, then the
 * sheet closes and the page runs the same server mutation as before, so a
 * failure is the page's error, never a sheet pretending it worked. The only
 * haptic is a selection tick at the threshold: no confirmation haptic, and
 * no figure animates, before the server has answered.
 */
function DestructiveConfirmSheet({theme, host, pending, onCancel, onConfirm}: {theme: ModuleTheme;
  host: Host; pending: PendingDestructive; onCancel: () => void; onConfirm: () => void}) {
  const copy = destructiveConfirmation(pending.action, pending.subject);
  const thumb = 56;
  const [trackWidth, setTrackWidth] = useState(0);
  const [progress, setProgress] = useState(0);
  const fired = useRef(false);
  const ticked = useRef(false);
  const confirm = useCallback(() => {
    if (fired.current) return;
    fired.current = true;
    onConfirm();
  }, [onConfirm]);
  // PanResponder is created once, so it reads the live width and callbacks
  // through refs rather than closing over the first render's.
  const live = useRef({trackWidth, confirm, host});
  live.current = {trackWidth, confirm, host};
  const pan = useRef(PanResponder.create({
    onStartShouldSetPanResponder: () => true,
    onMoveShouldSetPanResponder: () => true,
    onPanResponderTerminationRequest: () => false,
    onPanResponderMove: (_event, gesture) => {
      const next = slideConfirmProgress(gesture.dx, live.current.trackWidth - 8, thumb);
      if (slideConfirmRelease(next) === 'confirm' && !ticked.current) {
        ticked.current = true;
        void live.current.host.request('haptics.selection').catch(() => {});
      } else if (slideConfirmRelease(next) === 'reset') ticked.current = false;
      setProgress(next);
    },
    onPanResponderRelease: (_event, gesture) => {
      const next = slideConfirmProgress(gesture.dx, live.current.trackWidth - 8, thumb);
      ticked.current = false;
      if (slideConfirmRelease(next) === 'confirm') live.current.confirm();
      else setProgress(0);
    },
    onPanResponderTerminate: () => { ticked.current = false; setProgress(0); },
  })).current;
  return <Modal visible transparent animationType={theme.reduceMotion ? 'none' : 'slide'}
    onRequestClose={onCancel}>
    <View style={{flex: 1, justifyContent: 'flex-end'}}>
      <Pressable accessible={false} importantForAccessibility="no" onPress={onCancel}
        style={[StyleSheet.absoluteFill, {backgroundColor: 'rgba(0,0,0,0.45)'}]}/>
      <View accessibilityViewIsModal style={{backgroundColor: theme.colors.canvas,
          borderTopLeftRadius: theme.radius.card, borderTopRightRadius: theme.radius.card,
          padding: theme.spacing.md, paddingBottom: theme.spacing.xl, gap: theme.spacing.md}}>
        <ThemedText theme={theme} role="title" accessibilityRole="header">{copy.title}</ThemedText>
        <ThemedText theme={theme} secondary>{copy.body}</ThemedText>
        <View accessible={false} accessibilityElementsHidden importantForAccessibility="no-hide-descendants"
          onLayout={event => setTrackWidth(event.nativeEvent.layout.width)}
          style={{height: thumb + 8, borderRadius: (thumb + 8) / 2, justifyContent: 'center',
            backgroundColor: theme.colors.surfaceRaised, borderWidth: StyleSheet.hairlineWidth,
            borderColor: theme.colors.border}}>
          <Text allowFontScaling maxFontSizeMultiplier={theme.maxFontSizeMultiplier}
            style={{color: theme.colors.textSecondary, fontSize: theme.type.body, fontWeight: '600',
              textAlign: 'center', paddingLeft: thumb / 2}}>{copy.slideLabel}</Text>
          <View {...pan.panHandlers}
            style={{position: 'absolute', left: 4 + progress * Math.max(0, trackWidth - thumb - 8),
              width: thumb, height: thumb, borderRadius: thumb / 2, alignItems: 'center',
              justifyContent: 'center', backgroundColor: theme.colors.danger}}>
            <Text style={{color: theme.dark ? '#172426' : '#FFFFFF', fontSize: 24, fontWeight: '700'}}>›</Text>
          </View>
        </View>
        <ModuleButton theme={theme} title={copy.confirmLabel} variant="destructive" onPress={confirm}/>
        <ModuleButton theme={theme} title="Cancel" variant="secondary" onPress={onCancel}/>
      </View>
    </View>
  </Modal>;
}

function InvoiceDetail({theme, host, prefs, go, id}: Props & {id: string}) {
  const alive = useAlive();
  const [invoice, setInvoice] = useState<Invoice | null>(null);
  const [error, setError] = useState<string | null>(null);
  const [busy, setBusy] = useState(false);
  const [shareNotice, setShareNotice] = useState<string | null>(null);
  const [pending, setPending] = useState<PendingDestructive | null>(null);
  const [seed, setSeed] = useState(0);
  useEffect(() => {
    setError(null);
    host.request<Invoice>('finance.invoices.get', {invoiceId: id, today: localToday()})
      .then(value => { if (alive.current) setInvoice(value); })
      .catch(e => { if (alive.current) setError(financeError(e)); });
  }, [host, id, seed]); // eslint-disable-line react-hooks/exhaustive-deps
  if (!invoice) return <Page theme={theme} title="Invoice" onBack={() => go({name: 'home'})}>
    {error ? <InlineNotice theme={theme} message={error} action={{title: 'Retry', onPress: () => setSeed(s => s + 1)}}/>
      : <LoadingRow theme={theme} label="Loading invoice"/>}</Page>;
  const act = async (run: () => Promise<unknown>, after?: (value: Invoice) => void) => {
    setBusy(true); setError(null);
    try {
      const value = await run() as Invoice;
      if (after) after(value); else setSeed(s => s + 1);
    } catch (e) { setError(financeError(e)); }
    setBusy(false);
  };
  // Presentation is not sharing, and the server rotates the link before the
  // host presents it: say exactly which of those happened, and reload so
  // the active-link state below is the server's, even on error.
  const share = async () => {
    setBusy(true); setError(null); setShareNotice(null);
    try {
      const result = await host.request<ShareSheetResult>('finance.invoices.share', {invoiceId: invoice.id});
      setShareNotice(shareSheetNotice(result));
      if (result.linkUpdated) setSeed(s => s + 1);
    } catch {
      setShareNotice('Couldn’t open the share sheet. Check the link state below before trying again — sharing again replaces the link.');
      setSeed(s => s + 1);
    }
    setBusy(false);
  };
  const open = ['sent', 'partially_paid', 'overdue'].includes(invoice.status);
  return <><Page theme={theme} title={invoice.number ?? 'Draft invoice'} onBack={() => go({name: 'home'})}>
    <ModuleCard theme={theme}>
      <ThemedText theme={theme} role="title">{invoice.clientName}</ThemedText>
      <Badge theme={theme} label={invoiceStatusLabel(invoice)}
        tone={invoice.status === 'overdue' ? 'danger' : invoice.status === 'paid' ? 'success' : 'neutral'}/>
      <Text allowFontScaling maxFontSizeMultiplier={theme.maxFontSizeMultiplier}
        style={{color: theme.colors.text, fontSize: 32, fontWeight: '700'}}>{formatMoney(invoice.totalMinor, invoice.currency)}</Text>
      {invoice.paidMinor > 0 ? <ThemedText theme={theme} secondary>
        Paid {formatMoney(invoice.paidMinor, invoice.currency)} · remaining {formatMoney(invoice.remainingMinor, invoice.currency)}</ThemedText> : null}
    </ModuleCard>
    <KeyValueList theme={theme} items={[
      ...(invoice.lines ?? []).map(line => ({label: `${line.description} × ${line.quantityThousandths / 1000}`,
        value: formatMoney(line.lineTotalMinor, invoice.currency)})),
      {label: 'Subtotal', value: formatMoney(invoice.subtotalMinor, invoice.currency)},
      ...(invoice.discountMinor ? [{label: 'Discount', value: formatMoney(-invoice.discountMinor, invoice.currency)}] : []),
      ...(invoice.taxMinor ? [{label: `Tax (${invoice.taxRateBps / 100}%)`, value: formatMoney(invoice.taxMinor, invoice.currency)}] : []),
      {label: 'Total (server)', value: formatMoney(invoice.totalMinor, invoice.currency)},
      ...(invoice.issueDate ? [{label: 'Issued', value: invoice.issueDate}] : []),
      ...(invoice.dueDate ? [{label: 'Due', value: invoice.dueDate}] : []),
      ...(invoice.notes ? [{label: 'Notes', value: invoice.notes}] : []),
    ]}/>
    {(invoice.payments ?? []).length > 0 ? <Section theme={theme} title="Payments recorded by you">
      {invoice.payments!.map(payment => <ModuleCard key={payment.id} theme={theme}>
        <ThemedText theme={theme} role="headline">{formatMoney(payment.amountMinor, invoice.currency)}
          {payment.voidedAt ? ' · voided' : ''}</ThemedText>
        <ThemedText theme={theme} role="caption" secondary>
          {payment.paidOn} · {payment.method.replace(/_/g, ' ')}{payment.reference ? ` · ${payment.reference}` : ''}</ThemedText>
        {!payment.voidedAt ? <ModuleButton theme={theme} title="Void this payment" variant="destructive" disabled={busy}
          onPress={() => setPending({action: 'voidPayment',
            subject: `${displayMoney(payment.amountMinor, invoice.currency, prefs.hideAmounts)} paid ${payment.paidOn}`,
            run: () => host.request('finance.invoices.voidPayment',
              {invoiceId: invoice.id, paymentId: payment.id})})}/> : null}
      </ModuleCard>)}
    </Section> : null}
    {error ? <InlineNotice theme={theme} message={error}/> : null}
    {invoice.status === 'draft' ? <>
      <ModuleButton theme={theme} title="Edit draft" variant="secondary" onPress={() => go({name: 'invoiceEditor', invoice})}/>
      <ModuleButton theme={theme} title="Mark as sent" disabled={busy}
        onPress={() => void act(() => host.request('finance.invoices.markSent',
          {invoiceId: invoice.id, expectedVersion: invoice.version}))}/>
      <ThemedText theme={theme} role="caption" secondary>
        Marking as sent numbers and freezes the invoice. Modula sends no email — share it yourself.</ThemedText>
      <ModuleButton theme={theme} title="Delete draft" variant="destructive" disabled={busy}
        onPress={() => setPending({action: 'deleteDraft',
          subject: `${invoice.clientName} · ${displayMoney(invoice.totalMinor, invoice.currency, prefs.hideAmounts)}`,
          run: () => host.request('finance.invoices.delete',
            {invoiceId: invoice.id, expectedVersion: invoice.version}),
          after: () => go({name: 'home'})})}/>
    </> : null}
    {open ? <ModuleButton theme={theme} title="Record payment" onPress={() => go({name: 'payment', invoice})}/> : null}
    {invoice.status !== 'draft' && invoice.status !== 'void' ? <>
      <ModuleButton theme={theme} title="Share invoice" variant="secondary" disabled={busy}
        onPress={() => void share()}/>
      {shareNotice ? <InlineNotice theme={theme} message={shareNotice}/> : null}
      {invoice.share.active ? <>
        <ThemedText theme={theme} role="caption" secondary>
          A share link is active{invoice.share.expiresAt ? ` until ${invoice.share.expiresAt.slice(0, 10)}` : ''}. Sharing again replaces it.</ThemedText>
        <ModuleButton theme={theme} title="Revoke share link" variant="secondary" disabled={busy}
          onPress={() => void act(() => host.request('finance.invoices.shareRevoke', {invoiceId: invoice.id}))}/>
      </> : null}
    </> : null}
    {open ? <ModuleButton theme={theme} title="Void invoice" variant="destructive" disabled={busy}
      onPress={() => setPending({action: 'voidInvoice',
        subject: `${invoice.number ?? invoice.clientName} · ${displayMoney(invoice.totalMinor, invoice.currency, prefs.hideAmounts)}`,
        run: () => host.request('finance.invoices.void',
          {invoiceId: invoice.id, expectedVersion: invoice.version})})}/> : null}
  </Page>
  {pending ? <DestructiveConfirmSheet theme={theme} host={host} pending={pending}
    onCancel={() => setPending(null)}
    onConfirm={() => { const chosen = pending; setPending(null); void act(chosen.run, chosen.after); }}/> : null}
  </>;
}

/**
 * Find 385: the invoice editor in three presentations over one draft.
 * Fields, Both and Preview all read the same typed draft state held here;
 * switching changes only the presentation field (see
 * switchEditorPresentation), so no field is re-seeded or lost, and the
 * save below is the same versioned server write whichever presentation
 * it is tapped from. The preview is the unsaved draft as the client
 * would read it — not a PDF (Finance has none), not sent, not numbered.
 */
function InvoicePreview({theme, draft}: {theme: ModuleTheme; draft: InvoiceDraft}) {
  const preview = invoiceDraftPreview(draft);
  return <ModuleCard theme={theme}>
    <View style={{gap: theme.spacing.sm}}>
      <View style={[styles.row, {gap: theme.spacing.sm}]}>
        <ThemedText theme={theme} role="title" style={{flex: 1}}>{preview.title}</ThemedText>
        <Badge theme={theme} label="Unsaved draft" tone="neutral"/>
      </View>
      {preview.detailRows.length ? <KeyValueList theme={theme} items={preview.detailRows}/> : null}
      <KeyValueList theme={theme} items={preview.lineRows}/>
      {preview.totalRows.length
        ? <KeyValueList theme={theme} items={preview.totalRows}/>
        : <ThemedText theme={theme} secondary>
            No total yet — a line, the tax, the discount or the currency is not complete.</ThemedText>}
      {preview.notes ? <ThemedText theme={theme} secondary>{preview.notes}</ThemedText> : null}
      <ThemedText theme={theme} role="caption" secondary>
        Preview of the unsaved draft only. The server computes the real total on save;
        nothing here has been sent or numbered.</ThemedText>
    </View>
  </ModuleCard>;
}

function InvoiceEditor({theme, host, go, currency: initial, invoice}: Props & {invoice?: Invoice}) {
  const intent = useRef(new Intent()).current;
  const {width} = useWindowDimensions();
  const [editor, setEditor] = useState(() => ({
    draft: invoiceDraftFrom(invoice, initial, localToday()),
    presentation: 'fields' as EditorPresentation,
  }));
  const {draft, presentation} = editor;
  const {clientName, clientEmail, currency, issueDate, dueDate, tax, discount, notes, lines} = draft;
  const set = (patch: Partial<InvoiceDraft>) =>
    setEditor(old => ({...old, draft: {...old.draft, ...patch}}));
  const layout = editorLayout(presentation, width);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const parsed = lines.map(line => ({description: line.description.trim(),
    quantityThousandths: parseQuantity(line.quantity), unitPriceMinor: parseAmount(line.price, currency)}));
  const taxBps = parseTaxBps(tax);
  const discountMinor = parseAmount(discount, currency);
  const valid = clientName.trim().length > 0 && /^[A-Z]{3}$/.test(currency)
    && DATE_ONLY.test(issueDate) && DATE_ONLY.test(dueDate) && dueDate >= issueDate
    && taxBps !== null && discountMinor !== null && parsed.length > 0
    && parsed.every(l => l.description && l.quantityThousandths !== null && l.unitPriceMinor !== null);
  const save = async () => {
    if (!valid) return;
    setBusy(true); setError(null);
    const fields = {currency, clientName: clientName.trim(), clientEmail: clientEmail.trim() || null,
      clientAddress: invoice?.clientAddress ?? null, issueDate, dueDate, taxRateBps: taxBps!,
      discountMinor: discountMinor!, notes: notes.trim() || null, internalNote: invoice?.internalNote ?? null,
      lines: parsed.map(l => ({description: l.description, quantityThousandths: l.quantityThousandths!,
        unitPriceMinor: l.unitPriceMinor!}))};
    try {
      const saved = invoice
        ? await host.request<Invoice>('finance.invoices.update',
            {invoiceId: invoice.id, expectedVersion: invoice.version, ...fields})
        : await host.request<Invoice>('finance.invoices.create', {idempotencyKey: intent.key, ...fields});
      intent.finish();
      go({name: 'invoice', id: saved.id});
    } catch (e) { setError(financeError(e)); setBusy(false); }
  };
  const fields = <View style={{flex: layout.beside ? 1 : undefined, gap: theme.spacing.md}}>
    <FormField theme={theme} label="Client" value={clientName} onChangeText={v => set({clientName: v})}/>
    <FormField theme={theme} label="Client email (optional)" value={clientEmail} onChangeText={v => set({clientEmail: v})} keyboardType="email-address"/>
    <FormField theme={theme} label="Currency (ISO code)" value={currency} onChangeText={v => set({currency: v.toUpperCase().slice(0, 3)})}/>
    <FormField theme={theme} label="Issue date (YYYY-MM-DD)" value={issueDate} onChangeText={v => set({issueDate: v})}/>
    <FormField theme={theme} label="Due date (YYYY-MM-DD)" value={dueDate} onChangeText={v => set({dueDate: v})}
      error={dueDate >= issueDate ? undefined : 'Due date is before the issue date'}/>
    <Section theme={theme} title="Lines">
      {lines.map((line, index) => <ModuleCard key={index} theme={theme}>
        <FormField theme={theme} label={`Line ${index + 1}`} value={line.description}
          onChangeText={v => set({lines: lines.map((l, i) => i === index ? {...l, description: v} : l)})}/>
        <FormField theme={theme} label="Quantity" value={line.quantity} keyboardType="numeric"
          onChangeText={v => set({lines: lines.map((l, i) => i === index ? {...l, quantity: v} : l)})}/>
        <FormField theme={theme} label={`Unit price (${currency})`} value={line.price} keyboardType="numeric"
          onChangeText={v => set({lines: lines.map((l, i) => i === index ? {...l, price: v} : l)})}/>
        {lines.length > 1 ? <ModuleButton theme={theme} title="Remove line" variant="destructive"
          onPress={() => set({lines: lines.filter((_, i) => i !== index)})}/> : null}
      </ModuleCard>)}
      {lines.length < 50 ? <ModuleButton theme={theme} title="Add line" variant="secondary"
        onPress={() => set({lines: [...lines, {description: '', quantity: '1', price: ''}]})}/> : null}
    </Section>
    <FormField theme={theme} label="Tax rate (%)" value={tax} onChangeText={v => set({tax: v})} keyboardType="numeric"/>
    <FormField theme={theme} label={`Discount (${currency})`} value={discount} onChangeText={v => set({discount: v})} keyboardType="numeric"/>
    <FormField theme={theme} label="Notes on the invoice (optional)" value={notes} onChangeText={v => set({notes: v})} multiline/>
  </View>;
  return <Page theme={theme} title={invoice ? 'Edit draft' : 'New invoice'}
    onBack={() => go(invoice ? {name: 'invoice', id: invoice.id} : {name: 'home'})}>
    <SegmentedControl theme={theme} label="Editor presentation" value={presentation}
      onChange={next => setEditor(old => switchEditorPresentation(old, next))}
      options={[{value: 'fields', label: 'Fields'}, {value: 'both', label: 'Both'},
        {value: 'preview', label: 'Preview'}]}/>
    <View style={{flexDirection: layout.beside ? 'row' : 'column',
        alignItems: layout.beside ? 'flex-start' : 'stretch', gap: theme.spacing.md}}>
      {layout.showFields ? fields : null}
      {layout.showPreview
        ? <View style={{flex: layout.beside ? 1 : undefined}}>
            <InvoicePreview theme={theme} draft={draft}/></View>
        : null}
    </View>
    {error ? <InlineNotice theme={theme} message={error}/> : null}
    <ModuleButton theme={theme} title={busy ? 'Saving…' : 'Save draft'} disabled={!valid || busy} onPress={() => void save()}/>
  </Page>;
}

function RecordPayment({theme, host, prefs, go, invoice}: Props & {invoice: Invoice}) {
  const intent = useRef(new Intent()).current;
  const [minor, setMinor] = useState(Math.min(invoice.remainingMinor, 100_000_000));
  const [method, setMethod] = useState<PaymentMethod>('bank_transfer');
  const [paidOn, setPaidOn] = useState(localToday());
  const [reference, setReference] = useState('');
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const valid = minor > 0 && minor <= invoice.remainingMinor && DATE_ONLY.test(paidOn);
  const save = async () => {
    setBusy(true); setError(null);
    try {
      if (prefs.requireBiometrics) {
        const check = await host.request<{confirmed: boolean; state: string}>(
          'finance.biometric.confirm', {purpose: 'recordPayment'});
        if (!check.confirmed) { setError('Face ID didn’t confirm, so nothing was recorded.'); setBusy(false); return; }
      }
      const result = await host.request<{invoice: Invoice}>('finance.invoices.recordPayment',
        {invoiceId: invoice.id, idempotencyKey: intent.key, amountMinor: minor, paidOn, method,
         reference: reference.trim() || null});
      intent.finish();
      const moment = confirmedMoment('Payment recorded', minor, invoice.currency,
        `${result.invoice.number ?? invoice.clientName} · recorded by you, remaining ${formatMoney(result.invoice.remainingMinor, invoice.currency)}`, true);
      go(moment ? {name: 'confirmed', moment, next: {name: 'invoice', id: invoice.id}}
        : {name: 'invoice', id: invoice.id});
    } catch (e) { setError(financeError(e)); setBusy(false); }
  };
  return <Page theme={theme} title="Record payment" onBack={() => go({name: 'invoice', id: invoice.id})}>
    <ThemedText theme={theme} secondary>
      Remaining {formatMoney(invoice.remainingMinor, invoice.currency)}. This records what you say happened — Modula collects nothing.</ThemedText>
    <AmountKeypad theme={theme} host={host} minor={minor} currency={invoice.currency} onChange={setMinor}/>
    {minor > invoice.remainingMinor ? <InlineNotice theme={theme} message="That is more than the remaining amount."/> : null}
    <SegmentedControl theme={theme} label="Method" value={method} onChange={setMethod}
      options={[{value: 'bank_transfer', label: 'Bank transfer'}, {value: 'cash', label: 'Cash'},
        {value: 'card', label: 'Card'}, {value: 'other', label: 'Other'}]}/>
    <FormField theme={theme} label="Paid on (YYYY-MM-DD)" value={paidOn} onChangeText={setPaidOn}/>
    <FormField theme={theme} label="Reference (optional)" value={reference} onChangeText={setReference}/>
    {error ? <InlineNotice theme={theme} message={error}/> : null}
    <ModuleButton theme={theme} title={busy ? 'Saving…' : 'Record payment'} disabled={!valid || busy} onPress={() => void save()}/>
  </Page>;
}

function SettingsTab({theme, host, prefs, setPrefs}: Props) {
  const alive = useAlive();
  const [settings, setSettings] = useState<FinanceSettings | null>(null);
  const [error, setError] = useState<string | null>(null);
  const [notice, setNotice] = useState<string | null>(null);
  const [busy, setBusy] = useState(false);
  const [seed, setSeed] = useState(0);
  useEffect(() => {
    setError(null);
    host.request<FinanceSettings>('finance.settings.get')
      .then(value => { if (alive.current) setSettings(value); })
      .catch(e => { if (alive.current) setError(financeError(e)); });
  }, [host, seed]); // eslint-disable-line react-hooks/exhaustive-deps
  const updatePrefs = async (next: DevicePreferences) => {
    setPrefs(next);
    try { await host.request('finance.preferences.update', {...next}); }
    catch (e) { setPrefs(prefs); setError(financeError(e)); }
  };
  const toggleBiometrics = async (on: boolean) => {
    if (!on) { void updatePrefs({...prefs, requireBiometrics: false}); return; }
    const check = await host.request<{confirmed: boolean; state: string}>(
      'finance.biometric.confirm', {purpose: 'enable'}).catch(() => null);
    if (check?.confirmed) void updatePrefs({...prefs, requireBiometrics: true});
    else setNotice(check?.state === 'notEnrolled' ? 'Face ID isn’t set up on this iPhone, so this stays off.'
      : check?.state === 'lockedOut' ? 'Face ID is locked out right now, so this stays off.'
      : 'Face ID didn’t confirm, so this stays off.');
  };
  if (!settings) return error ? <InlineNotice theme={theme} message={error}
      action={{title: 'Retry', onPress: () => setSeed(s => s + 1)}}/>
    : <LoadingRow theme={theme} label="Loading Finance settings"/>;
  const field = (label: string, key: 'businessName' | 'businessEmail' | 'businessAddress' | 'taxId') =>
    <FormField theme={theme} label={label} value={settings[key] ?? ''}
      onChangeText={v => setSettings({...settings, [key]: v || null})}/>;
  const save = async () => {
    setBusy(true); setError(null); setNotice(null);
    try {
      const saved = await host.request<FinanceSettings>('finance.settings.update', {
        defaultCurrency: settings.defaultCurrency, businessName: settings.businessName,
        businessEmail: settings.businessEmail, businessAddress: settings.businessAddress,
        taxId: settings.taxId, invoicePrefix: settings.invoicePrefix});
      setSettings(saved); setNotice('Saved.');
    } catch (e) { setError(financeError(e)); }
    setBusy(false);
  };
  return <>
    <Section theme={theme} title="On this iPhone"
      footer="Face ID for Finance is a device lock, not server authorisation.">
      <ModuleCard theme={theme}>
        <ToggleRow theme={theme} label="Hide amounts" value={prefs.hideAmounts}
          onChange={v => void updatePrefs({...prefs, hideAmounts: v})}/>
        <ToggleRow theme={theme} label="Face ID for Finance" value={prefs.requireBiometrics}
          onChange={v => void toggleBiometrics(v)}/>
      </ModuleCard>
    </Section>
    <Section theme={theme} title="Invoices">
      <FormField theme={theme} label="Default currency (ISO code)" value={settings.defaultCurrency ?? ''}
        onChangeText={v => setSettings({...settings, defaultCurrency: v.toUpperCase().slice(0, 3) || null})}/>
      <FormField theme={theme} label="Invoice number prefix" value={settings.invoicePrefix}
        onChangeText={v => setSettings({...settings, invoicePrefix: v.slice(0, 12)})}/>
      {field('Business name (optional)', 'businessName')}
      {field('Business email (optional)', 'businessEmail')}
      {field('Business address (optional)', 'businessAddress')}
      {field('Tax ID (optional)', 'taxId')}
      <ThemedText theme={theme} role="caption" secondary>
        Your business details are snapshotted onto an invoice when you mark it as sent. UK sole traders may need a name and address on invoices — check what applies to you.</ThemedText>
    </Section>
    {notice ? <InlineNotice theme={theme} message={notice} tone="neutral"/> : null}
    {error ? <InlineNotice theme={theme} message={error}/> : null}
    <ModuleButton theme={theme} title={busy ? 'Saving…' : 'Save settings'} disabled={busy
      || (settings.defaultCurrency !== null && !/^[A-Z]{3}$/.test(settings.defaultCurrency))
      || !settings.invoicePrefix} onPress={() => void save()}/>
  </>;
}

/**
 * Debug-only look at the screens, opened by the host with NO Finance
 * capability granted (ModulePolicy strips every scoped action for
 * /preview, so the bridge would deny them anyway). This component makes
 * no finance.* call at all, shows no figure that could be mistaken for
 * data — dashes, never a zero — and saves nothing: the keypad and fields
 * are local state, discarded on close. Not an installation.
 */
function FinancePreview({theme, host}: {theme: ModuleTheme; host: Host}) {
  const [tab, setTab] = useState<Tab>('overview');
  const [look, setLook] = useState<'home' | 'expense' | 'invoice'>('home');
  const [minor, setMinor] = useState(0);
  const [text, setText] = useState('');
  const [client, setClient] = useState('');
  const [status, setStatus] = useState('all');
  const [invoiceStatus, setInvoiceStatus] = useState('all');
  const banner = <InlineNotice theme={theme} tone="neutral"
    message="Preview — Finance isn’t installed and the server isn’t connected, so there is no data here. Nothing you type is saved."/>;
  if (look === 'expense') return <Page theme={theme} title="Add expense" onBack={() => setLook('home')}>
    {banner}
    <AmountKeypad theme={theme} host={host} minor={minor} currency="GBP" onChange={setMinor}/>
    <FormField theme={theme} label="What was it?" value={text} onChangeText={setText}/>
    <ThemedText theme={theme} role="caption" secondary>
      In the real module this saves through the server and only counts up once the server confirms it. Here there is no Save, because there is nowhere honest to save to.</ThemedText>
  </Page>;
  if (look === 'invoice') return <Page theme={theme} title="New invoice" onBack={() => setLook('home')}>
    {banner}
    <FormField theme={theme} label="Client" value={client} onChangeText={setClient}/>
    <Section theme={theme} title="Lines">
      <ModuleCard theme={theme}>
        <ThemedText theme={theme} secondary>Lines, tax and discount go here; the server computes the real total, numbers the invoice when you mark it as sent, and Modula sends no email — you share it yourself.</ThemedText>
      </ModuleCard>
    </Section>
  </Page>;
  return <Page theme={theme} title="Finance">
    {banner}
    <SegmentedControl theme={theme} label="Finance sections" value={tab} onChange={setTab}
      options={[{value: 'overview', label: 'Overview'}, {value: 'activity', label: 'Activity'},
        {value: 'invoices', label: 'Get Paid'}, {value: 'settings', label: 'Settings'}]}/>
    {tab === 'overview' ? <>
      <ModuleCard theme={theme}>
        <ThemedText theme={theme} role="caption" secondary>Creator earnings</ThemedText>
        <ThemedText theme={theme} role="title">—</ThemedText>
        <ThemedText theme={theme} role="caption" secondary>
          Confirmed by Modula, pending shown separately, tap the figure to hide amounts. No figure is shown in a preview.</ThemedText>
      </ModuleCard>
      <View style={[styles.row, {gap: theme.spacing.sm}]}>
        <View style={{flex: 1}}><ModuleButton theme={theme} title="Look at a new invoice" onPress={() => setLook('invoice')}/></View>
        <View style={{flex: 1}}><ModuleButton theme={theme} title="Look at the keypad" variant="secondary" onPress={() => setLook('expense')}/></View>
      </View>
      <ModuleCard theme={theme}>
        <ThemedText theme={theme} role="caption" secondary>This month</ThemedText>
        <View style={[styles.row, {gap: theme.spacing.lg}]}>
          <View style={{flex: 1}}>
            <ThemedText theme={theme} role="caption" secondary>In</ThemedText>
            <ThemedText theme={theme} role="title">—</ThemedText>
          </View>
          <View style={{flex: 1}}>
            <ThemedText theme={theme} role="caption" secondary>Out</ThemedText>
            <ThemedText theme={theme} role="title">—</ThemedText>
          </View>
        </View>
        <ThemedText theme={theme} role="caption" secondary>Invoices due and overdue, per currency, from the server.</ThemedText>
      </ModuleCard>
      <Empty theme={theme} message="Sprout is ready when Finance is real. No rows are invented to fill the space."/>
    </> : tab === 'activity' ? <>
      <SegmentedControl theme={theme} label="Activity filter" value={status} onChange={setStatus}
        options={[{value: 'all', label: 'All'}, {value: 'income', label: 'In'}, {value: 'expense', label: 'Out'},
          {value: 'invoices', label: 'Invoices'}, {value: 'creator', label: 'Earnings'}, {value: 'receipts', label: 'Receipts'}]}/>
      <Empty theme={theme} message="Activity and receipts, each row labelled Confirmed by Modula, Pending, or Recorded by you. Nothing to show until the server is connected."/>
    </> : tab === 'invoices' ? <>
      <SegmentedControl theme={theme} label="Invoice status" value={invoiceStatus} onChange={setInvoiceStatus}
        options={[{value: 'all', label: 'All'}, {value: 'draft', label: 'Draft'}, {value: 'sent', label: 'Sent'},
          {value: 'overdue', label: 'Overdue'}, {value: 'paid', label: 'Paid'}]}/>
      <ModuleButton theme={theme} title="Look at a new invoice" onPress={() => setLook('invoice')}/>
      <Empty theme={theme} message="No invoices — this is a preview, not your bookkeeping."/>
    </> : <Section theme={theme} title="Finance settings"
        footer="Face ID for Finance is a device lock, not server authorisation.">
      <KeyValueList theme={theme} items={[
        {label: 'Hide amounts', value: 'After install'},
        {label: 'Face ID for Finance', value: 'After install'},
        {label: 'Default currency', value: 'After install'},
        {label: 'Invoice number prefix', value: 'After install'},
        {label: 'Business details', value: 'After install'},
      ]}/>
    </Section>}
  </Page>;
}

export function FinanceModule({context, host, lifecycle}: {context: ModuleContext; host: Host; lifecycle: string}) {
  const theme = useMemo(() => moduleTheme(context.environment), [context.environment]);
  if (context.initialPath === '/preview') return <FinancePreview theme={theme} host={host}/>;
  return <InstalledFinanceModule context={context} host={host} lifecycle={lifecycle}/>;
}

function InstalledFinanceModule({context, host}: {context: ModuleContext; host: Host; lifecycle: string}) {
  const theme = useMemo(() => moduleTheme(context.environment), [context.environment]);
  const alive = useAlive();
  const [prefs, setPrefs] = useState<DevicePreferences | null>(null);
  const [prefsError, setPrefsError] = useState<string | null>(null);
  const [prefsSeed, setPrefsSeed] = useState(0);
  const [unlocked, setUnlocked] = useState(false);
  const [lockNotice, setLockNotice] = useState<string | null>(null);
  const [currency, setCurrency] = useState('GBP');
  const [tab, setTab] = useState<Tab>(
    context.initialPath === '/activity' ? 'activity'
    : context.initialPath === '/invoices' ? 'invoices'
    : context.initialPath === '/settings' ? 'settings' : 'overview');
  const [screen, setScreen] = useState<Screen>(() => {
    const invoice = context.initialPath?.match(/^\/invoices\/(inv_[A-Za-z0-9._:-]+)$/)?.[1];
    if (invoice) return {name: 'invoice', id: invoice};
    if (context.initialPath === '/new-invoice') return {name: 'invoiceEditor'};
    if (context.initialPath === '/add-expense') return {name: 'entry'};
    return {name: 'home'};
  });
  useEffect(() => {
    setPrefsError(null);
    // Fail closed: a read failure keeps Finance locked with no invented
    // preferences (see preferencesLoadFailed); only the host can unlock it.
    host.request<DevicePreferences>('finance.preferences.get')
      .then(value => preferencesLoaded(value), () => preferencesLoadFailed())
      .then(state => { if (alive.current) { setPrefs(state.prefs);
        setUnlocked(state.unlocked); setPrefsError(state.error); } });
  }, [host, prefsSeed]); // eslint-disable-line react-hooks/exhaustive-deps
  if (!prefs) return prefsError ? <Page theme={theme} title="Finance">
      <InlineNotice theme={theme} message={prefsError}
        action={{title: 'Retry', onPress: () => setPrefsSeed(s => s + 1)}}/>
    </Page>
    : <View style={{flex: 1, backgroundColor: theme.colors.canvas, padding: theme.spacing.md}}>
      <LoadingRow theme={theme} label="Loading Finance"/></View>;
  if (!unlocked) return <Page theme={theme} title="Finance">
    <Empty theme={theme} message="Finance is locked with Face ID on this iPhone."/>
    {lockNotice ? <InlineNotice theme={theme} message={lockNotice}/> : null}
    <ModuleButton theme={theme} title="Unlock with Face ID" onPress={() => {
      host.request<{confirmed: boolean; state: string}>('finance.biometric.confirm', {purpose: 'open'})
        .then(check => check.confirmed ? setUnlocked(true)
          : setLockNotice('Face ID didn’t confirm. Your bookkeeping is untouched on the server.'))
        .catch(e => setLockNotice(financeError(e)));
    }}/>
  </Page>;
  const props: Props = {theme, host, prefs, setPrefs, go: setScreen, currency};
  switch (screen.name) {
    case 'entry': return <EntryEditor {...props}/>;
    case 'invoiceEditor': return <InvoiceEditor {...props} invoice={screen.invoice}/>;
    case 'invoice': return <InvoiceDetail {...props} id={screen.id}/>;
    case 'payment': return <RecordPayment {...props} invoice={screen.invoice}/>;
    case 'receipt': return <Receipt theme={theme} item={screen.item} go={setScreen}/>;
    case 'confirmed': return <Confirmed theme={theme} host={host} moment={screen.moment}
      onDone={() => setScreen(screen.next)}/>;
    case 'home': break;
  }
  return <Page theme={theme} title="Finance">
    <SegmentedControl theme={theme} label="Finance sections" value={tab} onChange={setTab}
      options={[{value: 'overview', label: 'Overview'}, {value: 'activity', label: 'Activity'},
        {value: 'invoices', label: 'Get Paid'}, {value: 'settings', label: 'Settings'}]}/>
    {tab === 'overview' ? <OverviewTab {...props} onCurrency={setCurrency}/>
      : tab === 'activity' ? <ActivityTab {...props}/>
      : tab === 'invoices' ? <InvoicesTab {...props}/>
      : <SettingsTab {...props}/>}
  </Page>;
}

const styles = StyleSheet.create({
  row: {flexDirection: 'row', alignItems: 'center'},
});
