import XCTest
@testable import Modula

/// Closed Finance bridge vocabulary: JS can never supply a URL, a total, a
/// status, a float amount or another module's Finance actions.
@MainActor
final class FinanceBridgeTests: XCTestCase {
    private func parse(_ action: String, _ params: [String: Any] = [:],
                       moduleID: String = FinanceBridge.moduleID) -> FinanceBackendRequest? {
        FinanceBackendRequest.parse(action: action, params: params, moduleID: moduleID)
    }
    private var expense: [String: Any] {
        ["idempotencyKey": "12345678-1234-1234-1234-1234567890ab", "kind": "expense",
         "amountMinor": 1_250, "currency": "GBP", "occurredOn": "2026-12-10", "title": "Train",
         "counterparty": NSNull(), "category": "Travel", "note": NSNull(),
         "receiptAttachmentId": NSNull()]
    }
    private var invoice: [String: Any] {
        ["idempotencyKey": "12345678-1234-1234-1234-1234567890ab", "currency": "GBP",
         "clientName": "Acme", "clientEmail": NSNull(), "clientAddress": NSNull(),
         "issueDate": "2026-12-10", "dueDate": "2026-12-24", "taxRateBps": 2_000,
         "discountMinor": 0, "notes": NSNull(), "internalNote": NSNull(),
         "lines": [["description": "Design", "quantityThousandths": 1_500, "unitPriceMinor": 10_000]]]
    }

    func testForeignModuleGetsNothing() {
        XCTAssertNil(parse("finance.overview", moduleID: "digital.modula.vault-notes"))
        XCTAssertNil(parse("finance.entries.create", expense, moduleID: "com.example.other"))
        let manifest = ModuleManifest(id: "com.example.other", name: "Other", version: "1.0.0",
                                      runtime: "react-native", entry: "other",
                                      permissions: ["finance.overview", "haptics.confirmation", "haptics.selection"],
                                      minHostVersion: "0.1.0", minBridgeVersion: "0.1.0", collections: nil)
        let grant = ModulePolicy.grant(manifest: manifest, descriptor: nil,
                                       supported: ModuleCapabilityBroker.supported)
        XCTAssertEqual(grant.granted, ["haptics.selection"])
        XCTAssertEqual(Set(grant.denied), ["finance.overview", "haptics.confirmation"])
    }

    private var financeManifest: ModuleManifest {
        ModuleManifest(id: FinanceBridge.moduleID, name: "Finance", version: "1.0.0",
                       runtime: "react-native", entry: "finance",
                       permissions: Array(FinanceBridge.actions) + ["haptics.selection"],
                       minHostVersion: "0.1.0", minBridgeVersion: "0.1.0", collections: nil)
    }
    private func descriptor(moduleID: String = FinanceBridge.moduleID,
                            granted: [String] = ["finance:earnings:read", "finance:bookkeeping:read",
                                                 "finance:bookkeeping:write"]) throws -> ModuleInstallDescriptor {
        try XCTUnwrap(ModuleInstallDescriptor(json: .object([
            "descriptorVersion": .string("1.0.0"), "moduleId": .string(moduleID),
            "version": .string("1.0.0"), "registryReleaseId": .string("module-release:test:1.0.0"),
            "descriptorSha256": .string(String(repeating: "a", count: 64)),
            "permissions": .object(["granted": .array(granted.map { .string($0) })]),
        ])))
    }

    func testFinanceManifestIsGrantedItsActionsOnlyUnderItsDescriptor() throws {
        let grant = ModulePolicy.grant(manifest: financeManifest, descriptor: try descriptor(),
                                       supported: ModuleCapabilityBroker.supported)
        XCTAssertEqual(grant.granted, FinanceBridge.actions.union(["haptics.selection"]))
        XCTAssertTrue(grant.requiredDenied.isEmpty)
    }

    /// Bundled code is not an installation: a nil descriptor (catalogue not
    /// loaded, no verified descriptor) or another module's descriptor grants
    /// no Finance action, and the withheld actions block the session.
    func testNilOrForeignDescriptorGrantsNoFinance() throws {
        for descriptor in [nil, try descriptor(moduleID: "com.example.other")] as [ModuleInstallDescriptor?] {
            let grant = ModulePolicy.grant(manifest: financeManifest, descriptor: descriptor,
                                           supported: ModuleCapabilityBroker.supported)
            XCTAssertEqual(grant.granted, ["haptics.selection"])
            XCTAssertEqual(Set(grant.requiredDenied), FinanceBridge.actions)
        }
    }

    /// The broker is never the Finance executor. Declarative
    /// capability.invoke reaches it directly, so no session -- foreign,
    /// ungranted, or Finance itself -- may be told "ok" for Face ID,
    /// sharing or any scoped action; only ModulaBridge runs them.
    func testBrokerNeverAnswersFinance() {
        let environment = ModuleEnvironment(colorScheme: "light", oled: false, reduceMotion: false, textScale: 1)
        let foreign = ModuleManifest(id: "com.example.other", name: "Other", version: "1.0.0",
                                     runtime: "react-native", entry: "other",
                                     permissions: ["finance.biometric.confirm", "finance.invoices.share",
                                                   "haptics.confirmation", "haptics.selection"],
                                     minHostVersion: "0.1.0", minBridgeVersion: "0.1.0", collections: nil)
        // Even a session constructed with the scoped capabilities already in
        // its grant set (policy would never produce one) gets no fake ok.
        for manifest in [foreign, financeManifest] {
            let session = ModuleSession(manifest: manifest, environment: environment,
                                        granted: Set(manifest.permissions))
            for capability in FinanceBridge.actions {
                XCTAssertEqual(ModuleCapabilityBroker.invoke(capability, session: session, localOnly: false),
                               "PERMISSION_DENIED", capability)
            }
            XCTAssertEqual(ModuleCapabilityBroker.invoke("finance.unknown", session: session, localOnly: false),
                           "PERMISSION_DENIED")
        }
        XCTAssertFalse(ModulePolicy.registryAllows("finance.unknown", granted: ["finance:bookkeeping:write"]))
    }

    /// The Debug UI preview is zero-grant: no scoped action survives it,
    /// with or without a descriptor, and it blocks nothing — while the
    /// ordinary nil-descriptor session above still blocks. A foreign
    /// manifest cannot use the preview flag to keep anything either.
    func testBundledPreviewGrantsNoFinanceAndRequiresNothing() throws {
        for descriptor in [nil, try descriptor()] as [ModuleInstallDescriptor?] {
            let grant = ModulePolicy.grant(manifest: financeManifest, descriptor: descriptor,
                                           supported: ModuleCapabilityBroker.supported,
                                           bundledPreview: true)
            XCTAssertEqual(grant.granted, ["haptics.selection"])
            XCTAssertTrue(grant.requiredDenied.isEmpty)
            XCTAssertTrue(grant.granted.isDisjoint(with: FinanceBridge.actions))
        }
        let foreign = ModuleManifest(id: "com.example.other", name: "Other", version: "1.0.0",
                                     runtime: "react-native", entry: "other",
                                     permissions: ["finance.overview", "haptics.selection"],
                                     minHostVersion: "0.1.0", minBridgeVersion: "0.1.0", collections: nil)
        XCTAssertEqual(ModulePolicy.grant(manifest: foreign, descriptor: nil,
                                          supported: ModuleCapabilityBroker.supported,
                                          bundledPreview: true).granted, ["haptics.selection"])
    }

    /// Host-side preview gate (Debug test builds): /preview opens the
    /// bundled screens with no Finance capability even when the catalogue
    /// says not installed; the ordinary path still blocks as not-installed,
    /// and an untrusted release blocks the preview too.
    func testPreviewSessionIsZeroGrantAndOrdinaryGateUnchanged() {
        let environment = ModuleEnvironment(colorScheme: "light", oled: false, reduceMotion: false, textScale: 1)
        let runtime = ModuleRuntimeController(manifests: [financeManifest])
        runtime.installationGate = { _ in .notInstalled }
        let preview = runtime.prepare(moduleID: FinanceBridge.moduleID, environment: environment,
                                      initialLocalPath: FinanceBridge.previewPath)
        XCTAssertNotNil(preview)
        XCTAssertNotEqual(preview?.state, .notInstalled)
        XCTAssertNotEqual(preview?.state, .permissionDenied)
        XCTAssertTrue(preview?.grantedCapabilities.isDisjoint(with: FinanceBridge.actions) == true)
        XCTAssertEqual(runtime.prepare(moduleID: FinanceBridge.moduleID, environment: environment)?.state,
                       .notInstalled)
        runtime.installationGate = { _ in .untrustedRelease }
        XCTAssertEqual(runtime.prepare(moduleID: FinanceBridge.moduleID, environment: environment,
                                       initialLocalPath: FinanceBridge.previewPath)?.state,
                       .integrityFailed)
    }

    func testRegistryGrantsGateEarningsAndBookkeepingSeparately() {
        XCTAssertFalse(ModulePolicy.registryAllows("finance.overview", granted: ["finance:bookkeeping:write"]))
        XCTAssertTrue(ModulePolicy.registryAllows("finance.overview", granted: ["finance:earnings:read"]))
        XCTAssertFalse(ModulePolicy.registryAllows("finance.invoices.recordPayment", granted: ["finance:bookkeeping:read"]))
        XCTAssertTrue(ModulePolicy.registryAllows("finance.invoices.recordPayment", granted: ["finance:bookkeeping:write"]))
        XCTAssertTrue(ModulePolicy.registryAllows("finance.preferences.get", granted: []))
        XCTAssertEqual(ModulePolicy.classify("finance:earnings:read"), "finance")
        XCTAssertEqual(ModulePolicy.classify("finance:everything:now"), "unrecognized")
    }

    func testReadsBuildExactServerPathsAndRejectSmuggling() {
        XCTAssertEqual(parse("finance.overview", ["month": "2026-12", "timeZone": "Europe/London", "today": "2026-12-10"])?.path,
                       "/v1/me/finance/overview?month=2026-12&timeZone=Europe%2FLondon&today=2026-12-10")
        XCTAssertEqual(parse("finance.activity.list", ["q": "a&kind=creator", "kind": "expense", "limit": 50])?.path,
                       "/v1/me/finance/activity?q=a%26kind%3Dcreator&kind=expense&limit=50")
        XCTAssertNil(parse("finance.overview", ["url": "https://example.com"]))
        XCTAssertNil(parse("finance.overview", ["month": "2026-13"]))
        XCTAssertNil(parse("finance.activity.list", ["kind": "bank"]))
        XCTAssertNil(parse("finance.activity.list", ["cursor": "not a cursor!"]))
        XCTAssertNil(parse("finance.creator.get", ["accountId": "someone-else"]))
        XCTAssertNil(parse("finance.invoices.get", ["invoiceId": "fin_123"]))
        XCTAssertNil(parse("finance.invoices.get", ["invoiceId": "inv_../../creator"]))
    }

    func testWritesRejectFloatsStatusesTotalsAndBadKeys() {
        XCTAssertEqual(parse("finance.entries.create", expense)?.path, "/v1/me/finance/entries")
        for bad: Any in [12.5, 0, -100, true, "1250", 100_000_001] {
            var params = expense; params["amountMinor"] = bad
            XCTAssertNil(parse("finance.entries.create", params), "amount \(bad)")
        }
        var params = expense; params["idempotencyKey"] = "short"
        XCTAssertNil(parse("finance.entries.create", params))
        params = expense; params["currency"] = "gbp"
        XCTAssertNil(parse("finance.entries.create", params))
        params = expense; params["status"] = "settled"
        XCTAssertNil(parse("finance.entries.create", params))

        XCTAssertEqual(parse("finance.invoices.create", invoice)?.method, "POST")
        var withTotal = invoice; withTotal["totalMinor"] = 1
        XCTAssertNil(parse("finance.invoices.create", withTotal))
        var floatLine = invoice
        floatLine["lines"] = [["description": "Design", "quantityThousandths": 1.5, "unitPriceMinor": 10_000]]
        XCTAssertNil(parse("finance.invoices.create", floatLine))
        var manyLines = invoice
        manyLines["lines"] = Array(repeating: ["description": "x", "quantityThousandths": 1_000, "unitPriceMinor": 1], count: 51)
        XCTAssertNil(parse("finance.invoices.create", manyLines))
    }

    func testTransitionsAndShareStayHostBuilt() {
        XCTAssertEqual(parse("finance.invoices.markSent", ["invoiceId": "inv_abc", "expectedVersion": 2])?.path,
                       "/v1/me/finance/invoices/inv_abc/send")
        XCTAssertNil(parse("finance.invoices.markSent", ["invoiceId": "inv_abc"]))
        let share = parse("finance.invoices.share", ["invoiceId": "inv_abc", "expiresInDays": 30])
        XCTAssertEqual(share?.presentsShareSheet, true)
        XCTAssertNil(parse("finance.invoices.share", ["invoiceId": "inv_abc", "expiresInDays": 365]))
        XCTAssertNil(parse("finance.invoices.recordPayment",
                           ["invoiceId": "inv_abc", "idempotencyKey": "12345678-1234-1234-1234-1234567890ab",
                            "amountMinor": 500, "paidOn": "2026-12-10", "method": "modula_transfer",
                            "reference": NSNull()]))
    }

    func testDevicePreferencesAreAccountScopedBooleansOnly() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "finance-bridge-tests"))
        defaults.removePersistentDomain(forName: "finance-bridge-tests")
        XCTAssertEqual(FinanceDevicePreferences.read(accountID: "a", defaults: defaults)["hideAmounts"] as? Bool, false)
        XCTAssertNotNil(FinanceDevicePreferences.write(["hideAmounts": true, "requireBiometrics": true],
                                                       accountID: "a", defaults: defaults))
        XCTAssertEqual(FinanceDevicePreferences.read(accountID: "a", defaults: defaults)["requireBiometrics"] as? Bool, true)
        XCTAssertEqual(FinanceDevicePreferences.read(accountID: "b", defaults: defaults)["hideAmounts"] as? Bool, false)
        XCTAssertNil(FinanceDevicePreferences.write(["hideAmounts": 1, "requireBiometrics": true],
                                                    accountID: "a", defaults: defaults))
        XCTAssertNil(FinanceDevicePreferences.write(["hideAmounts": true, "requireBiometrics": true, "balance": 5],
                                                    accountID: "a", defaults: defaults))
    }
}
