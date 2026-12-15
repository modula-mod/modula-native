/**
 * Modula RN contribution prelude. The native host prepends these exact
 * bytes to one verified contribution bundle before Hermes evaluates it, in
 * that contribution's own RCTReactNativeFactory / Hermes runtime.
 *
 * This is defence in depth, NOT a sandbox and NOT an isolation claim.
 * Module names and load behaviour below were checked against the published
 * react-native 0.87.1 specs (src/private/specs_DEPRECATED/modules) and the
 * production environment setup, not guessed:
 *  - the ambient network globals are defined as non-writable,
 *    non-configurable `undefined`, and the prelude THROWS if any of them
 *    is not undefined afterwards. RN's `polyfillGlobal` refuses a
 *    non-configurable existing property, so `setUpXHR` (lazy getters only)
 *    cannot install fetch/XHR/WebSocket after this runs;
 *  - `__turboModuleProxy` (and `nativeModuleProxy` when present) are
 *    wrapped, again throwing if the wrapper cannot be installed, because
 *    TurboModuleRegistry falls back to the legacy proxy when the turbo
 *    proxy returns null -- an unguarded legacy proxy would undo the list;
 *  - DENIED (null): network, blob/file, linking, share, clipboard,
 *    settings, segment fetching, image editing/store, dev menus, and the
 *    optional-get PushNotificationManager (that is its real 0.87 name;
 *    there is no PushNotificationManagerIOS module) and AlertManager
 *    (RCTAlertManager.ios no-ops when it is null, so Alert.alert and the
 *    global alert() do nothing instead of presenting host UI). Some
 *    denied specs are getEnforcing (Clipboard, SettingsManager,
 *    Networking, WebSocketModule, SegmentFetcher), but RN only requires
 *    them lazily or when the API itself is imported, so importing one is
 *    a refused bundle, not a broken core;
 *  - INERT STUBS, because null would break ordinary production code:
 *    SourceCode (getEnforcing, imported at top level by
 *    resolveAssetSource, so null kills any bundle importing Image; the
 *    stub leaks no bundle path and bundled assets are unsupported),
 *    DevSettings (getEnforcing, imported at top level even in
 *    production), ImageLoader (getEnforcing, imported by Image.ios;
 *    getSize rejects, prefetch resolves false, queryCache is empty),
 *    StatusBarManager and Vibration (getEnforcing on import; the host
 *    owns the status bar, haptics go through the bridge), and
 *    ExceptionsManager (getEnforcing, required lazily on the first
 *    production exception; the native one can show a redbox, trigger an
 *    app reload and ultimately RCTFatal, so a contribution must never
 *    reach it -- the price, stated plainly, is that a fatal JS error is
 *    swallowed until the host has a per-factory exception surface);
 *  - UIManager is denied only when the runtime says it is bridgeless
 *    (RN$Bridgeless === true, where UIManager.js uses BridgelessUIManager
 *    and never touches the native module). On the Paper path it is
 *    getEnforcing at UIManager.js load, so denying it blind would break
 *    root rendering; which path this app takes is device proof still
 *    owed, and until then a non-bridgeless realm can reach it.
 * What it does not do: stop native Fabric components from loading a remote
 * image URI a bundle renders (the ImageLoader stub does not govern the
 * native image component), bound CPU/memory, or make in-process code safe
 * against a native RN/Hermes bug. See docs/architecture/rn-host-v1.md.
 * Bundles are production Metro bundles only, even locally: the host
 * refuses the Metro development prelude marker before this ever runs.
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
    } catch (e) { /* verified below, never assumed */ }
    if (typeof root[name] !== 'undefined') {
      // Fail closed: a realm whose network globals cannot be locked
      // must not run contribution code at all.
      throw new Error('Modula contribution host could not lock ' + name);
    }
  });

  var deniedModules = {
    Networking: true, WebSocketModule: true, BlobModule: true,
    FileReaderModule: true, LinkingManager: true, ShareModule: true,
    Clipboard: true, DevMenu: true, DevLoadingView: true, RedBox: true,
    LogBox: true, JSCHeapCapture: true, SegmentFetcher: true,
    ImageEditingManager: true, ImageStoreManager: true,
    PushNotificationManager: true, AlertManager: true,
    ActionSheetManager: true, SettingsManager: true, SoundManager: true,
  };

  function noop() {}
  function rejected() {
    return Promise.reject(new Error('Not available to a Modula contribution'));
  }
  var stubModules = {
    SourceCode: {
      getConstants: function () { return {scriptURL: ''}; },
    },
    DevSettings: {
      reload: noop, reloadWithReason: noop, onFastRefresh: noop,
      setHotLoadingEnabled: noop, setProfilingEnabled: noop,
      toggleElementInspector: noop, addMenuItem: noop, openDebugger: noop,
      addListener: noop, removeListeners: noop,
      setIsShakeToShowDevMenuEnabled: noop,
    },
    ImageLoader: {
      getConstants: function () { return {}; },
      getSize: rejected, getSizeWithHeaders: rejected,
      prefetchImage: function () { return Promise.resolve(false); },
      prefetchImageWithMetadata: function () { return Promise.resolve(false); },
      queryCache: function () { return Promise.resolve({}); },
    },
    StatusBarManager: {
      getConstants: function () { return {HEIGHT: 0}; },
      getHeight: function (callback) { if (callback) callback({height: 0}); },
      addListener: noop, removeListeners: noop, setStyle: noop, setHidden: noop,
    },
    Vibration: {
      getConstants: function () { return {}; },
      vibrate: noop, vibrateByPattern: noop, cancel: noop,
    },
    ExceptionsManager: {
      reportFatalException: noop, reportSoftException: noop,
      reportException: noop, dismissRedbox: noop,
    },
  };

  // One decision for both proxies. Returns undefined only for "ask the
  // real proxy"; denied and stubbed names never reach native code.
  function intercept(name) {
    if (typeof name !== 'string') return undefined;
    if (deniedModules[name] === true) return null;
    if (name === 'UIManager' && root.RN$Bridgeless === true) return null;
    if (Object.prototype.hasOwnProperty.call(stubModules, name)) {
      return stubModules[name];
    }
    return undefined;
  }

  var turbo = root.__turboModuleProxy;
  if (typeof turbo === 'function') {
    var wrapped = function (name) {
      var decided = intercept(name);
      return decided !== undefined ? decided : turbo(name);
    };
    try {
      Object.defineProperty(root, '__turboModuleProxy', {
        value: wrapped, writable: false, configurable: false, enumerable: false,
      });
    } catch (e) {
      try { root.__turboModuleProxy = wrapped; } catch (ignored) {}
    }
    if (root.__turboModuleProxy !== wrapped) {
      throw new Error('Modula contribution host could not guard the turbo module proxy');
    }
  }

  var nativeProxy = root.nativeModuleProxy;
  if (nativeProxy) {
    if (typeof Proxy !== 'function') {
      throw new Error('Modula contribution host could not guard the native module proxy');
    }
    var guarded = new Proxy(nativeProxy, {
      get: function (target, name) {
        var decided = intercept(name);
        if (decided !== undefined) return decided === null ? undefined : decided;
        return target[name];
      },
    });
    try {
      Object.defineProperty(root, 'nativeModuleProxy', {
        value: guarded, writable: false, configurable: false, enumerable: false,
      });
    } catch (e) {
      try { root.nativeModuleProxy = guarded; } catch (ignored) {}
    }
    if (root.nativeModuleProxy !== guarded) {
      throw new Error('Modula contribution host could not guard the native module proxy');
    }
  }
})();
;
