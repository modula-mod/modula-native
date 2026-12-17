import test from 'node:test';
import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';

/**
 * The Debug local-import proof builder's shape rules and descriptor. The real
 * Metro bundle is built by scripts/build-rn-host-proof.mjs (Node 22, repo
 * node_modules); these tests keep its refusals and exact descriptor honest
 * without bundling React Native in the unit suite. Nothing here mounts JS.
 */
function builder() {
  return import(new URL('../../scripts/build-rn-host-proof.mjs', import.meta.url).href);
}

test('proof descriptor is the exact local-import contract, records-free', async () => {
  const {proofDescriptor} = await builder();
  const descriptor = proofDescriptor('a'.repeat(64));
  assert.deepEqual(Object.keys(descriptor).sort(), [
    'bridgeVersion', 'bundleSha256', 'collections', 'contract', 'contractVersion',
    'id', 'name', 'permissions', 'platform', 'version',
  ]);
  assert.equal(descriptor.contract, 'modula.rn-local-import');
  assert.equal(descriptor.platform, 'ios');
  assert.equal(descriptor.bridgeVersion, '0.1.0');
  assert.deepEqual(descriptor.collections, [], 'no server records, so no fake local database');
  assert.ok(descriptor.permissions.includes('diagnostics.ready'),
    'without ready the surface can only watchdog-fail');
  assert.ok(descriptor.permissions.includes('settings.own'));
  assert.ok(!descriptor.permissions.includes('diagnostics.log'),
    'the ungranted probe must stay ungranted');
});

test('proof bundle shape is refused by name, never repaired', async () => {
  const {PROOF, validateProofBundle} = await builder();
  const bundle = (body = "AppRegistry.registerComponent('ModulaContributionRoot', () => Root); NativeModulaHost;") =>
    Buffer.from(`${PROOF.productionPrelude}process=globalThis.process||{};${body}`, 'utf8');
  assert.equal(validateProofBundle(bundle()).sha256.length, 64);
  assert.throws(() => validateProofBundle(Buffer.alloc(0)), /empty/);
  assert.throws(() => validateProofBundle(Buffer.from('evil();')), /production Metro/);
  assert.throws(
    () => validateProofBundle(Buffer.from(bundle().toString().replace('__DEV__=false', '__DEV__=true'))),
    /production Metro/);
  assert.throws(() => validateProofBundle(bundle('NativeModulaHost;')), /ModulaContributionRoot/);
  assert.throws(() => validateProofBundle(bundle('ModulaContributionRoot;')), /NativeModulaHost/);
  assert.throws(
    () => validateProofBundle(bundle('ModulaContributionRoot; NativeModulaHost; ModulaModuleRoot;')),
    /first-party root leaked/);
  assert.throws(
    () => validateProofBundle(Buffer.concat([bundle(), Buffer.from([0])])), /plain JavaScript/);
});

test('the proof entry is separate from the app bundle', () => {
  const app = readFileSync(new URL('../index.js', import.meta.url), 'utf8');
  const entry = readFileSync(new URL('../rn-host-proof.index.js', import.meta.url), 'utf8');
  assert.ok(!app.includes('RNHostProof'), 'the proof must never be compiled into the app');
  assert.equal(entry.match(/registerComponent/g)?.length, 1, 'exactly one root');
  assert.ok(entry.includes("'ModulaContributionRoot'"));
});
