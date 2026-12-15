import XCTest
@testable import Modula

/// X-UI interaction foundation (11 Dec 2026): pure maths and gates only, in
/// the `HapticGate` style. No audio hardware, no snapshots — how the primitives
/// feel is Andrei's phone check, what they decide is tested here.
final class ModulaInteractionFoundationTests: XCTestCase {

    // MARK: - Feedback gate

    func testInterfaceSoundsOffSilencesEveryCue() {
        for cue in ModulaCue.allCases {
            XCTAssertFalse(ModulaFeedbackGate.shouldSound(cue: cue, enabled: false,
                                                           voiceOver: false,
                                                           secondsSinceLastTick: nil), "\(cue)")
        }
    }

    func testVoiceOverSilencesEveryCue() {
        for cue in ModulaCue.allCases {
            XCTAssertFalse(ModulaFeedbackGate.shouldSound(cue: cue, enabled: true,
                                                           voiceOver: true,
                                                           secondsSinceLastTick: nil), "\(cue)")
        }
    }

    func testTickIsRateLimitedAndOtherCuesAreNot() {
        XCTAssertTrue(ModulaFeedbackGate.shouldSound(cue: .tick, enabled: true, voiceOver: false,
                                                      secondsSinceLastTick: nil))
        XCTAssertFalse(ModulaFeedbackGate.shouldSound(cue: .tick, enabled: true, voiceOver: false,
                                                       secondsSinceLastTick: 0.039))
        XCTAssertTrue(ModulaFeedbackGate.shouldSound(cue: .tick, enabled: true, voiceOver: false,
                                                      secondsSinceLastTick: 0.04))
        // A tick a moment ago never swallows a completion or an error.
        for cue in ModulaCue.allCases where cue != .tick {
            XCTAssertTrue(ModulaFeedbackGate.shouldSound(cue: cue, enabled: true, voiceOver: false,
                                                          secondsSinceLastTick: 0), "\(cue)")
        }
    }

    func testEveryCueHasAHaptic() {
        XCTAssertEqual(ModulaCue.tick.haptic, .selection)
        XCTAssertEqual(ModulaCue.open.haptic, .contextOpen)
        XCTAssertEqual(ModulaCue.complete.haptic, .success)
        XCTAssertEqual(ModulaCue.error.haptic, .failure)
        // Total: every case resolves, so a new cue cannot ship sound-only.
        XCTAssertEqual(ModulaCue.allCases.count, 7)
        for cue in ModulaCue.allCases { XCTAssertFalse(cue.haptic.rawValue.isEmpty) }
    }

    func testCueToneTableStaysWithinGainAndDurationCaps() {
        for cue in ModulaCue.allCases {
            XCTAssertFalse(cue.tones.isEmpty, "\(cue)")
            for tone in cue.tones {
                XCTAssertLessThanOrEqual(tone.gain, 0.3, "\(cue)")
                XCTAssertGreaterThan(tone.dur, 0, "\(cue)")
            }
            let total = cue.tones.reduce(0) { $0 + $1.dur } + ModulaSoundSynthesiser.tail
            XCTAssertLessThanOrEqual(total, 0.35, "\(cue) runs \(total) s")
        }
    }

    // MARK: - Slide to confirm

    func testSlideCommitsOnlyAtOrPastTheThreshold() {
        XCTAssertFalse(ModulaSlideConfirmMath.commits(progress: 0))
        XCTAssertFalse(ModulaSlideConfirmMath.commits(progress: 0.79))
        XCTAssertTrue(ModulaSlideConfirmMath.commits(progress: 0.8))
        XCTAssertTrue(ModulaSlideConfirmMath.commits(progress: 1))
    }

    func testDraggingBackCancels() {
        // Past the threshold mid-drag, back below it before release: the
        // release progress is the only thing judged.
        var progress = ModulaSlideConfirmMath.clamped(0.95)
        XCTAssertTrue(ModulaSlideConfirmMath.commits(progress: progress))
        progress = ModulaSlideConfirmMath.clamped(0.4)
        XCTAssertFalse(ModulaSlideConfirmMath.commits(progress: progress))
    }

    func testSlideDetentsCrossedBothWays() {
        XCTAssertEqual(ModulaSlideConfirmMath.detentsCrossed(from: 0, to: 0.2), 0)
        XCTAssertEqual(ModulaSlideConfirmMath.detentsCrossed(from: 0.2, to: 0.25), 1)
        XCTAssertEqual(ModulaSlideConfirmMath.detentsCrossed(from: 0.2, to: 0.6), 2)
        XCTAssertEqual(ModulaSlideConfirmMath.detentsCrossed(from: 0, to: 1), 3)
        XCTAssertEqual(ModulaSlideConfirmMath.detentsCrossed(from: 0.6, to: 0.2), 2)
        XCTAssertEqual(ModulaSlideConfirmMath.detentsCrossed(from: 0.5, to: 0.5), 0)
    }

    func testSlideProgressClamps() {
        XCTAssertEqual(ModulaSlideConfirmMath.clamped(-0.3), 0)
        XCTAssertEqual(ModulaSlideConfirmMath.clamped(1.4), 1)
    }

    // MARK: - Pull to reveal

    func testPullRevealDragThresholds() {
        XCTAssertEqual(ModulaPullRevealMath.revealed(afterDrag: 24, currently: false), true)
        XCTAssertEqual(ModulaPullRevealMath.revealed(afterDrag: -24, currently: true), false)
        XCTAssertNil(ModulaPullRevealMath.revealed(afterDrag: 23, currently: false))
        XCTAssertNil(ModulaPullRevealMath.revealed(afterDrag: -23, currently: true))
        // Pulling down an open card, or up a closed one, changes nothing.
        XCTAssertNil(ModulaPullRevealMath.revealed(afterDrag: 80, currently: true))
        XCTAssertNil(ModulaPullRevealMath.revealed(afterDrag: -80, currently: false))
    }

    // MARK: - Scroll-linked tabs

    func testIndicatorProgressExactAtPageBoundaries() {
        XCTAssertEqual(ModulaTabIndicatorMath.progress(offset: 0, pageWidth: 390, count: 4), 0)
        XCTAssertEqual(ModulaTabIndicatorMath.progress(offset: 390, pageWidth: 390, count: 4), 1)
        XCTAssertEqual(ModulaTabIndicatorMath.progress(offset: 780, pageWidth: 390, count: 4), 2)
        XCTAssertEqual(ModulaTabIndicatorMath.progress(offset: 1170, pageWidth: 390, count: 4), 3)
        XCTAssertEqual(ModulaTabIndicatorMath.progress(offset: 195, pageWidth: 390, count: 4), 0.5)
    }

    func testIndicatorProgressClampedAtBothEnds() {
        // Rubber-banding never drags the indicator off the track.
        XCTAssertEqual(ModulaTabIndicatorMath.progress(offset: -120, pageWidth: 390, count: 4), 0)
        XCTAssertEqual(ModulaTabIndicatorMath.progress(offset: 1500, pageWidth: 390, count: 4), 3)
        XCTAssertEqual(ModulaTabIndicatorMath.progress(offset: 100, pageWidth: 0, count: 4), 0)
        XCTAssertEqual(ModulaTabIndicatorMath.progress(offset: 100, pageWidth: 390, count: 1), 0)
        XCTAssertEqual(ModulaTabIndicatorMath.progress(offset: 100, pageWidth: 390, count: 0), 0)
    }

    func testIndicatorXTracksProgress() {
        XCTAssertEqual(ModulaTabIndicatorMath.indicatorX(progress: 0, tabWidth: 90), 0)
        XCTAssertEqual(ModulaTabIndicatorMath.indicatorX(progress: 0.5, tabWidth: 90), 45)
        XCTAssertEqual(ModulaTabIndicatorMath.indicatorX(progress: 3, tabWidth: 90), 270)
    }

    func testTabPositionCrossesDisabledTabsWithoutSettlingOnThem() {
        // Tabs 0, 2 and 3 are pages; tab 1 is disabled.
        let enabled = [0, 2, 3]
        XCTAssertEqual(ModulaTabIndicatorMath.tabPosition(progress: 0, enabledTabIndices: enabled), 0)
        // Half way through the first swipe the indicator is over the disabled
        // tab in transit, and settles exactly on the next enabled one.
        XCTAssertEqual(ModulaTabIndicatorMath.tabPosition(progress: 0.5, enabledTabIndices: enabled), 1)
        XCTAssertEqual(ModulaTabIndicatorMath.tabPosition(progress: 1, enabledTabIndices: enabled), 2)
        XCTAssertEqual(ModulaTabIndicatorMath.tabPosition(progress: 1.5, enabledTabIndices: enabled), 2.5)
        XCTAssertEqual(ModulaTabIndicatorMath.tabPosition(progress: 2, enabledTabIndices: enabled), 3)
        // Clamped, a lone enabled tab, and none at all.
        XCTAssertEqual(ModulaTabIndicatorMath.tabPosition(progress: -1, enabledTabIndices: enabled), 0)
        XCTAssertEqual(ModulaTabIndicatorMath.tabPosition(progress: 9, enabledTabIndices: enabled), 3)
        XCTAssertEqual(ModulaTabIndicatorMath.tabPosition(progress: 0, enabledTabIndices: [2]), 2)
        XCTAssertEqual(ModulaTabIndicatorMath.tabPosition(progress: 0, enabledTabIndices: []), 0)
        // All enabled is the identity the bar had before disabled pages left.
        XCTAssertEqual(ModulaTabIndicatorMath.tabPosition(progress: 1.5, enabledTabIndices: [0, 1, 2, 3]), 1.5)
    }

    func testResolvedSelectionHonoursDisabledTabs() {
        func item(_ id: String, enabled: Bool = true) -> ModulaTabItem<String> {
            ModulaTabItem(id: id, title: id, isEnabled: enabled)
        }
        let items = [item("a"), item("b", enabled: false), item("c"), item("d", enabled: false)]
        // An enabled selection stays, wherever it came from.
        XCTAssertEqual(ModulaTabIndicatorMath.resolvedSelection("c", in: items), "c")
        // A disabled selection resolves to the nearest enabled tab, the
        // earlier of two equally near; a disabled last tab falls back inward.
        XCTAssertEqual(ModulaTabIndicatorMath.resolvedSelection("b", in: items), "a")
        XCTAssertEqual(ModulaTabIndicatorMath.resolvedSelection("d", in: items), "c")
        // A vanished selection takes the first enabled tab.
        XCTAssertEqual(ModulaTabIndicatorMath.resolvedSelection("gone", in: items), "a")
        XCTAssertEqual(ModulaTabIndicatorMath.resolvedSelection("gone", in: [item("a", enabled: false), item("b")]), "b")
        // Nothing enabled resolves to nil, so the caller's binding is left alone.
        XCTAssertNil(ModulaTabIndicatorMath.resolvedSelection("a", in: [item("a", enabled: false)]))
        XCTAssertNil(ModulaTabIndicatorMath.resolvedSelection("a", in: [ModulaTabItem<String>]()))
    }

    func testBadgeAccessibilityValueMatchesSegmentedControl() {
        XCTAssertEqual(ModulaTabIndicatorMath.badgeAccessibilityValue(count: 3), "3 new")
        XCTAssertEqual(ModulaTabIndicatorMath.badgeAccessibilityValue(count: 0), "0 new")
        XCTAssertEqual(ModulaTabIndicatorMath.badgeAccessibilityValue(count: nil), "")
    }

    // MARK: - Find 51: App Intents

    func testAppIntentRoutesAreOpenOnlyRealDestinations() {
        XCTAssertEqual(ModulaAppIntentBridge.route(for: "open.product-hub", parameter: nil), .productHub(.featured))
        XCTAssertEqual(ModulaAppIntentBridge.route(for: "open.installed-modules", parameter: nil),
                       .productHub(.collection(.installed)))
        XCTAssertEqual(ModulaAppIntentBridge.route(for: "open.moliboo-world", parameter: nil), MolibooWorldEntry.route)
        XCTAssertEqual(ModulaAppIntentBridge.route(for: "open.in-mail", parameter: nil), .messages(.inMail(.inbox)))
        // Nothing that sends, captures or writes presence is routable.
        for id in ["send.message", "capture.note", "capture.task", "set.focus", "ask.moliboo", "open.gubic"] {
            XCTAssertNil(ModulaAppIntentBridge.route(for: id, parameter: nil), id)
        }
    }

    func testAppIntentSearchQueryIsTrimmedCappedAndEmptyIsNil() {
        XCTAssertNil(ModulaAppIntentBridge.normalizedSearchQuery(nil))
        XCTAssertNil(ModulaAppIntentBridge.normalizedSearchQuery("   \n "))
        XCTAssertEqual(ModulaAppIntentBridge.normalizedSearchQuery("  vault  "), "vault")
        XCTAssertEqual(ModulaAppIntentBridge.normalizedSearchQuery(String(repeating: "a", count: 500))?.count, 200)
        XCTAssertEqual(ModulaAppIntentBridge.route(for: "search.modula", parameter: "  "),
                       .search(.root(nil)))
    }

    @MainActor
    func testIntentInboxExpiresAndClearsOnAccountChange() {
        let start = Date(timeIntervalSince1970: 1_000_000)
        ModulaIntentInbox.deliver(.search(.root("private query")), now: start)
        XCTAssertEqual(ModulaIntentInbox.take(now: start.addingTimeInterval(60)), .search(.root("private query")))
        XCTAssertNil(ModulaIntentInbox.take(now: start), "taken once")

        ModulaIntentInbox.deliver(.messages(.inbox), now: start)
        XCTAssertNil(ModulaIntentInbox.take(now: start.addingTimeInterval(ModulaIntentInbox.lifetime + 1)),
                     "a stale route never fires on a later open")
        XCTAssertNil(ModulaIntentInbox.pending, "expiry drops it, not just refuses it")

        ModulaIntentInbox.deliver(.drafts(.root), now: start)
        ModulaIntentInbox.clear()
        XCTAssertNil(ModulaIntentInbox.take(now: start), "sign-out clears the previous account route")
    }

    // MARK: - Find 56: accessibility sizes

    func testSegmentedTargetGrowsAtAccessibilitySizes() {
        XCTAssertEqual(ModulaSegmentedControl<String>.minimumHeight(compact: false, accessibilitySize: false), 36)
        XCTAssertEqual(ModulaSegmentedControl<String>.minimumHeight(compact: true, accessibilitySize: false), 32)
        XCTAssertEqual(ModulaSegmentedControl<String>.minimumHeight(compact: false, accessibilitySize: true), 44)
        XCTAssertEqual(ModulaSegmentedControl<String>.minimumHeight(compact: true, accessibilitySize: true), 44)
    }

    @MainActor func testSegmentedControlDefaultsToRowWithItsOwnHaptic() {
        let control = ModulaSegmentedControl("Tabs", selection: .constant("a"), segments: [("a", "A"), ("b", "B")])
        XCTAssertFalse(control.isStacked, "The row is the default for every existing caller")
        XCTAssertTrue(control.playsSelectionHaptic, "The control's own tick is the default")
    }

    @MainActor func testStackedAndHapticOptOutsKeepSegmentsSelectionAndTrack() {
        // The Accessories header at accessibility sizes: stacked so no
        // context scrolls away, and the bar owns the gated haptic.
        let control = ModulaSegmentedControl("Tabs", selection: .constant("a"),
                                             segments: [("a", "A"), ("b", "B")])
            .stacked().withoutSelectionHaptic()
        XCTAssertTrue(control.isStacked)
        XCTAssertFalse(control.playsSelectionHaptic)
        XCTAssertTrue(control.showsTrack)
        XCTAssertEqual(control.segments.map(\.id), ["a", "b"])
        XCTAssertEqual(control.selection, "a")
    }

    // MARK: - Find 81: composed haptic textures

    func testEveryTextureIsShortBoundedAndOrdered() {
        for texture in ModulaHapticTexture.allCases {
            XCTAssertFalse(texture.spec.isEmpty, "\(texture)")
            XCTAssertLessThanOrEqual(texture.totalDuration, 0.4, "\(texture) is punctuation, not vibration")
            XCTAssertEqual(texture.spec.map(\.time), texture.spec.map(\.time).sorted(), "\(texture)")
            for event in texture.spec {
                XCTAssertTrue((0...1).contains(event.intensity), "\(texture)")
                XCTAssertTrue((0...1).contains(event.sharpness), "\(texture)")
                XCTAssertGreaterThanOrEqual(event.duration, 0, "\(texture)")
            }
        }
    }

    func testInstallAndPackTexturesComposeTransientAndContinuous() {
        for texture in [ModulaHapticTexture.installComplete, .packTear] {
            XCTAssertTrue(texture.spec.contains { $0.duration > 0 }, "\(texture) has a continuous event")
            XCTAssertTrue(texture.spec.contains { $0.duration == 0 }, "\(texture) has a transient")
        }
    }

    // MARK: - Find 76: voice transcript cache naming and account reset

    func testTranscriptCacheNameNeverCarriesTheAttachmentID() {
        let name = MessageVoiceTranscripts.cacheFileName("att/../private-123")
        XCTAssertFalse(name.contains("private"))
        XCTAssertFalse(name.contains("/"))
        XCTAssertEqual(name, MessageVoiceTranscripts.cacheFileName("att/../private-123"))
        XCTAssertNotEqual(name, MessageVoiceTranscripts.cacheFileName("att/other"))
    }

    @MainActor
    func testTranscriptResetDropsMemoryOnAccountChange() {
        let transcripts = MessageVoiceTranscripts()
        transcripts.expanded.insert("a")
        transcripts.resetForAccountChange()
        XCTAssertTrue(transcripts.expanded.isEmpty)
        XCTAssertTrue(transcripts.phases.isEmpty)
    }

    // MARK: - Find 82: list copy is not authority

    func testStaleDetailWaitsExceptLocallyRunnablePlay() {
        XCTAssertEqual(GubicDetailActionGate.primary(authoritative: false, isRunnable: false, availability: "available"), .waiting)
        XCTAssertEqual(GubicDetailActionGate.primary(authoritative: false, isRunnable: false, availability: "unavailable"), .waiting,
                       "a stale copy does not even declare unavailability")
        XCTAssertEqual(GubicDetailActionGate.primary(authoritative: false, isRunnable: true, availability: "available"), .play)
    }

    func testAuthoritativeDetailDecides() {
        XCTAssertEqual(GubicDetailActionGate.primary(authoritative: true, isRunnable: false, availability: "available"), .installOrManage)
        XCTAssertEqual(GubicDetailActionGate.primary(authoritative: true, isRunnable: true, availability: "available"), .play)
        XCTAssertEqual(GubicDetailActionGate.primary(authoritative: true, isRunnable: true, availability: "unavailable"), .unavailable)
    }
}


// MARK: - Find 247: one keyboard shortcut registry

/// Pure registry rules only. Whether a hardware keyboard really
/// delivers a chord to the focused surface is Andrei's device check;
/// what the registry claims, suppresses and lists is pinned here.
final class ModulaShortcutRegistryTests: XCTestCase {
    private let tabs = ["Home", "Discover", "Modules", "Activity", "Identity"]
    private let filters = ["All", "Unread", "Pinned", "Groups"]

    func testIDsAreUniqueAndNoScopeRegistersAChordTwice() {
        let all = ModulaShortcutRegistry.entries(tabTitles: tabs, filterTitles: filters)
        XCTAssertEqual(Set(all.map(\.id)).count, all.count)
        for scope in ModulaShortcutScope.allCases {
            let scoped = all.filter { $0.scope == scope }
            XCTAssertEqual(Set(scoped.map(\.chord)).count, scoped.count, "\(scope)")
        }
    }

    func testInboxAndChatClaimNoChordInCommon() {
        // The iPad split view shows both at once, so a shared chord
        // would be the old focus accident back again.
        let inbox = ModulaShortcutRegistry.claimedChords(activeScopes: [.chatsInbox])
        let chat = ModulaShortcutRegistry.claimedChords(activeScopes: [.chat])
        XCTAssertTrue(inbox.isDisjoint(with: chat))
    }

    func testContextClaimSuppressesGlobalChord() {
        let search = ModulaShortcutRegistry.search
        let create = ModulaShortcutRegistry.create
        XCTAssertFalse(ModulaShortcutRegistry.isSuppressed(search, activeScopes: []))
        XCTAssertFalse(ModulaShortcutRegistry.isSuppressed(create, activeScopes: []))
        XCTAssertTrue(ModulaShortcutRegistry.isSuppressed(search, activeScopes: [.chat]),
                      "a registered chat claim suppresses global ⌘F")
        XCTAssertTrue(ModulaShortcutRegistry.isSuppressed(search, activeScopes: [.browser]),
                      "a registered browser claim suppresses global ⌘F")
        XCTAssertTrue(ModulaShortcutRegistry.isSuppressed(create, activeScopes: [.chatsInbox]),
                      "⌘N is New Message in Chats")
        XCTAssertFalse(ModulaShortcutRegistry.isSuppressed(create, activeScopes: [.chat]),
                       "a chat does not claim ⌘N, so Create still applies")
        XCTAssertFalse(ModulaShortcutRegistry.isSuppressed(
            ModulaShortcutRegistry.commandCentre,
            activeScopes: [.browser, .chatsInbox, .chat]), "⌘K is never claimed")
        // Context entries themselves are never suppressed.
        XCTAssertFalse(ModulaShortcutRegistry.isSuppressed(
            ModulaShortcutRegistry.chatFind, activeScopes: [.browser, .chat]))
    }

    func testTabsKeepCommandDigitsAndFiltersMovedToOption() throws {
        let tab = try XCTUnwrap(ModulaShortcutRegistry.tab(index: 0, title: "Home"))
        let filter = try XCTUnwrap(ModulaShortcutRegistry.inboxFilter(index: 0, title: "All"))
        XCTAssertEqual(tab.chord.display, "⌘1")
        XCTAssertEqual(filter.chord.display, "⌥⌘1")
        XCTAssertFalse(ModulaShortcutRegistry.isSuppressed(tab, activeScopes: [.chatsInbox]),
                       "the inbox no longer takes the tab chord")
        XCTAssertNil(ModulaShortcutRegistry.tab(index: 9, title: "Tenth"),
                     "no single-digit chord past nine — and no Character(10) trap")
        XCTAssertNil(ModulaShortcutRegistry.inboxFilter(index: 4, title: "Fifth"))
    }

    func testRegistrationRouteSelectedByReportedIdiom() throws {
        for entry in [ModulaShortcutRegistry.commandCentre,
                      ModulaShortcutRegistry.create,
                      ModulaShortcutRegistry.search] {
            XCTAssertEqual(ModulaShortcutRegistry.registration(for: entry, isPad: true), .sceneCommands)
            XCTAssertEqual(ModulaShortcutRegistry.registration(for: entry, isPad: false), .rootKeyHandler)
        }
        let tab = try XCTUnwrap(ModulaShortcutRegistry.tab(index: 0, title: "Home"))
        XCTAssertEqual(ModulaShortcutRegistry.registration(for: tab, isPad: true), .sceneCommands)
        XCTAssertEqual(ModulaShortcutRegistry.registration(for: tab, isPad: false), .none,
                       "tab chords take the .pad Commands route only")
        XCTAssertEqual(ModulaShortcutRegistry.registration(for: ModulaShortcutRegistry.chatFind, isPad: true), .contextView)
        XCTAssertEqual(ModulaShortcutRegistry.registration(for: ModulaShortcutRegistry.chatFind, isPad: false), .contextView)
    }

    func testSettingsListIsTheRegistryForTheReportedIdiom() {
        let pad = ModulaShortcutRegistry.listedEntries(tabTitles: tabs, filterTitles: filters, isPad: true)
        let phone = ModulaShortcutRegistry.listedEntries(tabTitles: tabs, filterTitles: filters, isPad: false)
        XCTAssertTrue(pad.contains { $0.id == "global.tab.1" && $0.title == "Home" })
        XCTAssertTrue(pad.contains { $0.id == "chats.filter.2" && $0.title == "Unread" })
        XCTAssertFalse(phone.contains { $0.id.hasPrefix("global.tab.") },
                       "a phone-idiom list has no tab chords")
        XCTAssertFalse(phone.contains { $0.id == "global.settings" })
        XCTAssertTrue(phone.contains { $0.id == "global.search" })
        XCTAssertTrue(phone.contains { $0.id == "chat.find" })
        XCTAssertTrue(Set(phone.map(\.id)).isSubset(of: Set(pad.map(\.id))))
    }

    func testNoTextEditingOrDestructiveChord() {
        let all = ModulaShortcutRegistry.entries(tabTitles: tabs, filterTitles: filters)
        let editing = Set(["c", "v", "x", "z", "a"].map {
            ModulaShortcutChord(key: .character(Character($0)), modifiers: [.command])
        })
        XCTAssertTrue(Set(all.map(\.chord)).isDisjoint(with: editing),
                      "⌘C/⌘V/⌘X/⌘Z/⌘A stay iOS's")
        for entry in all {
            for word in ["delete", "remove", "pay", "publish", "password", "sign-out", "block"] {
                XCTAssertFalse(entry.id.contains(word), "\(entry.id)")
                XCTAssertFalse(entry.title.lowercased().contains(word), "\(entry.title)")
            }
        }
    }

    func testChordDisplay() {
        XCTAssertEqual(ModulaShortcutRegistry.profile.chord.display, "⇧⌘P")
        XCTAssertEqual(ModulaShortcutRegistry.chatCancel.chord.display, "Esc")
        XCTAssertEqual(ModulaShortcutRegistry.chatSend.chord.display, "⌘↩")
        XCTAssertEqual(ModulaShortcutRegistry.settings.chord.display, "⌘,")
    }

    @MainActor
    func testContextTokensDoNotClearEachOther() {
        let store = ModulaKeyboardContextStore()
        let first = UUID(), second = UUID()
        store.register(first, scope: .chat)
        store.register(second, scope: .chat)
        store.unregister(first)
        XCTAssertEqual(store.activeScopes, [.chat],
                       "one chat leaving does not drop the other's claim")
        store.unregister(second)
        XCTAssertTrue(store.activeScopes.isEmpty)
    }
}

/// X finds 440 / 442 / 444 (15 Dec 2026): the sentence rendered from
/// filter state, the hold maths, and the circle canvas packing — pure
/// decisions only, in the style above.
final class X440442444Tests: XCTestCase {

    // MARK: - 440 sentence

    func testNoQueryNoSentence() {
        XCTAssertNil(SearchFilterSentence.sentence(query: "", scopeID: "all", scopeTitle: "All",
                                                    includesModules: true, peopleFirst: false))
        XCTAssertNil(SearchFilterSentence.sentence(query: "   ", scopeID: "posts", scopeTitle: "Posts",
                                                    includesModules: false, peopleFirst: true))
    }

    func testDefaultsEarnNoClause() {
        XCTAssertEqual(
            SearchFilterSentence.sentence(query: "design", scopeID: "all", scopeTitle: "All",
                                          includesModules: true, peopleFirst: false),
            "Everything matching “design”.")
    }

    func testAllScopePreferencesAreNamedOnlyWhenTheyChangeAnything() {
        XCTAssertEqual(
            SearchFilterSentence.sentence(query: "design", scopeID: "all", scopeTitle: "All",
                                          includesModules: false, peopleFirst: true),
            "Everything matching “design”, without modules, people first.")
        // Outside All the preferences change nothing, so they are not claimed.
        XCTAssertEqual(
            SearchFilterSentence.sentence(query: "design", scopeID: "posts", scopeTitle: "Posts",
                                          includesModules: false, peopleFirst: true),
            "Posts matching “design”.")
    }

    func testShortcutReadsAsTheSearchItReallyIs() {
        XCTAssertEqual(
            SearchFilterSentence.sentence(query: "@ann", scopeID: "people", scopeTitle: "People",
                                          includesModules: true, peopleFirst: false),
            "People matching “ann”.")
        XCTAssertEqual(
            SearchFilterSentence.sentence(query: "#design", scopeID: "topics", scopeTitle: "Topics",
                                          includesModules: true, peopleFirst: false),
            "Topics matching “design”.")
    }

    func testPrefixedQueryTermIsWhatEveryMatcherRuns() {
        // The sentence, the server term and the local Moliboo matcher
        // all read SearchQuerySyntax.term, so a prefixed Moliboos
        // search is described as the search that really ran.
        XCTAssertEqual(SearchQuerySyntax.term("@pip"), "pip")
        XCTAssertEqual(SearchQuerySyntax.term("#sleepy"), "sleepy")
        XCTAssertEqual(
            SearchFilterSentence.sentence(query: "@pip", scopeID: "moliboos", scopeTitle: "Moliboos",
                                          includesModules: true, peopleFirst: false),
            "Moliboos matching “pip”.")
    }

    func testFilterPillsMeetTheTouchMinimum() {
        XCTAssertGreaterThanOrEqual(SearchFilterSentence.pillMinHeight, 44)
        XCTAssertEqual(SearchFilterSentence.pillMinHeight,
                       GeneratedDesignContract.Layout.minimumTouchTarget)
    }

    func testCollapseHysteresis() {
        XCTAssertFalse(SearchFilterSentence.collapsed(current: false, offset: 0))
        XCTAssertFalse(SearchFilterSentence.collapsed(current: false, offset: 64))
        XCTAssertTrue(SearchFilterSentence.collapsed(current: false, offset: 65))
        // In the gap, whatever it was, it stays — its own height change
        // can never flip it back.
        XCTAssertTrue(SearchFilterSentence.collapsed(current: true, offset: 32))
        XCTAssertFalse(SearchFilterSentence.collapsed(current: false, offset: 32))
        XCTAssertFalse(SearchFilterSentence.collapsed(current: true, offset: 0))
    }

    // MARK: - 442 hold

    func testHoldCommitsOnlyOnTheFullHold() {
        XCTAssertFalse(ModulaHoldConfirmMath.commits(elapsed: 0))
        XCTAssertFalse(ModulaHoldConfirmMath.commits(elapsed: ModulaHoldConfirmMath.duration - 0.01))
        XCTAssertTrue(ModulaHoldConfirmMath.commits(elapsed: ModulaHoldConfirmMath.duration))
        XCTAssertTrue(ModulaHoldConfirmMath.commits(elapsed: 5))
    }

    func testHoldProgressIsClamped() {
        XCTAssertEqual(ModulaHoldConfirmMath.progress(elapsed: -1), 0)
        XCTAssertEqual(ModulaHoldConfirmMath.progress(elapsed: ModulaHoldConfirmMath.duration / 2), 0.5)
        XCTAssertEqual(ModulaHoldConfirmMath.progress(elapsed: 99), 1)
    }

    // MARK: - 444 canvas

    func testCanvasCapAndEmpty() {
        XCTAssertEqual(CircleMediaCanvasLayout.shown(count: 0), 0)
        XCTAssertEqual(CircleMediaCanvasLayout.shown(count: 500), CircleMediaCanvasLayout.cap)
        XCTAssertTrue(CircleMediaCanvasLayout.centres(count: 0).isEmpty)
        XCTAssertEqual(CircleMediaCanvasLayout.contentSize(count: 0), .zero)
        XCTAssertEqual(CircleMediaCanvasLayout.centres(count: 500).count, CircleMediaCanvasLayout.cap)
    }

    func testCanvasPackingIsDeterministicAndOrdered() {
        let centres = CircleMediaCanvasLayout.centres(count: 12)
        XCTAssertEqual(centres, CircleMediaCanvasLayout.centres(count: 12))
        XCTAssertEqual(centres.count, 12)
        // First circle sits at the origin corner; rows only ever go down.
        XCTAssertEqual(centres[0], CGPoint(x: CircleMediaCanvasLayout.diameter / 2,
                                           y: CircleMediaCanvasLayout.diameter / 2))
        XCTAssertTrue(zip(centres, centres.dropFirst()).allSatisfy { $1.y >= $0.y })
        // No two circles share a centre.
        XCTAssertEqual(Set(centres.map { "\($0.x),\($0.y)" }).count, centres.count)
        let size = CircleMediaCanvasLayout.contentSize(count: 12)
        XCTAssertTrue(centres.allSatisfy {
            $0.x + CircleMediaCanvasLayout.diameter / 2 <= size.width + 0.001
                && $0.y + CircleMediaCanvasLayout.diameter / 2 <= size.height + 0.001
        })
    }

    func testCanvasOffsetClamping() {
        let content = CGSize(width: 800, height: 600)
        let viewport = CGSize(width: 400, height: 400)
        // Dragged past every edge: stops at its own edges.
        XCTAssertEqual(CircleMediaCanvasLayout.clampedOffset(
            CGSize(width: 300, height: 300), content: content, viewport: viewport), .zero)
        XCTAssertEqual(CircleMediaCanvasLayout.clampedOffset(
            CGSize(width: -999, height: -999), content: content, viewport: viewport),
            CGSize(width: -400, height: -200))
        // Inside the range, untouched.
        XCTAssertEqual(CircleMediaCanvasLayout.clampedOffset(
            CGSize(width: -100, height: -50), content: content, viewport: viewport),
            CGSize(width: -100, height: -50))
        // Smaller than the viewport: centred, whatever the drag said.
        XCTAssertEqual(CircleMediaCanvasLayout.clampedOffset(
            CGSize(width: -999, height: 999),
            content: CGSize(width: 200, height: 100), viewport: viewport),
            CGSize(width: 100, height: 150))
    }

    func testCanvasOffsetReclampsWhenMediaShrinks() {
        let viewport = CGSize(width: 400, height: 400)
        // Dragged to the far corner of a full canvas, then a refresh
        // leaves far fewer media posts: the reclamp Explore runs on a
        // shown-content change brings the packing back into view
        // instead of leaving a blank canvas until Reset.
        let full = CircleMediaCanvasLayout.contentSize(count: CircleMediaCanvasLayout.cap)
        let far = CircleMediaCanvasLayout.clampedOffset(
            CGSize(width: -9999, height: -9999), content: full, viewport: viewport)
        let shrunk = CircleMediaCanvasLayout.contentSize(count: 4)
        let reclamped = CircleMediaCanvasLayout.clampedOffset(far, content: shrunk, viewport: viewport)
        XCTAssertEqual(reclamped,
                       CircleMediaCanvasLayout.centredOffset(content: shrunk, viewport: viewport))
        XCTAssertTrue(CircleMediaCanvasLayout.centres(count: 4).allSatisfy {
            $0.x + reclamped.width >= 0 && $0.x + reclamped.width <= viewport.width
                && $0.y + reclamped.height >= 0 && $0.y + reclamped.height <= viewport.height
        })
        // Shrinking to a still-larger-than-viewport packing stops at
        // that packing's own edges, never past them.
        let medium = CGSize(width: 600, height: 500)
        XCTAssertEqual(CircleMediaCanvasLayout.clampedOffset(far, content: medium, viewport: viewport),
                       CGSize(width: -200, height: -100))
    }

    func testCanvasCentredOffsetIsClamped() {
        // Smaller than the viewport: truly centred (the still preview).
        XCTAssertEqual(CircleMediaCanvasLayout.centredOffset(
            content: CGSize(width: 200, height: 100), viewport: CGSize(width: 400, height: 400)),
            CGSize(width: 100, height: 150))
        // Larger: centred on the packing, inside the drag range.
        let content = CGSize(width: 800, height: 600)
        let viewport = CGSize(width: 400, height: 400)
        let centred = CircleMediaCanvasLayout.centredOffset(content: content, viewport: viewport)
        XCTAssertEqual(centred, CGSize(width: -200, height: -100))
        XCTAssertEqual(CircleMediaCanvasLayout.clampedOffset(centred, content: content, viewport: viewport), centred)
    }

    func testCirclesLayoutKeepsGridAndList() {
        XCTAssertEqual(ProfilePostLayout(rawValue: "circles"), .circles)
        XCTAssertEqual(ProfilePostLayout.allCases, [.grid, .list, .circles])
    }
}
