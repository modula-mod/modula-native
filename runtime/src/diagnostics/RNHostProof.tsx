import React, {Component, useEffect, useMemo, useRef, useState, type ReactNode} from 'react';
import {Button, ScrollView, Text, View} from 'react-native';
import {createHost, type Host, type ModuleContext} from '@modula/module-sdk';

/**
 * The Debug local-import proof contribution (docs/architecture/rn-host-v1.md
 * section 7). This is a diagnostic, not a module product: it is never
 * imported by the app bundle, never listed, never downloaded and carries no
 * server data. `scripts/build-rn-host-proof.mjs` builds it as one full
 * production Metro iOS bundle registering only ModulaContributionRoot, so a
 * developer can import the exact bytes through the Debug harness and see,
 * on a phone, whether the isolated realm mounts and the closed bridge
 * answers. Building it proves the artifact shape only; mounting is device
 * proof and is not claimed here.
 *
 * It uses only NativeModulaHost (through createHost) and asks for four
 * actions: diagnostics.ready, diagnostics.fail, settings.own and
 * surface.close. Records are deliberately absent -- the server has never
 * heard of this id, and a local fake database would prove nothing. One
 * button asks for diagnostics.log, which the descriptor does not grant, so
 * the host's refusal is visible rather than assumed.
 */
type Settings = Record<string, unknown>;

function errorCode(error: unknown): string {
  const code = (error as {code?: unknown} | null)?.code;
  return typeof code === 'string' ? code : 'UNKNOWN_ERROR';
}

class ProofBoundary extends Component<{host: Host; children: ReactNode}, {failed: boolean}> {
  state = {failed: false};
  static getDerivedStateFromError() { return {failed: true}; }
  componentDidCatch() { void this.props.host.request('diagnostics.fail').catch(() => {}); }
  render() {
    if (!this.state.failed) return this.props.children;
    return <View style={{flex: 1, padding: 24}}>
      <Text testID="rn-host-proof.failed">RN host proof stopped. Close it and check the host state.</Text>
    </View>;
  }
}

function Proof({context, host}: {context: ModuleContext; host: Host}) {
  const alive = useRef(true);
  const [ready, setReady] = useState('not sent');
  const [settings, setSettings] = useState<Settings | null>(null);
  const [result, setResult] = useState('No action yet.');
  const dark = context.environment.colorScheme === 'dark';
  const colour = dark ? '#ffffff' : '#111111';
  const globals = globalThis as unknown as Record<string, unknown>;

  useEffect(() => {
    alive.current = true;
    void (async () => {
      try {
        // Ready first: the native watchdog is running from the moment the
        // surface was made, and settings must not be what proves mount.
        await host.request('diagnostics.ready');
        if (alive.current) setReady('accepted by the host');
      } catch (error) {
        if (alive.current) setReady(`refused: ${errorCode(error)}`);
        return;
      }
      try {
        const stored = await host.request<Settings>('settings.own', {operation: 'get'});
        if (alive.current) setSettings(stored);
      } catch (error) {
        if (alive.current) setResult(`settings.own get refused: ${errorCode(error)}`);
      }
    })();
    return () => { alive.current = false; };
  }, [host]);

  async function act(label: string, run: () => Promise<string>) {
    try {
      const message = await run();
      if (alive.current) setResult(message);
    } catch (error) {
      if (alive.current) setResult(`${label} refused: ${errorCode(error)}`);
    }
  }

  const count = typeof settings?.proofCount === 'number' ? settings.proofCount : 0;
  return <ScrollView
    style={{flex: 1, backgroundColor: context.environment.oled ? '#000000' : dark ? '#17191b' : '#ffffff'}}
    contentContainerStyle={{padding: 24, gap: 16}}>
    <Text accessibilityRole="header" style={{fontSize: 24, fontWeight: '700', color: colour}}>
      RN host proof
    </Text>
    <Text testID="rn-host-proof.identity" style={{color: colour}}>
      {context.moduleID} · {context.placement ?? 'module'} · bridge {context.bridgeVersion}
    </Text>
    <Text testID="rn-host-proof.ready" style={{color: colour}}>diagnostics.ready: {ready}</Text>
    <Text testID="rn-host-proof.environment" style={{color: colour}}>
      Appearance: {context.environment.colorScheme} · signed in: {String(context.signedIn)}
    </Text>
    <Text testID="rn-host-proof.network" style={{color: colour}}>
      Ambient network global: {typeof globals.fetch}
    </Text>
    <Text testID="rn-host-proof.settings" style={{color: colour}}>
      settings.own: {settings === null ? 'not read yet' : JSON.stringify(settings)}
    </Text>
    <View style={{gap: 12}}>
      <Button title="Save next proof count" onPress={() => void act('settings.own set', async () => {
        const next = count + 1;
        await host.request('settings.own', {
          operation: 'set',
          values: {proofCount: next, lastPlacement: context.placement ?? 'module'},
        });
        // Read back through the bridge: a set reply alone is not persistence.
        const stored = await host.request<Settings>('settings.own', {operation: 'get'});
        if (alive.current) setSettings(stored);
        return stored.proofCount === next
          ? `settings.own read back proofCount ${next}. Close, reopen, and relaunch to prove it persists.`
          : `settings.own read back ${JSON.stringify(stored)}, not proofCount ${next}.`;
      })}/>
      <Button title="Clear proof settings" onPress={() => void act('settings.own clear', async () => {
        await host.request('settings.own', {operation: 'clear'});
        const stored = await host.request<Settings>('settings.own', {operation: 'get'});
        if (alive.current) setSettings(stored);
        return `settings.own after clear: ${JSON.stringify(stored)}`;
      })}/>
      <Button title="Ask for an ungranted action" onPress={() => void act('diagnostics.log', async () => {
        await host.request('diagnostics.log', {level: 'info', code: 'proof.probe'});
        return 'diagnostics.log was accepted, but the descriptor does not grant it. That is a host fault.';
      })}/>
      <Button title="Close through the host" onPress={() => void act('surface.close', async () => {
        const reply = await host.request<{closed?: unknown}>('surface.close');
        return `surface.close reply: ${JSON.stringify(reply)}`;
      })}/>
    </View>
    <Text accessibilityRole="alert" testID="rn-host-proof.result" style={{color: colour}}>{result}</Text>
    <Text style={{color: colour}}>
      Debug diagnostic only. Not a catalogue module, not downloaded, and no server records are used.
    </Text>
  </ScrollView>;
}

export function RNHostProofRoot(context: ModuleContext) {
  const host = useMemo(
    () => createHost(context.surfaceToken, context.moduleID),
    [context.surfaceToken, context.moduleID]);
  return <ProofBoundary host={host}><Proof context={context} host={host}/></ProofBoundary>;
}
