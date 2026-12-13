# Downloadable themes — `modula.theme.1`

One strict `theme.json` per theme: semantic colour tokens only, both
schemes, no code, CSS, fonts, URLs, layout, navigation or assets. The
native consumer is `DownloadedThemeValidator` / `DownloadedThemeStore` in
`ios/Modula/DesignSystem/Tokens/ModulaColor.swift`; `scripts/validate-theme.mjs`
mirrors the rules for builders.

Tokens: `canvas`, `surface`, `elevated`, `textPrimary`, `textSecondary`,
`textSecondaryHighContrast`, `textTertiary` per scheme, plus one `accent` /
`onAccent`. Unknown keys reject the package. Success/warning/danger,
separators, Focus, verification, warnings, touch targets, Dynamic Type and
motion are the shell's and cannot be themed.

Validation (fail closed, on device): opaque `#RRGGBB`; light backgrounds
light, dark backgrounds dark; surfaces distinguishable; primary and
high-contrast secondary at least 7:1 and secondary/tertiary at least 4.5:1
against every background; accent at least 3:1 on every background, elevated
included; `onAccent` at least 4.5:1; en-GB strings required, Romanian
allowed. The shell's own colours are checked too, so a package cannot
swallow them: success/warning/danger (UIKit system colours, pinned per
scheme) are floored against every theme background at the built-in
canvases' own worst cases rounded up (light 1.8/1.8/2.9, dark 5/5/3 —
3:1 in light is unreachable, systemOrange is 2.20:1 on white), and the
shell separator is checked as the composite it draws.

First packages: North Sea, Ember, Violet Hour (all 1.0.0, validated).
They are package sources, not in the app bundle and not downloadable yet:
server theme distribution (registry category, validator, install plan),
the Product Hub install path, signing/publishing and device proof are
separate gates. Installing on device accepts only registry-verified bytes
with the exact digest and id/version. Installing never changes what is
drawn: an update to an installed theme waits until the person chooses it,
rollback keeps the previous release, revocation stops a release and falls
back to a built-in canvas, a damaged index fails closed without forgetting
revocations, and an account change purges installed themes behind a marker
so a failed delete cannot resurrect them.
