# Passkeys: the modula.digital association file (prepared, NOT published)

`apple-app-site-association` in this folder is the exact file iOS needs
before this app may create passkeys for modula.digital. It is prepared
only. Nothing here has been deployed, and publishing it is a production
change that needs Andrei's named go for that change.

## Where the identifiers come from (nothing invented)

- Team ID `M29V4ZGUNK`: `DEVELOPMENT_TEAM` on every target in
  `ios/Modula.xcodeproj/project.pbxproj`.
- Bundle ID `digital.modula.app.native`: `PRODUCT_BUNDLE_IDENTIFIER` in
  `ios/Configuration/Base.xcconfig` and on the app target in the project;
  they agree. Test and Live Activities bundles are deliberately not
  listed: only the app creates passkeys.
- App ID in the file: `M29V4ZGUNK.digital.modula.app.native`
  (`<TeamID>.<bundleID>`), pinned to `PasskeySupport.expectedAppID` by test.
- Domain `modula.digital`: the domain the native code and its tests have
  always named (`webcredentials:modula.digital`, now in
  `ios/Modula/Modula.entitlements`).

An older native constant claimed the site already listed
`M29V4ZGUNK.digital.modula.app`. That was wrong twice: this app has never
shipped that bundle, and on 2026-12-15 modula.digital served no
association file at all (`/.well-known/apple-app-site-association`
answered 500 HTML, api.modula.digital 404, app.modula.digital an HTML
fallback). The constant is gone; `PasskeySupport.associationFilePublished`
is `false` until a live file is verified.

## Before publishing (the one fact this repo cannot prove)

The native registration flow hardcodes no relying party: it uses the
server-supplied `rp.id` from
`POST /v1/auth/passkeys/registration/options`
(`SettingsAuthFlows.swift`). iOS matches that RP ID against the app's
associated domain, so before publishing, confirm from the server config
that `rp.id` is exactly `modula.digital`. If it is anything else
(`api.modula.digital`, `app.modula.digital`), the entitlement domain and
the host serving this file must change to match it instead — do not
publish this file as-is and hope.

## Publishing, when Andrei gives the go

1. Serve this file, byte for byte, at
   `https://modula.digital/.well-known/apple-app-site-association`
   (no `.json` extension), `Content-Type: application/json`, no redirect,
   no authentication, valid TLS. The landing vhost's immutable year-long
   cache header for assets must NOT apply to this path: Apple and the app
   need a correction to be visible in hours, not a year.
2. Verify from outside: status 200, JSON content type, body parses and
   names only `M29V4ZGUNK.digital.modula.app.native`. Apple also caches
   the file through its CDN, so allow time before judging a phone.
3. The App ID needs the Associated Domains capability. Signing is
   Automatic, so Xcode should register it on the next signed build from
   Andrei's Mac; if provisioning refuses, enable Associated Domains for
   `digital.modula.app.native` in the developer portal first. No signing
   credential is touched by this change itself.
4. Only after the live check passes, flip
   `PasskeySupport.associationFilePublished` to `true` in its own small
   change. That is the moment the Add a passkey doors appear; before it
   they stay hidden rather than failing on the phone.
5. Phone proof still owed after that: add a passkey in Security Centre,
   see it listed, and sign in with it. Compiling is not that proof.

There is no `applinks` section on purpose: the app declares no universal
links entitlement today, and this file should claim nothing the app does
not do. Add one only with the entitlement and the routing to match.
