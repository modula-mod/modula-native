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

test('network, file, link, share and dev native modules resolve to null', () => {
  const {context, reached} = runBundle(`
    const names = ['Networking','WebSocketModule','BlobModule','FileReaderModule','LinkingManager',
      'ShareModule','Clipboard','SourceCode','DevSettings','SegmentFetcher','SettingsManager'];
    globalThis.result = names.map(n => globalThis.__turboModuleProxy(n));
    globalThis.host = globalThis.__turboModuleProxy('NativeModulaHost').request();
  `);
  assert.deepEqual(Array.from(context.result as unknown[]), Array(11).fill(null));
  assert.deepEqual(reached, ['NativeModulaHost'], 'denied names never reach the native proxy');
  assert.equal(context.host, 'ok', 'the closed host bridge still works');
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
    globalThis.result = [globalThis.nativeModuleProxy.Networking, globalThis.nativeModuleProxy.NativeModulaHost];
  `, {nativeModuleProxy: {Networking: {native: true}, NativeModulaHost: {host: true}}});
  const guarded = context.result as unknown[];
  assert.equal(guarded[0], undefined);
  assert.deepEqual({...guarded[1] as object}, {host: true});
});
