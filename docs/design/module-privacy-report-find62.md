# Find 62 — Measured module privacy report: audit, not built

12 Dec 2026. Design/audit only. No Module Activity screen ships in this
PR, because today it could not tell the truth.

## What exists

- `ModulaBridge` (React Native modules) is a real choke point: surface
  token resolves the session, the session is authorised, the action must
  be supported and in `grantedCapabilities`, backend records go through
  the closed `ModuleBackendRequest` vocabulary and the account-checked
  `moduleRequest`. Denials append to the in-memory
  `session.deniedCapabilities` only — nothing is persisted, timestamped
  or account-scoped.
- Grants are manifest ∩ install descriptor ∩ host-supported
  (`ModuleSession`), with Finance module-id scoping enforced twice.

## Why a report would be false today

1. **Coverage.** Declarative ProductUI does not pass the bridge:
   `ProductUIRenderer` calls `app.client.moduleRequest` directly from
   eight sites, and `ProductUIRuntime` handles canvas and AI invokes
   itself. Web games run in `WebGameHost` (WKWebView with its own scheme
   handler and navigation policy). A log at the bridge would silently
   omit whole module families while looking complete.
2. **Allowed is not measured.** `ModuleCapabilityBroker.invoke` returns
   "ok" when a capability is granted **or merely host-supported**, and
   several answers (share, biometrics, secureStorage, backgroundTask)
   are presence placeholders, not executions. Recording those as
   "accessed, allowed" would invent activity; recording a denial the
   broker never made would invent protection. That gate needs its own
   reviewed security change first — it is not changed in this UI PR.
3. **Domains.** Modules have no general network route to enumerate:
   backend records are Modula's own API, and WKWebView navigation is
   policy-bound but not logged. A "domains contacted" list has no source.
4. **The log itself is sensitive.** No opt-in, retention, deletion,
   account scoping or sign-out purge exists for activity events yet.

## What a truthful v1 needs, in order

1. Fix the broker gate so supported-but-ungranted is denied, and
   placeholder capabilities answer unavailable instead of "ok"
   (separate security PR, with module compatibility checks).
2. One host mediation function every family calls — bridge, ProductUI
   record/AI/canvas paths, game capability requests — returning the
   decision it actually enforced.
3. Opt-in, on-device, account-scoped event store: module id + version,
   capability, allowed/denied, time. No contents, no record ids, no
   query text. Short retention (e.g. 7 days), one-tap delete, purged on
   account change like drafts, off by default.
4. Only then the screen: "Module Activity" under Privacy, grouped by
   module, each row linking to the real switch that controls it, with
   plain wording that access is not misuse and that only activity Modula
   mediates can appear — naming any family still outside mediation
   instead of implying completeness.

Until 1–3 exist, the honest surface is the declared/granted permissions
already shown on the module page. Measured activity must wait for
measurement.
