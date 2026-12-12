# Find 43 — Interruptible springs audit (non-shell panels and sheets)

12 Dec 2026, against main 89e86a02. Shell-owned chrome (sidebar, tab bar,
edge picker, spatial surfaces, pull actions) excluded by brief. Report only:
no motion was retuned blind overnight, because velocity feel needs a device.

Rule: fluid interactions are interactive and interruptible; a spring that
re-targets the same property preserves velocity, a fixed ease does not, and
a GestureState that resets with no animation snaps. Reduce Motion always wins.

## Already right

- System sheets (`ModulaSheet`): the OS owns presentation, detents and drag
  velocity. Correctly no home-made sheet physics; the file says so.
- `ModulaMotion` standard/expressive: springs for presentation/morph,
  interactiveSpring for interactiveGesture; reduced policy shortens and
  callers must also swap movement for opacity.
- Slide-to-confirm and pull-to-reveal: drag progress re-targeted through
  ModulaMotion, reduced gets none.
- Media viewer zoomed pan: predicted end translation feeds momentum into a
  spring, clamped; dismiss uses translation OR fling prediction.
- Context menu / island banner: ModulaMotion springs; island dismiss reads
  predicted translation, not distance alone.
- Composer tray paging: system paging scroll (real velocity), indicator
  follows continuous progress.

## Gaps, in priority order

1. `ModulaComposer.motion` and `collapseAnimation` are fixed easeOut 0.2s
   for tray open/close, collapse, attachments, reply and suggestions.
   Re-tapping mid-flight restarts an ease instead of carrying velocity, and
   the tray drag-down close (GestureState offset, threshold/prediction on
   end) hands off to that ease. Fix on device: one interactive spring for
   tray/collapse, keep short ease only for opacity. Shared with chat, so it
   must be tuned once, with chat and comments both checked.
2. `ModulaOverlayHost` dismiss drag: GestureState offset with no animation
   on reset (snap-back), dismissal by distance only (110pt, no predicted
   translation), drag follows any direction for a bottom overlay. Only used
   by the Settings catalog today, so low user impact, but it is the shared
   host future panels will copy. Fix before first real consumer.
3. `ModulaMorphSheetHost`: morph spring is right, but there is no drag to
   dismiss at all (tap outside / accessibility action only). Catalog-only
   today; add velocity-aware drag with the first real consumer.
4. Media viewer unzoomed pull and video pull: GestureState resets unanimated
   when the threshold is missed, so the image snaps back instead of springing.
   Dismiss decision itself is velocity-aware.
5. Calm motion personality returns easeOut for every role, so Calm loses
   velocity preservation everywhere by design. A low-bounce, well-damped
   spring would be calm AND interruptible; needs Andrei's eye, not a blind swap.
6. Scattered fixed eases on panel-ish state (comment media stage easeOut
   0.22, tray tile stagger easeOut, some sheet content transitions). Each is
   small; together they are why panels can feel stepped next to system sheets.
   Migrate opportunistically to ModulaMotion roles, do not do a blind sweep.
7. Live comments: insertion transition move+opacity with a bare
   withAnimation on scroll, no Reduce Motion check at that call site.
   Check on device; likely a one-line gate.

## Measurement owed

Older-device frame check for tray + keyboard + glass together, and a
mid-flight interruption pass (open/close spam, drag reversal) on Andrei's
phone. No numbers are claimed here; none were measured overnight.
