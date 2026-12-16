import test from 'node:test';
import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import vm from 'node:vm';

/**
 * Hostile fixtures against the exact prelude bytes the iOS host prepends
 * to a downloaded RN contribution bundle. Each fixture is a bundle that
 * tries an escape after the prelude ran, including React Native 0.87's
 * own `polyfillGlobal` behaviour (a non-configurable existing property
 * is refused and left alone).
 *
 * This proves the prelude, not a sandbox: native Fabric image URIs,
 * CPU/memory and in-process native bugs are outside it, and
 * docs/architecture/rn-host-v1.md says so.
 */
const prelude = readFileSync(
  new URL('../../ios/Modula/ModuleRuntime/RNContributionPrelude.js', import.meta.url), 'utf8');

function runBundle(bundle: string, native: Record<string, unknown> = {}) {
  const reached: string[] = [];
  const context: Record<string, unknown> = {
    console,
    __turboModuleProxy: (name: string) => {
      reached.push(name);
      return name === 'NativeModulaHost' ? {request: () => 'ok'} : {native: name};
    },
    ...native,
  };
  vm.createContext(context);
  vm.runInContext(prelude + bundle, context);
  return {context, reached};
}

/** RN 0.87 PolyfillFunctions.polyfillGlobal, reduced to its decision. */
const rnSetUpXHR = `
  function polyfillGlobal(name, getValue) {
    const descriptor = Object.getOwnPropertyDescriptor(globalThis, name);
    const {configurable = false} = descriptor || {};
    if (descriptor && !configurable) return;
    Object.defineProperty(globalThis, name, {get: getValue, configurable: true});
  }
  polyfillGlobal('XMLHttpRequest', () => class { open() {} });
  polyfillGlobal('fetch', () => () => 'network');
  polyfillGlobal('WebSocket', () => class {});
`;

test('RN setup cannot install ambient network after the prelude', () => {
  const {context} = runBundle(rnSetUpXHR + `
    globalThis.result = [typeof fetch, typeof XMLHttpRequest, typeof WebSocket, typeof EventSource];
  `);
  assert.deepEqual(Array.from(context.result as unknown[]), ['undefined', 'undefined', 'undefined', 'undefined']);
});

test('a hostile bundle cannot redefine or delete the locked globals', () => {
  const {context} = runBundle(`
    const attempts = [];
    try { globalThis.fetch = () => 'x'; } catch (e) { attempts.push('assign'); }
    try { Object.defineProperty(globalThis, 'fetch', {value: () => 'x'}); } catch (e) { attempts.push('define'); }
    attempts.push(delete globalThis.fetch ? 'deleted' : 'kept');
    globalThis.result = {attempts, fetch: typeof globalThis.fetch};
  `);
  const result = context.result as {attempts: string[]; fetch: string};
  assert.equal(result.fetch, 'undefined');
  assert.ok(result.attempts.includes('define'));
  assert.ok(result.attempts.includes('kept'));
});

test('network, file, link, share, push and alert native modules resolve to null', () => {
  const {context, reached} = runBundle(`
    const names = ['Networking','WebSocketModule','BlobModule','FileReaderModule','LinkingManager',
      'ShareModule','Clipboard','SegmentFetcher','SettingsManager','PushNotificationManager',
      'AlertManager','ActionSheetManager','ImageEditingManager','ImageStoreManager','DevMenu'];
    globalThis.result = names.map(n => globalThis.__turboModuleProxy(n));
    globalThis.host = globalThis.__turboModuleProxy('NativeModulaHost').request();
  `);
  assert.deepEqual(Array.from(context.result as unknown[]), Array(15).fill(null));
  assert.deepEqual(reached, ['NativeModulaHost'], 'denied names never reach the native proxy');
  assert.equal(context.host, 'ok', 'the closed host bridge still works');
});

test('getEnforcing modules ordinary production code imports are inert stubs, never native', async () => {
  // RN 0.87.1: SourceCode is imported at top level by resolveAssetSource
  // (null would kill any bundle importing Image), ImageLoader by
  // Image.ios, DevSettings even in production, StatusBarManager and
  // Vibration on import, ExceptionsManager on the first exception.
  const {context, reached} = runBundle(`
    const p = n => globalThis.__turboModuleProxy(n);
    globalThis.result = {
      scriptURL: p('SourceCode').getConstants().scriptURL,
      devReload: typeof p('DevSettings').reload,
      statusHeight: p('StatusBarManager').getConstants().HEIGHT,
      vibrate: p('Vibration').vibrate(400),
      fatal: p('ExceptionsManager').reportException({message: 'x', isFatal: true}),
      prefetch: p('ImageLoader').prefetchImage('https://example.com/x.png'),
      cache: p('ImageLoader').queryCache(['https://example.com/x.png']),
      size: p('ImageLoader').getSize('https://example.com/x.png').then(() => 'loaded', () => 'refused'),
    };
    p('StatusBarManager').setHidden(true, 'fade');
  `);
  const r = context.result as Record<string, unknown>;
  assert.equal(r.scriptURL, '', 'no bundle path leaks');
  assert.equal(r.devReload, 'function');
  assert.equal(r.statusHeight, 0);
  assert.equal(r.vibrate, undefined);
  assert.equal(r.fatal, undefined, 'a contribution cannot redbox, reload or crash the app');
  assert.equal(await r.prefetch, false);
  assert.deepEqual({...await r.cache as object}, {});
  assert.equal(await r.size, 'refused');
  assert.deepEqual(reached, [], 'stubbed names never reach the native proxy');
});

test('UIManager is denied only on the bridgeless path that never uses it', () => {
  const bridgeless = runBundle(
    `globalThis.result = globalThis.__turboModuleProxy('UIManager');`,
    {RN$Bridgeless: true});
  assert.equal(bridgeless.context.result, null);
  assert.deepEqual(bridgeless.reached, []);
  // Paper: getEnforcing at UIManager.js load, so denying it blind would
  // break root rendering. Which path the app takes is device proof owed.
  const paper = runBundle(`globalThis.result = globalThis.__turboModuleProxy('UIManager');`);
  assert.deepEqual(paper.reached, ['UIManager']);
});

test('a network global that cannot be locked fails the realm closed', () => {
  const context: Record<string, unknown> = {console};
  vm.createContext(context);
  vm.runInContext(
    `Object.defineProperty(globalThis, 'fetch', {value: () => 'network', configurable: false, writable: false});`,
    context);
  assert.throws(() => vm.runInContext(prelude, context), /could not lock fetch/);
});

test('an unguardable legacy proxy fails closed instead of undoing the denylist', () => {
  const context: Record<string, unknown> = {console, __turboModuleProxy: () => null};
  vm.createContext(context);
  vm.runInContext(
    `Object.defineProperty(globalThis, 'nativeModuleProxy', {value: {Networking: {}}, configurable: false, writable: false});`,
    context);
  assert.throws(() => vm.runInContext(prelude, context), /could not guard the native module proxy/);
});

test('the turbo proxy wrapper itself cannot be swapped back', () => {
  const {context} = runBundle(`
    try { Object.defineProperty(globalThis, '__turboModuleProxy', {value: () => ({native: true})}); } catch (e) {}
    globalThis.result = globalThis.__turboModuleProxy('Networking');
  `);
  assert.equal(context.result, null);
});

test('a legacy nativeModuleProxy is guarded the same way', () => {
  const {context} = runBundle(`
    globalThis.result = [globalThis.nativeModuleProxy.Networking, globalThis.nativeModuleProxy.NativeModulaHost,
      globalThis.nativeModuleProxy.SourceCode.getConstants().scriptURL,
      globalThis.nativeModuleProxy.PushNotificationManager];
  `, {nativeModuleProxy: {Networking: {native: true}, NativeModulaHost: {host: true},
      SourceCode: {getConstants: () => ({scriptURL: 'file:///private/bundle.js'})},
      PushNotificationManager: {native: true}}});
  const guarded = context.result as unknown[];
  assert.equal(guarded[0], undefined, 'TurboModuleRegistry legacy fallback reaches nothing denied');
  assert.deepEqual({...guarded[1] as object}, {host: true});
  assert.equal(guarded[2], '');
  assert.equal(guarded[3], undefined);
});
