# RN host v1 — authoring, distribution and bridge contract

Status: contract + bundled-iOS quota hardening, 2026-12-15. This document
does **not** add downloaded-code execution, a new runtime, or a claim that
any contribution is installable. `host-bridge.md` remains the implemented
bridge 0.1.0 description; this file fixes the target vocabulary and the
gates between here and there.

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

## 7. Declared gesture arbitration (find 564)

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
