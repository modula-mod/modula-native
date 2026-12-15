/**
 * Modula RN contribution prelude. The native host prepends these exact
 * bytes to one verified contribution bundle before Hermes evaluates it, in
 * that contribution's own RCTReactNativeFactory / Hermes runtime.
 *
 * This is defence in depth, NOT a sandbox and NOT an isolation claim.
 * What it genuinely does, against React Native 0.87 as installed:
 *  - defines the ambient network globals as non-writable, non-configurable
 *    `undefined`. RN's `polyfillGlobal` (Libraries/Utilities/
 *    PolyfillFunctions.js) refuses a non-configurable existing property
 *    and returns, so `setUpXHR` cannot install fetch/XHR/WebSocket after
 *    this runs;
 *  - wraps `__turboModuleProxy` (and `nativeModuleProxy` when present) so
 *    the named network/file/link/share/clipboard/dev native modules
 *    resolve to null/undefined instead of a native object.
 * What it does not do: stop native Fabric components from loading a remote
 * image URI a bundle renders, bound CPU/memory, or make in-process code
 * safe against a native RN/Hermes bug. See docs/architecture/rn-host-v1.md.
 */
(function () {
  'use strict';
  var root = typeof globalThis !== 'undefined' ? globalThis : this;
  var deniedGlobals = [
    'fetch', 'XMLHttpRequest', 'WebSocket', 'EventSource', 'importScripts',
  ];
  deniedGlobals.forEach(function (name) {
    try {
      Object.defineProperty(root, name, {
        value: undefined, writable: false, configurable: false, enumerable: false,
      });
    } catch (e) { /* already locked by the runtime: leave it as found */ }
  });

  var deniedModules = {
    Networking: true, WebSocketModule: true, BlobModule: true,
    FileReaderModule: true, LinkingManager: true, ShareModule: true,
    Clipboard: true, SourceCode: true, DevSettings: true, DevMenu: true,
    SegmentFetcher: true, ImageEditingManager: true, ImageStoreManager: true,
    PushNotificationManagerIOS: true, ActionSheetManager: true,
    SettingsManager: true,
  };

  var turbo = root.__turboModuleProxy;
  if (typeof turbo === 'function') {
    var wrapped = function (name) {
      if (typeof name === 'string' && deniedModules[name] === true) return null;
      return turbo(name);
    };
    try {
      Object.defineProperty(root, '__turboModuleProxy', {
        value: wrapped, writable: false, configurable: false, enumerable: false,
      });
    } catch (e) { root.__turboModuleProxy = wrapped; }
  }

  var nativeProxy = root.nativeModuleProxy;
  if (nativeProxy && typeof Proxy === 'function') {
    try {
      var guarded = new Proxy(nativeProxy, {
        get: function (target, name) {
          if (typeof name === 'string' && deniedModules[name] === true) return undefined;
          return target[name];
        },
      });
      Object.defineProperty(root, 'nativeModuleProxy', {
        value: guarded, writable: false, configurable: false, enumerable: false,
      });
    } catch (e) { /* bridgeless hosts normally have no nativeModuleProxy */ }
  }
})();
;
