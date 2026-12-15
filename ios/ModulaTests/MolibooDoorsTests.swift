import XCTest
@testable import Modula

/// Doors, fail closed (PR #701 rebuild). Every case here is a way the
/// first draft could open a door nobody opened: an absent cache read
/// as "open", a gap in the server list filled with a guessed row,
/// duplicate rows trapping `Dictionary(uniqueKeysWithValues:)`, and a
/// cached state surviving an account change. A door opens in these
/// tests only where a confirmed state says so.
final class MolibooDoorsTests: XCTestCase {
    private var suiteName: String!
    private var defaults: UserDefaults!

    override func setUp() {
        super.setUp()
        suiteName = "MolibooDoorsTests.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suiteName)
        defaults = nil
        suiteName = nil
        super.tearDown()
    }

    // MARK: Cache -- absent and unknown are closed

    func testAbsentCacheIsClosedForEveryDomainAndPurpose() {
        for domain in MolibooDoorDomain.allCases {
            XCTAssertNil(MolibooDoorsCache.state(domain, defaults: defaults))
            XCTAssertEqual(MolibooDoorsCache.retrievalAccess(domain, defaults: defaults), .denied)
            XCTAssertEqual(MolibooDoorsCache.proactiveAccess(domain, defaults: defaults), .denied)
            XCTAssertEqual(
                MolibooDoorsCache.access(domain, purpose: .greeting, defaults: defaults), .denied)
        }
    }

    func testUnknownStoredValuesAreClosed() {
        // Unknown state, unknown domain, and a bare state with no
        // confirmation time: none of them confirms anything. Only
        // the timestamped care entry stands.
        let now = Date()
        defaults.set(
            ["goals": "wide_open|\(now.timeIntervalSince1970)",
             "topics": "open|\(now.timeIntervalSince1970)",
             "personal_memory": "open",
             "care": "open|\(now.timeIntervalSince1970)"],
            forKey: MolibooDoorsCache.defaultsKey)
        XCTAssertEqual(MolibooDoorsCache.retrievalAccess(.goals, defaults: defaults), .denied)
        XCTAssertEqual(MolibooDoorsCache.states(defaults: defaults), [.care: .open])

        // Not a plain string dictionary at all: nothing is salvaged.
        defaults.set(
            ["goals": "open", "care": 1], forKey: MolibooDoorsCache.defaultsKey)
        XCTAssertTrue(MolibooDoorsCache.states(defaults: defaults).isEmpty)
        defaults.set("open", forKey: MolibooDoorsCache.defaultsKey)
        XCTAssertTrue(MolibooDoorsCache.states(defaults: defaults).isEmpty)
    }

    func testConfirmedStatesMapToPurposeAccess() {
        MolibooDoorsCache.replaceAll(
            [.goals: .open, .care: .askFirst, .personalMemory: .never], defaults: defaults)
        XCTAssertEqual(MolibooDoorsCache.proactiveAccess(.goals, defaults: defaults), .allowed)
        // Ask first never speaks first, but may answer what was asked.
        XCTAssertEqual(MolibooDoorsCache.proactiveAccess(.care, defaults: defaults), .denied)
        XCTAssertEqual(
            MolibooDoorsCache.access(.care, purpose: .greeting, defaults: defaults), .denied)
        XCTAssertEqual(MolibooDoorsCache.retrievalAccess(.care, defaults: defaults), .promptedOnly)
        XCTAssertEqual(MolibooDoorsCache.retrievalAccess(.personalMemory, defaults: defaults), .denied)
    }

    func testReplaceAllAndEvictionLeaveNothingStaleOpen() {
        MolibooDoorsCache.replaceAll(
            [.goals: .open, .care: .open, .personalMemory: .open], defaults: defaults)
        // A complete new answer replaces, it does not merge.
        MolibooDoorsCache.replaceAll([.goals: .never], defaults: defaults)
        XCTAssertEqual(MolibooDoorsCache.states(defaults: defaults), [.goals: .never])
        // An untrusted domain is evicted even if an update names it.
        MolibooDoorsCache.replaceAll([.goals: .open, .care: .open], defaults: defaults)
        MolibooDoorsCache.apply(
            [.goals: .open, .care: .askFirst], evicting: [.goals], defaults: defaults)
        XCTAssertEqual(MolibooDoorsCache.states(defaults: defaults), [.care: .askFirst])
        MolibooDoorsCache.apply([:], evicting: [.care], defaults: defaults)
        XCTAssertNil(defaults.object(forKey: MolibooDoorsCache.defaultsKey))
    }

    func testCentralAccountPurgeRemovesDoors() {
        XCTAssertTrue(AccountScopedDefaultsPurge.accountKeys.contains(MolibooDoorsCache.defaultsKey))
        MolibooDoorsCache.replaceAll(
            [.goals: .open, .care: .open, .personalMemory: .open], defaults: defaults)
        let temp = FileManager.default.temporaryDirectory
            .appendingPathComponent("MolibooDoorsTests-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: temp) }
        AccountScopedDefaultsPurge.purge(
            defaults: defaults, widgetDefaults: nil, diskDirectories: [],
            temporaryDirectory: temp, spotlightPurge: {}, dimonWalletPurge: {})
        XCTAssertTrue(MolibooDoorsCache.states(defaults: defaults).isEmpty)
        for domain in MolibooDoorDomain.allCases {
            XCTAssertEqual(MolibooDoorsCache.retrievalAccess(domain, defaults: defaults), .denied)
        }
    }

    func testStaleOrFutureConfirmationIsClosedAndApplyNeverExtendsAnotherDoor() {
        let t0 = Date(timeIntervalSince1970: 1_700_000_000)
        let ttl = MolibooDoorsCache.confirmationTTL
        MolibooDoorsCache.replaceAll(
            [.goals: .open, .personalMemory: .open], defaults: defaults, now: t0)
        XCTAssertEqual(
            MolibooDoorsCache.retrievalAccess(
                .personalMemory, defaults: defaults, now: t0.addingTimeInterval(ttl)),
            .allowed)
        // One second past the TTL the stale-open door is closed, with
        // no refresh having run; a future-dated one never opened.
        XCTAssertEqual(
            MolibooDoorsCache.retrievalAccess(
                .personalMemory, defaults: defaults, now: t0.addingTimeInterval(ttl + 1)),
            .denied)
        XCTAssertEqual(
            MolibooDoorsCache.retrievalAccess(
                .personalMemory, defaults: defaults, now: t0.addingTimeInterval(-1)),
            .denied)
        // An evaluation about goals re-stamps goals only: personal
        // memory still expires on its own confirmation time.
        MolibooDoorsCache.apply(
            [.goals: .never], evicting: [], defaults: defaults,
            now: t0.addingTimeInterval(600))
        let later = t0.addingTimeInterval(ttl + 1)
        XCTAssertEqual(MolibooDoorsCache.state(.goals, defaults: defaults, now: later), .never)
        XCTAssertNil(MolibooDoorsCache.state(.personalMemory, defaults: defaults, now: later))
    }

    func testOnlyOrdinaryConnectivityMayFallBack() {
        XCTAssertEqual(
            MolibooDoorsFailure.classify(URLError(.notConnectedToInternet)), .connectivity)
        XCTAssertEqual(MolibooDoorsFailure.classify(URLError(.timedOut)), .connectivity)
        XCTAssertEqual(MolibooDoorsFailure.classify(URLError(.cancelled)), .cancelled)
        XCTAssertEqual(MolibooDoorsFailure.classify(CancellationError()), .cancelled)
        XCTAssertEqual(MolibooDoorsFailure.classify(APIError.accountChanged), .accountChanged)
        XCTAssertEqual(MolibooDoorsFailure.classify(APIError.unauthenticated), .authentication)
        XCTAssertEqual(
            MolibooDoorsFailure.classify(APIError.rejected(401, "UNAUTHENTICATED")),
            .authentication)
        XCTAssertEqual(
            MolibooDoorsFailure.classify(APIError.rejected(403, "FORBIDDEN")), .authentication)
        // Rejections, a missing route and an unreadable answer are
        // never a cache fallback.
        XCTAssertEqual(
            MolibooDoorsFailure.classify(APIError.rejected(500, "SERVER_UNAVAILABLE")), .other)
        XCTAssertEqual(MolibooDoorsFailure.classify(APIError.routeNotFound), .other)
        XCTAssertEqual(MolibooDoorsFailure.classify(APIError.invalidResponse), .other)
    }

    func testFailureCopyNeverContradictsAFreshCachedDoor() {
        let fresh = MolibooDoorsFailureCopy.failure(hasFreshConfirmedDoors: true)
        XCTAssertTrue(fresh.contains("remain in force"))
        XCTAssertFalse(fresh.contains("no recent server confirmation"))
        let closed = MolibooDoorsFailureCopy.failure(hasFreshConfirmedDoors: false)
        XCTAssertTrue(closed.contains("no recent server confirmation"))
        XCTAssertTrue(closed.contains("stay closed"))
    }

    // MARK: Wire -- the complete list Settings may show

    private func doorRow(_ domain: String, _ state: String) -> JSONValue {
        .object(["domain": .string(domain), "state": .string(state)])
    }

    func testCompleteListDedupesAgreeingDuplicates() {
        let states = MolibooDoorsWire.completeStates(rows: [
            doorRow("goals", "open"), doorRow("care", "ask_first"),
            doorRow("personal_memory", "never"), doorRow("goals", "open"),
        ])
        XCTAssertEqual(states, [.goals: .open, .care: .askFirst, .personalMemory: .never])
    }

    func testCompleteListRefusesGapsConflictsAndUnknowns() {
        let complete = [
            doorRow("goals", "open"), doorRow("care", "open"),
            doorRow("personal_memory", "open"),
        ]
        XCTAssertNil(MolibooDoorsWire.completeStates(rows: []))
        XCTAssertNil(MolibooDoorsWire.completeStates(rows: Array(complete.dropLast())))
        XCTAssertNil(MolibooDoorsWire.completeStates(rows: complete + [doorRow("goals", "never")]))
        XCTAssertNil(MolibooDoorsWire.completeStates(rows: complete + [doorRow("topics", "open")]))
        XCTAssertNil(MolibooDoorsWire.completeStates(
            rows: [doorRow("goals", "ajar")] + Array(complete.dropFirst())))
        XCTAssertNil(MolibooDoorsWire.completeStates(rows: complete + [.string("goals")]))
        XCTAssertNil(MolibooDoorsWire.completeStates(
            rows: complete + [.object(["domain": .string("goals")])]))
    }

    // MARK: Wire -- evaluations

    private func decision(_ domain: String, _ state: String, _ access: String) -> JSONValue {
        .object([
            "domain": .string(domain), "state": .string(state), "access": .string(access),
        ])
    }

    func testEvaluationAnswersOnlyWhatWasHonestlyConfirmed() {
        let result = MolibooDoorsWire.evaluation(
            rows: [
                decision("goals", "open", "allowed"),
                decision("goals", "open", "allowed"),  // agreeing duplicate
            ],
            purpose: .greeting, requested: [.goals, .care])
        XCTAssertEqual(result.access, [.goals: .allowed, .care: .denied])
        XCTAssertEqual(result.confirmedStates, [.goals: .open])
        XCTAssertEqual(result.untrusted, [.care])  // missing is evicted, not left stale
    }

    func testConflictingOrInconsistentDecisionIsDeniedAndEvicted() {
        let conflicting = MolibooDoorsWire.evaluation(
            rows: [
                decision("goals", "open", "allowed"),
                decision("goals", "never", "denied"),
                decision("care", "open", "allowed"),
            ],
            purpose: .greeting, requested: [.goals, .care])
        XCTAssertEqual(conflicting.access, [.goals: .denied, .care: .allowed])
        XCTAssertEqual(conflicting.untrusted, [.goals])
        XCTAssertEqual(conflicting.confirmedStates, [.care: .open])

        // A "never" door answering "allowed" opens nothing.
        let inconsistent = MolibooDoorsWire.evaluation(
            rows: [decision("personal_memory", "never", "allowed")],
            purpose: .retrieval, requested: [.personalMemory])
        XCTAssertEqual(inconsistent.access, [.personalMemory: .denied])
        XCTAssertEqual(inconsistent.untrusted, [.personalMemory])
        XCTAssertTrue(inconsistent.confirmedStates.isEmpty)

        // Ask first is prompted-only in retrieval and denied proactively;
        // the retrieval spelling does not pass in a greeting.
        let wrongPurpose = MolibooDoorsWire.evaluation(
            rows: [decision("goals", "ask_first", "prompted_only")],
            purpose: .greeting, requested: [.goals])
        XCTAssertEqual(wrongPurpose.access, [.goals: .denied])
        XCTAssertEqual(wrongPurpose.untrusted, [.goals])
    }

    func testUnreadableOrUnaskedRowsDistrustTheWholeAnswer() {
        for rows in [
            [decision("goals", "open", "allowed"), decision("care", "open", "allowed")],
            [decision("goals", "open", "allowed"), decision("topics", "open", "allowed")],
            [decision("goals", "open", "allowed"), decision("goals", "ajar", "allowed")],
            [decision("goals", "open", "allowed"), .string("goals")],
        ] {
            let result = MolibooDoorsWire.evaluation(
                rows: rows, purpose: .greeting, requested: [.goals])
            XCTAssertEqual(result.access, [.goals: .denied])
            XCTAssertEqual(result.untrusted, [.goals])
            XCTAssertTrue(result.confirmedStates.isEmpty)
        }
    }

    // MARK: Retrieval -- the door is the gate, by default too

    private func item(_ text: String, pinned: Bool = false) -> NodusMemoryItem {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        return NodusMemoryItem(
            id: UUID(), scope: .global, conversationID: nil, kind: .preference,
            text: text, source: .manual, createdAt: now, updatedAt: now,
            confirmedAt: now, active: true, sensitivity: .normal, pinned: pinned)
    }

    func testRetrieverDefaultsClosedAndHonoursEachAccess() {
        var snapshot = NodusMemorySnapshot()
        snapshot.items = [
            item("Always use metric units", pinned: true),
            item("The Porto build uses CMake presets"),
        ]
        let retriever = NodusMemoryRetriever()
        // No door named: closed, never the old allowed default.
        XCTAssertTrue(retriever.retrieve(
            query: "Porto build", snapshot: snapshot, conversationID: nil).isEmpty)
        XCTAssertTrue(retriever.retrieve(
            query: "Porto build", snapshot: snapshot, conversationID: nil,
            door: .denied).isEmpty)
        // Ask first: only what the person's own words matched, no
        // pinned injection.
        let prompted = retriever.retrieve(
            query: "Porto build", snapshot: snapshot, conversationID: nil,
            door: .promptedOnly)
        XCTAssertEqual(prompted.map(\.item.text), ["The Porto build uses CMake presets"])
        XCTAssertTrue(retriever.retrieve(
            query: "unrelated zebras", snapshot: snapshot, conversationID: nil,
            door: .promptedOnly).isEmpty)
        // Open: the pinned entry rides along again.
        let open = retriever.retrieve(
            query: "unrelated zebras", snapshot: snapshot, conversationID: nil,
            door: .allowed)
        XCTAssertEqual(open.map(\.item.text), ["Always use metric units"])
    }

    func testPromptedOnlyNeedsMeaningfulOverlapAndPinnedNeverBypasses() {
        var snapshot = NodusMemorySnapshot()
        snapshot.items = [
            item("Always use the metric system", pinned: true),
            item("The Porto build uses CMake presets"),
            item("My sister is a doctor"),
        ]
        let retriever = NodusMemoryRetriever()
        func prompted(_ query: String) -> [String] {
            retriever.retrieve(
                query: query, snapshot: snapshot, conversationID: nil,
                door: .promptedOnly).map(\.item.text)
        }
        // Common words alone ask about nothing -- pinned included.
        XCTAssertTrue(prompted("the").isEmpty)
        XCTAssertTrue(prompted("what do you remember about the").isEmpty)
        XCTAssertTrue(prompted("always use the").isEmpty)
        // One common content word is not being asked about that
        // memory, however long it is and whether it stands alone or
        // inside a wider question, and two subject terms that only
        // co-occur are not a subject either.
        XCTAssertTrue(prompted("the build and the weather").isEmpty)
        XCTAssertTrue(prompted("sister?").isEmpty)
        XCTAssertTrue(prompted("sister weather").isEmpty)
        XCTAssertTrue(prompted("doctor weather sister").isEmpty)
        // No lone term counts, however it was capitalised, and two
        // capitalised terms that merely co-occur are still only
        // co-occurring. A shared subject phrase does count -- and
        // the pinned entry surfaces only through the same match.
        XCTAssertTrue(prompted("Porto?").isEmpty)
        XCTAssertTrue(prompted("porto?").isEmpty)
        XCTAssertTrue(prompted("Porto CMake").isEmpty)
        XCTAssertEqual(prompted("metric system please"), ["Always use the metric system"])
        XCTAssertEqual(prompted("sister doctor"), ["My sister is a doctor"])
        XCTAssertEqual(prompted("Porto build"), ["The Porto build uses CMake presets"])
    }

    // MARK: Settings failures -- binding first, exact rows or none

    func testSettingsStaleBindingReadsNoCacheAndRetainsNothing() {
        let displayed: [MolibooDoorDomain: MolibooDoorState] =
            [.goals: .open, .care: .askFirst, .personalMemory: .never]
        // Generic errors are the point: the client epoch-checks
        // success, not these, so each can land after a switch
        // without ever becoming accountChanged. Route-not-found and
        // cancellation go through the same catch and the same check.
        let errors: [Error] = [
            URLError(.notConnectedToInternet), URLError(.timedOut),
            APIError.rejected(500, "SERVER_UNAVAILABLE"),
            APIError.rejected(401, "UNAUTHENTICATED"),
            APIError.invalidResponse, APIError.routeNotFound,
            CancellationError(),
        ]
        for error in errors {
            var cacheReads = 0
            let outcome = MolibooDoorsSettingsFailurePolicy.outcome(
                error: error, bindingIsCurrent: false, displayed: displayed,
                cached: { cacheReads += 1; return displayed })
            XCTAssertEqual(outcome, .accountChanged, "\(error)")
            XCTAssertEqual(cacheReads, 0, "stale binding read the cache: \(error)")
        }
    }

    func testSettingsRetainsRowsOnlyOnExactCompleteCacheEquality() {
        let displayed: [MolibooDoorDomain: MolibooDoorState] =
            [.goals: .open, .care: .askFirst, .personalMemory: .never]
        func outcome(
            _ error: Error = URLError(.notConnectedToInternet),
            displayed: [MolibooDoorDomain: MolibooDoorState]? = nil,
            cached: [MolibooDoorDomain: MolibooDoorState]
        ) -> MolibooDoorsSettingsFailureOutcome {
            MolibooDoorsSettingsFailurePolicy.outcome(
                error: error, bindingIsCurrent: true,
                displayed: displayed, cached: { cached })
        }
        // Exact equality, complete for complete: the one retain.
        XCTAssertEqual(outcome(displayed: displayed, cached: displayed),
                       .retainDisplayedRows)
        XCTAssertEqual(
            outcome(APIError.rejected(500, "SERVER_UNAVAILABLE"),
                    displayed: displayed, cached: displayed),
            .retainDisplayedRows)
        // A complete cache another refresh changed proves nothing
        // about these rows, however complete it is.
        var changed = displayed
        changed[.care] = .never
        XCTAssertEqual(outcome(displayed: displayed, cached: changed),
                       .failed(hasFreshConfirmedDoors: true))
        // Partial, empty, and incomplete-displayed all fail plainly.
        XCTAssertEqual(
            outcome(displayed: displayed,
                    cached: [.goals: .open, .care: .askFirst]),
            .failed(hasFreshConfirmedDoors: true))
        XCTAssertEqual(outcome(displayed: displayed, cached: [:]),
                       .failed(hasFreshConfirmedDoors: false))
        XCTAssertEqual(
            outcome(displayed: [.goals: .open], cached: [.goals: .open]),
            .failed(hasFreshConfirmedDoors: true))
        // A load has no rows, so a fresh cache is copy, never rows.
        XCTAssertEqual(outcome(cached: displayed),
                       .failed(hasFreshConfirmedDoors: true))
        // Cancellation: a load just stops; a save proves its rows
        // like any other failure before keeping them.
        XCTAssertEqual(outcome(CancellationError(), cached: displayed), .cancelled)
        XCTAssertEqual(
            outcome(CancellationError(), displayed: displayed, cached: displayed),
            .retainDisplayedRows)
        XCTAssertEqual(
            outcome(CancellationError(), displayed: displayed, cached: changed),
            .failed(hasFreshConfirmedDoors: true))
        // Route-not-found under a current binding is unavailable,
        // and an account-changed error never retains.
        XCTAssertEqual(
            outcome(APIError.routeNotFound, displayed: displayed, cached: displayed),
            .unavailable)
        XCTAssertEqual(
            outcome(APIError.accountChanged, displayed: displayed, cached: displayed),
            .accountChanged)
    }

    func testLongCommonWordsAreNeverASubjectEnglishOrRomanian() {
        // Every word here is long enough to pass a bare length rule
        // alone (or as the single thing asked), in either language.
        // A memory merely containing one -- pinned included -- is
        // not a memory the person raised.
        let common = [
            "because", "before", "between", "through", "against",
            "during", "people", "little", "although", "however",
            "therefore", "meanwhile", "otherwise", "whenever",
            "whatever", "someone", "everyone", "another", "different",
            "important", "probably", "together", "morning", "evening",
            "afternoon", "weekend", "wednesday", "september",
            "something", "everything", "sometimes", "usually",
            "without", "within", "around", "behind", "outside",
            "instead", "already", "actually", "several", "certain",
            "deoarece", "fiindcă", "înainte", "între", "împotriva",
            "timpul", "oameni", "puțin", "totuși", "întotdeauna",
            "fiecare", "dumneavoastră", "dimineața", "săptămână",
            "miercuri", "septembrie", "altceva", "cineva", "nimeni",
            "oricând", "oriunde", "împreună", "niciodată", "probabil",
            "lucruri", "persoane", "trebuie", "început", "terminat",
            "thinking", "remembered", "conversation", "somehow",
            "amintesc", "întrebare", "conversație",
        ]
        let retriever = NodusMemoryRetriever()
        for word in common {
            var snapshot = NodusMemorySnapshot()
            snapshot.items = [item("Porto \(word) CMake", pinned: true)]
            for query in ["\(word)?", "\(word) rained", "\(word) \(word) rained"] {
                XCTAssertTrue(
                    retriever.retrieve(
                        query: query, snapshot: snapshot, conversationID: nil,
                        door: .promptedOnly).isEmpty,
                    "common word surfaced a memory: \(query)")
            }
        }
        // Two long common words together are still no subject, and
        // the review's own case stays closed.
        var snapshot = NodusMemorySnapshot()
        snapshot.items = [
            item("Stayed home because people were visiting", pinned: true),
            item("Am rămas acasă deoarece oamenii veneau"),
        ]
        for query in ["because it rained", "because people", "people during",
                      "deoarece a plouat", "deoarece oamenii"] {
            XCTAssertTrue(
                retriever.retrieve(
                    query: query, snapshot: snapshot, conversationID: nil,
                    door: .promptedOnly).isEmpty,
                "common words surfaced a memory: \(query)")
        }
        // A real multi-term subject in either language still opens
        // ask-first, common words around it notwithstanding; the
        // place alone does not.
        snapshot.items = [item("Bunica din Brașov de întotdeauna")]
        XCTAssertTrue(
            retriever.retrieve(
                query: "ceva despre Brașov?", snapshot: snapshot,
                conversationID: nil, door: .promptedOnly).isEmpty)
        XCTAssertEqual(
            retriever.retrieve(
                query: "ceva despre bunica Brașov?", snapshot: snapshot,
                conversationID: nil, door: .promptedOnly).map(\.item.text),
            ["Bunica din Brașov de întotdeauna"])
    }

    func testAskFirstCommonVerbsAndAdverbsNeverQualifyAloneOrInPairs() {
        // The review's named words first, then common inflections
        // chosen from outside the implementation: the regular verbs,
        // gerunds, -ly adverbs and evaluatives below appear in no
        // list in the retriever, so only the suffix rules and the
        // evidence thresholds can keep them closed. Every memory is
        // pinned, and the queries put each word alone, in a wider
        // query, and next to a real subject term on each side --
        // where counting it would make a phrase.
        let common = [
            "cannot", "thought", "wanted", "needed", "supposed",
            "changed", "worked", "suddenly", "easily", "hardly",
            "nearly", "quickly", "slowly", "similarly", "surely",
            "decided", "finished", "arrived", "believed", "expected",
            "managed", "noticed", "wondered", "realised", "followed",
            "returned", "listened", "waited", "hoped", "wished",
            "planned", "stopped", "running", "sleeping", "driving",
            "cooking", "waiting", "watching", "reading", "writing",
            "apparently", "immediately", "carefully", "quietly",
            "naturally", "hopefully", "seriously", "typically",
            "unfortunately", "gently", "roughly", "bought", "caught",
            "taught", "slept", "spent", "wrote", "spoke", "chose",
            "drove", "built", "stood", "told", "sent", "sold", "held",
            "abroad", "overnight", "upstairs", "downstairs",
            "backwards", "forwards", "biggest", "fastest",
            "comfortable", "expensive", "nervous", "helpful", "endless",
        ]
        let retriever = NodusMemoryRetriever()
        func prompted(_ query: String, _ snapshot: NodusMemorySnapshot) -> [String] {
            retriever.retrieve(
                query: query, snapshot: snapshot, conversationID: nil,
                door: .promptedOnly).map(\.item.text)
        }
        for word in common {
            var snapshot = NodusMemorySnapshot()
            snapshot.items = [item("A quiet \(word) garden", pinned: true)]
            for query in ["\(word)?", "\(word) pizza", "pizza \(word) weather",
                          "quiet \(word)", "\(word) garden"] {
                XCTAssertTrue(
                    prompted(query, snapshot).isEmpty,
                    "common word surfaced a memory: \(query)")
            }
        }
        // Pairs, written as an exact shared phrase and put next to a
        // real subject term, so counting either word would reach a
        // phrase or three terms.
        let pairs = [
            ("cannot", "thought"), ("wanted", "needed"),
            ("supposed", "changed"), ("suddenly", "worked"),
            ("easily", "quickly"), ("hardly", "nearly"),
            ("slowly", "surely"), ("similarly", "decided"),
            ("finished", "arrived"), ("believed", "expected"),
            ("running", "sleeping"), ("driving", "cooking"),
            ("apparently", "immediately"), ("carefully", "quietly"),
            ("bought", "slept"), ("caught", "taught"),
            ("wrote", "spoke"), ("chose", "drove"),
            ("abroad", "overnight"), ("upstairs", "downstairs"),
            ("biggest", "fastest"), ("comfortable", "expensive"),
            ("managed", "noticed"), ("realised", "wondered"),
            ("naturally", "hopefully"), ("waiting", "watching"),
        ]
        for (first, second) in pairs {
            var snapshot = NodusMemorySnapshot()
            snapshot.items = [item("A quiet \(first) \(second) garden", pinned: true)]
            for query in ["\(first) \(second)", "\(first) \(second) pizza",
                          "quiet \(first) \(second)", "\(first) \(second) garden"] {
                XCTAssertTrue(
                    prompted(query, snapshot).isEmpty,
                    "common pair surfaced a memory: \(query)")
            }
        }
        // The review's own cases, and a pile of common words at once:
        // a memory merely containing one of them stays closed, and
        // the one real word beside them is still only one word.
        var snapshot = NodusMemorySnapshot()
        snapshot.items = [
            item("I cannot sleep after coffee", pinned: true),
            item("I thought the garden was quiet"),
            item("I wanted a bicycle"),
        ]
        for query in ["cannot sleep", "thought about pizza", "wanted pizza",
                      "wanted bicycle", "cannot thought wanted",
                      "suddenly changed quickly", "cannot sleep thought",
                      "walks talks"] {
            XCTAssertTrue(
                prompted(query, snapshot).isEmpty,
                "common words surfaced a memory: \(query)")
        }
        snapshot.items = [item("She walks talks daily", pinned: true)]
        XCTAssertTrue(prompted("walks talks", snapshot).isEmpty)
        // Capitalising or shouting a common word makes no subject.
        snapshot.items = [item("The garden Suddenly Changed CANNOT", pinned: true)]
        XCTAssertTrue(prompted("suddenly changed", snapshot).isEmpty)
        XCTAssertTrue(prompted("garden suddenly", snapshot).isEmpty)
        XCTAssertTrue(prompted("cannot?", snapshot).isEmpty)
    }

    func testAskFirstOpensOnlyOnPhraseOrThreeSubjectTerms() {
        var snapshot = NodusMemorySnapshot()
        snapshot.items = [
            item("The Porto build uses CMake presets"),
            item("The modula701 branch is ready", pinned: true),
            item("The greenhouse shelf holds tomato basil"),
            item("Grădina bunicii are roșii"),
            item("My sister is a doctor"),
        ]
        let retriever = NodusMemoryRetriever()
        func prompted(_ query: String) -> [String] {
            retriever.retrieve(
                query: query, snapshot: snapshot, conversationID: nil,
                door: .promptedOnly).map(\.item.text)
        }
        // A shared subject phrase in either language, and three
        // subject terms raised in a different order with other
        // subjects between them: the genuinely specific multi-term
        // subjects that remain.
        XCTAssertEqual(prompted("porto build"), ["The Porto build uses CMake presets"])
        XCTAssertEqual(prompted("sister doctor appointment"), ["My sister is a doctor"])
        XCTAssertEqual(
            prompted("ceva despre grădina bunicii"), ["Grădina bunicii are roșii"])
        XCTAssertEqual(
            prompted("basil weather tomato recipe greenhouse"),
            ["The greenhouse shelf holds tomato basil"])
        // The accepted losses: a lone word of any kind -- common,
        // proper, acronym-shaped or an identifier -- an identifier
        // beside one real subject, and a plural.
        XCTAssertTrue(prompted("pizza?").isEmpty)
        XCTAssertTrue(prompted("greenhouse?").isEmpty)
        XCTAssertTrue(prompted("cmake?").isEmpty)
        XCTAssertTrue(prompted("modula701?").isEmpty)
        XCTAssertTrue(prompted("modula701 branch").isEmpty)
        XCTAssertTrue(prompted("cmake presets").isEmpty)
        snapshot.items = [item("the porto build", pinned: true)]
        XCTAssertTrue(prompted("porto?").isEmpty)
        XCTAssertEqual(prompted("porto build"), ["the porto build"])
        snapshot.items = [item("Porto is quiet", pinned: true)]
        XCTAssertTrue(prompted("Porto?").isEmpty)
        // The allowed door is not narrowed by any of this.
        snapshot.items = [item("My sister is a doctor")]
        XCTAssertEqual(
            retriever.retrieve(
                query: "sister", snapshot: snapshot, conversationID: nil,
                door: .allowed).map(\.item.text),
            ["My sister is a doctor"])
    }

    func testAskFirstNoLoneTermEverSurfacesTimesOrdinalsShoutingOrLabels() {
        // Review 6342552639, blocker 1, in its own cases and then
        // variants chosen outside the implementation: a time, an
        // ordinal, a short version, a seat, a year, an identifier,
        // an acronym, a shouted common word, a common word
        // capitalised after a colon or a dash, and a proper place.
        // No single token surfaces a Personal memory, pinned or
        // not, and digit tokens and labels add nothing beside one
        // real subject either.
        let cases: [(memory: String, queries: [String])] = [
            ("Therapy appointment at 5pm for anxiety",
             ["5pm", "remind me at 5pm", "5pm anxiety", "therapy 5pm"]),
            ("The gym session at 7am",
             ["7am", "7am gym", "session 7am"]),
            ("The 2nd option is the clinic",
             ["2nd", "2nd option", "2nd clinic"]),
            ("Install v2 on the laptop",
             ["v2", "v2 laptop", "install v2"]),
            ("Seat a1 on the train",
             ["a1", "a1 train", "seat a1"]),
            ("Dentist at 9am, flight at 12pm, 3rd draft, 21st floor",
             ["9am", "12pm", "3rd", "21st", "9am 12pm 3rd", "3rd draft"]),
            ("The v3 b2 x9 modula701 branch from 2026",
             ["v3", "b2", "x9", "2026", "modula701", "v3 b2 x9",
              "modula701 2026 branch", "2026 branch"]),
            ("WORK is destroying my health",
             ["work", "WORK", "work?"]),
            ("Note: Sleep is when the panic starts",
             ["sleep", "Sleep", "note sleep", "sleep note"]),
            ("Reminder - Coffee before the clinic",
             ["coffee", "reminder coffee"]),
            ("The NASA iPhone CMake Porto shelf",
             ["NASA", "iPhone", "cmake", "Porto", "nasa shelf"]),
            ("SLEEP WORK COFFEE in the garden",
             ["sleep", "work", "coffee"]),
        ]
        let retriever = NodusMemoryRetriever()
        for pinned in [true, false] {
            for (memory, queries) in cases {
                var snapshot = NodusMemorySnapshot()
                snapshot.items = [item(memory, pinned: pinned)]
                for query in queries {
                    XCTAssertTrue(
                        retriever.retrieve(
                            query: query, snapshot: snapshot,
                            conversationID: nil, door: .promptedOnly).isEmpty,
                        "lone or digit term surfaced a memory: \(query) / \(memory)")
                }
            }
        }
        // Capitalised terms that merely co-occur, in any spelling,
        // are not a phrase; the phrase itself still works.
        var snapshot = NodusMemorySnapshot()
        snapshot.items = [item("WORK quiet garden SLEEP", pinned: true)]
        func prompted(_ query: String) -> [String] {
            retriever.retrieve(
                query: query, snapshot: snapshot, conversationID: nil,
                door: .promptedOnly).map(\.item.text)
        }
        XCTAssertTrue(prompted("work sleep").isEmpty)
        XCTAssertTrue(prompted("WORK SLEEP").isEmpty)
        XCTAssertEqual(prompted("quiet garden"), ["WORK quiet garden SLEEP"])
    }

    func testAskFirstThirdPersonAndFlatAdverbsContributeNoEvidence() {
        // Review 6342552639, blocker 2: -s verbs and non--ly
        // adverbs contribute no evidence alone, in a pair, or
        // towards the three -- pinned included. The verbs below
        // are in no list in the retriever, so only the final--s
        // rule can remove them, and plurals go with them.
        let retriever = NodusMemoryRetriever()
        func prompted(_ query: String, _ snapshot: NodusMemorySnapshot) -> [String] {
            retriever.retrieve(
                query: query, snapshot: snapshot, conversationID: nil,
                door: .promptedOnly).map(\.item.text)
        }
        let verbs = [
            "works", "runs", "walks", "talks", "sleeps", "jumps",
            "sings", "drives", "cooks", "plays", "reads", "writes",
            "eats", "drinks", "thinks", "looks", "keeps", "makes",
            "takes", "gives", "lives", "loves", "starts", "stops",
            "swims", "dances", "climbs", "paints", "builds", "fixes",
            "watches", "teaches", "passes", "misses", "kisses",
            "units", "seedlings", "tomatoes", "presets", "recipes",
        ]
        let adverbs = [
            "hard", "fast", "deep", "high", "loud", "quick", "slow",
            "straight", "direct", "clear", "close", "sharp", "soft",
            "strong", "tight", "wide", "bright", "smooth", "back",
            "home", "aloud", "uphill", "sideways", "nonstop",
        ]
        for word in verbs + adverbs {
            var snapshot = NodusMemorySnapshot()
            snapshot.items = [item("A quiet \(word) garden", pinned: true)]
            for query in ["\(word)?", "quiet \(word)", "\(word) garden",
                          "\(word) \(word) garden"] {
                XCTAssertTrue(
                    prompted(query, snapshot).isEmpty,
                    "-s or flat adverb surfaced a memory: \(query)")
            }
        }
        // The review's own phrases and three-term case, exact
        // shared wording, base-verb variants, and the same words
        // piled beside one real subject.
        let cases: [(memory: String, queries: [String])] = [
            ("She works hard every day",
             ["works hard", "works hard day"]),
            ("He runs fast in the park",
             ["runs fast", "runs fast park"]),
            ("She walks talks sleeps",
             ["walks talks", "walks talks sleeps", "sleeps talks walks"]),
            ("He jumps high, sings loud, drives fast, sleeps deep",
             ["jumps high", "sings loud", "drives fast", "sleeps deep",
              "jumps sings drives", "high loud fast deep"]),
            ("I work hard, run fast, sleep deep, walk home",
             ["work hard", "run fast", "sleep deep", "walk home",
              "hard fast deep"]),
            ("A quiet garden where she walks talks sleeps runs",
             ["walks talks sleeps garden", "walks talks garden",
              "runs fast garden", "works hard quiet"]),
            ("Always use metric units and tomato seedlings",
             ["metric units", "tomato seedlings", "units seedlings"]),
        ]
        for pinned in [true, false] {
            for (memory, queries) in cases {
                var snapshot = NodusMemorySnapshot()
                snapshot.items = [item(memory, pinned: pinned)]
                for query in queries {
                    XCTAssertTrue(
                        prompted(query, snapshot).isEmpty,
                        "-s or adverb evidence surfaced a memory: \(query) / \(memory)")
                }
            }
        }
        // A genuinely specific phrase in the same memories still
        // opens ask-first, pinned or not.
        for pinned in [true, false] {
            var snapshot = NodusMemorySnapshot()
            snapshot.items = [item(
                "A quiet garden where she walks talks sleeps", pinned: pinned)]
            XCTAssertEqual(
                prompted("quiet garden", snapshot),
                ["A quiet garden where she walks talks sleeps"])
        }
    }

    func testStoreGatesPersonalMemoryButNotASpecialistCasebook() async throws {
        let files = PrivateFileStore(domain: .nodusMemory)
        let filename = "doors-tests-\(UUID().uuidString).json"
        defer { try? files.remove(filename: filename) }
        // The closed door the absent cache produces, injected so the
        // test never touches the real defaults.
        let store = NodusMemoryStore(
            files: files, filename: filename, personalDoorAccess: { .denied })
        _ = try await store.add(
            text: "My sister is a doctor in Porto", kind: .personReference, scope: .global)
        let ember = NodusMemoryPartition.specialist(id: "ember")
        _ = try await store.add(
            text: "The Porto build uses CMake presets", kind: .project,
            scope: .global, partition: ember)
        let personal = await store.retrieve(query: "Porto", conversationID: nil)
        XCTAssertTrue(personal.isEmpty)
        // A Personal door does not govern a Specialist's own casebook,
        // and the owner's own reads are never doored.
        let casebook = await store.retrieve(query: "Porto", conversationID: nil, partition: ember)
        XCTAssertEqual(casebook.map(\.item.text), ["The Porto build uses CMake presets"])
        let snapshot = await store.snapshot()
        XCTAssertEqual(snapshot.items.count, 2)
    }
}
