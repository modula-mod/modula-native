# Find 56 — accessibility audit (12 Dec 2026, main 89e86a02)

Code audit only: no build, no device, no Accessibility Inspector run, so
nothing here claims HIG compliance. Shell files in open PR #618 (tab bar,
accessory bar, sidebar, spatial surfaces, RootView, glass) were read but not
touched; their items are listed at the end for after it lands.

## Numbers (ios/Modula, this head)

- 1,250 accessibilityLabel sites; labelling is the house style, not an afterthought.
- 757 fixed-size system fonts. Most are not body text: mascot/costume art drawn
  at a fraction of the character size, glyphs inside fixed chrome, emoji and
  sticker cells, badge numerals. A blanket conversion would break art; the
  honest remainder is chrome glyphs, which the Large Content Viewer covers.
- 23 ScaledMetric sites; shared button, form field and text already scale.
- Large Content Viewer: 4 sites before this PR, all in the shell accessory.

## Already right (verified, not rebuilt)

- ModulaSegmentedControl never truncates: ViewThatFits falls back to a
  scrolling row, labels are fixed-size horizontally, real buttons with
  selected traits and badge values.
- ModulaButton/ModulaFormField: ScaledMetric heights, 44 pt floor, wrapping.
- Post more menu, calls frequent tile, formatting tools, profile icon pills,
  tab-icon picker: all labelled (a heuristic scan flagged them; reading the
  code cleared them).
- ModulaInfoRow text wraps vertically with a minimum, not fixed, height.

## Fixed in this PR

- Large Content Viewer on the shared icon-only controls: ModulaIconButton,
  ModulaCloseButton, ModulaChromeIconButton, FloatingHeroButton and segmented
  segments. The floating chrome caps Dynamic Type at AX3, so this is how an
  AX5 user reads an icon without VoiceOver.
- Segmented target grows to 44 pt at accessibility sizes (36/32 pt resting
  chrome unchanged).
- Unlabelled icon buttons: Missions close/new, Nodus Knowledge add menu,
  composer tip dismiss (also a caption-sized target; now the canonical
  inline close button with a 44 pt target).
- ModulaInfoRow decorative symbol hidden from the combined element.

## Deferred, with reasons

1. Shell (#618 files): tab/accessory bars cap Dynamic Type at large in two
   accessory surfaces and the acting-as pill is a fixed 28 pt; needs the same
   Large Content Viewer pass plus an AX5 phone check after #618 merges.
2. Icon-only floating pill (messages jump-to-latest when nothing is unseen):
   the component has no label parameter and its only icon-only caller is in
   MessagesViews, busy in #615. Add an explicit accessibility title there.
3. Formatting tool buttons are 36x32 (32x28 embedded) and the compact
   floating pill is a deliberate 36 pt; growing them changes composer and
   chat geometry, so that is a phone-feel decision, not a blind edit.
4. Board widgets and Home tools use minimumScaleFactor down to 0.4-0.5 on
   one-line text; at AX5 those cards need a restack design, and Home files
   are busy in #623.
5. Contrast, Reduce Transparency and VoiceOver order cannot be audited from
   source honestly; owed on device.

## Find 53 note

Scroll transitions already exist in the shared effect kit (vertical and
horizontal card transitions, Reels, calls strip, PDF carousel) plus
visualEffect hero parallax in Profile. Adding Hub/Gubic parallax unmeasured,
with Hub and Gubic files busy in open PRs and no build allowed tonight,
would be exactly the novelty the find warns about. Not built.
