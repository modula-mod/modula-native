# RN host v1 — authoring, distribution and bridge contract

Status: sections 1-6 are the pre-correction contract and quota hardening,
kept for their reasoning; **section 7 governs** wherever they disagree
(Andrei, 2026-12-15: contributions are React Native, never declarative as
a destination, and the downloaded host is being built). Nothing here is a
claim that any RN contribution is installable today. `host-bridge.md`
remains the implemented bridge 0.1.0 description.

## 1. Decision and reality

Andrei's direction is one React Native authoring model for modules, tabs
and panels, React Native Web for the browser, declarative Product UI as
fallback, StoryLoom as the proving product. Authoring can be unified now.
Distribution cannot be pretended unified:

| Surface | Real today | Missing |
|---|---|---|
| iOS | RN 0.87.1 / React 19.2.3, Hermes + Fabric pods, one `RCTReactNativeFactory`, `main.jsbundle` from `Bundle.main` only (`ModuleRuntimeController.bundleURL`), TurboModule `NativeModulaHost.request(json)`, 4 compiled-in entries (diagnostic, Vault fallback, Connect preview, Finance) | Per-module realm, downloaded RN, media/function bridge actions, panel/tab RN surfaces, runtime network removal |
| Android | Kotlin port of controller/bridge/session vocabulary | No RN/Hermes dependency, bundle or surface: `ReactNativeContainer.kt` is an explicit honest stub, `reactNativeAvailable=false` |
| Web | Svelte shell; unmerged PR #5 has a divergent sandboxed-iframe `modula.bridge/v1` core (storage/navigation only) | No React, RNW, mounted module host, or shared bridge vocabulary |
| Generator | Declarative `frontend/frontend.manifest.json` templates only (basic/records/dashboard/document/intelligence) | No RN source template; contribution-kinds PR #7 is in flight |

iOS placement today is a full module route, plus a profile custom tab whose
target is a whole module (`ProfileCustomTabContent` → `ModuleHost`). That
is not a downloadable tab contribution, and there is no RN panel host.
Panels/tabs need host-owned size, lifecycle, identity and dismissal before
a component is mounted in them; reusing `ModuleHost` chrome verbatim would
be wrong.

### Store gate (not legal advice)

Apple Guideline 4.7 covers HTML5/JavaScript mini apps not embedded in the
binary; 4.7.2 says native platform APIs/technologies may not be extended
or exposed to that software without prior Apple permission, and 4.7 also
carries privacy, filtering/report/block, consent, index/universal-link and
age obligations. Guideline 2.5.2 and the Developer Program License
Agreement interpreted-code terms also apply. See
https://developer.apple.com/app-store/guidelines/ and
https://developer.apple.com/programs/mini-apps-partner/ .
Therefore, until Andrei has Apple permission/counsel's written route and
the 4.7 obligations are built: **iOS RN is first-party code embedded in a
reviewed binary; downloadable iOS contributions stay declarative data.**
No OTA bundle, registry JS, Hermes bytecode, eval, or "same thing renamed"
route is authorised by this contract. Android distribution gets the same
policy review before any dynamic code; web is the only surface where
per-origin downloaded RNW is architecturally ordinary.

## 2. One source, three shells

A contribution source package contains TSX components, a manifest naming
kind (`module|tab|panel`), surfaces, collections, capabilities and a
declarative fallback, and no native code, no dependency with native
modules, and no network client. Allowed imports are an allowlist
(`react`, a pinned `react-native` component subset, `@modula/module-sdk`,
contribution-local files). The build is hermetic and reproducible; lockfile,
SDK, RN, bridge and compiler versions are recorded. First-party iOS builds
compile reviewed source into `main.jsbundle` at app build time. Android
does the same once a real RN host exists. Web builds RNW into a static
per-contribution origin. The declarative fallback is data, validated by the
existing MPS validator, and must state reduced function honestly — never a
screenshot or dummy UI.

Versioning is three independent axes, all fail-closed:
`hostVersion` (placement/lifecycle), `bridgeVersion` (wire), and each
capability `name@major`. A bare semver keeps the existing caret meaning.
The host never guesses a nearest capability; an unknown required capability
refuses, an unknown optional one needs the declared fallback.

## 3. Identity, isolation, permissions

- Identity is `(accountEpoch, contributionId, exactReleaseId, surfaceId)`,
  resolved natively from a 256-bit per-surface token. JS never supplies an
  account, acting identity, URL, header, token for another surface, or a
  native method name. Account change, uninstall, revocation or expiry
  invalidates the token before any reply is delivered (existing iOS rule).
- **Bundled iOS today shares one Hermes realm.** Surface tokens and
  per-surface props are authorisation, not isolation: hostile JS could
  reach another root through React internals, and RN itself provides
  `fetch`, `WebSocket`, `Linking`, `Share`, image URLs and native-module
  registries unless the runtime removes them. The boundary lint in this
  slice keeps first-party source from using network/native escape hatches;
  it is not a sandbox. Untrusted code requires a realm/process per
  contribution (or web origin per contribution) plus a runtime with no
  ambient network/native globals, proven by hostile-fixture tests.
- Effective grant stays manifest ∩ host-supported ∩ installation grant,
  rechecked server-side on every records/media/function request. Capability
  presence is compatibility, never permission. Sensitive capabilities
  (media, share, biometrics, AI, notifications) are per-action host UI with
  user consent; declaration is never a grant. `identity.userID` stays
  opt-in; default context is `signedIn` only.
- Kill switch: server revocation/quarantine of an exact release, checked at
  prepare (exists) **and** required next at session renewal and on a host
  revocation epoch bump, so a long-lived renewed session cannot outrun it.
  Local kill is account change, uninstall, expiry and host teardown. A
  killed surface shows the host state, keeps user data, and never falls
  back to an older release silently (rollback only through the existing
  approved PREVIOUS_GOOD path).

## 4. Bridge v1 vocabulary (governed, closed)

Wire stays one JSON envelope, exact keys, exact version, ≤300,000 bytes,
stable error codes, host-written messages. Actions are a closed enum; each
has exact params, a capability, a registry permission mapping, quotas and
shared Swift/Kotlin/TypeScript vectors. No generic `request`, `invoke`,
`fetch`, SQL, path, or expression action ever.

Implemented in 0.1.0: `diagnostics.ready/dataReady/fail`,
`haptics.selection`, closed `navigation.open`, `backend.records.*` (own
declared collection; list is limit 50, sort `updatedAt|createdAt|title`,
optional search/cursor only), and module-id-scoped Finance actions.
Everything else in `ModuleCapabilityBroker.supported` is declarative-host
vocabulary and answers `UNSUPPORTED_ACTION` on the RN bridge — the two
vocabularies must be split in code before v1 is advertised.

Required v1 additions, each reusing the server contract rather than a
parallel RN one:

1. `records.query@1` — declared collection, bounded limit/cursor, declared
   filterable/sortable fields only, typed numeric sort, single-reference
   filter, `mediaRoles` (≤4). Same rules as Governed Record Media v1;
   server is authority, host re-validates shape.
2. `media.recordImage@1` / `media.playback@1` — JS names record, role and
   bounded presentation only; host owns authenticated bytes, player, PiP,
   progress. No URL, asset path or token reaches JS. RN gets a host
   component, not a URL. Attach is host picker + progress, role/cardinality
   from the manifest, server limits stated before upload.
3. `function.invoke@1` — exact function id/version from the same product's
   installed release, input built from declared bindings, idempotency key
   host-generated, output bounded and schema-checked. Same endpoint and
   ledger as declarative `function.invoke` v1; community functions stay
   unsupported until the server says otherwise.
4. `surface.close@1`, `surface.resizeRequest@1` (panel/tab: host decides),
   `settings.own@1` (namespaced, size-capped, deleted on uninstall),
   `share.host@1` (host sheet, host-chosen text/URL), `diagnostics.log@1`
   (bounded, no user data). AI, notifications, background work, clipboard,
   files and biometrics are separate capabilities with their own consent
   and quota design — not v1 defaults.

Quotas (this slice implements the first three on iOS): 240 admitted
requests per surface per 10 s, 8 in-flight backend/Finance requests per
surface, 8,000,000-byte reply cap, 300,000-byte request cap (existing),
20 s ready watchdog (existing), 15 min idle session (existing). Still
owed: per-capability quotas (writes, uploads, function invokes, AI),
CPU/memory watchdog with surface teardown, storage and media byte quotas
server-side, and a circuit breaker after repeated crashes. Quota refusal
is `HOST_RATE_LIMITED`; an oversize reply is `RESPONSE_TOO_LARGE`, never
truncated JSON.

## 5. StoryLoom as proof, honestly

StoryLoom cannot be a bundled RN proof today: the RN bridge has no media,
no chapter ordering (no declared numeric sort or reference filter), no
function invoke, and generic records are owner-only (no public catalogue).
The proving sequence is therefore: (a) declarative own-library StoryLoom
on Governed Record Media v1 + `function.invoke`; (b) bridge actions 1–3
above over the identical server contracts; (c) first-party bundled RN
StoryLoom in a binary, same collections and data, declarative fallback
retained; (d) Android host and web RNW origin parity; (e) only then any
third-party distribution discussion, behind the store and isolation gates.
Public discovery, social counts and backing still need Published Record
Projection and their own named goes — RN does not unlock them.

## 6. Slices and gates

1. **This slice:** iOS bridge quotas + error codes in Swift/TS/schema,
   source boundary lint, tests. No Mac compile in this slice; native merge
   still needs exact-head Mac compile + fresh review (Andrei's rule).
2. Split RN bridge vocabulary from declarative capabilities; session
   renewal revocation epoch; crash circuit breaker; hostile-fixture audit
   of ambient globals (report only, no untrusted code).
3. `records.query@1` + media host component + `function.invoke@1`, after
   declarative media/function PRs land, reusing their server contracts.
4. Panel/tab host placements (host chrome, size, lifecycle) with a
   first-party diagnostic surface; no catalogue claim.
5. Android real RN host (local only until Andrei's Android push go) and
   web RNW per-origin iframe replacing PR #5's divergent vocabulary.
6. Generator RN source template, after generator PR #7 and standards
   parity; template builds source + declarative fallback and refuses
   network/native imports. Forge codegen later, separately authorised.

No slice merges, deploys, signs, publishes or installs itself.

## 7. Downloaded host core (built 2026-12-15, fail-closed)

Andrei's correction stands over earlier sections: contributions are React
Native, never declarative as a destination. The declarative renderer is
existing installed reality, not the target.

**The one bundle contract, every platform.** A contribution ships a
**full Metro plain-JS bundle per platform**, carrying its own React and
React Native JS runtime. There are **no host JS externals** -- no shared
React, no host-provided `react-native`, no module federation -- because
each contribution has its own realm and a shared JS copy would be the
coupling that separation exists to avoid. The only host surface is the
`NativeModulaHost` TurboModule behind the closed bridge. The bundle
registers exactly one root, `ModulaContributionRoot`; a manifest entry
is never a component name, and the manifest (runtime `react-native`)
declares identity, permissions and collections because a bundle declares
none of them. Native media type is exactly
`application/vnd.modula.react-native+javascript` (ios/android); the separately built
react-native-web bundle carries its own,
`application/vnd.modula.react-native-web+javascript`, which this host refuses, as the web
host refuses the native type. Hermes bytecode is
refused. Pins: React 19.2.3, React Native 0.87.1, React Native Web
0.22.0 (web only; this repo carries no RNW dependency).
**Production Metro bundles only (dev=false), even for a local
development package** -- the generator must build local proofs in
production mode. A __DEV__ bundle installs developer tools, HMR and
LogBox during environment setup and reaches dev-only native modules
this host deliberately does not provide, so it would very likely die
before root registration and is not a supported artifact in any lane.
The host refuses the exact metro 0.87.0 development prelude marker
(`__BUNDLE_START_TIME__=...Date.now(),__DEV__=true,`, checked against
`getPreludeCode`; the prelude is the first prepended script and the
serializer emits it verbatim) in the first 1,024 bytes, so a production
bundle cannot trip it on later module text, and it requires the exact
production counterpart (the same statement with `__DEV__=false`) at byte
zero, so arbitrary JavaScript, a hand-written fragment or a banner in
front of the prelude is refused by name
(`notProductionMetroBundle`). The honest limit: that proves the Metro
production prelude shape, not authenticity and not that the bundle
registers `ModulaContributionRoot`; the digest binds the exact bytes,
the policy gate decides whether they may run, and no bundle has been
device-proven yet. The bundle must also name `ModulaContributionRoot`
(`missingContributionRoot`): minification keeps string literals, so a
production bundle for some other app is refused by name instead of
sitting blank until the watchdog -- necessary, not sufficient, since a
string in dead code passes and only mounting proves registration. The 12,000,000 byte bound is measured, not guessed: the app's own full Metro Debug
plain-JS bundle (React/RN runtime plus four first-party entries) was
4,449,923 bytes on 2026-12-15, so the bound is about 2.7x a real full
bundle. `settings.own` is `get` / `set{values}` / `clear`, 65,536 stored
bytes, 64 keys. The same constants live in `RNContributionPackage` and
`RN_CONTRIBUTION_CONTRACT` (module-contracts), with tests on both.

Per-platform selection, honestly: this host runs the iOS bundle only and
never guesses a platform from bytes or a ref. Preview and version-switch
already send `platform: "ios"`, but the install descriptor carries one
frontend digest and ref with **no platform and no media-type field**, the
registry facts carry one frontend digest, the hosted-frontend reply is
JSON, and the cache holds one frontend per release. So there is nothing
safe for the host to select between yet, and the Product Hub registry
flow still stages everything as declarative. The server must either
answer a `platform=ios` install with the iOS bundle plus its media type
in the descriptor or install plan, or grow per-platform artifacts; the
host side (staging, activation, cache, preparation) already accepts an
explicitly-typed RN bundle and refuses unknown media types. No descriptor
field was invented client-side.

Staging is RN-aware: a typed RN bundle is validated by the bundle rules
(non-empty, bounded, digest-exact, plain JS, `react-native` manifest,
no archive alongside it) instead of the declarative parser, and the
declarative traversal scan does not run on it -- a Metro module map
carries thousands of `../` strings (2,144 lines in the app's own bundle)
and the host writes one host-owned filename. Staging bytes is not running
them; execution stays policy-gated at open.

What is now real code in `modula-native`:

- A cached release whose media type is exactly
  `application/vnd.modula.react-native+javascript` is a separate RN
  bundle. It goes through the existing verified cache read, the
  descriptor digest when a descriptor exists, a 12 MB bound and a
  plain-JS rule (Hermes bytecode refused), then the host prepends
  `RNContributionPrelude.js` and writes the prepared file under
  digest-only path components. Refusal is a host state, never a fallback
  to the bundled runtime or an older release.
- **One factory per contribution release.** RN 0.87's installed pod
  headers make `RCTReactNativeFactory` an instance whose delegate names
  one `bundleURL()`, so a contribution gets its own Hermes runtime, JS
  realm, React tree and bridge threads, dropped with its last surface.
  The headers offer no process, no extension runtime and no CPU/memory
  quota, so this is realm separation, **not a sandbox**: the code is
  in-process, can burn CPU/memory until the 20 s watchdog and the
  circuit breaker (3 failures in 10 minutes closes it for 5) act, and a
  native RN/Hermes bug is an app bug.
- The prelude locks `fetch`/`XMLHttpRequest`/`WebSocket`/`EventSource`/
  `importScripts` as non-configurable `undefined` and throws if any is
  not undefined afterwards (RN 0.87 `polyfillGlobal` refuses a
  non-configurable property, so `setUpXHR` cannot install them), and
  wraps `__turboModuleProxy` / `nativeModuleProxy`, throwing if a
  wrapper cannot be installed (TurboModuleRegistry falls back to the
  legacy proxy on null, so an unguarded one would undo the list).
  Names and load behaviour were checked against the published
  react-native 0.87.1 specs: Networking, WebSocket, Blob, FileReader,
  Linking, Share, Clipboard, Settings, SegmentFetcher, image
  editing/store, dev menus, PushNotificationManager (its real name) and
  AlertManager are denied; SourceCode, DevSettings, ImageLoader,
  StatusBarManager, Vibration and ExceptionsManager are inert JS stubs,
  because they are getEnforcing modules ordinary production code
  imports (null SourceCode would kill any bundle importing Image, and
  the native ExceptionsManager can redbox, reload and ultimately
  RCTFatal the app -- the price is that a fatal contribution JS error
  is swallowed until the host has a per-factory exception surface).
  UIManager is denied only when the runtime reports bridgeless, where
  RN never touches it; on the Paper path it is getEnforcing at load, so
  which path this app takes is device proof owed. Hostile fixtures run
  the exact bundled bytes. It does **not** stop a native Fabric
  component loading a remote image URI a bundle renders (the ImageLoader
  stub does not govern the native image component); that needs a host
  image component and an allowlisted component set, and is a named gap.
- Revocation per contribution release: an epoch checked on every
  authorisation including renewal, plus a revoked set prepare refuses
  outright, so reopening cannot undo a revocation. A bump tears open
  surfaces and their realm down and substitutes nothing. In-memory;
  the durable check is the descriptor's revoked/quarantined flags, and
  a push or poll that re-applies it after relaunch is server work owed.
  The gate descriptor, never the cache copy, must bind the exact cached
  release id, version and frontend digest before code runs, and a
  failed contribution is invalidated and released in every placement,
  so a watchdog failure cannot leave a tab/panel realm running.
- Bridge v1, additive on the 0.1.0 wire, RN vocabulary split from
  declarative: `records.query` (Governed Record Media v1 validator and
  path builder, media ids stripped from replies), `function.invoke`
  (governed-id rule, host mutation id, completed output only; server
  #499 merged, undeployed), `settings.own` (host-local, namespaced,
  64 KB / 64 keys, deleted on uninstall and account purge),
  `surface.close`, `surface.resizeRequest` (placement decides),
  `share.host` (text alone, host sheet), `diagnostics.log` (a code,
  never free text). Exact keys, shared vectors, existing quotas plus
  in-flight slots for the two backend actions.
- Placements: the module route is real; `RNContributionSurfaceView` is
  the tab/panel host (host size, lifecycle, dismissal). No navigation
  surface mounts a downloadable tab or panel yet, because no registry
  product or descriptor field names one.

No downloadable RN ingestion exists: nothing in the app downloads or
lists an RN bundle, the registry stores no RN release, and no bundle is
device-proven. The one reachable lane is the Debug-only local import
harness (`RNLocalImportHarness`, reached from Debug runtime
diagnostics, absent from release binaries): a developer picks a
production Metro iOS bundle and an exact-key `modula.rn-local-import`
descriptor naming its SHA-256, platform `ios`, bridge `0.1.0`, a closed
subset of the RN bridge permissions (no Finance-scoped action, no
declarative capability) and its collections. The bundle is bounded,
digest-exact, plain-JS and production-only through the shared
validator, at most 8 local modules per account, never a bundled id and
never over a non-local cached release; it enters the per-account
verified cache as `local:rn:<sha256>` through the ordinary
stage/activate gates and opens through the ordinary `prepare`, so
policy, prelude, realm, quotas, breaker and revocation are unchanged.
Only the catalogue installation gate is skipped, in Debug, for a
`local:` RN release, and no descriptor is read for one. Records are the
real account-checked bridge to the real server, which may refuse a
module it has never heard of -- there is no local fake database;
`settings.own` is host-local and namespaced. Uninstall removes the
cached releases, settings and prepared bundle; an identity switch
purges every account's module cache, settings and prepared bundles.
The `local:` prefix is a cache label, not provenance -- acceptable only
because the lane is Debug-only and the cache is app-private. This is
the instrument for a device proof, not the proof: nothing has mounted
on a phone yet. A local descriptor must grant `diagnostics.ready`, or
the surface could never leave `loadingModule` and would die on the
watchdog with nothing naming the cause. The proof artifact itself is
now buildable without hand-writing a bundle:
`scripts/build-rn-host-proof.mjs` (Node 22) builds
`runtime/rn-host-proof.index.js` -- never imported by the app bundle --
as one full production Metro iOS bundle registering only
`ModulaContributionRoot`, re-checks the host shape rules (production
prelude at byte zero, plain JS, 12 MB bound, root and `NativeModulaHost`
named, no bundled first-party root) and writes the exact-key descriptor
for `digital.modula.rn-host-proof` with `diagnostics.ready`,
`diagnostics.fail`, `settings.own` and `surface.close`, no collections
and no records. On the phone it shows ready, the locked ambient network
global, a `settings.own` count read back through the bridge, the host
refusal of an ungranted action, and host-owned close. Building it
proves artifact shape only.
`records.query` cursors are digits-only and that format is unproven
against the server; the shared bridge vectors are schema-checked in
TypeScript, not executed against a TypeScript validator, because none
exists.

**Store gate in code** (`RNContributionPolicy`): release builds run no
downloaded RN at all; Debug runs `local:` development packages and the
first-party proof lane; third-party downloaded RN needs
`appleDownloadedCodePermission`, which is `false` and changes only by a
reviewed code change after Apple permission or counsel's written route
plus the 4.7 obligations. No remote flag, no server switch, no renamed
route. The descriptor carries no first-party provenance today, so every
downloaded release classifies third-party and is refused.

Server needs, named rather than faked: an RN frontend mode and media
type in MPS/Forge and the registry; first-party provenance and placement
on the install descriptor; a registry permission family for
settings/surface/share/log; revocation push or poll that calls the epoch
bump; per-capability quotas server-side; deployment of function.invoke.
Native needs next: the Fabric governed-media host component and attach,
an allowlisted component set (remote image URIs), a CPU/memory watchdog,
and device proof of a local production bundle end to end (including which UIManager path the runtime takes and whether both module proxies can be guarded on device).

## 8. Declared gesture arbitration (find 564)

No gesture library is adopted by this section, and none may be added
without its licence, exact version, native-module and store review
first — section 2 already forbids contributions shipping native code
or dependencies with native modules, so any gesture engine is the
host's, pinned by the host. Whether or not one is ever adopted, a
contribution that wants a gesture the shell also uses must declare it;
undeclared means the shell wins, always.

A declaration is a table in the manifest, one row per gesture, closed
vocabulary only: gesture (`swipe|pinch|drag|longPress|doubleTap`),
region (a declared surface region, never arbitrary coordinates),
relation to each shell gesture it meets (`competes|simultaneous|
exclusive|failsTo`), and the visible or assistive alternative that
does the same job without the gesture. A row with no alternative is
refused: a gesture is never the only way to do anything.

| Shell gesture | Default | A declaration may ask |
|---|---|---|
| Shell scroll | Shell wins | Simultaneous only for pinch; a vertical drag competes and loses unless the region is not scrollable |
| Panel dismiss / pull | Shell wins | Nothing. Dismissal is never trappable |
| Tab and dock navigation, edge back | Shell wins | Nothing at screen edges; interior swipes may compete |
| Long-press menus | Shell wins | Exclusive inside a declared canvas region, with a visible menu alternative |
| Game controls | No host today | Exclusive inside the game surface only, shell dismissal and navigation still reserved |

Rules: the host arbitrates, JS never sees a shell gesture it was not
granted; relations are resolved at prepare time and an unknown or
contradictory row refuses the surface rather than guessing; VoiceOver,
Switch Control and keyboard routes are the declared alternatives, not
an afterthought; arbitration must not add scroll jank — a surface that
cannot decide within the host's gesture deadline loses to the shell.
Proof owed before any claim: a first-party diagnostic surface with a
declared table, exercised on device for scroll, dismissal and the
assistive alternative. Today there is no RN panel/tab host and no game
host, so this is contract, not behaviour.
