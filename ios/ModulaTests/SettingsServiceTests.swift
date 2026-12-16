import AVFoundation
import SwiftUI
import XCTest
@testable import Modula

final class SettingsServiceTests: XCTestCase {
    private func json(_ text: String) throws -> JSONValue {
        try JSONDecoder().decode(JSONValue.self, from: Data(text.utf8))
    }

    func testStatusSnapshotDecodesLivePayload() throws {
        let value = try json("""
        {"status":"degraded","checkedAt":"2026-10-02T23:46:39.466Z","release":{"commit":"c7c46dfa3d85","builtAt":"2026-10-02T23:43:23Z"},
         "components":[
          {"id":"api","name":"API","state":"operational","latencyMs":13,"lastSeenAt":"2026-10-02T23:46:39.466Z","ageSeconds":0,"pending":null},
          {"id":"worker","name":"Background worker","state":"degraded","latencyMs":null,"lastSeenAt":"2026-10-02T23:40:00.000Z","ageSeconds":400,"pending":null},
          {"id":"jobs","name":"Job queue","state":"operational","latencyMs":null,"lastSeenAt":null,"ageSeconds":0,"pending":0},
          {"id":"mail","name":"Email delivery","state":"brand-new-state","latencyMs":null,"lastSeenAt":null,"ageSeconds":null,"pending":3}
         ]}
        """)
        let snapshot = try GreenfieldValueDecoder.decode(ServiceStatusSnapshot.self, from: value)
        XCTAssertEqual(snapshot.status, .degraded)
        XCTAssertEqual(snapshot.components.count, 4)
        XCTAssertEqual(snapshot.components[0].detail, "13 ms")
        XCTAssertEqual(snapshot.components[1].detail, "Heartbeat 6m ago")
        XCTAssertEqual(snapshot.components[2].detail, "Queue clear")
        XCTAssertEqual(snapshot.components[3].state, .unknown, "Unknown server states must not crash or read as healthy")
        XCTAssertEqual(snapshot.components[3].detail, "3 waiting")
        XCTAssertNotNil(snapshot.checkedDate)
        XCTAssertEqual(snapshot.release?.commit, "c7c46dfa3d85")
    }

    func testRadarEnergyOnlySweepsWithLiveSignal() {
        XCTAssertEqual(ServiceComponentState.operational.radarEnergy, 1)
        XCTAssertGreaterThan(ServiceComponentState.degraded.radarEnergy, 0)
        XCTAssertEqual(ServiceComponentState.outage.radarEnergy, 0)
        XCTAssertEqual(ServiceComponentState.unknown.radarEnergy, 0)
    }

    func testSupportContactDecodes() throws {
        let value = try json("""
        {"supportEmail":"support@modula.digital","categories":["help","bug"],"inAppCases":true,
         "limits":{"subjectMax":140,"messageMax":5000,"perHour":5},"diagnosticKeys":["appVersion","osVersion"]}
        """)
        let contact = try GreenfieldValueDecoder.decode(SupportContactInfo.self, from: value)
        XCTAssertEqual(contact.supportEmail, "support@modula.digital")
        XCTAssertTrue(contact.inAppCases)
        XCTAssertEqual(contact.limits.perHour, 5)
    }

    func testSupportDraftValidationMirrorsServerLimits() {
        var draft = SupportCaseDraft()
        XCTAssertFalse(draft.isValid)
        draft.subject = "  Hi "
        draft.message = "short"
        XCTAssertNotNil(draft.subjectProblem)
        XCTAssertNotNil(draft.messageProblem)
        draft.subject = "Upload fails"
        draft.message = "Uploading a photo stops at 80 percent every time."
        XCTAssertTrue(draft.isValid)
        draft.subject = String(repeating: "a", count: 141)
        XCTAssertFalse(draft.isValid)
    }

    // MARK: Find 258A — chosen, frozen diagnostics

    private func supportInputs(
        appVersion: String? = "1.0.0",
        networkPath: String? = "Wi-Fi",
        installedModules: Int = 3,
        storageFreeBytes: Int64? = 1_000_000_000
    ) -> SupportDiagnostics.Inputs {
        SupportDiagnostics.Inputs(
            appVersion: appVersion, appBuild: "42", debugBuild: false, osVersion: "26.0", deviceModel: "iPhone18,1",
            locale: "en_GB", timeZone: "Europe/London", apiHost: "api.modula.digital", networkPath: networkPath,
            lowPowerMode: false, reduceMotion: true, dynamicType: "Default", theme: "system",
            installedModules: installedModules, storageFreeBytes: storageFreeBytes
        )
    }

    func testDiagnosticsAreOffByDefaultAndOptingOutDiscardsTheCapture() {
        let scope = SupportDiagnosticsScope(accountID: "account-a", actingIdentityID: nil)
        var draft = SupportCaseDraft(category: .bug, subject: "Crash on open", message: "The app closes when I open Messages.")
        XCTAssertFalse(draft.attachDiagnostics, "Diagnostics are a choice, never pre-selected")
        XCTAssertNil(draft.diagnosticsCapture)
        XCTAssertNil(draft.body(currentScope: scope)["diagnostics"])

        var collections = 0
        draft.setAttachDiagnostics(true, scope: scope) { scope in
            collections += 1
            return SupportDiagnostics.capture(self.supportInputs(), scope: scope)
        }
        XCTAssertTrue(draft.attachDiagnostics)
        XCTAssertEqual(draft.body(currentScope: scope)["diagnostics"]?["osVersion"], .string("26.0"))
        XCTAssertEqual(draft.body(currentScope: scope)["category"], .string("bug"))

        draft.setAttachDiagnostics(false, scope: scope) { scope in
            collections += 1
            return SupportDiagnostics.capture(self.supportInputs(), scope: scope)
        }
        XCTAssertFalse(draft.attachDiagnostics)
        XCTAssertNil(draft.diagnosticsCapture, "Off discards the capture, it does not park it")
        XCTAssertNil(draft.body(currentScope: scope)["diagnostics"])
        XCTAssertEqual(collections, 1, "Turning diagnostics off collects nothing")
    }

    func testCaptureHappensOnceAndTheExactCaptureIsSent() {
        let scope = SupportDiagnosticsScope(accountID: "account-a", actingIdentityID: nil)
        var draft = SupportCaseDraft(category: .bug, subject: "Crash on open", message: "The app closes when I open Messages.")
        var collections = 0
        var network: String? = "Wi-Fi"
        var modules = 3
        let collect = { (scope: SupportDiagnosticsScope) -> SupportDiagnosticsCapture in
            collections += 1
            return SupportDiagnostics.capture(
                self.supportInputs(networkPath: network, installedModules: modules),
                scope: scope,
                capturedAt: Date(timeIntervalSince1970: 1_700_000_000)
            )
        }
        draft.setAttachDiagnostics(true, scope: scope, collect: collect)
        draft.setAttachDiagnostics(true, scope: scope, collect: collect)
        XCTAssertEqual(collections, 1, "Already on for this identity: no second collection")

        // The device moves on after review; the sent values must not.
        network = "Mobile data"
        modules = 9
        let capture = draft.diagnosticsCapture
        XCTAssertEqual(capture?.capturedAt, Date(timeIntervalSince1970: 1_700_000_000))
        XCTAssertEqual(
            draft.body(currentScope: scope)["diagnostics"],
            .object(Dictionary(uniqueKeysWithValues: (capture?.items ?? []).map { ($0.key, JSONValue.string($0.value)) })),
            "The body is the reviewed capture verbatim, nothing recomputed"
        )
        XCTAssertEqual(draft.body(currentScope: scope)["diagnostics"]?["networkPath"], .string("Wi-Fi"))
        XCTAssertEqual(draft.body(currentScope: scope)["diagnostics"]?["installedModules"], .string("3"))
        XCTAssertEqual(collections, 1)
    }

    func testRefreshIsTheOnlyWayToRecapture() {
        let scope = SupportDiagnosticsScope(accountID: "account-a", actingIdentityID: nil)
        var draft = SupportCaseDraft(subject: "Crash on open", message: "The app closes when I open Messages.")
        var collections = 0
        var network: String? = "Wi-Fi"
        let collect = { (scope: SupportDiagnosticsScope) -> SupportDiagnosticsCapture in
            collections += 1
            return SupportDiagnostics.capture(self.supportInputs(networkPath: network), scope: scope)
        }
        draft.refreshDiagnostics(scope: scope, collect: collect)
        XCTAssertEqual(collections, 0, "No refresh while diagnostics are off")

        draft.setAttachDiagnostics(true, scope: scope, collect: collect)
        network = "Mobile data"
        draft.refreshDiagnostics(scope: scope, collect: collect)
        XCTAssertEqual(collections, 2)
        XCTAssertEqual(draft.body(currentScope: scope)["diagnostics"]?["networkPath"], .string("Mobile data"))
    }

    func testMissingItemsAreDerivedFromTheRealCollectors() {
        let scope = SupportDiagnosticsScope(accountID: "account-a", actingIdentityID: nil)
        let full = SupportDiagnostics.capture(supportInputs(), scope: scope)
        XCTAssertEqual(full.missing.map(\.key), ["runtimeState"], "Allowed by the server, but no collector exists")
        XCTAssertEqual(full.missing.first?.label, "Runtime state")
        XCTAssertEqual(full.missing.first?.reason, .notCollected)
        XCTAssertFalse(full.items.contains { $0.key == "runtimeState" }, "Never invented")

        let partial = SupportDiagnostics.capture(
            supportInputs(appVersion: nil, networkPath: nil, storageFreeBytes: nil),
            scope: scope
        )
        XCTAssertEqual(partial.missing.map(\.key), ["appVersion", "networkPath", "runtimeState", "storageFree"])
        XCTAssertEqual(
            partial.missing.filter { $0.key != "runtimeState" }.map(\.reason),
            [.unavailableWhenCaptured, .unavailableWhenCaptured, .unavailableWhenCaptured]
        )
        XCTAssertTrue(Set(partial.items.map(\.key)).isDisjoint(with: partial.missing.map(\.key)))

        // A key the server does not allow here is neither sent nor
        // listed as missing; a key outside the catalogue is ignored.
        let limited = SupportDiagnostics.capture(
            supportInputs(appVersion: nil),
            allowed: ["appVersion", "osVersion", "someFutureKey"],
            scope: scope
        )
        XCTAssertEqual(limited.items.map(\.key), ["osVersion"])
        XCTAssertEqual(limited.missing.map(\.key), ["appVersion"])
    }

    func testStaleCaptureNeverSurvivesAnAccountOrIdentitySwitch() {
        let primary = SupportDiagnosticsScope(accountID: "account-a", actingIdentityID: nil)
        let acting = SupportDiagnosticsScope(accountID: "account-a", actingIdentityID: "identity-1")
        let other = SupportDiagnosticsScope(accountID: "account-b", actingIdentityID: nil)
        var draft = SupportCaseDraft(subject: "Crash on open", message: "The app closes when I open Messages.")
        var collections = 0
        let collect = { (scope: SupportDiagnosticsScope) -> SupportDiagnosticsCapture in
            collections += 1
            return SupportDiagnostics.capture(self.supportInputs(), scope: scope)
        }

        draft.setAttachDiagnostics(true, scope: primary, collect: collect)
        XCTAssertNil(draft.body(currentScope: other)["diagnostics"], "Fail-closed even before the switch is handled")
        XCTAssertNil(draft.body(currentScope: acting)["diagnostics"])
        XCTAssertFalse(draft.diagnosticsAreSendable(currentScope: other))
        draft.diagnosticsScopeChanged(to: acting)
        XCTAssertFalse(draft.attachDiagnostics, "Identity switch removes the capture and the choice")
        XCTAssertNil(draft.diagnosticsCapture)

        draft.setAttachDiagnostics(true, scope: acting, collect: collect)
        draft.refreshDiagnostics(scope: other, collect: collect)
        XCTAssertNil(draft.diagnosticsCapture, "A refresh never adopts a different account")
        XCTAssertEqual(collections, 2, "The refused refresh collected nothing")

        draft.setAttachDiagnostics(true, scope: primary, collect: collect)
        draft.diagnosticsScopeChanged(to: nil)
        XCTAssertNil(draft.diagnosticsCapture, "Signing out keeps nothing")

        // The composer calls this on dismissal.
        draft.setAttachDiagnostics(true, scope: primary, collect: collect)
        draft.discardDiagnostics()
        XCTAssertFalse(draft.attachDiagnostics)
        XCTAssertNil(draft.body(currentScope: primary)["diagnostics"])
    }

    func testAttachedWithoutACaptureBlocksInsteadOfComputingUnseenValues() {
        let scope = SupportDiagnosticsScope(accountID: "account-a", actingIdentityID: nil)
        var draft = SupportCaseDraft(subject: "Crash on open", message: "The app closes when I open Messages.")
        var collections = 0

        draft.setAttachDiagnostics(true, scope: nil) { scope in
            collections += 1
            return SupportDiagnostics.capture(self.supportInputs(), scope: scope)
        }
        XCTAssertFalse(draft.attachDiagnostics, "No signed-in identity, no capture")
        XCTAssertEqual(collections, 0)

        // A collector answering for the wrong scope is refused.
        draft.setAttachDiagnostics(true, scope: scope) { _ in
            SupportDiagnostics.capture(
                self.supportInputs(),
                scope: SupportDiagnosticsScope(accountID: "account-b", actingIdentityID: nil)
            )
        }
        XCTAssertFalse(draft.attachDiagnostics)
        XCTAssertNil(draft.diagnosticsCapture)

        draft.attachDiagnostics = true
        XCTAssertFalse(draft.diagnosticsAreSendable(currentScope: scope), "The composer blocks and explains")
        XCTAssertNil(draft.body(currentScope: scope)["diagnostics"], "And the body still invents nothing")
    }

    func testDiagnosticsRespectServerAllowList() {
        let inputs = SupportDiagnostics.Inputs(
            appVersion: "1.0.0", appBuild: "42", debugBuild: false, osVersion: "26.0", deviceModel: "iPhone18,1",
            locale: "en_GB", timeZone: "Europe/London", apiHost: "api.modula.digital", networkPath: "Wi-Fi",
            lowPowerMode: false, reduceMotion: true, dynamicType: "Default", theme: "system", installedModules: 3,
            storageFreeBytes: 1_000_000_000
        )
        let all = SupportDiagnostics.make(inputs)
        XCTAssertEqual(Set(all.map(\.key)), Set(SupportDiagnostics.allowedKeys.filter { $0 != "runtimeState" }))
        XCTAssertTrue(all.allSatisfy { SupportDiagnostics.allowedKeys.contains($0.key) })
        XCTAssertEqual(all.first { $0.key == "buildConfiguration" }?.value, "Release")
        let limited = SupportDiagnostics.make(inputs, allowed: ["appVersion", "osVersion"])
        XCTAssertEqual(limited.map(\.key), ["appVersion", "osVersion"])
    }

    func testCaseSummaryAndExportRowsDecode() throws {
        let summary = try GreenfieldValueDecoder.decode(SupportCaseSummary.self, from: try json("""
        {"caseId":"c1","reference":"MOD-7KQ2M9XA","category":"bug","subject":"Crash","state":"OPEN","createdAt":"2026-10-02T23:00:00.000Z","updatedAt":"2026-10-02T23:00:00.000Z","supportEmail":"support@modula.digital"}
        """))
        XCTAssertEqual(summary.reference, "MOD-7KQ2M9XA")
        XCTAssertNotNil(summary.createdDate)
        let row = try GreenfieldValueDecoder.decode(AccountDataRequestRow.self, from: try json("""
        {"data_request_id":"0192f0a0-1111-7222-8333-944445555666","state":"DISCOVERING","request_type":"EXPORT"}
        """))
        XCTAssertEqual(row.state, "DISCOVERING")
        XCTAssertNotNil(AccountExportModel.safeID(row.dataRequestId))
        XCTAssertNil(AccountExportModel.safeID("../../v1/admin"))
        XCTAssertEqual(AccountExportModel.stepLabel("COLLECTING"), "Collecting your data")
    }

    func testIdempotencyKeysAreHeaderSafe() {
        XCTAssertTrue(GreenfieldClient.isSafeIdempotencyKey("case-\(UUID().uuidString.lowercased())"))
        XCTAssertFalse(GreenfieldClient.isSafeIdempotencyKey("short"))
        XCTAssertFalse(GreenfieldClient.isSafeIdempotencyKey("bad key\r\nX-Injected: 1"))
    }

    func testDynamicTypeLabelsAreHumanReadable() {
        XCTAssertEqual(DynamicTypeSize.large.settingsLabel, "Default")
        XCTAssertEqual(DynamicTypeSize.accessibility3.settingsLabel, "Accessibility 3")
    }

    func testRegistryReflectsLiveHelpAndExport() {
        XCTAssertEqual(SettingsRegistry.destination(for: .help(.status))?.availability, .implemented)
        XCTAssertEqual(SettingsRegistry.destination(for: .help(.contact))?.availability, .implemented)
        XCTAssertEqual(SettingsRegistry.destination(for: .dataStorage(.export))?.availability, .implemented)
        XCTAssertTrue(SettingsRegistry.search(query: "support", includeDeveloper: false).contains { $0.route == .help(.contact) })
    }

    func testLegalRoutesResolveToInAppDocuments() {
        XCTAssertEqual(RouteParser.parse("/settings/about/privacy"), .settings(.about(.privacy)))
        XCTAssertEqual(RouteParser.parse("/settings/about/terms"), .settings(.about(.terms)))
        XCTAssertEqual(RouteSerializer.serialize(.settings(.about(.privacy))), "/settings/about/privacy")
        XCTAssertEqual(RouteSerializer.serialize(.settings(.about(.terms))), "/settings/about/terms")
        for route in [SettingsRoute.about(.privacy), .about(.terms)] {
            let destination = SettingsRegistry.destination(for: route)
            XCTAssertEqual(destination?.availability, .implemented)
            XCTAssertFalse(destination?.subtitle.contains("modula.digital") ?? true, "Legal pages live in the app, not on the web")
        }
        XCTAssertTrue(SettingsRegistry.search(query: "terms of service", includeDeveloper: false).contains { $0.route == .about(.terms) })
    }

    func testLegalDocumentsAreVersionedAndPortable() {
        for kind in LegalDocument.Kind.allCases {
            let document = LegalDocument.document(kind)
            XCTAssertEqual(document.kind, kind)
            XCTAssertFalse(document.version.isEmpty)
            XCTAssertNotNil(document.lastUpdatedDate, "lastUpdated must be yyyy-MM-dd")
            XCTAssertFalse(document.sections.isEmpty)
            XCTAssertEqual(Set(document.sections.map(\.id)).count, document.sections.count, "Section ids are scroll anchors and must be unique")
            let markdown = document.markdown
            XCTAssertTrue(markdown.hasPrefix("# \(document.title)"))
            XCTAssertTrue(markdown.contains(document.version))
            XCTAssertTrue(markdown.contains(document.lastUpdated))
            // Until owner/legal review flips the status, the draft notice must travel with every copy.
            XCTAssertEqual(markdown.contains("DRAFT"), document.isDraft)
        }
    }

    // MARK: - Data export status, resume and temporary files (S09)

    private func exportRow(state: String, expiresAt: String? = "2026-12-17T12:00:00.000Z") -> AccountDataRequestRow {
        AccountDataRequestRow(
            dataRequestId: "0192f0a0-1111-7222-8333-944445555666",
            state: state,
            accountId: nil,
            expiresAt: expiresAt
        )
    }

    func testExportStatusFailsClosedOnExpiryAndUnknownStates() throws {
        let now = try XCTUnwrap(AccountExportModel.parseServerDate("2026-12-10T12:00:00.000Z"))
        let expires = try XCTUnwrap(AccountExportModel.parseServerDate("2026-12-17T12:00:00.000Z"))
        XCTAssertEqual(AccountExportModel.status(of: exportRow(state: "DISCOVERING"), now: now), .collecting)
        XCTAssertEqual(AccountExportModel.status(of: exportRow(state: "COLLECTING"), now: now), .collecting)
        XCTAssertEqual(AccountExportModel.status(of: exportRow(state: "READY"), now: now), .ready(expires: expires))
        XCTAssertEqual(AccountExportModel.status(of: exportRow(state: "FAILED"), now: now), .failed)
        XCTAssertEqual(AccountExportModel.status(of: exportRow(state: "CANCELLED"), now: now), .failed)
        // An export is never COMPLETED on the server; a state this version does
        // not understand must not be downloaded.
        XCTAssertEqual(AccountExportModel.status(of: exportRow(state: "COMPLETED"), now: now), .unknown)
        XCTAssertEqual(AccountExportModel.status(of: exportRow(state: "SOMETHING_NEW"), now: now), .unknown)
        // Past, exactly at, missing or unparseable expiry is expired whatever
        // the state says.
        XCTAssertEqual(AccountExportModel.status(of: exportRow(state: "READY"), now: expires), .expired)
        XCTAssertEqual(AccountExportModel.status(of: exportRow(state: "READY", expiresAt: nil), now: now), .expired)
        XCTAssertEqual(AccountExportModel.status(of: exportRow(state: "READY", expiresAt: "soon"), now: now), .expired)
        XCTAssertEqual(AccountExportModel.status(of: exportRow(state: "COLLECTING", expiresAt: "2026-12-01T12:00:00.000Z"), now: now), .expired)
    }

    func testExportServerDatesParseWithAndWithoutFractionalSeconds() {
        XCTAssertEqual(
            AccountExportModel.parseServerDate("2026-12-17T12:00:00.000Z"),
            AccountExportModel.parseServerDate("2026-12-17T12:00:00Z")
        )
        XCTAssertNil(AccountExportModel.parseServerDate(""))
    }

    func testCurrentExportEnvelopeDecodesRowAndNull() throws {
        let current = try GreenfieldValueDecoder.decode(AccountDataCurrentExportEnvelope.self, from: try json("""
        {"request":{"data_request_id":"0192f0a0-1111-7222-8333-944445555666","state":"COLLECTING",
         "created_at":"2026-12-10T12:00:00.000Z","completed_at":null,"expires_at":"2026-12-17T12:00:00.000Z"}}
        """))
        XCTAssertEqual(current.request?.state, "COLLECTING")
        XCTAssertNil(current.request?.accountId, "The status endpoint sends no account id")
        XCTAssertNotNil(current.request?.expiryDate)
        let none = try GreenfieldValueDecoder.decode(AccountDataCurrentExportEnvelope.self, from: try json(#"{"request":null}"#))
        XCTAssertNil(none.request)
    }

    func testMissingCurrentEndpointIsOnly404OrNonEnvelope() {
        XCTAssertTrue(AccountExportModel.isMissingCurrentEndpoint(.rejected(404, "NOT_FOUND")))
        XCTAssertTrue(AccountExportModel.isMissingCurrentEndpoint(.invalidResponse))
        XCTAssertFalse(AccountExportModel.isMissingCurrentEndpoint(.rejected(401, "UNAUTHENTICATED")))
        XCTAssertFalse(AccountExportModel.isMissingCurrentEndpoint(.rejected(500, "SERVER_UNAVAILABLE")))
        XCTAssertFalse(AccountExportModel.isMissingCurrentEndpoint(.unauthenticated))
    }

    func testPendingExportIsBoundToOneAccountAndStoresNoAccountID() throws {
        let suite = "SettingsServiceTests.Export.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let pending = AccountExportPending(
            accountHash: AccountExportPendingStore.accountHash("account-a"),
            idempotencyKey: "export-0192f0a0-1111-7222-8333-944445555666",
            requestID: "0192f0a0-1111-7222-8333-944445555666"
        )
        AccountExportPendingStore.save(pending, defaults: defaults)
        XCTAssertEqual(AccountExportPendingStore.load(accountID: "account-a", defaults: defaults), pending)
        let stored = try XCTUnwrap(defaults.data(forKey: AccountExportPendingStore.key))
        XCTAssertFalse(String(decoding: stored, as: UTF8.self).contains("account-a"), "Only a hash of the account is stored")
        // Another identity can never resume it, and the record is removed.
        XCTAssertNil(AccountExportPendingStore.load(accountID: "account-b", defaults: defaults))
        XCTAssertNil(defaults.data(forKey: AccountExportPendingStore.key))
    }

    func testPendingExportDropsValuesThatNoLongerValidate() throws {
        let suite = "SettingsServiceTests.Export.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        AccountExportPendingStore.save(
            AccountExportPending(
                accountHash: AccountExportPendingStore.accountHash("account-a"),
                idempotencyKey: "bad key\r\nX-Injected: 1",
                requestID: "../../v1/admin"
            ),
            defaults: defaults
        )
        XCTAssertNil(AccountExportPendingStore.load(accountID: "account-a", defaults: defaults))
        XCTAssertNil(defaults.data(forKey: AccountExportPendingStore.key))
    }

    func testExportTemporaryFilesNeverCollideAndAreSwept() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("SettingsServiceTests-Export-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let now = try XCTUnwrap(AccountExportModel.parseServerDate("2026-12-10T12:00:00.000Z"))

        // Two downloads in the same second — the old minute-stamped name made
        // these the same file, so a ready URL could point at a later export.
        let first = try AccountExportTemporaryFiles.write(Data("one".utf8), in: root, now: now)
        let second = try AccountExportTemporaryFiles.write(Data("two".utf8), in: root, now: now)
        XCTAssertNotEqual(first, second)
        XCTAssertEqual(try Data(contentsOf: first), Data("one".utf8))
        XCTAssertEqual(try Data(contentsOf: second), Data("two".utf8))
        XCTAssertFalse(first.path.contains("account"), "No account identifier in an export path")

        // Discarding one download leaves the other, and a URL outside the
        // export directory is never deleted.
        let unrelated = root.appendingPathComponent("keep.txt")
        try Data("keep".utf8).write(to: unrelated)
        AccountExportTemporaryFiles.discard(first)
        XCTAssertFalse(FileManager.default.fileExists(atPath: first.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: second.path))
        AccountExportTemporaryFiles.discard(unrelated)
        XCTAssertTrue(FileManager.default.fileExists(atPath: unrelated.path))

        // The sweep removes the export directory and the legacy files the old
        // exporter never deleted, and nothing else.
        let legacy = root.appendingPathComponent("Modula-data-export-20261210-1200.json")
        try Data("old".utf8).write(to: legacy)
        AccountExportTemporaryFiles.sweep(in: root)
        XCTAssertFalse(FileManager.default.fileExists(atPath: second.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: legacy.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: unrelated.path))
    }

    func testCameraAccessLabelsAreTheRealIOSAnswer() {
        // The Camera page used to say only "System" beside a dead chevron.
        XCTAssertEqual(CameraSettingsHost.statusLabel(.authorized), "Allowed")
        XCTAssertEqual(CameraSettingsHost.statusLabel(.denied), "Not allowed")
        XCTAssertEqual(CameraSettingsHost.statusLabel(.restricted), "Restricted")
        XCTAssertEqual(CameraSettingsHost.statusLabel(.notDetermined), "Not asked yet")
    }
}

/// Finds 368/260: chart inspection only ever lands on a day the server
/// sent. Written, not run in this task (no Mac compile).
final class XFindsEarlyInsightsTests: XCTestCase {
    func testNearestIndexMatchesRealDaysOnly() {
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        let days = [start, start.addingTimeInterval(3 * 86_400), start.addingTimeInterval(10 * 86_400)]
        XCTAssertNil(CreatorInsightsView.nearestIndex(days: [], to: start))
        // A scrub into the gap snaps to a sent day, never invents one.
        XCTAssertEqual(CreatorInsightsView.nearestIndex(days: days, to: start.addingTimeInterval(86_400)), 0)
        XCTAssertEqual(CreatorInsightsView.nearestIndex(days: days, to: start.addingTimeInterval(2 * 86_400)), 1)
        XCTAssertEqual(CreatorInsightsView.nearestIndex(days: days, to: start.addingTimeInterval(99 * 86_400)), 2)
        // An exact tie keeps the earlier day, so the match is stable.
        XCTAssertEqual(CreatorInsightsView.nearestIndex(days: days, to: start.addingTimeInterval(1.5 * 86_400)), 0)
    }

    func testSteppedIndexNeverWrapsOrLeavesTheRecords() {
        XCTAssertNil(CreatorInsightsView.steppedIndex(count: 3, current: 0, step: -1))
        XCTAssertEqual(CreatorInsightsView.steppedIndex(count: 3, current: 0, step: 1), 1)
        XCTAssertEqual(CreatorInsightsView.steppedIndex(count: 3, current: 2, step: -1), 1)
        XCTAssertNil(CreatorInsightsView.steppedIndex(count: 3, current: 2, step: 1))
        XCTAssertNil(CreatorInsightsView.steppedIndex(count: 0, current: 0, step: 1))
    }
}

/// Batch I: the cached chart-day formatter keeps the exact fixed
/// UTC, en_GB, d MMM yyyy answer the per-call formatter gave.
/// Written, not run in this batch (no Mac compile).
final class BatchIChartDayLabelTests: XCTestCase {
    func testChartDayLabelIsStableAndUTC() {
        XCTAssertEqual(CreatorInsightsView.chartDayLabel(Date(timeIntervalSince1970: 0)), "1 Jan 1970")
        // 22:13 UTC: a local-zone formatter east of UTC could speak
        // the next day; the series day must stay the UTC day.
        let late = Date(timeIntervalSince1970: 1_700_000_000)
        XCTAssertEqual(CreatorInsightsView.chartDayLabel(late), "14 Nov 2023")
        XCTAssertEqual(CreatorInsightsView.chartDayLabel(late), CreatorInsightsView.chartDayLabel(late))
    }
}
