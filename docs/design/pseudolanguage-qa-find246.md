# Pseudolanguage layout checks (find 246)

QA checklist only. This is **not a gate**: it adds no simulator requirement,
no CI check, and no merge blocker. The native rules stay as they are —
compile-check on the Mac, independent review, and Andrei's phone. Run this
pass when a surface changes a lot, before a first real localisation, or when
truncation/mirroring is suspected.

It also adds no translation pipeline, no locales, and no backend. The
standing decision holds: localisation will use Greenfield nodes, not
Crowdin. Pseudolanguages are Xcode's built-in fake languages for spotting
layout problems before any real translation exists.

## State this was written against

Checked 2026-12-12 on native `main`
`ba7559196a10bc23c50807f9865d8fee000698bb` (re-count before quoting these
numbers; they will drift):

- `ios/Modula/Localizable.xcstrings` exists (57,669 bytes, source `en`);
  `knownRegions` is only `en` and `Base`
  (`ios/Modula.xcodeproj/project.pbxproj`).
- `ios/ModulaTests/LocalizationCatalogTests.swift` already covers the
  catalogue/plurals. This checklist does not replace those tests.
- Two shared schemes exist: `Modula` and `ModulaReleaseAcceptance`. There
  is no pseudolanguage scheme yet (see below for why this document does
  not invent one).
- Risk surface in `ios/Modula`: 385 `lineLimit(1)` sites and 30
  `Text(verbatim:)` sites (32 raw `verbatim:` grep hits; two are comments
  in `DiscoverStore.swift`).

## The schemes do not exist yet — manual Xcode steps

Honest status: no QA scheme was committed with this checklist. Creating
one safely means using the Xcode scheme editor on the Mac and committing
exactly what Xcode writes. That was not practical from the SSH-only session
that produced this document, and hand-guessing `xcscheme` XML or
pseudolanguage codes on the VPS is how a scheme ends up subtly wrong
(wrong run configuration, stale blueprint identifiers, a scheme Xcode
silently rewrites on first open). Do not hand-write them later either.

When someone is at the Mac with Xcode open — and no other agent's build is
running (one build at a time; gate on `pgrep -x xcodebuild`) — create them
like this:

1. Open `ios/Modula.xcworkspace` (the workspace, not the project).
2. Duplicate the shared `Modula` scheme once per pseudolanguage you want
   to keep, and mark each copy **Shared** so it lands in
   `xcshareddata/xcschemes/`. Suggested names, if Xcode's own naming is
   not clearer: `Modula QA Double-Length`, `Modula QA Right-to-Left`,
   `Modula QA Accented`, `Modula QA Bounded String`.
3. In each copy, under **Run → Options**, set **App Language** to the
   matching built-in pseudolanguage Xcode offers (Double-Length,
   Right-to-Left, Accented, Bounded String — exact labels vary a little
   by Xcode version; pick Xcode's built-in entry, never type a language
   code by hand).
4. In the same options, turn on Xcode's non-localised-strings highlighting
   if the installed Xcode offers it, at least on the Accented or Bounded
   String scheme.
5. Change nothing else: same build configuration, same executable, no new
   environment variables, no signing changes, no test-plan changes.
6. Before committing, read the diff. It should be new `.xcscheme` files
   only. If Xcode also rewrote `project.pbxproj`, the existing schemes,
   or user data, stop and separate that out — do not bundle it in.
7. Launch each scheme once on a device you are allowed to use and confirm
   the app really comes up in the pseudolanguage before calling the
   schemes done. A scheme that was never run is not proven.

Until those schemes exist, the same pass can be done ad hoc: edit the
`Modula` scheme's Run options locally, look, and **revert the scheme
before committing anything**. Never commit a pseudolanguage setting into
the everyday `Modula` or `ModulaReleaseAcceptance` scheme.

## What each pseudolanguage is for

- **Double-Length** — roughly doubles string length. Finds truncation,
  overlap, clipped buttons, and rows that only work in short English.
  Expect false positives: real translations are rarely twice as long
  everywhere, and names, handles, and user content do not grow at all.
  A label that truncates gracefully with the important part visible is
  usually fine; a label that hides the action, the price, the state, or
  the difference between two rows is a bug.
- **Right-to-Left** — forces RTL layout with English text. Finds
  mirroring bugs: chevrons and back arrows pointing the wrong way,
  leading/trailing padding hard-coded as left/right, swipe actions on
  the wrong edge, icons that should mirror and icons that must not
  (clocks, media transport, logos).
- **Accented** — adds diacritics. Finds clipped ascenders/descenders,
  tight fixed-height rows, and fonts/line heights that only fit plain
  ASCII. Also makes unlocalised plain-English strings stand out.
- **Bounded String** — wraps strings in visible bounds. Finds strings
  built by concatenation (several bounded fragments where one sentence
  should be), clipped ends, and text that never went through the
  catalogue at all.

## The pass, surface by surface

Use real signed-in content where possible, at the default Dynamic Type
size first, then spot-check one larger size on the worst surfaces. Note
findings with surface, pseudolanguage, and a screenshot; fix in normal
slices, not inside the QA pass.

### Shell and tab bar

- [ ] Tab labels and badges: no overlap, badge counts still readable,
      selected state still obvious in Double-Length.
- [ ] Bottom accessory / tools row: labels truncate gracefully or wrap;
      nothing pushes the tab bar off its safe area.
- [ ] Edge Picker and sidebar: vertical labels still legible; sidebar
      rows keep icon, title, and any count separate.
- [ ] RTL: sidebar, edge gestures, and back navigation mirror as a
      person would expect — and anything deliberately physical (see the
      Product Hub exception below) stays physical.
- [ ] Toasts, alerts, and confirmation dialogs: both buttons fully
      readable, destructive action never the truncated one.

### Product Hub

- [ ] District names, category chips, and search field in Double-Length:
      chips scroll or wrap, they do not clip each other.
- [ ] Product cards and rows: name, publisher, price/state (installed,
      update, get) all survive; the state is never what gets truncated.
- [ ] Product page: install/update actions, metadata rows, and
      permission/privacy lines readable in Accented and Double-Length.
- [ ] Handles and Gubic areas: rarity/state labels and empty states hold
      up; empty states stay honest, just longer.
- [ ] **Known exception — do not "fix" it:** the districts spine forces
      `.environment(\.layoutDirection, .leftToRight)` in
      `ios/Modula/Features/ProductHub/ProductHubView.swift` (line 2143 at
      the head above), with the comment "Physical sides, not
      leading/trailing: a left-handed person in an RTL language is still
      left-handed." In the Right-to-Left pass this surface staying on its
      chosen physical edge is correct behaviour, not a localisation bug.
      Check the text inside it for truncation and clipping, and leave
      the direction alone.

### Modules and Search panels

- [ ] Modules panel (full-body, slides up) and Search panel (full-body,
      slides down): titles, scope chips, and row actions fit at
      Double-Length; neither panel turns into a sheet-like cramped card.
- [ ] Module rows: name, state, and settings/update affordances stay
      distinct; long module names truncate in the middle of the name,
      not over the state.
- [ ] Search: placeholder, recent/suggested rows, scope labels, and
      no-results state readable; the clear/cancel control is never
      pushed off-screen.
- [ ] RTL: panel drag direction and dismiss gestures still feel right;
      chevrons mirror.

### Composer

- [ ] Toolbar/dock actions (attach, media, poll, schedule, audience):
      every action still identifiable; audience/visibility label is
      never truncated into ambiguity.
- [ ] Character/count and limit states, draft and scheduling labels,
      and error lines in Double-Length and Bounded String (watch for
      concatenated sentences around counts and dates).
- [ ] Post button and discard/keep-draft dialog: fully readable.
- [ ] Accented: the text view itself does not clip diacritics at the
      first or last line.

### Settings

- [ ] Root list and search: section headers, row titles, and values —
      the value (On/Off, a name, a size) must not be what disappears.
- [ ] Long explanatory footnotes wrap fully; none are cut at a fixed
      height. Honest API footnotes stay complete.
- [ ] Appearance, Gestures, privacy, and intelligence/Nodus cards:
      labels and state lines fit; toggles never overlap text.
- [ ] RTL: chevrons, toggles, sliders, and back navigation mirror
      correctly; sliders fill from the correct side.

### Moliboo surfaces

- [ ] Studio/marketplace cards: name, domain, and unlock/owned state
      survive Double-Length; a bonded Moliboo is never presented with
      a price-like label that only truncation made ambiguous.
- [ ] Moliboo home/world, memory, and presence/mode labels: mode names
      and care/goal lines wrap instead of clipping.
- [ ] Certificate/identity details: name, number, and dates stay exact
      and readable; nothing about identity is truncated silently.
- [ ] Chat with a Moliboo: composer, suggestion chips, and system lines
      hold up; Bounded String shows no concatenated greeting fragments.

## Cross-cutting checks

- [ ] `lineLimit(1)` sites are the truncation suspects. You do not need
      to visit all 385: visit the ones on the surfaces above, and treat
      "truncates but the meaning survives" as a pass.
- [ ] `Text(verbatim:)` review: verbatim is right for user content,
      handles, numbers, symbols, and already-formatted values. It is a
      bug when it carries English words that should be in the catalogue.
      At the head above, examples worth a look include
      `"\(counts.reduce(0, +)) this week"` and `"\(fresh) new"` (English
      plus a count, so also a plural problem), while counters, percents,
      day numbers, and separators like `/` and `·` are legitimate.
      Record offenders; fixing them is a separate slice.
- [ ] Dates, times, numbers, percents, file sizes, and currency come
      from locale-aware formatters, not string interpolation. Relative
      times and "x ago" strings go through the catalogue.
- [ ] Plurals: counts use catalogue plural variants, never
      `count == 1 ? "item" : "items"` in view code, and never a verbatim
      count-plus-noun. `LocalizationCatalogTests` is the existing guard;
      this pass just looks for what tests cannot see.
- [ ] Non-localised highlighting: any plain-English string that lights
      up on the surfaces above gets noted with its file if known.
- [ ] Accessibility labels: VoiceOver labels on icon-only controls are
      catalogue strings too, and still make sense when doubled.
- [ ] Nothing in the pass may invent content: pseudolanguage text is
      Xcode's transformation of real strings, and empty states must stay
      empty. No fake catalogue items, counts, or screenshots for QA.

## Informational static report (not a gate)

Counts and lists only; a bigger number is a prompt to look, never a
failure. From the repo root:

```sh
grep -rn "lineLimit(1)" ios/Modula --include="*.swift" | wc -l
grep -rn "Text(verbatim:" ios/Modula --include="*.swift"
grep -rn "layoutDirection, .leftToRight" ios/Modula --include="*.swift"
grep -rn "layoutDirection, .rightToLeft" ios/Modula --include="*.swift"
```

The forced-direction greps should keep returning only the justified
Product Hub physical-edge site (plus any future site that carries the
same kind of comment explaining why it is physical, not linguistic).

## Out of scope, deliberately

- No real locales, no translation files, no Crowdin, no Greenfield
  localisation work — that programme is separate.
- No CI job, simulator run, or merge rule comes out of this document.
- Builder/React Native pseudo-locale previews are a later Builder slice;
  contributions are not covered here.
- Fixes found by a pass land as their own reviewed slices with their own
  compile-check, not bundled into a QA document.
