# Batch H — native UI honesty (draft, uncompiled)

> State note, 2026-12-16: Batch H (#852) was integrated in #853, Mac device build-for-testing succeeded on the exact integrated head, independent review 6364638491 said MERGE-READY, and #853 merged to main `00afc559adb39f8d234de039d72cc45bc36592f7`; tests were compiled, not run, and nothing was on Andrei's phone at that point. The draft and uncompiled wording below is the record as written at the time.

Code PR only. Base main `30ed3367c76660793a21facabe1771fc6bb3db1f` (the Batch G merge, verified live at start and again before the report). No Mac compile (instructed), no tests run, no simulator, no install, no merge, no server work, no own review. Nothing here is claimed fixed on a phone.

No changed file overlaps any open native PR checked live (#701, #816, #817, #822, #826–#832, #834–#840, #842–#844, and #851 which appeared during the batch). The QA-parked tracks (Home/composer/logo #834/#837, video player #835, identity View/Edit #836, E2EE #828, report routing #843, finds) were not touched; `MessagingStore.swift` (#828) was read for its contract only.

## Audit

695 production Swift files (693 `ios/Modula` + 2 Live Activities). Mechanical scans, then every candidate read in context:

- Empty button closures: 72 lines. All but 11 are `role: .cancel` dismissals. Of the 11: the story tray create button is gated on `onCreate != nil` (not a bug), Home "Default filter" is disabled, and the rest are parked previews (below).
- `.constant` bindings (13), disabled-true (1, an explained locked username in First Run), `EmptyView` destinations, optional-handler calls, `TODO`/`FIXME` (0), dummy/fake/mock wording (comments refusing fakes, no fake data found).
- `@AppStorage`: 162 declarations. The 44 keys that appear in only one file are local sort/filter/park state used in that file; no `settings.*` toggle was found without a reader in another file.
- Coming-soon surfaces: Premium creator rows are disabled with no chevron, Community soon-rows are non-button rows, Activity Moliboo empty state has a real primary action. Not fake.
- Silent empties: 9 `try? await … ?? []` sites. Suggested people and GUBIC achievements hide the section on failure (no false claim); New Group and Close Friends did make false claims, and are fixed here.
- Copy, string literals on non-comment lines: capital `Modula`/`MODULA` on 692 lines in 192 files; `profile(s)` on 440 lines in 97 files, most of which are API paths, identifiers, search aliases, or the Profiles assembly feature.

## Fixed

### A failure is not an empty state, and a refused write is not success

- **New group people** (`MessagingV3Views`): the initial load and search were `try? … ?? []`, so offline looked like nobody exists, with no spinner, error, empty text or retry. Now loading/searching, an error with Try again (retrying the search when a query is present), and distinct "No people to add yet." / "No people match that search." Cancellation never writes an error.
- **Group info** (`MessagingV3Views`): a failed or capability-refused load spun `ProgressView()` forever (`loadGroup` returns without an error when groups are not on the server). Now loading, then the reason with Try again. Save, role changes, remove, add and leave all discarded their `Bool`; they now show the store's error from that call (snapshotted, so a stale chat error or a guard refusal cannot be misreported) or a specific fallback. The typed handle is cleared only after the server accepts it.
- **Close Friends** (`StoryModels`, `StoryStickers`): `closeFriends()` returned `[]` on error or missing capability, so the sheet said "No Close Friends yet", enabled search and Save over a list it had never read. It now returns nil for unreadable, the sheet says the list has not been changed, offers Try again, and disables search and Save until a load succeeds. The best-effort post-save re-fetch keeps the saved list when the re-fetch fails.
- **Story quick reactions** (`StoryViews`): both writes were fire-and-forget, with a success haptic, local emoji and `reactedLocally = true` whatever happened, and the viewer never renders the store's `actionError`. The burst stays optimistic, but if neither the reaction nor the reply lands, the local emoji and reacted state are rolled back (guarded to the same story, so advancing mid-flight is not clobbered) and a flash says so. The heart button already rolled back silently; it now says so too, with the same same-story guard.
- **Reaction bar overflow** (`ModulaReactionBar`): truncated items alone drew a "More reactions" ellipsis calling a nil handler. No handler, no ellipsis. The one current caller passes a handler, so this is a component-contract fix, not a visible change today.

### Identity, not profile; modula, lowercase — bounded subset

Person-facing copy in the places a new person learns the vocabulary, plus identity surfaces outside the QA-parked files: First Run ("Your identity", identity photo, "Set up modula"), onboarding landing bubble, command registry ("Open My Identity", "Search modula"), settings registry (identity QR/visibility, plain brand mentions and compounds in that file), identity photo/strength/skeleton, sidebar close-identity and search, Creator "Identity views", Moliboo on Identity, mini-app report copy, Premium identity visitors/frame/plate, Family Centre public identity.

Ids, API paths, accessibility identifiers and search aliases/terms deliberately keep "profile", so old words still find the same places and no contract moves. After this subset: capital-brand string lines 692 → 675 (192 → 184 files), profile string lines 440 → 407 (97 → 88 files). Those counts include non-copy strings; see parked.

## Deliberately parked, with reasons

- **Full lowercase sweep**: the remaining 675 lines include file paths (`Modula/ModuleCache` etc.), `title == "Modula"` logic in `ShellAccessory` (#827), legal documents and `Info.plist` (#826/#843), App Intents, accessibility labels, and compounds whose other half sits in QA-parked files (e.g. modula Code in `ProfileView`). This needs one dedicated PR after the QA train lands, excluding paths/keys/comparisons, and Andrei's call on the iOS display name itself. A 184-file sweep tonight would conflict with every train.
- **Profiles assemblies stay Profiles**: `ProfileProfilesView` and friends are named arrangements of tabs/Board/settings, explicitly "a profile is a file", sitting beside Identities in the same menu. Renaming that feature to identity would be wrong without Andrei's word. Developer-only progression flags in the settings registry were also left.
- **QA/open-file previews**: `CallScreenPreview` Remind Me / Message / Flip are empty controls (`HomeTools`, #822/#827); the Settings catalogue buttons/chips are empty (`SettingsView`, #842). Both are preview/gallery surfaces in open files — flag for those tracks, not fixed here.
- **Story react button on own/unavailable stories**: still shown, tapping flashes the reason. Hiding it changes viewer layout, which is Andrei's QA call, so only the silent-failure half was fixed.
- **Hidden-on-error sections**: Activity suggested people, GUBIC achievements, sticker responses/chain and close-friends search return empty/hidden on failure without claiming emptiness. Worth an error affordance someday; not false copy today.
- Premium placeholder catalogue prices and coming-soon tiles are already labelled as such in the UI; no change.

## Tests and risk

No tests added, and none invented: the fixes are view-local state and a store optional whose only callers are the two updated sheet sites (checked across tests); a new test file would need a `project.pbxproj` edit, which open PRs also touch. No existing test asserts any changed copy string (checked), and the onboarding test does not name the renamed bubble.

Compile risks to watch at the Mac gate: `perform` in Group Info takes `@escaping @MainActor () async -> Bool` with an optional `@MainActor` onSuccess; conditional `await` inside `if` conditions in quick reactions; `if let onOverflow` shadowing in the reaction bar; ProgressView/Section shapes in Form and List. `git diff --check` clean; brace balance zero in every changed file (one pre-existing paren offset in a comment/string, unchanged from base); no swiftc on the VPS, so nothing was compiled.

Behaviour note: quick reactions now send the reaction and the reply in one task sequentially instead of two parallel tasks, so the "Sent" receipt can arrive one round trip later. Group Info shows its error as a red section at the top of the list.

## Owed

Mac compile-check of the exact head, fresh independent review verified live, Andrei on phone (offline New Group and Group Info, Close Friends with the server unreachable, a quick reaction that cannot land). Draft only.
