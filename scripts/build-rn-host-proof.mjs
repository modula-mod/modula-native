#!/usr/bin/env node
/**
 * Build the Debug local-import RN host proof: one full production Metro iOS
 * bundle (its own React / React Native JS runtime, no host JS externals)
 * plus the exact-key modula.rn-local-import descriptor the Debug harness
 * picks alongside it. See docs/architecture/rn-host-v1.md section 7.
 *
 * This is an instrument, not a product and not a proof of mounting. Nothing
 * is downloaded, signed, published or listed; the output directory is a
 * local build artifact (build/ is gitignored). Release builds contain no
 * import lane and RNContributionPolicy refuses local releases there.
 *
 * Usage: node scripts/build-rn-host-proof.mjs [output-directory]
 * Requires Node 22 and the repo node_modules, exactly like the app bundle.
 */
import {spawnSync} from 'node:child_process';
import {createHash} from 'node:crypto';
import {existsSync, mkdirSync, readFileSync, writeFileSync} from 'node:fs';
import path from 'node:path';
import {fileURLToPath} from 'node:url';

export const PROOF = {
  id: 'digital.modula.rn-host-proof',
  name: 'RN Host Proof',
  version: '0.1.0',
  rootComponent: 'ModulaContributionRoot',
  nativeModule: 'NativeModulaHost',
  maximumBundleBytes: 12_000_000,
  // diagnostics.log is deliberately absent: the proof asks for it so the
  // host refusal is visible on the phone.
  permissions: ['diagnostics.ready', 'diagnostics.fail', 'settings.own', 'surface.close'],
  productionPrelude:
    'var __BUNDLE_START_TIME__=globalThis.nativePerformanceNow?nativePerformanceNow():Date.now(),__DEV__=false,',
};

/**
 * The same shape rules the iOS host applies (RNContributionPreparer), checked
 * before a descriptor is written so a bad artifact fails here, by name,
 * instead of on the phone. The host re-checks every one of them; this is
 * never a substitute gate. Naming the root is necessary, not sufficient:
 * only mounting on a phone proves registration.
 */
export function validateProofBundle(bytes) {
  if (bytes.length === 0) throw new Error('the bundle is empty');
  if (bytes.length > PROOF.maximumBundleBytes) {
    throw new Error(`the bundle is ${bytes.length} bytes, over ${PROOF.maximumBundleBytes}`);
  }
  if (bytes.includes(0)) throw new Error('not plain JavaScript (NUL byte; Hermes bytecode is refused)');
  const text = new TextDecoder('utf-8', {fatal: true}).decode(bytes);
  if (!text.startsWith(PROOF.productionPrelude)) {
    throw new Error('not a production Metro bundle at byte zero; build with dev=false and no banner');
  }
  if (!text.includes(PROOF.rootComponent)) {
    throw new Error(`the bundle never names ${PROOF.rootComponent}`);
  }
  if (!text.includes(PROOF.nativeModule)) {
    throw new Error(`the bundle never names ${PROOF.nativeModule}, the only host surface`);
  }
  if (text.includes('ModulaModuleRoot')) {
    throw new Error('the bundled first-party root leaked into the contribution bundle');
  }
  return {
    bytes: bytes.length,
    sha256: createHash('sha256').update(bytes).digest('hex'),
  };
}

export function proofDescriptor(sha256) {
  return {
    contract: 'modula.rn-local-import',
    contractVersion: '1',
    id: PROOF.id,
    name: PROOF.name,
    version: PROOF.version,
    platform: 'ios',
    bundleSha256: sha256,
    bridgeVersion: '0.1.0',
    permissions: [...PROOF.permissions],
    collections: [],
  };
}

function main() {
  if (process.versions.node.split('.')[0] !== '22') {
    throw new Error(`Modula runtime requires Node 22, not ${process.versions.node}`);
  }
  const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
  const cli = path.join(root, 'node_modules/react-native/cli.js');
  if (!existsSync(cli)) throw new Error('node_modules is missing; install the repo dependencies first');
  const runtime = JSON.parse(readFileSync(path.join(root, 'runtime/package.json'), 'utf8'));
  if (runtime.dependencies.react !== '19.2.3' || runtime.dependencies['react-native'] !== '0.87.1') {
    throw new Error('React / React Native pins moved; update the RN contribution contract first');
  }
  const out = path.resolve(root, process.argv[2] ?? 'build/rn-host-proof');
  mkdirSync(out, {recursive: true});
  const bundle = path.join(out, 'rn-host-proof.jsbundle');
  const result = spawnSync(process.execPath, [
    cli, 'bundle',
    '--platform', 'ios',
    '--dev', 'false',
    '--minify', 'true',
    '--config', path.join(root, 'runtime/metro.config.js'),
    '--entry-file', path.join(root, 'runtime/rn-host-proof.index.js'),
    '--bundle-output', bundle,
    '--assets-dest', path.join(out, 'assets'),
  ], {cwd: path.join(root, 'runtime'), stdio: 'inherit'});
  if (result.status !== 0) throw new Error(`Metro bundle failed with status ${result.status}`);
  const checked = validateProofBundle(readFileSync(bundle));
  const descriptor = path.join(out, 'rn-host-proof.json');
  writeFileSync(descriptor, `${JSON.stringify(proofDescriptor(checked.sha256), null, 2)}\n`);
  console.log(JSON.stringify({
    bundle, descriptor, ...checked,
    id: PROOF.id, platform: 'ios', dev: false,
    claim: 'artifact shape only; mounting on a phone is still owed',
  }, null, 2));
}

if (process.argv[1] && path.resolve(process.argv[1]) === fileURLToPath(import.meta.url)) {
  try {
    main();
  } catch (error) {
    console.error(`error: ${error instanceof Error ? error.message : String(error)}`);
    process.exit(1);
  }
}
