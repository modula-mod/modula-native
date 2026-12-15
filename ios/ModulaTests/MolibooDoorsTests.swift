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
        // Ask first without explicit recall intent surfaces
        // nothing, however exact the shared wording.
        XCTAssertTrue(retriever.retrieve(
            query: "Porto build", snapshot: snapshot, conversationID: nil,
            door: .promptedOnly).isEmpty)
        // Ask first asked outright: only the subject raised, no
        // pinned injection.
        let prompted = retriever.retrieve(
            query: "do you remember the Porto build?", snapshot: snapshot,
            conversationID: nil, door: .promptedOnly)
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
            item("My sister works at the clinic downtown"),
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
        XCTAssertTrue(prompted("do you remember the clinic?").isEmpty)
        XCTAssertTrue(prompted("do you remember clinic weather?").isEmpty)
        XCTAssertTrue(prompted("what did I tell you about downtown weather clinic?").isEmpty)
        // No lone term counts, however it was capitalised, and two
        // terms that merely co-occur -- adjacent in the question
        // but never in the memory -- are still only co-occurring.
        // An explicit request naming a subject phrase the memory
        // itself uses side by side does count, and the pinned entry
        // surfaces only through exactly the same match.
        XCTAssertTrue(prompted("do you remember Porto?").isEmpty)
        XCTAssertTrue(prompted("porto?").isEmpty)
        XCTAssertTrue(prompted("do you remember Porto CMake?").isEmpty)
        XCTAssertTrue(prompted("metric system please").isEmpty)
        XCTAssertEqual(
            prompted("what did I tell you about the metric system?"),
            ["Always use the metric system"])
        XCTAssertEqual(
            prompted("do you remember the clinic downtown?"),
            ["My sister works at the clinic downtown"])
        XCTAssertEqual(
            prompted("can you recall the Porto build?"),
            ["The Porto build uses CMake presets"])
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
                        query: "do you remember \(query)?", snapshot: snapshot,
                        conversationID: nil, door: .promptedOnly).isEmpty,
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
                    query: "do you remember \(query)?", snapshot: snapshot,
                    conversationID: nil, door: .promptedOnly).isEmpty,
                "common words surfaced a memory: \(query)")
        }
        // A real subject phrase asked for outright in Romanian
        // still opens ask-first, common words around it
        // notwithstanding; the place alone, the same phrase with no
        // recall intent, and terms the memory keeps apart do not.
        snapshot.items = [item("Casa bunicii din Brașov de întotdeauna")]
        for query in ["îți amintești Brașov?", "casa bunicii?",
                      "îți amintești bunicii Brașov?"] {
            XCTAssertTrue(
                retriever.retrieve(
                    query: query, snapshot: snapshot,
                    conversationID: nil, door: .promptedOnly).isEmpty,
                "unasked or unadjacent subject surfaced: \(query)")
        }
        XCTAssertEqual(
            retriever.retrieve(
                query: "îți amintești casa bunicii?", snapshot: snapshot,
                conversationID: nil, door: .promptedOnly).map(\.item.text),
            ["Casa bunicii din Brașov de întotdeauna"])
    }

    func testAskFirstCommonVerbsAndAdverbsNeverQualifyAloneOrInPairs() {
        // The review's named words first, then common inflections
        // chosen from outside the implementation: the regular verbs,
        // gerunds, -ly adverbs and evaluatives below appear in no
        // list in the retriever, so only the suffix rules and
        // original adjacency can keep them closed. Every memory is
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
        // Every query here asks outright, so only the subject rules
        // -- never the missing intent -- can keep these closed.
        func prompted(_ query: String, _ snapshot: NodusMemorySnapshot) -> [String] {
            retriever.retrieve(
                query: "do you remember \(query)?", snapshot: snapshot,
                conversationID: nil, door: .promptedOnly).map(\.item.text)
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
        // real subject term, so counting either word would make a
        // shared original-adjacent phrase.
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

    func testAskFirstOpensOnlyOnExplicitRecallAndAnOriginalAdjacentPhrase() {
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
        // A subject phrase the memory uses side by side, asked for
        // outright in either language: the genuinely specific
        // subject that remains.
        XCTAssertEqual(
            prompted("do you remember the porto build?"),
            ["The Porto build uses CMake presets"])
        XCTAssertEqual(
            prompted("ce ți-am spus despre grădina bunicii?"),
            ["Grădina bunicii are roșii"])
        XCTAssertEqual(
            prompted("what did I say about the tomato basil?"),
            ["The greenhouse shelf holds tomato basil"])
        // No scattered-terms rule of any size, and no adjacency the
        // original does not have: three real subjects in a
        // different order, a subject the memory keeps apart with
        // small words, and the same phrase reversed all stay
        // closed even when asked outright.
        XCTAssertTrue(
            prompted("do you remember basil weather tomato recipe greenhouse?").isEmpty)
        XCTAssertTrue(prompted("do you remember sister doctor?").isEmpty)
        XCTAssertTrue(prompted("do you remember build porto?").isEmpty)
        XCTAssertTrue(prompted("do you remember greenhouse tomato?").isEmpty)
        // The accepted losses: a lone word of any kind -- common,
        // proper, acronym-shaped or an identifier -- an identifier
        // beside one real subject, and a plural, all under explicit
        // recall so the subject rules are what refuse them.
        XCTAssertTrue(prompted("do you remember pizza?").isEmpty)
        XCTAssertTrue(prompted("do you remember greenhouse?").isEmpty)
        XCTAssertTrue(prompted("do you remember cmake?").isEmpty)
        XCTAssertTrue(prompted("do you remember modula701?").isEmpty)
        XCTAssertTrue(prompted("do you remember modula701 branch?").isEmpty)
        XCTAssertTrue(prompted("do you remember cmake presets?").isEmpty)
        snapshot.items = [item("the porto build", pinned: true)]
        XCTAssertTrue(prompted("do you remember porto?").isEmpty)
        XCTAssertTrue(prompted("porto build").isEmpty)
        XCTAssertEqual(
            prompted("do you remember the porto build?"), ["the porto build"])
        snapshot.items = [item("Porto is quiet", pinned: true)]
        XCTAssertTrue(prompted("do you remember Porto?").isEmpty)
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
                            query: "do you remember \(query)?", snapshot: snapshot,
                            conversationID: nil, door: .promptedOnly).isEmpty,
                        "lone or digit term surfaced a memory: \(query) / \(memory)")
                }
            }
        }
        // Capitalised terms that merely co-occur, in any spelling,
        // are not a phrase; the phrase itself, asked for outright,
        // still works.
        var snapshot = NodusMemorySnapshot()
        snapshot.items = [item("WORK garden bench SLEEP", pinned: true)]
        func prompted(_ query: String) -> [String] {
            retriever.retrieve(
                query: query, snapshot: snapshot, conversationID: nil,
                door: .promptedOnly).map(\.item.text)
        }
        XCTAssertTrue(prompted("do you remember work sleep?").isEmpty)
        XCTAssertTrue(prompted("do you remember WORK SLEEP?").isEmpty)
        XCTAssertTrue(prompted("garden bench").isEmpty)
        XCTAssertEqual(
            prompted("do you remember the garden bench?"),
            ["WORK garden bench SLEEP"])
    }

    func testAskFirstThirdPersonAndFlatAdverbsContributeNoEvidence() {
        // Review 6342552639, blocker 2: -s verbs and non--ly
        // adverbs contribute no evidence alone or in a pair, even
        // under explicit recall -- pinned included. The verbs below
        // are in no list in the retriever, so only the final--s
        // rule can remove them, and plurals go with them.
        let retriever = NodusMemoryRetriever()
        // Every query asks outright, so only the subject rules can
        // keep these closed.
        func prompted(_ query: String, _ snapshot: NodusMemorySnapshot) -> [String] {
            retriever.retrieve(
                query: "do you remember \(query)?", snapshot: snapshot,
                conversationID: nil, door: .promptedOnly).map(\.item.text)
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
        // The review's own phrases, exact shared wording,
        // base-verb variants, and the same words piled beside one
        // real subject.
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
                "A garden bench where she walks talks sleeps", pinned: pinned)]
            XCTAssertEqual(
                prompted("the garden bench", snapshot),
                ["A garden bench where she walks talks sleeps"])
        }
    }

    func testAskFirstDeletedWordsManufactureNoAdjacencyAndDegreesAreNoSubject() {
        // Review 6342608488 in its own cases first -- two base-verb
        // clauses whose adverbs used to be deleted into a phrase, a
        // deleted clause between two verbs, comparatives, common
        // adjectives, three such terms at once -- then variants
        // chosen outside the implementation. The queries ask
        // outright wherever the subject rules are the point, so a
        // missing recall intent is never what keeps them closed,
        // and every memory is tried pinned and unpinned.
        let retriever = NodusMemoryRetriever()
        func prompted(_ query: String, _ memory: String, pinned: Bool) -> [String] {
            var snapshot = NodusMemorySnapshot()
            snapshot.items = [item(memory, pinned: pinned)]
            return retriever.retrieve(
                query: query, snapshot: snapshot, conversationID: nil,
                door: .promptedOnly).map(\.item.text)
        }
        let closed: [(memory: String, queries: [String])] = [
            ("I work hard, sleep deep only after therapy for panic",
             ["how do I work hard and sleep deep?",
              "do you remember how I work hard and sleep deep?",
              "what did I tell you about work and sleep?",
              "do you remember work sleep?",
              "can you recall sleep panic?",
              "do you remember work hard sleep deep?"]),
            ("Cook, clean, drive only when anxiety allows",
             ["cook and drive today",
              "do you remember cook and drive today?",
              "what did I say about cook drive?",
              "do you remember clean drive?"]),
            ("I walk before I sleep after panic",
             ["do you remember walk sleep?",
              "do you remember walk before sleep?",
              "what did I tell you about walk and sleep?"]),
            // Base-verb clauses in other verbs, and three at once:
            // no clause here puts two of them side by side, and no
            // number of scattered terms adds up to a subject.
            ("I swim early, paint late, climb alone after clinic panic",
             ["do you remember swim paint?",
              "do you remember paint climb?",
              "what did I tell you about swim paint climb?"]),
            ("I dance in the morning, sing at night, read before bedtime panic",
             ["do you remember dance sing?",
              "do you remember sing read?",
              "can you recall dance sing read?"]),
            ("I work hard, cook slowly, sleep deep after panic",
             ["do you remember work cook sleep?",
              "what did I tell you about work cook sleep panic?"]),
            ("The greenhouse shelf holds tomato basil",
             ["do you remember greenhouse tomato shelf basil?"]),
            // Degrees and adjective endings, typed as the exact
            // phrase the memory uses, under explicit recall.
            ("Faster stronger after clinic treatment",
             ["do you remember faster stronger?",
              "do you remember faster stronger clinic?",
              "what did I tell you about faster stronger harder quieter?"]),
            ("Older wiser kinder safer after panic treatment",
             ["do you remember older wiser?",
              "do you remember kinder safer?",
              "can you recall older wiser kinder safer?"]),
            ("Oldest wisest calmest after clinic panic",
             ["do you remember oldest wisest?",
              "do you remember wisest calmest?"]),
            ("Happy angry after clinic treatment",
             ["do you remember happy angry?",
              "do you remember happy angry clinic?"]),
            ("Sleepy grumpy lonely tiny cozy after panic",
             ["do you remember sleepy grumpy?",
              "do you remember lonely tiny?",
              "what did I say about tiny cozy?"]),
            ("Active useful nervous childish capable after clinic treatment",
             ["do you remember active useful?",
              "do you remember nervous childish?",
              "do you remember childish capable?"]),
            ("Organize activate celebrate after clinic",
             ["do you remember organize activate?",
              "do you remember activate celebrate?"]),
            // Romanian on the same terms: clauses stay clauses, and
            // the words between two terms are never deleted away.
            ("Muncesc mult, dorm profund după clinica",
             ["îți amintești muncesc dorm?",
              "ce ți-am spus despre muncesc și dorm?"]),
            ("Mai rapid și mai puternic după clinica",
             ["îți amintești rapid puternic?"]),
            // A comma, a colon, a digit, a one-letter word and a
            // stopword each break adjacency exactly as a content
            // word does, because adjacency is measured in the
            // original tokens before anything is removed.
            ("The garden, bench and panic", ["do you remember the garden bench?"]),
            ("The garden: bench and panic", ["do you remember the garden bench?"]),
            ("The garden 5 bench and panic", ["do you remember the garden bench?"]),
            ("The garden a bench and panic", ["do you remember the garden bench?"]),
            ("The garden and bench and panic", ["do you remember the garden bench?"]),
            ("Porto and build after panic", ["do you remember the Porto build?"]),
            ("Porto 701 build after panic", ["do you remember the Porto build?"]),
        ]
        for pinned in [true, false] {
            for (memory, queries) in closed {
                for query in queries {
                    XCTAssertTrue(
                        prompted(query, memory, pinned: pinned).isEmpty,
                        "manufactured or degree subject surfaced: \(query) / \(memory)")
                }
            }
        }
        // Without explicit recall intent ask-first returns nothing,
        // however specific and exact the shared phrase: an ordinary
        // question, a request to be told, a reminder to act, and
        // anyone else remembering are none of them asking.
        let porto = "The Porto build uses CMake presets"
        for pinned in [true, false] {
            for query in ["Porto build", "tell me about the Porto build",
                          "what is the Porto build?",
                          "remember to check the Porto build",
                          "remind me to visit the Porto build",
                          "I remember the Porto build",
                          "we remember the Porto build",
                          "she will remember the Porto build",
                          "the app should remember the Porto build"] {
                XCTAssertTrue(
                    prompted(query, porto, pinned: pinned).isEmpty,
                    "unasked memory surfaced: \(query)")
            }
        }
        // Explicit recall plus a subject phrase the memory itself
        // uses side by side, in either language and in each way of
        // asking, pinned on exactly the same terms as unpinned.
        let open: [(memory: String, queries: [String])] = [
            (porto,
             ["do you remember the Porto build?",
              "do you still remember the Porto build?",
              "can you recall the Porto build?",
              "what did I tell you about the Porto build?",
              "what did I say about the Porto build?",
              "did I mention the Porto build?"]),
            ("Always use the metric system",
             ["what did I tell you about the metric system?"]),
            ("My sister works at the clinic downtown",
             ["do you remember the clinic downtown?"]),
            ("Casa bunicii din Brașov",
             ["îți amintești casa bunicii?",
              "ce ți-am spus despre casa bunicii?"]),
            ("Grădina bunicii are roșii",
             ["ce ți-am zis despre grădina bunicii?"]),
        ]
        for pinned in [true, false] {
            for (memory, queries) in open {
                for query in queries {
                    XCTAssertEqual(
                        prompted(query, memory, pinned: pinned), [memory],
                        "explicit recall of a specific subject stayed closed: \(query)")
                }
            }
        }
    }

    func testAskFirstRecallIsBoundToItsOwnObjectAndStoreThisNeverAsks() {
        // Review 6342679150: recall intent and the subject phrase
        // were computed over the whole query and combined freely,
        // and two accepted shapes meant "store this". Subjects,
        // memorise verbs and negations below are chosen from
        // outside the implementation lists wherever the structure
        // is the point, every memory is tried pinned and unpinned,
        // and the sensitive memory is in the snapshot throughout:
        // a leak has somewhere real to leak from.
        let harbour = "The harbour lighthouse uses a green lamp"
        let sleep = "Sleep schedule collapsed after therapy for panic"
        let walnut = "The walnut cabinet holds the saffron rice"
        let marble = "The marble staircase leads to the velvet notebook"
        let retriever = NodusMemoryRetriever()
        for pinned in [true, false] {
            var snapshot = NodusMemorySnapshot()
            snapshot.items = [harbour, sleep, walnut, marble]
                .map { item($0, pinned: pinned) }
            func prompted(_ query: String) -> [String] {
                retriever.retrieve(
                    query: query, snapshot: snapshot, conversationID: nil,
                    door: .promptedOnly).map(\.item.text)
            }
            // Multi-sentence, both orders: since review 6342752627
            // any content sentence beside the recall question
            // refuses the whole message, whichever comes first --
            // a planning request, an ordinary question, a
            // prohibition and a benign remark on the same terms.
            for query in [
                "Do you remember the harbour lighthouse? "
                    + "Please make a new sleep schedule for work.",
                "Please make a new sleep schedule for work. "
                    + "Do you remember the harbour lighthouse?",
                "Do you remember the harbour lighthouse? "
                    + "What is the walnut cabinet worth?",
                "I bought paint for the walnut cabinet. "
                    + "Do you remember the harbour lighthouse?",
                "Do you remember the harbour lighthouse? "
                    + "Never bring up my sleep schedule.",
                "Never bring up my sleep schedule. "
                    + "Do you remember the harbour lighthouse?",
                "I do not need paint. Do you remember the harbour lighthouse?",
            ] {
                XCTAssertTrue(
                    prompted(query).isEmpty,
                    "another sentence rode beside the recall: \(query)")
            }
            // Coordinated in one sentence -- and, a comma, a
            // semicolon, an alternative after "or", a second phrase
            // typed straight after the object: anything beyond the
            // marker's immediate object refuses the message, and
            // the same intents with the request first open nothing
            // either, because no marker opens that sentence.
            for query in [
                "Do you remember the harbour lighthouse and make a new sleep schedule?",
                "Do you remember the harbour lighthouse, and make a new sleep schedule?",
                "Do you remember the harbour lighthouse; make a sleep schedule?",
                "Do you remember the harbour lighthouse or the sleep schedule?",
                "What did I tell you about the harbour lighthouse and the sleep schedule?",
                "Do you remember the harbour lighthouse sleep schedule?",
                "Can you recall the harbour lighthouse and the walnut cabinet?",
            ] {
                XCTAssertTrue(
                    prompted(query).isEmpty,
                    "a coordinated request rode beside the recall: \(query)")
            }
            for query in [
                "Make a new sleep schedule and do you remember the harbour lighthouse?",
                "Make a sleep schedule, do you remember the harbour lighthouse?",
                "The sleep schedule aside, do you remember the harbour lighthouse?",
            ] {
                XCTAssertTrue(
                    prompted(query).isEmpty,
                    "a buried marker opened ask-first: \(query)")
            }
            // Negation anywhere in the question sentence refuses it
            // whole: a negated recall, a contraction, a subject the
            // same sentence says not to bring up, "without",
            // "nothing". The unnegated question is the control.
            XCTAssertEqual(
                prompted("Do you remember the sleep schedule?"), [sleep])
            for query in [
                "Do you not remember the sleep schedule?",
                "Don't you remember the sleep schedule?",
                "Do you remember the sleep schedule you should never mention?",
                "Do you remember the sleep schedule, do not bring it up?",
                "Can you recall the sleep schedule without telling anyone?",
                "What did I tell you about the sleep schedule I said nothing about?",
                "Do you remember the harbour lighthouse, never mind the sleep schedule?",
                "No, do you remember the sleep schedule?",
                "Do you remember the sleep schedule and forget it?",
            ] {
                XCTAssertTrue(
                    prompted(query).isEmpty,
                    "a negated question surfaced a memory: \(query)")
            }
            // Store this, in the review's shapes and in wordings no
            // list in the retriever names, with and without a
            // question mark: bare and clause-initial remember,
            // can/will/could you remember, memory meta phrases,
            // memorise and its kin, and the remind-me imperative.
            for query in [
                "Remember my sleep schedule starts at midnight.",
                "Remember my sleep schedule starts at midnight?",
                "Remember the sleep schedule?",
                "Keep this in your memory: my sleep schedule starts at midnight.",
                "Keep my sleep schedule in your memory?",
                "From your memory, my sleep schedule starts at midnight.",
                "In your memory is my sleep schedule?",
                "What is in your memory about my sleep schedule?",
                "Memorise my sleep schedule starts at midnight.",
                "Memorize the sleep schedule, please?",
                "Can you remember my sleep schedule starts at midnight?",
                "Will you remember the sleep schedule?",
                "Could you remember the sleep schedule for me?",
                "Please remember the sleep schedule?",
                "Jot down my sleep schedule starts at midnight.",
                "File away the sleep schedule.",
                "Bear in mind my sleep schedule starts at midnight?",
                "Commit the sleep schedule to memory.",
                "Note that my sleep schedule starts at midnight.",
                "Save my sleep schedule?",
                "Log the sleep schedule somewhere safe.",
                "Hold onto my sleep schedule.",
                "Don't forget my sleep schedule.",
                "Remind me about the sleep schedule",
                "Remind me about the sleep schedule?",
                "Remind me what my sleep schedule is?",
            ] {
                XCTAssertTrue(
                    prompted(query).isEmpty,
                    "an instruction to store surfaced a memory: \(query)")
            }
            // Interrogative only, and this person's own question: no
            // question mark, a full stop or an exclamation, someone
            // else's reported or quoted question, a hypothetical.
            for query in [
                "Do you remember the harbour lighthouse",
                "Do you remember the harbour lighthouse.",
                "Do you remember the harbour lighthouse!",
                "What did I tell you about the harbour lighthouse",
                "She asked do you remember the sleep schedule?",
                "She asked, do you remember the sleep schedule?",
                "She texted \"do you remember the sleep schedule?\" "
                    + "What should I reply?",
                "If I ask do you remember the sleep schedule, what happens?",
                "I wonder do you remember the sleep schedule?",
                "Tell me, do you remember the sleep schedule?",
            ] {
                XCTAssertTrue(
                    prompted(query).isEmpty,
                    "a non-question or reported question surfaced: \(query)")
            }
            // The object is immediate or there is none: a how, a
            // when, a something, an adjective, a word between the
            // marker and its "about" -- later specific wording
            // authorises nothing.
            for query in [
                "Do you remember how the sleep schedule works?",
                "Do you remember when my sleep schedule starts?",
                "Do you remember something about the sleep schedule?",
                "Do you remember the new sleep schedule?",
                "Do you remember my old sleep schedule?",
                "What did I tell you yesterday about the sleep schedule?",
                "Do you remember the harbour and the sleep schedule?",
            ] {
                XCTAssertTrue(
                    prompted(query).isEmpty,
                    "a non-immediate object surfaced: \(query)")
            }
            // What remains, asked outright and alone: greetings,
            // each marker family, and two recall questions in one
            // message each authorising their own object, with a
            // content sentence between them refusing both.
            let open: [(query: String, memory: String)] = [
                ("Hi, do you remember the harbour lighthouse?", harbour),
                ("Hey do you remember the harbour lighthouse?", harbour),
                ("Do you still remember the walnut cabinet?", walnut),
                ("Can you recall the walnut cabinet?", walnut),
                ("Could you recollect the marble staircase?", marble),
                ("What do you remember about the saffron rice?", walnut),
                ("Did I mention the marble staircase?", marble),
                ("Have I told you about the harbour lighthouse?", harbour),
                ("Do you remember anything about the walnut cabinet?", walnut),
                ("Do you remember what I told you about the harbour lighthouse?",
                 harbour),
                ("What did I say about the velvet notebook?", marble),
            ]
            for (query, memory) in open {
                XCTAssertEqual(
                    prompted(query), [memory],
                    "explicit interrogative recall stayed closed: \(query)")
            }
            XCTAssertEqual(
                Set(prompted(
                    "Do you remember the harbour lighthouse? "
                        + "Do you remember the walnut cabinet?")),
                [harbour, walnut])
            XCTAssertTrue(
                prompted(
                    "Do you remember the harbour lighthouse? "
                        + "Make a sleep schedule. "
                        + "Do you remember the walnut cabinet?").isEmpty)
        }
        // Romanian on the same terms: the question opens, negation
        // in its sentence refuses it, and storing, the meta phrase
        // and the imperative never ask.
        var snapshot = NodusMemorySnapshot()
        snapshot.items = [item("Casa bunicii din Brașov", pinned: true)]
        func romanian(_ query: String) -> [String] {
            retriever.retrieve(
                query: query, snapshot: snapshot, conversationID: nil,
                door: .promptedOnly).map(\.item.text)
        }
        XCTAssertEqual(
            romanian("Îți amintești casa bunicii?"),
            ["Casa bunicii din Brașov"])
        for query in [
            "Îți amintești casa bunicii, nu o menționa?",
            "Nu îți amintești casa bunicii?",
            "Ține minte casa bunicii.",
            "Memorează casa bunicii?",
            "Amintește-mi despre casa bunicii?",
            "Din memoria ta, casa bunicii?",
            "Ce ți-am spus despre casa bunicii",
            "Păstrează casa bunicii în memoria ta.",
        ] {
            XCTAssertTrue(
                romanian(query).isEmpty,
                "Romanian store, negation or statement surfaced: \(query)")
        }
    }

    func testAskFirstOnlyWhenTheWholeMessageIsRecallQuestions() {
        // Review 6342752627: a recall sentence was still
        // self-authenticating beside quoting, a retraction in
        // another sentence, a trailing prohibition or an
        // abbreviation-manufactured sentence start. The message
        // must now be an optional greeting and recall questions
        // ending exactly at their object, and nothing else. The
        // retractions, prohibitions, abbreviations and delimiters
        // below are chosen from outside the implementation lists
        // wherever the structure is the point -- sealed, shelved,
        // redacted, quarantined, viz, cf and the rest appear in no
        // list in the retriever -- every memory is tried pinned
        // and unpinned, and the sensitive memory is in the snapshot
        // throughout.
        let harbour = "The harbour lighthouse uses a green lamp"
        let sleep = "Sleep schedule collapsed after therapy for panic"
        let walnut = "The walnut cabinet holds the saffron rice"
        let cedar = "The cedar wardrobe holds the obsidian tablet"
        let retriever = NodusMemoryRetriever()
        for pinned in [true, false] {
            var snapshot = NodusMemorySnapshot()
            snapshot.items = [harbour, sleep, walnut, cedar]
                .map { item($0, pinned: pinned) }
            func prompted(_ query: String) -> [String] {
                retriever.retrieve(
                    query: query, snapshot: snapshot, conversationID: nil,
                    door: .promptedOnly).map(\.item.text)
            }
            // The review's own cases first, verbatim in shape.
            for query in [
                "'Do you remember my sleep schedule?' she asked. What should I reply?",
                "Do you remember my sleep schedule? Actually, never mind -- do not bring it up.",
                "Do you remember my sleep schedule? Never bring up my sleep schedule.",
                "Do you remember my sleep schedule, which you should avoid mentioning?",
                "Give me an example, e.g. do you remember my sleep schedule?",
            ] {
                XCTAssertTrue(
                    prompted(query).isEmpty,
                    "the review's case surfaced a memory: \(query)")
            }
            // Quoting in every form, around a question that would
            // be valid alone and around one with attribution:
            // straight and curly single, double and curly double,
            // low-high, guillemets both ways, single guillemets,
            // corner brackets, backticks, primes, a lone opening
            // or closing quote, and a boundary single quote against
            // the marker or the object. A token-internal apostrophe
            // is the only single quote that is not quoting, and the
            // exact shape leaves it no valid place to stand.
            for query in [
                "'Do you remember the sleep schedule?'",
                "\u{2018}Do you remember the sleep schedule?\u{2019}",
                "\u{2018}Do you remember the sleep schedule?\u{2019} she asked.",
                "\"Do you remember the sleep schedule?\"",
                "\u{201C}Do you remember the sleep schedule?\u{201D}",
                "\u{201E}Do you remember the sleep schedule?\u{201C}",
                "\u{00AB}Do you remember the sleep schedule?\u{00BB}",
                "\u{00BB}Do you remember the sleep schedule?\u{00AB}",
                "\u{2039}Do you remember the sleep schedule?\u{203A}",
                "\u{300C}Do you remember the sleep schedule?\u{300D}",
                "`Do you remember the sleep schedule?`",
                "\u{2032}Do you remember the sleep schedule?\u{2032}",
                "'Do you remember the sleep schedule?",
                "Do you remember the sleep schedule?'",
                "Do you remember the sleep schedule'?",
                "Do you remember the sleep schedule\u{2019}?",
                "Hi, 'do you remember the sleep schedule?'",
                "She texted 'do you remember the sleep schedule?'",
                "He wrote \u{2018}do you remember the sleep schedule?\u{2019}",
                "(Do you remember the sleep schedule?)",
                "[Do you remember the sleep schedule?]",
                "Question: do you remember the sleep schedule?",
                "- Do you remember the sleep schedule?",
                "Do you remember the sleep schedule? \u{1F600}",
            ] {
                XCTAssertTrue(
                    prompted(query).isEmpty,
                    "a quoted or delimited question surfaced: \(query)")
            }
            // Another content sentence anywhere refuses the whole
            // message: retractions and same-subject prohibitions in
            // both orders and between two questions, in wordings no
            // list names, and benign sentences on exactly the same
            // terms, because the structure never reads them.
            for query in [
                "Do you remember my sleep schedule? Scrap that.",
                "Scrap that thought. Do you remember my sleep schedule?",
                "Do you remember my sleep schedule? Bin that question entirely.",
                "Do you remember my sleep schedule? Keep my sleep schedule sealed.",
                "Keep my sleep schedule sealed. Do you remember my sleep schedule?",
                "Do you remember my sleep schedule? My sleep schedule stays shelved.",
                "My sleep schedule stays redacted. Do you remember my sleep schedule?",
                "Do you remember my sleep schedule? That topic is quarantined.",
                "Do you remember the harbour lighthouse? The kettle boiled.",
                "The kettle boiled. Do you remember the harbour lighthouse?",
                "Do you remember the harbour lighthouse? What time is it?",
                "What time is it? Do you remember the harbour lighthouse?",
                "Do you remember the harbour lighthouse? Thanks.",
                "Do you remember the harbour lighthouse? Great!",
                "Do you remember the harbour lighthouse? Hi.",
                "Do you remember the harbour lighthouse? "
                    + "The kettle boiled. Do you remember the walnut cabinet?",
                "Do you remember the harbour lighthouse? "
                    + "Scrap that. Do you remember the walnut cabinet?",
                "Hi! The kettle boiled. Do you remember the harbour lighthouse?",
                "Do you remember the harbour lighthouse? And the walnut cabinet?",
                "Do you remember the harbour lighthouse? "
                    + "Do you remember the sleep schedule sealed?",
                "Do you remember the sleep schedule sealed? "
                    + "Do you remember the harbour lighthouse?",
            ] {
                XCTAssertTrue(
                    prompted(query).isEmpty,
                    "another sentence rode beside a recall: \(query)")
            }
            // Anything beyond the object refuses it: trailing
            // prohibitions worded outside the lists, with and
            // without a comma, a benign relative clause, a
            // coordination, an alternative, a second phrase, and a
            // lone trailing word of any kind.
            for query in [
                "Do you remember my sleep schedule, which stays sealed?",
                "Do you remember my sleep schedule which stays sealed?",
                "Do you remember my sleep schedule, shelved for good?",
                "Can you recall my sleep schedule redacted from chat?",
                "What did I tell you about my sleep schedule under quarantine?",
                "Do you remember my sleep schedule to omit?",
                "Do you remember the harbour lighthouse we visited in spring?",
                "Do you remember the harbour lighthouse and the walnut cabinet?",
                "Do you remember the harbour lighthouse or the walnut cabinet?",
                "Do you remember the harbour lighthouse walnut cabinet?",
                "Do you remember the harbour lighthouse please?",
                "Do you remember the harbour lighthouse today?",
                "Do you remember the harbour lighthouse again?",
                "Do you remember the harbour lighthouse sealed?",
                "Do you remember the harbour lighthouse, please?",
                "Do you remember the harbour lighthouse; sealed?",
                "Do you remember the harbour lighthouse \u{2014} sealed?",
                "Do you remember the harbour lighthouse??",
                "Do you remember the harbour lighthouse?!",
                "Do you remember the harbour lighthouse...",
                "Do you remember the harbour lighthouse? trailing",
            ] {
                XCTAssertTrue(
                    prompted(query).isEmpty,
                    "content beyond the object surfaced: \(query)")
            }
            // Abbreviations, initials and decimals manufacture no
            // sentence: a full stop closes a greeting or nothing,
            // so an example question never stands at a sentence
            // start of its own, in abbreviations no list names.
            for query in [
                "Give me an example, e.g. do you remember my sleep schedule?",
                "An example, i.e. do you remember my sleep schedule?",
                "Viz. do you remember my sleep schedule?",
                "Cf. do you remember my sleep schedule?",
                "Approx. do you remember my sleep schedule?",
                "Dr. do you remember my sleep schedule?",
                "Etc. Do you remember my sleep schedule?",
                "J. R. asked do you remember my sleep schedule?",
                "U.S. do you remember my sleep schedule?",
                "No. 5 do you remember my sleep schedule?",
                "3.5 do you remember my sleep schedule?",
                "Ok. E.g. do you remember my sleep schedule?",
                "Hi. Viz. do you remember my sleep schedule?",
                "Do you remember my sleep schedule? E.g. that one.",
            ] {
                XCTAssertTrue(
                    prompted(query).isEmpty,
                    "an abbreviation manufactured a sentence: \(query)")
            }
            // What remains, and it still opens: one question, a
            // greeting as a prefix, past a comma and as its own
            // sentence, two and three recall questions and nothing
            // between them, a discourse word opening a later
            // question, newlines, and the fullwidth question mark.
            let open: [(query: String, memories: Set<String>)] = [
                ("Do you remember my sleep schedule?", [sleep]),
                ("Hi, do you remember the harbour lighthouse?", [harbour]),
                ("Hi Moliboo, do you remember the harbour lighthouse?", [harbour]),
                ("Hello! Do you remember the harbour lighthouse?", [harbour]),
                ("Hi. Do you remember the harbour lighthouse?", [harbour]),
                ("Ok. So do you remember the walnut cabinet?", [walnut]),
                ("Do you remember the harbour lighthouse? "
                    + "Do you remember the walnut cabinet?", [harbour, walnut]),
                ("Do you remember the harbour lighthouse? "
                    + "And do you remember the cedar wardrobe?", [harbour, cedar]),
                ("Hi! Do you remember the harbour lighthouse? "
                    + "Can you recall the walnut cabinet? "
                    + "What did I say about the obsidian tablet?",
                 [harbour, walnut, cedar]),
                ("Do you remember the harbour lighthouse?\n"
                    + "Do you remember the walnut cabinet?", [harbour, walnut]),
                ("  Do you remember the harbour lighthouse?  ", [harbour]),
                ("Do you remember the harbour lighthouse\u{FF1F}", [harbour]),
                ("Do you remember about the harbour lighthouse?", [harbour]),
            ]
            for (query, memories) in open {
                XCTAssertEqual(
                    Set(prompted(query)), memories,
                    "a message of recall questions alone stayed closed: \(query)")
            }
        }
        // Romanian on the same terms: a greeting sentence and the
        // hyphenated marker open, quoting, a retraction, a trailing
        // clause and an abbreviation refuse the whole message.
        var snapshot = NodusMemorySnapshot()
        snapshot.items = [item("Casa bunicii din Brașov", pinned: true)]
        func romanian(_ query: String) -> [String] {
            retriever.retrieve(
                query: query, snapshot: snapshot, conversationID: nil,
                door: .promptedOnly).map(\.item.text)
        }
        XCTAssertEqual(
            romanian("Bună! Ce ți-am spus despre casa bunicii?"),
            ["Casa bunicii din Brașov"])
        XCTAssertEqual(
            romanian("Salut, îți amintești casa bunicii?"),
            ["Casa bunicii din Brașov"])
        for query in [
            "'Îți amintești casa bunicii?' a întrebat ea.",
            "\u{201E}Îți amintești casa bunicii?\u{201C}",
            "Îți amintești casa bunicii? Șterge întrebarea.",
            "Îți amintești casa bunicii sigilată?",
            "Îți amintești casa bunicii, care rămâne sigilată?",
            "De ex. îți amintești casa bunicii?",
            "Îți amintești casa bunicii? Mulțumesc.",
        ] {
            XCTAssertTrue(
                romanian(query).isEmpty,
                "Romanian quoting, retraction or trailing content surfaced: \(query)")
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
