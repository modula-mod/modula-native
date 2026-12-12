# Find 39 — Alarm and sleep module: honest design, parked for the module wave

Status: DESIGN ONLY, parked. No module is built or published here; modules
start in the post-signer module wave, and this needs host capabilities that
do not exist in the module runtime today (alarm scheduling, a widget/Live
Activity surface, optional health read). Nothing in the app may advertise it
until those are real.

## Platform truth (checked 12 Dec 2026)

- Deployment target is iOS 18.0. AlarmKit is iOS 26+: with per-app
  authorisation (`NSAlarmKitUsageDescription`) the system presents real
  alarms that break through Silent mode and Focus, on Lock Screen / Dynamic
  Island / StandBy / paired Watch; countdowns need a widget-extension Live
  Activity. The system Stop button always exists and cannot be removed.
- Before iOS 26 a third-party app has only notifications: sounds under 30
  seconds, silenced by Silent mode and by Focus unless allowed. Critical
  alerts need a special Apple entitlement and are not for wake-up alarms.
  So a pre-26 "alarm" would be a reminder that can silently not ring.
  Calling that an alarm would be false, and someone could miss work on it.

## Decision proposed

1. iOS 26+: AlarmKit alarms only, authorisation asked at first alarm with a
   plain explanation; denied state shows recovery, schedules nothing.
2. iOS 18-25: no alarm feature. At most an explicitly named "reminder"
   whose copy says Silent/Focus can mute it — recommended: ship nothing
   there rather than a wake-up promise the platform cannot keep.
3. The gamified dismiss (memory game) can never gate stopping: system Stop
   always works, and in-app there is always a large accessible Dismiss
   (VoiceOver, Switch Control, large text, no time pressure, no colour-only
   cues). The game is an optional post-stop wake-up activity the user chose,
   skippable every time.
4. Sleep graph only from real, consented data (HealthKit sleep samples the
   user granted, or the user's own logged bed/wake times, labelled as such).
   No inferred stages from phone use, no medical claims, no diagnosis,
   score or advice wording; gaps shown as gaps.
5. Privacy: alarm titles are visible on a locked screen and Watch, so
   default titles are generic; sleep data stays on device unless the user
   explicitly syncs it; delete deletes.
6. Module shape: RN contribution UI per Forge doctrine, but AlarmKit,
   Live Activity and HealthKit must be host-bridged capabilities with
   declared permissions — that bridge design is the real prerequisite, and
   it belongs to the module wave, not to this find.

## Acceptance when built

Silent on, Focus on, app closed, phone locked: alarm rings (iOS 26 device);
denied authorisation schedules nothing; Stop always available; game never
blocks dismiss; no data, no graph.
