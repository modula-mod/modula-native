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
            query: "Porto CMake", snapshot: snapshot, conversationID: nil).isEmpty)
        XCTAssertTrue(retriever.retrieve(
            query: "Porto CMake", snapshot: snapshot, conversationID: nil,
            door: .denied).isEmpty)
        // Ask first: only what the person's own words matched, no
        // pinned injection.
        let prompted = retriever.retrieve(
            query: "Porto CMake", snapshot: snapshot, conversationID: nil,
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
            item("Always use the metric units", pinned: true),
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
        // One short content word inside a wider question is not
        // being asked about that memory.
        XCTAssertTrue(prompted("the build and the weather").isEmpty)
        // The single thing actually asked about, two meaningful
        // terms, and one distinctive term all count -- and the
        // pinned entry surfaces only through the same match.
        XCTAssertEqual(prompted("Porto?"), ["The Porto build uses CMake presets"])
        XCTAssertEqual(prompted("metric units please"), ["Always use the metric units"])
        XCTAssertEqual(prompted("sister weather"), ["My sister is a doctor"])
        XCTAssertEqual(prompted("Porto CMake"), ["The Porto build uses CMake presets"])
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
