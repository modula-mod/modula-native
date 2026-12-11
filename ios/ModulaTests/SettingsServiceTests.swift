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

    func testDraftBodyOmitsDiagnosticsWhenOptedOut() {
        var draft = SupportCaseDraft(category: .bug, subject: "Crash on open", message: "The app closes when I open Messages.", attachDiagnostics: true)
        let diagnostics = [SupportDiagnostic(key: "osVersion", label: "iOS version", value: "26.0")]
        XCTAssertEqual(draft.body(diagnostics: diagnostics)["diagnostics"]?["osVersion"], .string("26.0"))
        XCTAssertEqual(draft.body(diagnostics: diagnostics)["category"], .string("bug"))
        draft.attachDiagnostics = false
        XCTAssertNil(draft.body(diagnostics: diagnostics)["diagnostics"])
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
}
