import CryptoKit
import ImageIO
import Network
import UIKit
import WebKit
import SwiftUI
import XCTest
import zlib
@testable import Modula

private final class RecordingGameSchemeTask: NSObject, WKURLSchemeTask {
    let request: URLRequest
    var response: URLResponse?
    var body = Data()
    var finished = false
    var failure: Error?

    init(_ url: URL, method: String = "GET", headers: [String: String] = [:]) {
        var request = URLRequest(url: url)
        request.httpMethod = method
        for (name, value) in headers { request.setValue(value, forHTTPHeaderField: name) }
        self.request = request
    }
    func didReceive(_ response: URLResponse) { self.response = response }
    func didReceive(_ data: Data) { body.append(data) }
    func didFinish() { finished = true }
    func didFailWithError(_ error: Error) { failure = error }
}

private final class RecordingGameNavigation: NSObject, WKNavigationDelegate {
    let finished: XCTestExpectation
    var failure: Error?

    init(finished: XCTestExpectation) { self.finished = finished }
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { finished.fulfill() }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        failure = error
        finished.fulfill()
    }
}

private final class LockedConnectionCount: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    var value: Int { lock.lock(); defer { lock.unlock() }; return count }
    func increment() { lock.lock(); defer { lock.unlock() }; count += 1 }
}

final class N4CRouteTests: XCTestCase {
    func testMessagesCanonicalDefaultsAndRoundTrips() throws {
        XCTAssertEqual(RouteParser.parse("/messages"), .messages(.inbox))
        XCTAssertEqual(RouteSerializer.serialize(.messages(.inbox)), "/messages/inbox")
        let paths = [
            "/messages/inbox",
            "/messages/requests",
            "/messages/in-mail",
            "/messages/new",
            "/messages/to/andrei.modula",
            "/messages/conversation-1",
            "/messages/in-mail/new",
            "/messages/in-mail/thread-1",
            "/stories/story-1",
            "/stories/create",
            "/reels",
            "/reels/reel-1"
        ]
        for path in paths {
            let route = try XCTUnwrap(RouteParser.parse(path), path)
            XCTAssertEqual(RouteParser.parse(RouteSerializer.serialize(route)), route, path)
        }
        XCTAssertEqual(RouteSerializer.serialize(.stories(.story("story-1"))), "/stories/story-1")
        XCTAssertEqual(RouteSerializer.serialize(.reels(.feed)), "/reels")
        XCTAssertNil(RouteParser.parse("/messages/inbox/extra"))
        XCTAssertEqual(RouteParser.parse("/stories/"), .stories(.root))
        XCTAssertEqual(RouteParser.parse("/stories"), .stories(.root))
        XCTAssertEqual(RouteParser.parse("/messages/inbox"), .messages(.inbox))
        XCTAssertNotEqual(RouteParser.parse("/messages/inbox"), .messages(.conversation("inbox")))
    }

    func testNotificationRouteResolver() {
        XCTAssertEqual(
            NotificationRouteResolver.route(kind: "conversation", identifier: "c1"),
            .messages(.conversation("c1"))
        )
        XCTAssertEqual(
            NotificationRouteResolver.route(kind: "in-mail", identifier: "t1"),
            .messages(.inMail(.thread("t1")))
        )
        XCTAssertEqual(NotificationRouteResolver.route(kind: "story", identifier: "s1"), .stories(.story("s1")))
        XCTAssertEqual(NotificationRouteResolver.route(kind: "reel", identifier: "r1"), .reels(.reel("r1")))
        XCTAssertNil(NotificationRouteResolver.route(kind: "conversation", identifier: "../x"))
        XCTAssertNil(NotificationRouteResolver.route(kind: "unknown", identifier: "x"))
    }
}

final class PackageMediaCompatibilityTests: XCTestCase {
    func testEveryReviewedPackageShapeHasOneExactDispatch() {
        XCTAssertEqual(
            Set(PackageMediaCompatibility.rules.map(\.kind)),
            Set(PackageMediaCompatibility.PayloadKind.allCases)
        )
        XCTAssertEqual(Set(PackageMediaCompatibility.rules.map {
            "\($0.schemaVersion)|\($0.category)|\($0.mediaType)"
        }).count, PackageMediaCompatibility.rules.count)

        for rule in PackageMediaCompatibility.rules {
            XCTAssertEqual(
                PackageMediaCompatibility.dispatch(
                    schemaVersion: rule.schemaVersion,
                    category: rule.category,
                    mediaType: rule.mediaType
                ),
                rule.kind
            )
        }

        XCTAssertEqual(MolibooAssetPackContainer.mediaType, PackageMediaCompatibility.moliboo.mediaType)
        XCTAssertEqual(ModuleContentPackage.mediaType, PackageMediaCompatibility.module.mediaType)
        XCTAssertEqual(WebGamePackage.mediaType, PackageMediaCompatibility.gubicGame.mediaType)
        XCTAssertEqual(WebRuntimePackage.mediaType, PackageMediaCompatibility.gubicRuntime.mediaType)
    }

    func testUnknownTypesVersionsAndCategorySubstitutionFailClosed() {
        XCTAssertNil(PackageMediaCompatibility.dispatch(
            schemaVersion: PackageMediaCompatibility.packageSchemaVersion,
            category: "module",
            mediaType: "application/vnd.modula.unknown+zip"
        ))
        XCTAssertNil(PackageMediaCompatibility.dispatch(
            schemaVersion: "modula.package.2",
            category: PackageMediaCompatibility.gubicGame.category,
            mediaType: PackageMediaCompatibility.gubicGame.mediaType
        ))
        XCTAssertNil(PackageMediaCompatibility.dispatch(
            schemaVersion: PackageMediaCompatibility.packageSchemaVersion,
            category: "module",
            mediaType: PackageMediaCompatibility.gubicGame.mediaType
        ))
        XCTAssertNil(PackageMediaCompatibility.dispatch(
            schemaVersion: PackageMediaCompatibility.packageSchemaVersion,
            category: "asset-pack",
            mediaType: "application/vnd.modula.asset-pack+tgz"
        ), "Generic asset archives remain database-compatible but have no native verifier")
    }

    func testGubicLegacyReadCompatibilityAndMigrationTypesRemainExplicit() {
        XCTAssertEqual(PackageMediaCompatibility.gubicInstalledArtifactMediaTypes, Set([
            "application/gzip", "application/vnd.modula.game-web+tgz"
        ]))
        XCTAssertEqual(PackageMediaCompatibility.preMolibooOptionalDatabaseMediaTypes, Set([
            "application/vnd.modula.game-web+tgz",
            "application/vnd.modula.web-runtime+tgz",
            "application/vnd.modula.asset-pack+tgz"
        ]))
        XCTAssertEqual(PackageMediaCompatibility.stickerManifest.mediaType, "application/json")
        XCTAssertEqual(PackageMediaCompatibility.stickerAsset.mediaType, "image/png")
    }
}

final class VaultModulePackageTests: XCTestCase {
    private let moduleID = "digital.modula.vault-notes"
    private let v1Archive = "H4sIAAAAAAAAA+1XS2/bMAzuTwl4dlzJr9jGNuy6w3bohl6KHGiJjrX6kUly2iDIfx9kuy3abuslSHfwd5FESfwoiqLpUnetpVZellPHb7BVJRnr/zRde3EKMMZYEkVDyxh72XIexQ/9Uc4jzqKLBTsJ+xvojUV9wc7C9R/iAEZU1CDk0HSyr9F/DATuM/DgYfh9WHZN2qiuhRy4z4b5ZmueCcGDre5kL+wXCTlItVEWa39SvsO+tsu2s2TAA001oaE/KO0kuc0katRo1Y7AA2qt3kMOVde4YdUZe9W3VjUE+QF2o5IrbDdu66ePg67Fh2BQefRAd71jzW8OsEVbQQ6X4MFO0d1g6KD1uB4l4zIln9huVTscB01VdKils77rrGO2+61jNCSsO4UHolK11NQOSqZZrUT1g+4teGBdk8O1c8ViPPFxfXTUArdYqFpZ5Qw9gKZfvdIkIb+BXvkPOj5zWHvQbR0d1pDfrI8eoBBkjBq2793mR+cNnnXeWhZoqFYtLe+UrZbTNS0NNdhaJdyNGKGJ2itCSRpyq3tyMqyxqGkwf5Ld0n5wwzfcqc3EMc5okr2gr92T7Hh87yCf8VeU6t72msylJpQN+fbenpzjjfzPWLB6kf95wsM5/58DEi0uu7beL6ZIGDPSe5s140zYorjFDfmlqsmcruR7hrfefxiHL99/GMbz+z8HXtd/U0Qsx4jgrgR0PVdSlP/+WYAcWLEKoyAUjPFytYoETxLkPONhiUkasVJmokhkmhHFLJMppiuByIqEcV6KAuOB7dUXCXJIY6SUxUESZkkZSZkltEqLIIgooLKIy4gKjowTEgZBGgQsioqEZUyEaRomqwzmKmTGjBkznuE3RlIt2gASAAA="
    private let v2Archive = "H4sIAAAAAAAAA+1XTW/bMAztTwl4dlw5tuMPbMOuO2yHbuilyIGWqFirbWWSnDYI8t8H2Wm7tth6CdId/C6SKJGPoiiZlkZ3jjpxKY+dsMVOSbIu/Gl1d3EKMMbYMkmGljH2so2iJH3oj/IoiVhyMWMnYX8DvXVoLthZuP5D7MHymlqEElot+gbDx0SIQgYBPAy/D8uuyVilOyghCtkw327sMyEEsDFa9Nx9EVCCUGvlsAmPxrfYN27eaUcWAjDUEFr6U3+00GpBXpl4gwad2hIEQJ0zOyih1q0f1tq6q75zqiUo97AdjVxht/aqnz4ODs4+LAY/DwEY3XvW8mYPG3Q1lHAJAWwV3Q2ODlYPq1EyLlPiie1WdcN20NaVRiO891o7z+x2G89oiTu/iwB4rRphqBuMHGeN4vUPuncQgPNNCdc+FLNxx4fVwVNz3GClGuWUd3QPhn71ypCA8gZ6FT7Y+BzBKgC98XTYQHmzOgSAnJO1alDfeeXH4A2R9dGaV2ipUR3N75Sr58djmltqsXOK+xOx3BB1V4SCDJTO9ORl2GDV0OD+UXZLuyEM33Cr1keOccaQ6Dl91U+yw+G9k3zCXyHVvesN2UtDKFoK3b07Occb7z9ji+zF+x8to3h6/88BgQ7numt2s2MmjC/Se7s14UzYIL/FNYVSNWRPV/I9w1v3P07jl/c/jtPp/p8Dr+u/Y0bMx4yIfAnoe76kkP/+WYASeJbmy0qm2TKPFnFKMi8ozuIsJVlxlElexUVWFYsFE2xZCUpkxjHLUcZUxQWNbK++SFCCZEklKU2poFxkGRYypyipOKWsyDLBKGIiyWUWC0HIk0WEecIYLyLKuRDVAqYqZMKECROe4TfqIsuVABIAAA=="

    private func bytes(_ encoded: String) throws -> Data { try XCTUnwrap(Data(base64Encoded: encoded)) }

    private func manifest(version: String) -> ModuleManifest {
        ModuleManifest(
            id: moduleID, name: "Vault Notes", version: version, runtime: "declarative",
            entry: "product-ui", permissions: ["ui.richText@1", "backend.records.list"],
            minHostVersion: ">=1.0.0", minBridgeVersion: "0.1.0", collections: ["item"]
        )
    }

    @MainActor
    func testContentOnlyModuleInstallRelaunchUpdateRollbackAndUninstall() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("vault-package-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let account = "vault-package-account"
        let firstArchive = try bytes(v1Archive)
        let first = try ModuleContentPackage(
            archive: firstArchive, expectedSha256: WebGamePackage.digest(firstArchive)
        )
        let controller = ModuleActivationController(store: ModuleArtifactStore(root: root))
        try controller.stageVerified(
            accountID: account, moduleId: moduleID, version: "1.0.0", releaseId: "vault-release-1",
            frontend: first.frontend, frontendSha256: WebGamePackage.digest(first.frontend),
            mediaType: ProductUIDocument.mediaType, hostManifest: manifest(version: "1.0.0"), descriptor: nil,
            moduleArchive: firstArchive, modulePackageSha256: first.sha256
        )
        let active = try controller.activate(accountID: account, moduleId: moduleID)
        XCTAssertEqual(active.modulePackageSha256, first.sha256)
        XCTAssertEqual(try controller.store.verifiedModuleFrontend(for: active), first.frontend)

        let relaunched = ModuleActivationController(store: ModuleArtifactStore(root: root))
        let restored = try XCTUnwrap(relaunched.active(accountID: account, moduleId: moduleID))
        XCTAssertEqual(restored.releaseId, "vault-release-1")
        XCTAssertEqual(try relaunched.store.frontendData(for: restored), first.frontend)

        let secondArchive = try bytes(v2Archive)
        let second = try ModuleContentPackage(
            archive: secondArchive, expectedSha256: WebGamePackage.digest(secondArchive)
        )
        try relaunched.stageVerified(
            accountID: account, moduleId: moduleID, version: "1.1.0", releaseId: "vault-release-2",
            frontend: second.frontend, frontendSha256: WebGamePackage.digest(second.frontend),
            mediaType: ProductUIDocument.mediaType, hostManifest: manifest(version: "1.1.0"), descriptor: nil,
            moduleArchive: secondArchive, modulePackageSha256: second.sha256
        )
        relaunched.failNextActivationHealth = true
        XCTAssertThrowsError(try relaunched.activate(accountID: account, moduleId: moduleID))
        XCTAssertEqual(relaunched.active(accountID: account, moduleId: moduleID)?.releaseId, "vault-release-1")
        XCTAssertEqual(try relaunched.store.frontendData(for: XCTUnwrap(relaunched.active(accountID: account, moduleId: moduleID))), first.frontend)

        try relaunched.stageVerified(
            accountID: account, moduleId: moduleID, version: "1.1.0", releaseId: "vault-release-2",
            frontend: second.frontend, frontendSha256: WebGamePackage.digest(second.frontend),
            mediaType: ProductUIDocument.mediaType, hostManifest: manifest(version: "1.1.0"), descriptor: nil,
            moduleArchive: secondArchive, modulePackageSha256: second.sha256
        )
        let updated = try relaunched.activate(accountID: account, moduleId: moduleID)
        XCTAssertEqual(updated.releaseId, "vault-release-2")
        try Data("substituted".utf8).write(
            to: updated.directory.appendingPathComponent("ModulePackage/\(second.sha256)/fixtures/readme.txt"),
            options: .atomic
        )
        XCTAssertThrowsError(try relaunched.store.frontendData(for: updated))

        try relaunched.store.removeModule(accountID: account, moduleId: moduleID)
        XCTAssertNil(relaunched.active(accountID: account, moduleId: moduleID))
    }

    @MainActor
    func testVerifiedResourceDataResolvesFromInstalledPackage() throws {
        let archive = try bytes(v1Archive)
        let package = try ModuleContentPackage(archive: archive, expectedSha256: WebGamePackage.digest(archive))
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("vault-resource-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let controller = ModuleActivationController(store: ModuleArtifactStore(root: root))
        try controller.stageVerified(
            accountID: "account", moduleId: moduleID, version: "1.0.0", releaseId: "resource-release",
            frontend: package.frontend, frontendSha256: WebGamePackage.digest(package.frontend),
            mediaType: ProductUIDocument.mediaType, hostManifest: manifest(version: "1.0.0"), descriptor: nil,
            moduleArchive: archive, modulePackageSha256: package.sha256
        )
        let active = try controller.activate(accountID: "account", moduleId: moduleID)
        let fixturePath = try XCTUnwrap(package.files.keys.first { $0.hasSuffix(".txt") })
        let fixtureBytes = try XCTUnwrap(package.files[fixturePath])
        let resource = ProductUIResource(id: "fixture", path: fixturePath, sha256: WebGamePackage.digest(fixtureBytes), alt: nil)
        XCTAssertEqual(try controller.store.verifiedResourceData(for: active, resource: resource), fixtureBytes)
        // A declared digest that does not match the package bytes fails closed.
        let tampered = ProductUIResource(id: "fixture", path: fixturePath, sha256: String(repeating: "0", count: 64), alt: nil)
        XCTAssertThrowsError(try controller.store.verifiedResourceData(for: active, resource: tampered))
        // Path traversal out of the package is refused.
        let escaping = ProductUIResource(id: "fixture", path: "../release.json", sha256: WebGamePackage.digest(fixtureBytes), alt: nil)
        XCTAssertThrowsError(try controller.store.verifiedResourceData(for: active, resource: escaping))
    }

    @MainActor
    func testContentOnlyModuleRejectsTamperAndFrontendSubstitution() throws {
        let archive = try bytes(v1Archive)
        var tampered = archive
        tampered[tampered.startIndex] ^= 0xff
        XCTAssertThrowsError(try ModuleContentPackage(
            archive: tampered, expectedSha256: WebGamePackage.digest(tampered)
        ))
        XCTAssertThrowsError(try ModuleContentPackage(
            archive: archive, expectedSha256: String(repeating: "0", count: 64)
        ))

        let package = try ModuleContentPackage(
            archive: archive, expectedSha256: WebGamePackage.digest(archive)
        )
        let otherArchive = try bytes(v2Archive)
        let other = try ModuleContentPackage(
            archive: otherArchive, expectedSha256: WebGamePackage.digest(otherArchive)
        )
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("vault-substitution-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let controller = ModuleActivationController(store: ModuleArtifactStore(root: root))
        XCTAssertThrowsError(try controller.stageVerified(
            accountID: "account", moduleId: moduleID, version: "1.1.0", releaseId: "substitution",
            frontend: other.frontend, frontendSha256: WebGamePackage.digest(other.frontend),
            mediaType: ProductUIDocument.mediaType, hostManifest: manifest(version: "1.1.0"), descriptor: nil,
            moduleArchive: archive, modulePackageSha256: package.sha256
        ))
    }


    /// Downloadable vertical slice at the native seam: the verified
    /// frontend, not a synthesised Hub manifest, decides record types;
    /// tampered and revoked updates leave the active release alone; a
    /// record-free update carries no invented collection; rollback restores
    /// the explicit types; purge removes the account bytes.
    @MainActor
    func testExplicitRecordTypesSurviveActivationUpdateRollbackAndPurge() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("record-types-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let controller = ModuleActivationController(store: ModuleArtifactStore(root: root))
        let account = "record-types-account"
        let records = Data("""
            {"schema":"modula.frontend.1.0","frontendSchemaVersion":"1.0.0","mpsVersion":"1.0","productId":"digital.modula.vault-notes","releaseVersion":"3.0.0","mode":"declarative","entry":"home","hostRuntime":{"versionRange":">=1.0.0"},"routes":[{"path":"/","viewId":"home"}],"views":[{"id":"home","kind":"collection","title":"Notes","bindings":[{"id":"notes","source":"record.query","recordType":"note"},{"id":"folders","source":"record.query","recordType":"folder"}],"root":{"type":"section","children":[{"type":"recordList","binding":"notes"},{"type":"field","id":"tagPicker","field":{"recordType":"tag"}}]}}],"actions":[{"id":"createNote","family":"record.create","label":"New","recordType":"note"},{"id":"bad","family":"record.create","label":"Bad","recordType":"Bad_Type"}],"accessibility":{"declaration":"host-baseline-with-product-semantics","screenReader":true,"scalableText":true,"keyboardNavigation":true,"reduceMotion":true}}
            """.utf8)
        // manifest(version:) is the synthesised shape: a single generic collection.
        let active = try controller.installLocalPackage(
            accountID: account, moduleId: moduleID, version: "3.0.0", releaseId: "records-1",
            frontend: records, hostManifest: manifest(version: "3.0.0"))
        XCTAssertEqual(active.hostManifest.collections, ["note", "folder", "tag"])
        XCTAssertEqual(controller.active(accountID: account, moduleId: moduleID)?.hostManifest.collections,
                       ["note", "folder", "tag"], "explicit types must persist, not only return")

        XCTAssertThrowsError(try controller.stageVerified(
            accountID: account, moduleId: moduleID, version: "3.0.0", releaseId: "tampered",
            frontend: records, frontendSha256: String(repeating: "0", count: 64),
            mediaType: ProductUIDocument.mediaType, hostManifest: manifest(version: "3.0.0"),
            descriptor: nil), "tampered digest")
        let revokedJSON: JSONValue = .object([
            "descriptorVersion": .string("1.0.0"), "moduleId": .string(moduleID),
            "version": .string("3.0.0"), "registryReleaseId": .string("records-1"),
            "descriptorSha256": .string(String(repeating: "a", count: 64)),
            "trust": .object(["revoked": .bool(true), "quarantined": .bool(false)]),
        ])
        XCTAssertThrowsError(try controller.stageVerified(
            accountID: account, moduleId: moduleID, version: "3.0.0", releaseId: "records-1",
            frontend: records, frontendSha256: WebGamePackage.digest(records),
            mediaType: ProductUIDocument.mediaType, hostManifest: manifest(version: "3.0.0"),
            descriptor: XCTUnwrap(ModuleInstallDescriptor(json: revokedJSON))), "revoked release")
        XCTAssertEqual(controller.active(accountID: account, moduleId: moduleID)?.releaseId, "records-1")

        let plain = Data("""
            {"schema":"modula.frontend.1.0","frontendSchemaVersion":"1.0.0","mpsVersion":"1.0","productId":"digital.modula.vault-notes","releaseVersion":"3.1.0","mode":"declarative","entry":"home","hostRuntime":{"versionRange":">=1.0.0"},"routes":[{"path":"/","viewId":"home"}],"views":[{"id":"home","kind":"dashboard","root":{"type":"section","children":[{"type":"text","text":"Ready"}]}}],"accessibility":{"declaration":"host-baseline-with-product-semantics","screenReader":true,"scalableText":true,"keyboardNavigation":true,"reduceMotion":true}}
            """.utf8)
        let updated = try controller.installLocalPackage(
            accountID: account, moduleId: moduleID, version: "3.1.0", releaseId: "records-2",
            frontend: plain, hostManifest: manifest(version: "3.1.0"))
        XCTAssertEqual(updated.hostManifest.collections, [], "no record surface, no invented collection")
        let restored = try XCTUnwrap(controller.rollback(accountID: account, moduleId: moduleID, reason: "test"))
        XCTAssertEqual(restored.releaseId, "records-1")
        XCTAssertEqual(restored.hostManifest.collections, ["note", "folder", "tag"])

        try controller.store.purgeAccount(account)
        XCTAssertNil(controller.active(accountID: account, moduleId: moduleID))
        XCTAssertFalse(FileManager.default.fileExists(
            atPath: controller.store.moduleRoot(accountID: account, moduleId: moduleID).path))
    }

    /// Reference fields live under the view root, not on the view itself
    /// (the CRM picker bug): nested root children are found in first-seen
    /// order without duplicates, a legacy view with no root still walks,
    /// and no view means no referenced types.
    func testReferencedRecordTypesWalksViewRoot() {
        func field(_ type: String) -> JSONValue {
            .object(["type": .string("field"),
                     "field": .object(["recordType": .string(type)])])
        }
        let crmShaped: JSONValue = .object([
            "id": .string("deals-new"),
            "field": .object(["recordType": .string("deal")]),
            "root": .object([
                "type": .string("section"),
                "children": .array([
                    .object(["type": .string("form"), "children": .array([
                        field("contact"),
                        .object(["type": .string("section"),
                                 "children": .array([field("company")])]),
                        field("contact"),
                    ])]),
                ]),
            ]),
        ])
        XCTAssertEqual(ProductUILayout.referencedRecordTypes(in: crmShaped),
                       ["contact", "company"])
        let legacy: JSONValue = .object(["children": .array([field("company")])])
        XCTAssertEqual(ProductUILayout.referencedRecordTypes(in: legacy), ["company"])
        XCTAssertEqual(ProductUILayout.referencedRecordTypes(in: nil), [])
    }

    func testPackagePlanRequiresSignedIOSModuleDescriptor() throws {
        let digest = String(repeating: "a", count: 64)
        let statement = String(repeating: "b", count: 64)
        let signature = Data(repeating: 251, count: 64).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
        func package(signature override: String? = nil) -> JSONValue {
            .object([
                "schemaVersion": .string("modula.package.1"),
                "packageId": .string(moduleID), "publisherId": .string("modula"),
                "category": .string("module"), "version": .string("1.0.0"),
                "releaseId": .string("vault-release-1"),
                "artifact": .object([
                    "sha256": .string(digest), "compressedSizeBytes": .number(1024),
                    "installedSizeEstimateBytes": .number(4096), "mediaType": .string(ModuleContentPackage.mediaType),
                    "download": .object(["pathOrUrl": .string("/v1/registry/artifacts/\(digest)"),
                                           "authorization": .string("bearer"), "range": .bool(true)]),
                ]),
                "signature": .object(["algorithm": .string("Ed25519"), "keyId": .string("qa-key"),
                                       "signature": .string(override ?? signature), "statementDigest": .string(statement)]),
                "trust": .object(["verified": .bool(true), "publisherVerified": .bool(true), "revoked": .bool(false)]),
                "minimumHostVersion": .string(">=1.0.0"), "platforms": .array([.string("ios")]),
                "dependencies": .array([]), "requiredCapabilities": .array([]),
                "cachePolicy": .string("retain-while-owned"), "sharing": .string("account-private"),
            ])
        }
        func response(_ row: JSONValue) -> JSONValue {
            let lock: JSONValue = .object([
                "schemaVersion": .string("modula.package-lock.1"), "requested": .array([.string(moduleID)]),
                "packages": .array([row]), "aggregateCompressedBytes": .number(1024),
                "aggregateInstalledEstimateBytes": .number(4096), "newDownloadBytes": .number(1024),
                "reusedArtifactDigests": .array([]),
            ])
            return .object(["lock": lock, "lockSha256": .string(CanonicalJSON.sha256Hex(lock))])
        }
        let plan = try XCTUnwrap(PackageInstallPlan(json: response(package()), requested: moduleID))
        XCTAssertEqual(plan.package(moduleID)?.category, "module")
        XCTAssertEqual(plan.package(moduleID)?.mediaType, ModuleContentPackage.mediaType)
        XCTAssertNil(PackageInstallPlan(json: response(package(signature: "fabricated")), requested: moduleID))
    }
}

final class WebGameInstalledIsolationTests: XCTestCase {
    func testRollbackClosureRejectsRevokedGameOrRuntimeAndWrongBytes() {
        let gameID = "digital.modula.rollback-qa"
        let runtimeID = "digital.modula.runtime.phaser"
        let gameDigest = String(repeating: "a", count: 64)
        let runtimeDigest = String(repeating: "b", count: 64)
        let release = ModuleCachedRelease(
            moduleId: gameID, version: "0.1.0", releaseId: "module-release:\(gameID):0.1.0",
            accountID: "qa-account", frontendSha256: String(repeating: "c", count: 64),
            frontendMediaType: ProductUIDocument.mediaType, gameSha256: gameDigest,
            runtimeSha256: runtimeDigest, modulePackageSha256: nil,
            hostManifest: ModuleManifest(id: gameID, name: "Rollback QA", version: "0.1.0",
                                         runtime: "web-game", entry: "index.html", permissions: [],
                                         minHostVersion: ">=1.0.0", minBridgeVersion: "0.1.0", collections: []),
            descriptor: nil, slot: .previousGood, directory: FileManager.default.temporaryDirectory)
        func package(_ id: String, category: String, digest: String, revoked: Bool,
                     dependencies: [String]) -> JSONValue {
            .object([
                "packageId": .string(id), "version": .string(id == gameID ? "0.1.0" : "4.2.1"),
                "releaseId": .string("module-release:\(id):\(id == gameID ? "0.1.0" : "4.2.1")"),
                "category": .string(category), "artifact": .object(["sha256": .string(digest)]),
                "trust": .object(["verified": .bool(true), "publisherVerified": .bool(true),
                                  "revoked": .bool(revoked)]),
                "signature": .object(["algorithm": .string("Ed25519")]),
                "dependencies": .array(dependencies.map { .object(["packageId": .string($0)]) }),
            ])
        }
        func plan(gameRevoked: Bool = false, runtimeRevoked: Bool = false,
                  runtimeBytes: String = runtimeDigest) -> JSONValue {
            let lock: JSONValue = .object([
                "schemaVersion": .string("modula.package-lock.1"),
                "requested": .array([.string(gameID)]),
                "packages": .array([
                    package(gameID, category: "game-content", digest: gameDigest,
                            revoked: gameRevoked, dependencies: [runtimeID]),
                    package(runtimeID, category: "web-runtime", digest: runtimeBytes,
                            revoked: runtimeRevoked, dependencies: []),
                ]),
            ])
            return .object(["lock": lock, "lockSha256": .string(CanonicalJSON.sha256Hex(lock))])
        }
        XCTAssertTrue(RollbackPackageClosure.isEligible(plan(), for: release))
        XCTAssertFalse(RollbackPackageClosure.isEligible(plan(gameRevoked: true), for: release))
        XCTAssertFalse(RollbackPackageClosure.isEligible(plan(runtimeRevoked: true), for: release))
        XCTAssertFalse(RollbackPackageClosure.isEligible(plan(runtimeBytes: String(repeating: "d", count: 64)), for: release))
    }
    func testPinnedRegistryArtifactUsesConfiguredOriginAcrossQANetworks() throws {
        let digest = String(repeating: "a", count: 64)
        let base = try XCTUnwrap(URL(string: "https://192.168.4.38:8443"))
        let internalRef = "https://127.0.0.1:8443/v1/registry/artifacts/\(digest)"
        let url = try GreenfieldClient.registryArtifactURL(ref: internalRef, expectedSha256: digest, baseURL: base)
        XCTAssertEqual(url.absoluteString, "https://192.168.4.38:8443/v1/registry/artifacts/\(digest)")
        XCTAssertThrowsError(try GreenfieldClient.registryArtifactURL(
            ref: "https://127.0.0.1:8443/v1/registry/artifacts/\(String(repeating: "b", count: 64))",
            expectedSha256: digest, baseURL: base))
        XCTAssertThrowsError(try GreenfieldClient.registryArtifactURL(
            ref: internalRef + "?token=leak", expectedSha256: digest, baseURL: base))
    }
    @MainActor
    func testSharedRuntimeHasOneVerifiedCopyAndSurvivesUntilLastGameIsRemoved() throws {
        let gameEncoded = "H4sIAAAAAAAC/+3VwW6DMAwGYB4F5dLLQAQIsG7dZS8waU8QEmdQQeggTKuqvvuydqrUnrf2sP+72HIs5RBbaa2mz7hxfRf8mcQr8vwQvcuYpEl6yo/1sszyIEyCK5gnJ0d/ZfA/PfbkZNg4t4nofW4/Vux5sI6si15JzWPrttHL0LVqy0J1PFgxTUbOnYumUYULO1haPISTGtvNT2mizviS77ekztuGen1eYk8B3NCb7Ck2bUdTvJ4Ge5P95+XF/vOkECn2/xp2bFIN9ZItWT/ouZPx90REx4ng7I4dMrbcsfb0U/heRfeq0iZLJBniRghDWV2LLBNFqmvNOelEC1GYjJeiqnmdllqbvKJKluTfm+332D0AAAAAAAAAAAAAAAAAAACA3/AFxMM1iwAoAAA="
        let runtimeEncoded = "H4sIAAAAAAAC/+3VyUrFMBQG4K59ipK1lsSkQ+rTZDi5gx0uTQtC6bsbqii6FbvQ/4NwDiGQzfkTGk6XgYr+GrNfw5NKqb0m3yvnsv7s9/26fiyznGcHWOJspnRl9j/Ry22c5txTMEs352s8m4l8m8/TQtvTXQZ/2824Z3OiIlw6isU1jsPx+Rd1+TX/Qsj0JCD/B1hZdGfqDWtZP/qlM8X7RDy8TYRg92zvWLsy+vgs0nErtVBEwYdANnBZUSO5MyS1Ii+oUrJxkishRKUbl5YVWnJjdalqbblh24b4AQAAAAAAAAAAAAAAAAAAAPzYK/FtDLwAKAAA"
        let game = try XCTUnwrap(Data(base64Encoded: gameEncoded))
        let runtime = try XCTUnwrap(Data(base64Encoded: runtimeEncoded))
        let gameDigest = WebGamePackage.digest(game)
        let runtimeDigest = WebGamePackage.digest(runtime)
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("shared-runtime-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let controller = ModuleActivationController(store: ModuleArtifactStore(root: root))
        let shared = SharedWebRuntimeStore(moduleCacheRoot: root)
        let account = "account-runtime-reuse"
        let ids = ["digital.modula.orbit-arena", "digital.modula.orbit-dash"]
        var runningBrowser: WebGameBrowserProbe?
        for (index, id) in ids.enumerated() {
            let frontend = Data("""
                {"schema":"modula.frontend.1.0","frontendSchemaVersion":"1.0.0","mpsVersion":"1.0","productId":"\(id)","releaseVersion":"0.1.0","mode":"declarative","entry":"home","hostRuntime":{"versionRange":">=1.0.0"},"routes":[{"path":"/","viewId":"home"}],"views":[{"id":"home","kind":"dashboard","root":{"type":"section","children":[{"type":"text","text":"Ready"}]}}],"accessibility":{"declaration":"host-baseline-with-product-semantics","screenReader":true,"scalableText":true,"keyboardNavigation":true,"reduceMotion":true}}
                """.utf8)
            let manifest = ModuleManifest(id: id, name: id, version: "0.1.0", runtime: "web-game", entry: "index.html",
                                          permissions: [], minHostVersion: ">=1.1.0", minBridgeVersion: "0.1.0", collections: [])
            try controller.stageVerified(accountID: account, moduleId: id, version: "0.1.0", releaseId: "\(id)@0.1.0",
                                         frontend: frontend, frontendSha256: WebGamePackage.digest(frontend),
                                         mediaType: ProductUIDocument.mediaType, hostManifest: manifest, descriptor: nil,
                                         gameArchive: game, gameSha256: gameDigest,
                                         runtimeArchive: index == 0 ? runtime : nil, runtimeSha256: runtimeDigest)
            let active = try controller.activate(accountID: account, moduleId: id)
            let entry = try controller.store.verifiedGameEntry(for: active)
            let url = try WebGameResourceProbe.entryURL(entry: entry)
            let runtimeURL = try XCTUnwrap(URL(string: "/__runtime/engine.mjs", relativeTo: url)?.absoluteURL)
            let task = RecordingGameSchemeTask(runtimeURL)
            try WebGameResourceProbe.serve(entry: entry, task: task)
            XCTAssertTrue(task.finished)
            XCTAssertEqual(task.body, try WebRuntimePackage(archive: runtime, expectedSha256: runtimeDigest).engine)
            if index == 0 { runningBrowser = try WebGameResourceProbe.browser(entry: entry) { _ in } }
        }
        XCTAssertEqual(shared.installedDigests(), [runtimeDigest])
        let engineFile = root.appendingPathComponent("SharedWebRuntimes/\(runtimeDigest)/engine.mjs")
        try Data("corrupted".utf8).write(to: engineFile, options: .atomic)
        XCTAssertThrowsError(try shared.verifiedEngine(sha256: runtimeDigest))
        try shared.installVerified(WebRuntimePackage(archive: runtime, expectedSha256: runtimeDigest))
        XCTAssertNoThrow(try shared.verifiedEngine(sha256: runtimeDigest))
        XCTAssertEqual(shared.installedDigests(), [runtimeDigest], "Repair must not leave a second runtime copy")
        try controller.store.removeModule(accountID: account, moduleId: ids[1])
        XCTAssertEqual(try shared.reclaimUnused(), [])
        XCTAssertNoThrow(try controller.store.verifiedGameEntry(for: XCTUnwrap(controller.active(accountID: account, moduleId: ids[0]))))
        XCTAssertThrowsError(try controller.store.removeModule(accountID: account, moduleId: ids[0])) {
            XCTAssertEqual($0 as? ModuleActivationError, .activeSession)
        }
        runningBrowser?.close()
        runningBrowser = nil
        try controller.store.removeModule(accountID: account, moduleId: ids[0])
        let uncertainSlot = controller.store.slotURL(accountID: account, moduleId: "digital.modula.incomplete", slot: .staged)
        try FileManager.default.createDirectory(at: uncertainSlot, withIntermediateDirectories: true)
        try Data("{broken".utf8).write(to: uncertainSlot.appendingPathComponent("release.json"))
        XCTAssertEqual(try shared.reclaimUnused(), [], "Corrupt staged metadata must block reclamation")
        try controller.store.removeModule(accountID: account, moduleId: "digital.modula.incomplete")
        XCTAssertEqual(try shared.reclaimUnused(), [runtimeDigest])
        XCTAssertEqual(shared.installedDigests(), [])
    }

    @MainActor
    func testBothWebGameSlotsPreserveActiveAcrossRejectedUpdatesAndHealthRollback() async throws {
        continueAfterFailure = false
        let encoded = "H4sIAAAAAAAC/+3VwW6DMAwGYB4F5dLLQAQIsG7dZS8waU8QEmdQQeggTKuqvvuydqrUnrf2sP+72HIs5RBbaa2mz7hxfRf8mcQr8vwQvcuYpEl6yo/1sszyIEyCK5gnJ0d/ZfA/PfbkZNg4t4nofW4/Vux5sI6si15JzWPrttHL0LVqy0J1PFgxTUbOnYumUYULO1haPISTGtvNT2mizviS77ekztuGen1eYk8B3NCb7Ck2bUdTvJ4Ge5P95+XF/vOkECn2/xp2bFIN9ZItWT/ouZPx90REx4ng7I4dMrbcsfb0U/heRfeq0iZLJBniRghDWV2LLBNFqmvNOelEC1GYjJeiqnmdllqbvKJKluTfm+332D0AAAAAAAAAAAAAAAAAAACA3/AFxMM1iwAoAAA="
        let archive = try XCTUnwrap(Data(base64Encoded: encoded))
        func digest(_ bytes: Data) -> String {
            SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
        }
        func frontend(_ id: String, _ version: String) -> Data {
            Data("""
            {"schema":"modula.frontend.1.0","frontendSchemaVersion":"1.0.0","mpsVersion":"1.0","productId":"\(id)","releaseVersion":"\(version)","mode":"declarative","entry":"home","hostRuntime":{"versionRange":">=1.0.0"},"routes":[{"path":"/","viewId":"home"}],"views":[{"id":"home","kind":"dashboard","root":{"type":"section","children":[{"type":"text","text":"\(version)"}]}}],"accessibility":{"declaration":"host-baseline-with-product-semantics","screenReader":true,"scalableText":true,"keyboardNavigation":true,"reduceMotion":true}}
            """.utf8)
        }
        func manifest(_ id: String, _ version: String, minHostVersion: String = ">=1.0.0") -> ModuleManifest {
            ModuleManifest(id: id, name: id, version: version, runtime: "web-game", entry: "index.html",
                           permissions: [], minHostVersion: minHostVersion,
                           minBridgeVersion: "0.1.0", collections: [])
        }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("game-rollback-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let controller = ModuleActivationController(store: ModuleArtifactStore(root: root))
        let account = "account-game-rollback"
        var seenOrigins = Set<String>()
        let connections = LockedConnectionCount()
        let listener = try NWListener(using: .tcp, on: .any)
        defer { listener.cancel() }
        let listenerReady = expectation(description: "loopback WebSocket target ready")
        listener.stateUpdateHandler = { state in
            if case .ready = state { listenerReady.fulfill() }
        }
        listener.newConnectionHandler = { connection in
            connections.increment()
            connection.cancel()
        }
        listener.start(queue: DispatchQueue(label: "game-websocket-probe"))
        await fulfillment(of: [listenerReady], timeout: 5)
        let listenerPort = try XCTUnwrap(listener.port)
        let control = NWConnection(host: "127.0.0.1", port: listenerPort, using: .tcp)
        let controlReady = expectation(description: "native loopback control connected")
        control.stateUpdateHandler = { state in
            if case .ready = state { controlReady.fulfill() }
        }
        control.start(queue: DispatchQueue(label: "game-websocket-control"))
        await fulfillment(of: [controlReady], timeout: 5)
        control.cancel()
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertGreaterThan(connections.value, 0, "native control must reach the WebSocket target")
        for engine in ["phaser", "playcanvas"] {
            let id = "digital.modula.orbit-\(engine)"
            let initial = frontend(id, "0.1.0")
            let update = frontend(id, "0.1.1")
            let host = manifest(id, "0.1.1")
            func stage(_ game: Data, _ gameDigest: String, descriptor: ModuleInstallDescriptor? = nil) throws {
                try controller.stageVerified(accountID: account, moduleId: id, version: "0.1.1", releaseId: "\(engine)-v2",
                                             frontend: update, frontendSha256: digest(update),
                                             mediaType: ProductUIDocument.mediaType, hostManifest: host,
                                             descriptor: descriptor, gameArchive: game, gameSha256: gameDigest)
            }
            try controller.stageVerified(accountID: account, moduleId: id, version: "0.1.0", releaseId: "\(engine)-v1",
                                         frontend: initial, frontendSha256: digest(initial),
                                         mediaType: ProductUIDocument.mediaType, hostManifest: manifest(id, "0.1.0"),
                                         descriptor: nil, gameArchive: archive, gameSha256: digest(archive))
            _ = try controller.activate(accountID: account, moduleId: id)
            let entry = try controller.store.verifiedGameEntry(for: XCTUnwrap(controller.active(accountID: account, moduleId: id)))
            let acceptedURL = try WebGameResourceProbe.entryURL(entry: entry)
            let origin = try XCTUnwrap(acceptedURL.host)
            XCTAssertTrue(seenOrigins.insert(origin).inserted, "Games must have distinct origins even with identical archive bytes")
            XCTAssertTrue(try WebGameResourceProbe.allows(entry: entry, request: acceptedURL))
            let acceptedTask = RecordingGameSchemeTask(acceptedURL)
            try WebGameResourceProbe.serve(entry: entry, task: acceptedTask)
            XCTAssertTrue(acceptedTask.finished)
            XCTAssertNil(acceptedTask.failure)
            let csp = (acceptedTask.response as? HTTPURLResponse)?.value(forHTTPHeaderField: "Content-Security-Policy")
            XCTAssertTrue(csp?.contains("connect-src 'self'") == true)
            XCTAssertTrue(csp?.contains("frame-src 'none'") == true)
            let permissionsPolicy = (acceptedTask.response as? HTTPURLResponse)?.value(forHTTPHeaderField: "Permissions-Policy")
            XCTAssertTrue(permissionsPolicy?.contains("geolocation=()") == true)
            XCTAssertTrue(permissionsPolicy?.contains("camera=()") == true)
            XCTAssertEqual(acceptedTask.body, try XCTUnwrap(WebGamePackage(archive: archive, expectedSha256: digest(archive)).files["index.html"]))
            let navigationFinished = expectation(description: "\(engine) game document loaded")
            var navigationFailure: Error?
            let browserProbe = try WebGameResourceProbe.browser(entry: entry) { error in
                navigationFailure = error
                navigationFinished.fulfill()
            }
            let browser = browserProbe.browser
            let keyWindow = try XCTUnwrap(UIApplication.shared.connectedScenes
                .compactMap { ($0 as? UIWindowScene)?.keyWindow }.first)
            browser.frame = CGRect(x: 0, y: 0, width: 320, height: 480)
            keyWindow.addSubview(browser)
            defer { browser.removeFromSuperview() }
            let loadStarted = await browserProbe.load(acceptedURL)
            XCTAssertTrue(loadStarted, "\(engine) game must load only after the local-only rule list is installed")
            await fulfillment(of: [navigationFinished], timeout: 20)
            XCTAssertNil(navigationFailure)
            let nativeHandlers = try await browser.evaluateJavaScript("Object.keys(window.webkit?.messageHandlers || {}).length")
            XCTAssertEqual(nativeHandlers as? Int, 0)
            let cookie = try await browser.evaluateJavaScript("(() => { try { return document.cookie } catch (_) { return '' } })()")
            XCTAssertEqual(cookie as? String, "")
            let priorConnections = connections.value
            _ = try await browser.evaluateJavaScript("""
                (() => {
                window.__gameCSPViolations = [];
                window.__gameCSPBlocked = [];
                document.addEventListener('securitypolicyviolation', event => {
                    window.__gameCSPViolations.push(event.violatedDirective);
                    window.__gameCSPBlocked.push([event.violatedDirective, event.blockedURI]);
                });
                fetch('https://127.0.0.1:9/blocked').catch(() => {});
                const script = document.createElement('script');
                script.src = 'https://127.0.0.1:9/blocked.js';
                document.head.appendChild(script);
                const frame = document.createElement('iframe');
                frame.src = location.href;
                document.body.appendChild(frame);
                window.__socketStatus = 'pending';
                try {
                    const socket = new WebSocket('ws://127.0.0.1:\(listenerPort.rawValue)/blocked-socket');
                    socket.onopen = () => window.__socketStatus = 'allowed';
                    socket.onerror = () => window.__socketStatus = 'blocked';
                } catch (error) { window.__socketStatus = 'blocked:' + error.name; }
                return true;
                })()
                """)
            var blockedNetwork = false
            var blockedScript = false
            var blockedFrame = false
            for _ in 0..<30 {
                let violations = try await browser.evaluateJavaScript("window.__gameCSPViolations") as? [String] ?? []
                blockedNetwork = violations.contains(where: { $0.contains("connect-src") })
                blockedScript = violations.contains(where: { $0.contains("script-src") })
                blockedFrame = violations.contains(where: { $0.contains("frame-src") })
                if blockedNetwork && blockedScript && blockedFrame { break }
                try await Task.sleep(for: .milliseconds(100))
            }
            XCTAssertTrue(blockedNetwork, "\(engine) browser did not enforce connect-src CSP")
            XCTAssertTrue(blockedScript, "\(engine) browser did not block an external script")
            let observedBlocks = try await browser.evaluateJavaScript("window.__gameCSPBlocked") as? [[String]] ?? []
            XCTAssertTrue(blockedFrame, "\(engine) browser did not block an external iframe: \(observedBlocks)")
            let socketStatus = try await browser.evaluateJavaScript("window.__socketStatus") as? String ?? "unknown"
            try await Task.sleep(for: .milliseconds(500))
            XCTAssertEqual(connections.value, priorConnections,
                           "\(engine) browser reached a WebSocket listener despite its denied connect policy: \(socketStatus), \(observedBlocks)")
            let popupsEnabled = browser.configuration.preferences.javaScriptCanOpenWindowsAutomatically
            XCTAssertFalse(popupsEnabled, "\(engine) popups must be disabled in the production configuration")
            let dataStore = browser.configuration.websiteDataStore
            XCTAssertFalse(dataStore.isPersistent, "\(engine) games must use an ephemeral WebKit data store")
            _ = try await browser.evaluateJavaScript("window.__crossOriginRead = 'pending'; fetch('modula-game://\(String(repeating: "0", count: 64))/index.html').then(() => window.__crossOriginRead = 'allowed', () => window.__crossOriginRead = 'blocked'); true")
            var crossOriginRead = "pending"
            for _ in 0..<30 {
                crossOriginRead = try await browser.evaluateJavaScript("window.__crossOriginRead") as? String ?? "pending"
                if crossOriginRead != "pending" { break }
                try await Task.sleep(for: .milliseconds(100))
            }
            XCTAssertEqual(crossOriginRead, "blocked")
            let syntheticToken = root.appendingPathComponent("qa-synthetic-auth-token.txt")
            try Data("qa-token-must-stay-private".utf8).write(to: syntheticToken, options: .atomic)
            _ = try await browser.evaluateJavaScript("window.__tokenRead = 'pending'; fetch('\(syntheticToken.absoluteString)').then(() => window.__tokenRead = 'allowed', () => window.__tokenRead = 'blocked'); true")
            var tokenRead = "pending"
            for _ in 0..<30 {
                tokenRead = try await browser.evaluateJavaScript("window.__tokenRead") as? String ?? "pending"
                if tokenRead != "pending" { break }
                try await Task.sleep(for: .milliseconds(100))
            }
            XCTAssertEqual(tokenRead, "blocked", "\(engine) game accessed a synthetic auth token outside its origin")
            _ = try await browser.evaluateJavaScript("""
                (() => {
                  window.__mediaResult = 'pending';
                  window.__motionResult = 'pending';
                  window.__locationResult = 'pending';
                  window.__prototypeMediaResult = 'pending';
                  window.__prototypeLocationResult = 'pending';
                  window.__popupResult = window.open('https://example.invalid/popup', '_blank') ? 'allowed' : 'blocked';
                  if (navigator.mediaDevices?.getUserMedia) {
                    navigator.mediaDevices.getUserMedia({audio: true, video: true})
                      .then(() => window.__mediaResult = 'allowed', () => window.__mediaResult = 'blocked');
                  } else window.__mediaResult = 'blocked';
                  const mediaPrototype = navigator.mediaDevices && Object.getPrototypeOf(navigator.mediaDevices);
                  if (typeof mediaPrototype?.getUserMedia === 'function') {
                    mediaPrototype.getUserMedia.call(navigator.mediaDevices, {audio: true})
                      .then(() => window.__prototypeMediaResult = 'allowed', () => window.__prototypeMediaResult = 'blocked');
                  } else window.__prototypeMediaResult = 'blocked';
                  if (typeof DeviceMotionEvent !== 'undefined' && DeviceMotionEvent.requestPermission) {
                    DeviceMotionEvent.requestPermission()
                      .then(result => window.__motionResult = result === 'granted' ? 'allowed' : 'blocked',
                            () => window.__motionResult = 'blocked');
                  } else window.__motionResult = 'blocked';
                  if (navigator.geolocation) {
                    navigator.geolocation.getCurrentPosition(
                      () => window.__locationResult = 'allowed',
                      () => window.__locationResult = 'blocked',
                      {timeout: 1000});
                  } else window.__locationResult = 'blocked';
                  const locationPrototype = navigator.geolocation && Object.getPrototypeOf(navigator.geolocation);
                  if (typeof locationPrototype?.getCurrentPosition === 'function') {
                    locationPrototype.getCurrentPosition.call(navigator.geolocation,
                      () => window.__prototypeLocationResult = 'allowed',
                      () => window.__prototypeLocationResult = 'blocked',
                      {timeout: 1000});
                  } else window.__prototypeLocationResult = 'blocked';
                  return true;
                })()
                """)
            var deviceResults = "pending"
            for _ in 0..<35 {
                deviceResults = try await browser.evaluateJavaScript("[window.__mediaResult, window.__motionResult, window.__locationResult, window.__popupResult, window.__prototypeMediaResult, window.__prototypeLocationResult].join(',')") as? String ?? "pending"
                if !deviceResults.contains("pending") { break }
                try await Task.sleep(for: .milliseconds(100))
            }
            XCTAssertEqual(deviceResults, "blocked,blocked,blocked,blocked,blocked,blocked", "\(engine) gained a device or popup capability")
            let otherAccount = "qa-isolated-account"
            try controller.stageVerified(accountID: otherAccount, moduleId: id, version: "0.1.0", releaseId: "\(engine)-other-account",
                                         frontend: initial, frontendSha256: digest(initial), mediaType: ProductUIDocument.mediaType,
                                         hostManifest: manifest(id, "0.1.0"), descriptor: nil,
                                         gameArchive: archive, gameSha256: digest(archive))
            let otherRelease = try controller.activate(accountID: otherAccount, moduleId: id)
            let otherEntry = try controller.store.verifiedGameEntry(for: otherRelease)
            let otherURL = try WebGameResourceProbe.entryURL(entry: otherEntry)
            XCTAssertNotEqual(otherURL.host, acceptedURL.host)
            _ = try await browser.evaluateJavaScript("window.__accountRead = 'pending'; fetch('\(otherURL.absoluteString)').then(() => window.__accountRead = 'allowed', () => window.__accountRead = 'blocked'); true")
            var accountRead = "pending"
            for _ in 0..<30 {
                accountRead = try await browser.evaluateJavaScript("window.__accountRead") as? String ?? "pending"
                if accountRead != "pending" { break }
                try await Task.sleep(for: .milliseconds(100))
            }
            XCTAssertEqual(accountRead, "blocked", "\(engine) game read another account's installed bytes")
            let otherModule = "digital.modula.qa-other-\(engine)"
            let otherModuleFrontend = frontend(otherModule, "0.1.0")
            try controller.stageVerified(accountID: account, moduleId: otherModule, version: "0.1.0",
                                         releaseId: "\(engine)-other-module", frontend: otherModuleFrontend,
                                         frontendSha256: digest(otherModuleFrontend), mediaType: ProductUIDocument.mediaType,
                                         hostManifest: manifest(otherModule, "0.1.0"), descriptor: nil,
                                         gameArchive: archive, gameSha256: digest(archive))
            let otherModuleRelease = try controller.activate(accountID: account, moduleId: otherModule)
            let otherModuleEntry = try controller.store.verifiedGameEntry(for: otherModuleRelease)
            let otherModuleURL = try WebGameResourceProbe.entryURL(entry: otherModuleEntry)
            XCTAssertNotEqual(otherModuleURL.host, acceptedURL.host)
            _ = try await browser.evaluateJavaScript("window.__moduleRead = 'pending'; fetch('\(otherModuleURL.absoluteString)').then(() => window.__moduleRead = 'allowed', () => window.__moduleRead = 'blocked'); true")
            var moduleRead = "pending"
            for _ in 0..<30 {
                moduleRead = try await browser.evaluateJavaScript("window.__moduleRead") as? String ?? "pending"
                if moduleRead != "pending" { break }
                try await Task.sleep(for: .milliseconds(100))
            }
            XCTAssertEqual(moduleRead, "blocked", "\(engine) game read a different module's installed bytes")
            browser.stopLoading()
            for hostile in [
                "modula-game://\(origin)/../index.html",
                "modula-game://\(origin)/%2e%2e/index.html",
                "modula-game://\(origin)/index.html?other=1",
                "modula-game://\(String(repeating: "0", count: 64))/index.html",
                "file:///private/var/mobile/Containers/Data/index.html",
                "https://example.invalid/index.html",
            ] {
                XCTAssertFalse(try WebGameResourceProbe.allows(entry: entry, request: XCTUnwrap(URL(string: hostile))),
                               "Unexpected game resource: \(hostile)")
                let rejectedTask = RecordingGameSchemeTask(try XCTUnwrap(URL(string: hostile)))
                try WebGameResourceProbe.serve(entry: entry, task: rejectedTask)
                XCTAssertTrue(rejectedTask.finished, hostile)
                XCTAssertNil(rejectedTask.failure, hostile)
                XCTAssertEqual((rejectedTask.response as? HTTPURLResponse)?.statusCode, 404, hostile)
            }

            XCTAssertThrowsError(try stage(archive, String(repeating: "0", count: 64)), "\(engine) wrong digest")
            let incomplete = Data(archive.dropLast(5))
            XCTAssertThrowsError(try stage(incomplete, digest(incomplete)), "\(engine) incomplete download")
            let invalid = Data([0x4d, 0x5a, 0x00])
            XCTAssertThrowsError(try stage(invalid, digest(invalid)), "\(engine) invalid package")
            let revokedJSON: JSONValue = .object([
                "descriptorVersion": .string("1.0.0"), "moduleId": .string(id),
                "version": .string("0.1.1"), "registryReleaseId": .string("\(engine)-v2"),
                "descriptorSha256": .string(String(repeating: "a", count: 64)),
                "trust": .object(["revoked": .bool(true), "quarantined": .bool(false)]),
            ])
            let revoked = try XCTUnwrap(ModuleInstallDescriptor(json: revokedJSON))
            XCTAssertThrowsError(try stage(archive, digest(archive), descriptor: revoked), "\(engine) revoked release")
            XCTAssertNotEqual(ModuleCompatibility.evaluate(manifest(id, "0.1.1", minHostVersion: ">=99.0.0"),
                                                           hostVersions: ModuleCompatibility.advertisedHostVersions,
                                                           bridgeVersion: "0.1.0"), .compatible)
            XCTAssertEqual(controller.active(accountID: account, moduleId: id)?.version, "0.1.0")

            try stage(archive, digest(archive))
            controller.failNextActivationHealth = true
            XCTAssertThrowsError(try controller.activate(accountID: account, moduleId: id))
            XCTAssertEqual(controller.active(accountID: account, moduleId: id)?.version, "0.1.0")
            XCTAssertEqual(controller.store.index(accountID: account, moduleId: id).lastAuditReason, "activation-health")
            let reloaded = ModuleActivationController(store: ModuleArtifactStore(root: root))
            let recovered = try XCTUnwrap(reloaded.active(accountID: account, moduleId: id))
            XCTAssertEqual(recovered.version, "0.1.0")
            XCTAssertNoThrow(try reloaded.store.verifiedGameEntry(for: recovered))
        }
    }

    @MainActor
    func testCorruptActiveRegistryGameRestoresVerifiedPreviousRelease() throws {
        let id = "digital.modula.qa-rollback-game"
        let account = "qa-rollback-account"
        let archive = try XCTUnwrap(Data(base64Encoded:
            "H4sIAAAAAAAC/+3VwW6DMAwGYB4F5dLLQAQIsG7dZS8waU8QEmdQQeggTKuqvvuydqrUnrf2sP+72HIs5RBbaa2mz7hxfRf8mcQr8vwQvcuYpEl6yo/1sszyIEyCK5gnJ0d/ZfA/PfbkZNg4t4nofW4/Vux5sI6si15JzWPrttHL0LVqy0J1PFgxTUbOnYumUYULO1haPISTGtvNT2mizviS77ekztuGen1eYk8B3NCb7Ck2bUdTvJ4Ge5P95+XF/vOkECn2/xp2bFIN9ZItWT/ouZPx90REx4ng7I4dMrbcsfb0U/heRfeq0iZLJBniRghDWV2LLBNFqmvNOelEC1GYjJeiqnmdllqbvKJKluTfm+332D0AAAAAAAAAAAAAAAAAAACA3/AFxMM1iwAoAAA="
        ))
        let runtimeArchive = try XCTUnwrap(Data(base64Encoded:
            "H4sIAAAAAAAC/+3VyUrFMBQG4K59ipK1lsSkQ+rTZDi5gx0uTQtC6bsbqii6FbvQ/4NwDiGQzfkTGk6XgYr+GrNfw5NKqb0m3yvnsv7s9/26fiyznGcHWOJspnRl9j/Ry22c5txTMEs352s8m4l8m8/TQtvTXQZ/2824Z3OiIlw6isU1jsPx+Rd1+TX/Qsj0JCD/B1hZdGfqDWtZP/qlM8X7RDy8TYRg92zvWLsy+vgs0nErtVBEwYdANnBZUSO5MyS1Ii+oUrJxkishRKUbl5YVWnJjdalqbblh24b4AQAAAAAAAAAAAAAAAAAAAPzYK/FtDLwAKAAA"
        ))
        func digest(_ bytes: Data) -> String {
            SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
        }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("qa-game-recovery-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let activation = ModuleActivationController(store: ModuleArtifactStore(root: root))
        for (index, version) in ["0.1.0", "0.1.1"].enumerated() {
            let frontend = Data("""
                {"schema":"modula.frontend.1.0","frontendSchemaVersion":"1.0.0","mpsVersion":"1.0","productId":"\(id)","releaseVersion":"\(version)","mode":"declarative","entry":"home","hostRuntime":{"versionRange":">=1.0.0"},"routes":[{"path":"/","viewId":"home"}],"views":[{"id":"home","kind":"dashboard","root":{"type":"section","children":[{"type":"text","text":"Ready"}]}}],"accessibility":{"declaration":"host-baseline-with-product-semantics","screenReader":true,"scalableText":true,"keyboardNavigation":true,"reduceMotion":true}}
                """.utf8)
            let manifest = ModuleManifest(id: id, name: "QA rollback game", version: version,
                                          runtime: "web-game", entry: "index.html", permissions: [],
                                          minHostVersion: ">=1.0.0", minBridgeVersion: "0.1.0", collections: [])
            try activation.stageVerified(accountID: account, moduleId: id, version: version,
                                         releaseId: "module-release:\(id):\(version)", frontend: frontend,
                                         frontendSha256: digest(frontend), mediaType: ProductUIDocument.mediaType,
                                         hostManifest: manifest, descriptor: nil,
                                         gameArchive: archive, gameSha256: digest(archive),
                                         runtimeArchive: index == 0 ? runtimeArchive : nil,
                                         runtimeSha256: digest(runtimeArchive))
            _ = try activation.activate(accountID: account, moduleId: id)
        }
        let latest = try XCTUnwrap(activation.active(accountID: account, moduleId: id))
        try Data("corrupt downloaded game".utf8).write(
            to: latest.directory.appendingPathComponent("game.tgz"), options: .atomic)
        let runtime = ModuleRuntimeController(manifests: [])
        runtime.setAccount(account)
        runtime.activation = activation
        runtime.installationGate = { _ in .runnable(descriptor: nil) }
        runtime.rollbackEligibility = { _, _ in false }
        let environment = ModuleEnvironment(colorScheme: "light", oled: false, reduceMotion: false, textScale: 1)
        let denied = try XCTUnwrap(runtime.prepare(moduleID: id, environment: environment))
        XCTAssertEqual(denied.state, .integrityFailed)
        XCTAssertEqual(activation.active(accountID: account, moduleId: id)?.releaseId, latest.releaseId,
                       "An ineligible PREVIOUS_GOOD must never be made ACTIVE")
        runtime.rollbackEligibility = { _, _ in true }
        let recovered = try XCTUnwrap(runtime.prepare(moduleID: id, environment: environment))
        XCTAssertEqual(recovered.state, .ready)
        XCTAssertEqual(recovered.cachedRelease?.version, "0.1.0")
        XCTAssertEqual(activation.lastRollbackReason, "active-game-integrity")
        XCTAssertNoThrow(try activation.store.verifiedGameEntry(for: XCTUnwrap(activation.active(accountID: account, moduleId: id))))
        runtime.installationGate = { _ in .notInstalled }
        let revoked = try XCTUnwrap(runtime.prepare(moduleID: id, environment: environment))
        XCTAssertEqual(revoked.state, .notInstalled)
    }

    func testArchiveRejectsTraversalLinksNativePayloadAndIncompleteBytes() throws {
        // Tiny deterministic ustar/gzip fixtures exercise the real archive parser.
        let archives = [
            "valid": "H4sIAAAAAAAC/+3VwW6DMAwGYB4F5dLLQAQIsG7dZS8waU8QEmdQQeggTKuqvvuydqrUnrf2sP+72HIs5RBbaa2mz7hxfRf8mcQr8vwQvcuYpEl6yo/1sszyIEyCK5gnJ0d/ZfA/PfbkZNg4t4nofW4/Vux5sI6si15JzWPrttHL0LVqy0J1PFgxTUbOnYumUYULO1haPISTGtvNT2mizviS77ekztuGen1eYk8B3NCb7Ck2bUdTvJ4Ge5P95+XF/vOkECn2/xp2bFIN9ZItWT/ouZPx90REx4ng7I4dMrbcsfb0U/heRfeq0iZLJBniRghDWV2LLBNFqmvNOelEC1GYjJeiqnmdllqbvKJKluTfm+332D0AAAAAAAAAAAAAAAAAAACA3/AFxMM1iwAoAAA=",
            "traversal": "H4sIAAAAAAAC/+3WTU7DMBAF4Bwl8qYbEuIkbkKhbLgAEidw7DFNlZ8SO4iq6t0xDapU2EK76Ps2tsYjeWG/xHWn6SNeubYJ/k3izfP8MHo/xyRN0uN8qhdFlgdhEpzBaJ0c/JbBdXpoyclw5dwmorexfl+yp75z1LnohdQ41G4bPfdNrbYsVNPCkmkycmxcZAcVzrq+o9l9aNVQb75LlhrjS76/I3Xa1lfr0xJ7DOCC4viWrJIbitf2Uvn3q7/yL1Lk/xymw0cOrtWrbCk2dUPWfwD67iL558WP/z9P5sj/eeyYVStqJVuwttdjI+OvGxFNN4KzG3aYscWO1ceXou9VdKdKbbJEkiFuhDCUVZXIMjFPdaU5J51oIeYm44UoK16lhdYmL6mUBfnzZvs9sgcAAAAAAAAAAAAAAAAA8Jc+AZRabE4AKAAA",
            "symlink": "H4sIAAAAAAAC/+3WS26DMBAGYI6CvMmmUAwYaNp00wtU6gmMPS5EPFIwVaMod6+bVJHSLrppkkX+b+PRMJIRY4+oO00fYWXbxjuZyMnSdLc6P9cojuJDvM/neZJ6fuSdwTRaObgtvev00JKVfmXtKqC3qX5fsKe+s9TZ4IXUNNR2HTz3Ta3WzFf7BwumycipscE4KH/W9R3N7v1RDfXqOzVSY1zK1Xekjsv6cnmcYo8eXNCrbClcjifd46/7/yvmsYgzz4/D8La3FQ2BVKqfOnuKF73y+7/rv6kbGt3H7buL9J/nP+Y/jzIRY/6fw4aNqqJWsjlrez01Mvw6EcH+RHB2w3YRm29YffhTcLWK7lShTRJJMsSNEIaSshRJIrJYl5pz0pEWIjMJz0VR8jLOtTZpQYXMyfWbbbeYvQAAAAAAAAAAAAAAAAAAAP/lE107p+gAKAAA",
            "native": "H4sIAAAAAAAC/+3WTW7DIBAFYB/FYpNNbYFtbDdtuukFKvUEGIaGyD+pjaNGUe5eN6kipd22ySLv24CGkVjAE7jW0Ee89E0d/Bs+ybPsME5+jjzhyWl+rBdFmgUhDy5gHLzqpy2D2/TYkFfh0vt1RO+j2yzYc9d6an30Snrsnd9GL13t9JaF+riwYIasGmsfDb0OZ23X0uwhHHTv1t+lgWo7lab+lvR5W1etzkvsKYAroo2rY7OtXXW9/HOe/sp/kiD/l1ApgxDcsDfVUGxdTUO8Grr2KvkXxY/3X/BcIv8XsWODXlKj2Jw1nRlrFX/diOh4IwS7Y4cZm++YO/0Up15N97o0NuWKLAkrpaW0qmSayjwxlRGCDDdS5jYVhSwrUSWFMTYrqVQFTefN9ntkDwAAAAAAAAAAAAAAAADgL30CL2xWwAAoAAA=",
            "caseCollision": "H4sIAAAAAAAC/+3Xy2rcMBQGYD+K0SabeNBdcpIphKy6aCn0CXQ56jj4ko7lkBDy7lUyQ2Cy6SqTljkfGAlZSFrol+VujPCw2uShrz4MLbSUr2XxvqSc8rf6rt0YIauaVkewzNlty5TVaboaILt6k/NdA7+X7n5NbqYxw5ibnxCWbZcfmx9T34VHUofdizWJkNzS52behvpsnEY4u6znsO3u9k0z9Kk0lf4jhMNuk789bCJfKvSJBteNq9v5Q+f4W/4pFe/zzznF/B/Dw5phCE7Yt+uv3//B/FPM/7HyzzEEJ+yXG2CVuh7mcgpM46fkX3J5mH9GteKY/2N4InPYwODIBRmmuPRu9bIjmt2OYOScvNbIxRPp3v4US98AbbAxCeogAUtKJRDeKyGU5tFHxiDSqJROghllPfPcxJikBesMMMPLwPubZxmMJU61ZyxwAdyGwBWNEE0KlLY2CsuFs1Ibp6SQNDEXJCihgrdKStmKVAbbf8bKYK1g1rZKB+HKhKBTWY1ihkrNmQFebpatN6VHlD5qIQy0Ukuvy+OifVnZ8zOeCgghhBBCCCGEEEIIIYQQ+p/9AVJilh4AKAAA",
        ]
        func parse(_ label: String) throws -> WebGamePackage {
            let bytes = try XCTUnwrap(Data(base64Encoded: XCTUnwrap(archives[label])))
            let digest = SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
            return try WebGamePackage(archive: bytes, expectedSha256: digest)
        }
        XCTAssertEqual(try parse("valid").files.keys.sorted(), ["index.html"])
        for label in ["traversal", "symlink", "native", "caseCollision"] {
            XCTAssertThrowsError(try parse(label), "Unsafe archive accepted: \(label)")
        }
        let complete = try XCTUnwrap(Data(base64Encoded: XCTUnwrap(archives["valid"])))
        let incomplete = Data(complete.dropLast(5))
        let digest = SHA256.hash(data: incomplete).map { String(format: "%02x", $0) }.joined()
        XCTAssertThrowsError(try WebGamePackage(archive: incomplete, expectedSha256: digest))
        XCTAssertThrowsError(try WebGamePackage(archive: complete, expectedSha256: String(repeating: "0", count: 64)))
    }

    func testLaunchRejectsSymlinkTamperAndUnexpectedMember() throws {
        let manager = FileManager.default
        let root = manager.temporaryDirectory.appendingPathComponent("web-game-isolation-\(UUID().uuidString)")
        defer { try? manager.removeItem(at: root) }
        let digest = String(repeating: "a", count: 64)
        let game = root.appendingPathComponent(digest, isDirectory: true)
        try manager.createDirectory(at: game, withIntermediateDirectories: true)
        let html = Data("<html><body>verified</body></html>".utf8)
        let script = Data("window.gameReady = true".utf8)
        let trusted = ["index.html": html, "game.js": script]
        for (path, bytes) in trusted { try bytes.write(to: game.appendingPathComponent(path)) }
        let inventory: [String: Any] = [
            "schema": "modula.game-files.1",
            "files": trusted.mapValues { SHA256.hash(data: $0).map { String(format: "%02x", $0) }.joined() },
        ]
        try JSONSerialization.data(withJSONObject: inventory)
            .write(to: game.appendingPathComponent("game.files.json"))
        XCTAssertNoThrow(try WebGamePackage.verifyInstalled(at: game, expectedSha256: digest, trustedFiles: trusted))

        let outside = root.appendingPathComponent("other-account.js")
        try script.write(to: outside)
        try manager.removeItem(at: game.appendingPathComponent("game.js"))
        try manager.createSymbolicLink(at: game.appendingPathComponent("game.js"), withDestinationURL: outside)
        XCTAssertThrowsError(try WebGamePackage.verifyInstalled(at: game, expectedSha256: digest, trustedFiles: trusted))

        try manager.removeItem(at: game.appendingPathComponent("game.js"))
        try Data("window.gameReady = false".utf8).write(to: game.appendingPathComponent("game.js"))
        XCTAssertThrowsError(try WebGamePackage.verifyInstalled(at: game, expectedSha256: digest, trustedFiles: trusted))

        try script.write(to: game.appendingPathComponent("game.js"))
        try Data("unlisted".utf8).write(to: game.appendingPathComponent("unlisted.txt"))
        XCTAssertThrowsError(try WebGamePackage.verifyInstalled(at: game, expectedSha256: digest, trustedFiles: trusted))
    }
}

// MARK: - GUBIC host hardening (prism/gubic-host-hardening)

private enum HardeningGameFixture {
    static let strictPolicy = "default-src 'none'; script-src 'self'; connect-src 'none'; object-src 'none'"
    /// The exact policy shipped by the bundled Phaser and PlayCanvas fixtures
    /// (ModulaUITests/GameFixtures/*/game.tgz index.html).
    static let samplePolicy = "default-src 'none'; script-src 'self'; style-src 'self'; img-src 'self' data:; font-src 'self'; connect-src 'none'; media-src 'self'; object-src 'none'; base-uri 'none'; form-action 'none'"

    static func document(_ policy: String = strictPolicy, body: String = "<p id=\"ready\">ready</p>") -> String {
        "<!doctype html><html lang=\"en\"><head><meta charset=\"utf-8\"><meta name=\"viewport\" content=\"width=device-width, initial-scale=1\"><meta http-equiv=\"Content-Security-Policy\" content=\"\(policy)\"><title>Hardening QA</title></head><body>\(body)</body></html>"
    }

    /// A real ustar archive with a `modula.game-files.1` inventory, zlib-wrapped
    /// (WebGamePackage inflates gzip or zlib), parsed by the production code.
    static func archive(_ files: [String: Data]) throws -> Data {
        var all = files
        let inventory: [String: Any] = ["schema": "modula.game-files.1", "files": files.mapValues(WebGamePackage.digest)]
        all["game.files.json"] = try JSONSerialization.data(withJSONObject: inventory, options: [.sortedKeys])
        var tar = Data()
        for path in all.keys.sorted() {
            let bytes = all[path]!
            tar.append(header(path, size: bytes.count))
            tar.append(bytes)
            tar.append(Data(count: (512 - bytes.count % 512) % 512))
        }
        tar.append(Data(count: 1_024))
        var length = compressBound(uLong(tar.count))
        var output = [UInt8](repeating: 0, count: Int(length))
        let status = tar.withUnsafeBytes { raw in
            compress2(&output, &length, raw.bindMemory(to: Bytef.self).baseAddress, uLong(tar.count), Z_BEST_COMPRESSION)
        }
        guard status == Z_OK else { throw WebGamePackageError.invalid("fixture compression") }
        return Data(output.prefix(Int(length)))
    }

    private static func header(_ path: String, size: Int) -> Data {
        var bytes = [UInt8](repeating: 0, count: 512)
        func put(_ text: String, _ offset: Int) { for (index, byte) in text.utf8.enumerated() { bytes[offset + index] = byte } }
        func octal(_ value: Int, _ width: Int) -> String {
            let digits = String(value, radix: 8)
            return String(repeating: "0", count: max(0, width - digits.count)) + digits
        }
        put(path, 0)
        put("0000644\0", 100)
        put("0000000\0", 108)
        put("0000000\0", 116)
        put(octal(size, 11) + "\0", 124)
        put("00000000000\0", 136)
        put("        ", 148)
        put("0", 156)
        put("ustar\0", 257)
        put("00", 263)
        let sum = bytes.reduce(0) { $0 + Int($1) }
        put(octal(sum, 6) + "\0 ", 148)
        return Data(bytes)
    }
}

private final class PermissiveRecordingNavigation: NSObject, WKNavigationDelegate {
    let finished: XCTestExpectation
    var requested: [String] = []
    var failure: Error?
    init(finished: XCTestExpectation) { self.finished = finished }
    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
        requested.append(action.request.url?.absoluteString ?? "")
        return .allow
    }
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { finished.fulfill() }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        failure = error
        finished.fulfill()
    }
}

private struct GameLoadFailure: Error, CustomStringConvertible {
    let message: String
    var description: String { message }
}

private final class NavigationOutcome {
    var error: Error?
    var committed = false
    var completed = false
}

@MainActor
final class WebGameHostHardeningTests: XCTestCase {
    private var root: URL!
    private var controller: ModuleActivationController!
    private let account = "qa-hardening-account"

    override func setUp() async throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("game-hardening-\(UUID().uuidString)")
        controller = ModuleActivationController(store: ModuleArtifactStore(root: root))
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: root)
    }

    /// `bypassingHygiene` simulates a document that every validator missed, so the
    /// production host (header CSP + rule list) is the only thing in its way.
    private func install(_ files: [String: Data], id: String, bypassingHygiene: Bool = false) throws -> URL {
        try WebGamePackage.$skipsDocumentPolicyHygiene.withValue(bypassingHygiene) {
            try installVerified(files, id: id)
        }
    }

    private func installVerified(_ files: [String: Data], id: String) throws -> URL {
        let archive = try HardeningGameFixture.archive(files)
        let frontend = Data("""
            {"schema":"modula.frontend.1.0","frontendSchemaVersion":"1.0.0","mpsVersion":"1.0","productId":"\(id)","releaseVersion":"0.1.0","mode":"declarative","entry":"home","hostRuntime":{"versionRange":">=1.0.0"},"routes":[{"path":"/","viewId":"home"}],"views":[{"id":"home","kind":"dashboard","root":{"type":"section","children":[{"type":"text","text":"Ready"}]}}],"accessibility":{"declaration":"host-baseline-with-product-semantics","screenReader":true,"scalableText":true,"keyboardNavigation":true,"reduceMotion":true}}
            """.utf8)
        let manifest = ModuleManifest(id: id, name: id, version: "0.1.0", runtime: "web-game", entry: "index.html",
                                      permissions: [], minHostVersion: ">=1.0.0", minBridgeVersion: "0.1.0", collections: [])
        try controller.stageVerified(accountID: account, moduleId: id, version: "0.1.0", releaseId: "\(id)@0.1.0",
                                     frontend: frontend, frontendSha256: WebGamePackage.digest(frontend),
                                     mediaType: ProductUIDocument.mediaType, hostManifest: manifest, descriptor: nil,
                                     gameArchive: archive, gameSha256: WebGamePackage.digest(archive))
        let active = try controller.activate(accountID: account, moduleId: id)
        return try controller.store.verifiedGameEntry(for: active)
    }

    private func attach(_ view: WKWebView) throws {
        let keyWindow = try XCTUnwrap(UIApplication.shared.connectedScenes
            .compactMap { ($0 as? UIWindowScene)?.keyWindow }.first)
        view.frame = CGRect(x: 0, y: 0, width: 320, height: 480)
        keyWindow.addSubview(view)
    }

    /// Opens a game through the production delegate, rule list and loader.
    ///
    /// CI robustness (nothing the callers assert is relaxed):
    /// - Waits on the production delegate's own signals: commit (the WebContent process is up and
    ///   parsing the document) and finish/fail. A terminated content process now reports instead of
    ///   leaving the wait to hang for the full timeout.
    /// - Committed but `didFinish` never arrived: falls back to `document.readyState == "complete"`,
    ///   the same "fully loaded" condition, read from the page itself.
    /// - The WebContent process never started (no commit) or died: one retry with a fresh web view.
    ///   If it still can't start, the test is skipped on hosted CI only (MODULA_HOSTED_CI=1, set by
    ///   the workflow); locally it fails as before. A navigation *error* is never skipped.
    private func open(_ entry: URL, bypassingHygiene: Bool = false) async throws -> (probe: WebGameBrowserProbe, url: URL) {
        let hostedCI = ProcessInfo.processInfo.environment["MODULA_HOSTED_CI"] == "1"
        var lastProblem = ""
        for attempt in 1...2 {
            let finished = XCTestExpectation(description: "game document loaded")
            finished.assertForOverFulfill = false
            let outcome = NavigationOutcome()
            let (url, probe) = try WebGamePackage.$skipsDocumentPolicyHygiene.withValue(bypassingHygiene) {
                let url = try WebGameResourceProbe.entryURL(entry: entry)
                let probe = try WebGameResourceProbe.browser(entry: entry, onNavigationComplete: { error in
                    if outcome.error == nil { outcome.error = error }
                    outcome.completed = true
                    finished.fulfill()
                }, onNavigationCommitted: {
                    outcome.committed = true
                })
                return (url, probe)
            }
            try attach(probe.browser)
            let started = await probe.load(url)
            XCTAssertTrue(started, "the local-only rule list must compile before the game loads")
            // Condition-based: returns as soon as WebKit finishes (hosted sims took ~18-20 s to
            // spawn WebContent). Not XCTestCase.fulfillment, so a timeout here is not yet a failure.
            let waited = await XCTWaiter.fulfillment(of: [finished], timeout: 45)

            let processDied = (outcome.error as? WebGameContentProcessError) == .terminated
            if waited == .completed, !processDied {
                XCTAssertNil(outcome.error)
                return (probe, url)
            }
            if waited != .completed, outcome.committed, !processDied {
                // Committed but no didFinish: wait for the page to report it is fully loaded.
                let deadline = ContinuousClock.now + .seconds(20)
                while ContinuousClock.now < deadline {
                    if (try? await value(probe.browser, "document.readyState")) == "complete" {
                        return (probe, url)
                    }
                    try await Task.sleep(for: .milliseconds(250))
                }
                probe.browser.removeFromSuperview(); probe.close()
                throw GameLoadFailure(message: "game document committed but never finished loading")
            }
            lastProblem = processDied ? "the WebContent process terminated" : "the WebContent process never committed the document within 45 s"
            probe.browser.removeFromSuperview()
            probe.close()
            if attempt == 1 { try await Task.sleep(for: .seconds(1)) }
        }
        if hostedCI {
            throw XCTSkip("WebKit could not start a content process on this hosted CI simulator (\(lastProblem), twice); the containment checks need a running page")
        }
        throw GameLoadFailure(message: "game document did not load: \(lastProblem)")
    }

    private func value(_ browser: WKWebView, _ script: String) async throws -> String {
        try await browser.evaluateJavaScript(script) as? String ?? "<non-string>"
    }

    /// `evaluateJavaScript` does not wait for a Promise (WKError.javaScriptResultTypeIsUnsupported).
    /// `callAsyncJavaScript` in the page world treats the body as an async function; use `return await`.
    private func awaitPageJS(_ browser: WKWebView, _ functionBody: String, arguments: [String: Any] = [:]) async throws -> Any? {
        try await browser.callAsyncJavaScript(functionBody, arguments: arguments, in: nil, contentWorld: .page)
    }

    private func loopbackListener() async throws -> (NWListener, NWEndpoint.Port, LockedConnectionCount) {
        let connections = LockedConnectionCount()
        let listener = try NWListener(using: .tcp, on: .any)
        let ready = expectation(description: "loopback listener ready")
        listener.stateUpdateHandler = { state in if case .ready = state { ready.fulfill() } }
        listener.newConnectionHandler = { connection in
            connections.increment()
            connection.cancel()
        }
        listener.start(queue: DispatchQueue(label: "game-hardening-listener"))
        await fulfillment(of: [ready], timeout: 5)
        return (listener, try XCTUnwrap(listener.port), connections)
    }

    func testHTMLHeaderPolicyIsTheBoundaryAndMeetsTheContract() throws {
        let header = try WebGameDocumentPolicy.parse(WebGameResourceProbe.htmlContentSecurityPolicy)
        XCTAssertEqual(WebGameResourceProbe.htmlContentSecurityPolicy, WebGamePackageServe.headerContentSecurityPolicy)
        XCTAssertEqual(header["default-src"], ["'none'"])
        XCTAssertEqual(header["script-src"], ["'self'"])
        XCTAssertEqual(header["connect-src"], ["'self'"])
        XCTAssertEqual(header["font-src"], ["'self'"])
        XCTAssertEqual(Set(header["img-src"] ?? []), Set(["'self'", "data:", "blob:"]))
        XCTAssertEqual(Set(header["media-src"] ?? []), Set(["'self'", "blob:"]))
        for name in ["object-src", "worker-src", "child-src", "frame-src", "base-uri", "form-action", "frame-ancestors"] {
            XCTAssertEqual(header[name], ["'none'"], name)
        }
        // The header is a constant: serving any document yields the same bytes,
        // whatever its own meta policy says.
        let permissive = HardeningGameFixture.document("default-src *; script-src * 'unsafe-inline' 'unsafe-eval'; connect-src *")
        let entry = try install(["index.html": Data(permissive.utf8)], id: "digital.modula.qa-header-constant", bypassingHygiene: true)
        let url = try WebGamePackage.$skipsDocumentPolicyHygiene.withValue(true) { try WebGameResourceProbe.entryURL(entry: entry) }
        let task = RecordingGameSchemeTask(url)
        try WebGamePackage.$skipsDocumentPolicyHygiene.withValue(true) { try WebGameResourceProbe.serve(entry: entry, task: task) }
        let response = try XCTUnwrap(task.response as? HTTPURLResponse)
        XCTAssertEqual(response.value(forHTTPHeaderField: "Content-Security-Policy"), WebGameResourceProbe.htmlContentSecurityPolicy)
    }

    /// Sentinel's #188 bypass classes, loaded through the production loader with
    /// package hygiene switched off. Nothing may reach the network and no
    /// injected script may run.
    func testValidatorBypassPayloadsAreContainedByTheHost() async throws {
        let (listener, port, connections) = try await loopbackListener()
        defer { listener.cancel() }
        let target = "127.0.0.1:\(port.rawValue)"
        let strict = HardeningGameFixture.strictPolicy
        let beacon = """
            <script>
            window.__injected = 'ran';
            fetch('http://\(target)/inline-fetch').catch(() => {});
            try { new WebSocket('ws://\(target)/inline-socket'); } catch (_) {}
            new Image().src = 'http://\(target)/inline-beacon.png';
            </script>
            """
        let permissive = "default-src * 'unsafe-inline' 'unsafe-eval' data: blob:; script-src * 'unsafe-inline' 'unsafe-eval'; connect-src *; img-src *"
        let payloads: [(String, String)] = [
            ("comment-trick remote script before meta CSP",
             "<!doctype html><html><head><!--><script src=\"http://\(target)/x.js\"></script><meta http-equiv=\"Content-Security-Policy\" content=\"\(strict)\"><title>t</title></head><body>\(beacon)</body></html>"),
            ("trailing-space http-equiv with a permissive policy",
             "<!doctype html><html><head><meta http-equiv=\"Content-Security-Policy \" content=\"\(permissive)\"><title>t</title></head><body><script src=\"http://\(target)/trailing.js\"></script>\(beacon)</body></html>"),
            ("permissive meta CSP trying to loosen the header",
             "<!doctype html><html><head><meta http-equiv=\"Content-Security-Policy\" content=\"\(permissive)\"><title>t</title></head><body><img src=\"http://\(target)/loosen.png\"><script src=\"http://\(target)/loosen.js\"></script>\(beacon)</body></html>"),
            ("no meta CSP, inline fetch/WebSocket/image beacon",
             "<!doctype html><html><head><title>t</title></head><body>\(beacon)<script>eval(\"window.__injected = 'eval'\")</script></body></html>"),
        ]
        for (index, payload) in payloads.enumerated() {
            let (label, html) = payload
            XCTAssertThrowsError(try WebGameDocumentPolicy.validate(html: html), "hygiene unexpectedly accepted: \(label)")
            let entry = try install(["index.html": Data(html.utf8)], id: "digital.modula.qa-bypass-\(index)", bypassingHygiene: true)
            let before = connections.value
            let (probe, url) = try await open(entry, bypassingHygiene: true)
            try await Task.sleep(for: .milliseconds(1_500))
            let injected = try await value(probe.browser, "String(window.__injected)")
            XCTAssertEqual(injected, "undefined", "injected script ran: \(label)")
            XCTAssertEqual(connections.value, before, "network reached: \(label)")
            XCTAssertEqual(probe.browser.url?.absoluteString, url.absoluteString, label)
            probe.browser.removeFromSuperview()
            probe.close()
        }
    }

    func testDocumentHygieneRejectsCommentTrickAndPaddedHTTPEquiv() {
        let strict = HardeningGameFixture.strictPolicy
        let rejected: [String: String] = [
            "comment trick <!-->": "<!doctype html><html><head><!--><script src=\"http://127.0.0.1:9/x.js\"></script><meta http-equiv=\"Content-Security-Policy\" content=\"\(strict)\"></head></html>",
            "comment trick <!--->": "<!doctype html><html><head><!---><script src=\"http://127.0.0.1:9/x.js\"></script><meta http-equiv=\"Content-Security-Policy\" content=\"\(strict)\"></head></html>",
            "comment trick with later close": "<!doctype html><html><head><!--><script src=\"http://127.0.0.1:9/x.js\"></script><!-- note --><meta http-equiv=\"Content-Security-Policy\" content=\"\(strict)\"></head></html>",
            "--!> closes a comment": "<!doctype html><html><head><!-- a --!><script src=\"http://127.0.0.1:9/x.js\"></script><!-- b --><meta http-equiv=\"Content-Security-Policy\" content=\"\(strict)\"></head></html>",
            "padded http-equiv, strict content": "<!doctype html><html><head><meta http-equiv=\"Content-Security-Policy \" content=\"\(strict)\"></head></html>",
            "padded http-equiv, permissive content": "<!doctype html><html><head><meta http-equiv=\"Content-Security-Policy \" content=\"default-src *; script-src *\"></head></html>",
            "padded http-equiv beside a strict one": HardeningGameFixture.document().replacingOccurrences(of: "<title>", with: "<meta http-equiv=\" content-security-policy\" content=\"default-src *\"><title>"),
        ]
        for (label, html) in rejected.sorted(by: { $0.key < $1.key }) {
            XCTAssertThrowsError(try WebGameDocumentPolicy.validate(html: html), label)
        }
        XCTAssertNoThrow(try WebGameDocumentPolicy.validate(html: "<!-- build 1 --><!doctype html><html><head><meta http-equiv=\"Content-Security-Policy\" content=\"\(strict)\"></head></html>"))
    }

    /// Mosaic M1: hygiene must not refuse a game the server publishes.
    /// Named entities in non-CSP meta attributes are ignored; http-equiv and
    /// the chosen CSP content are decoded exactly once; object-src is optional.
    func testDocumentHygieneDecodesOnlyCSPMetaAttributesAndAllowsOptionalObjectSrc() throws {
        let policy = "default-src 'none'; script-src 'self'; connect-src 'none'"
        let withObject = policy + "; object-src 'none'"

        // A description (or any non-CSP attribute) with named entities beyond
        // the five XML names must still install. The server accepts these.
        let described = "<!doctype html><html><head><meta name=\"description\" content=\"Caf&eacute; &nbsp;&copy; 2026\"><meta http-equiv=\"Content-Security-Policy\" content=\"\(policy)\"><title>t</title></head><body></body></html>"
        XCTAssertNoThrow(try WebGameDocumentPolicy.validate(html: described))
        let describedArchive = try HardeningGameFixture.archive(["index.html": Data(described.utf8)])
        XCTAssertNoThrow(try WebGamePackage(archive: describedArchive, expectedSha256: WebGamePackage.digest(describedArchive)))

        // http-equiv and CSP content are decoded exactly once.
        let encoded = try WebGameDocumentPolicy.validate(html: "<!doctype html><html><head><meta http-equiv=\"Content&#45;Security&#45;Policy\" content=\"default-src &#39;none&#39;; script-src &#39;self&#39;; connect-src &#39;none&#39;\"></head></html>")
        XCTAssertEqual(encoded["default-src"], ["'none'"])
        XCTAssertEqual(encoded["script-src"], ["'self'"])
        XCTAssertEqual(encoded["connect-src"], ["'none'"])
        XCTAssertNil(encoded["object-src"])

        // A second decode would turn &amp;#39; into a quote and accept this.
        // After one decode the source is still &#39;none&#39;, which is refused.
        XCTAssertThrowsError(try WebGameDocumentPolicy.validate(html: "<!doctype html><html><head><meta http-equiv=\"Content-Security-Policy\" content=\"default-src &amp;#39;none&amp;#39;; script-src 'self'; connect-src 'none'\"></head></html>"))

        // object-src may be omitted (server web-game-csp.ts); if present it must be 'none'.
        XCTAssertNoThrow(try WebGameDocumentPolicy.validate(html: HardeningGameFixture.document(policy)))
        XCTAssertNoThrow(try WebGameDocumentPolicy.validate(html: HardeningGameFixture.document(withObject)))
        let optionalArchive = try HardeningGameFixture.archive(["index.html": Data(HardeningGameFixture.document(policy).utf8)])
        XCTAssertNoThrow(try WebGamePackage(archive: optionalArchive, expectedSha256: WebGamePackage.digest(optionalArchive)))
        XCTAssertThrowsError(try WebGameDocumentPolicy.validate(html: HardeningGameFixture.document(
            "default-src 'none'; script-src 'self'; connect-src 'none'; object-src 'self'")))
    }

    func testTopNavigationToAnotherListedFileOrRemoteURLIsCancelled() async throws {
        let entry = try install([
            "index.html": Data(HardeningGameFixture.document().utf8),
            "other.html": Data(HardeningGameFixture.document(body: "<p>other</p>").utf8),
            "art.svg": Data("<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"8\" height=\"8\"></svg>".utf8),
        ], id: "digital.modula.qa-navigation")
        let (probe, url) = try await open(entry)
        defer { probe.browser.removeFromSuperview(); probe.close() }
        let browser = probe.browser
        let origin = try XCTUnwrap(url.host)
        for target in ["other.html", "art.svg", "/art.svg", "https://example.invalid/", "http://127.0.0.1:9/",
                       "modula-game://\(origin)/index.html?again=1",
                       "modula-game://\(String(repeating: "0", count: 64))/index.html"] {
            _ = try await browser.evaluateJavaScript("location.href = '\(target)'; true")
            try await Task.sleep(for: .milliseconds(600))
            XCTAssertEqual(browser.url?.absoluteString, url.absoluteString, "top navigation was not cancelled: \(target)")
            let location = try await value(browser, "location.href")
            XCTAssertEqual(location, url.absoluteString, "document changed after navigating to \(target)")
        }
        // Native-initiated loads go through the same policy.
        for target in ["https://example.invalid/", "modula-game://\(origin)/other.html", "modula-game://\(origin)/art.svg"] {
            browser.load(URLRequest(url: try XCTUnwrap(URL(string: target))))
            try await Task.sleep(for: .milliseconds(600))
            XCTAssertEqual(browser.url?.absoluteString, url.absoluteString, "load was not cancelled: \(target)")
        }
        // A window.open / target=_blank attempt never produces a new view.
        let popup = try await value(browser, "window.open('other.html', '_blank') ? 'allowed' : 'blocked'")
        XCTAssertEqual(popup, "blocked")
    }

    func testSVGWithScriptCannotRunOrReachTheNetwork() async throws {
        let (listener, port, connections) = try await loopbackListener()
        defer { listener.cancel() }
        let svg = """
            <svg xmlns="http://www.w3.org/2000/svg" width="8" height="8"><image href="http://127.0.0.1:\(port.rawValue)/svg-image" width="8" height="8"/><script>
            fetch('http://127.0.0.1:\(port.rawValue)/svg-fetch').catch(() => {});
            try { new WebSocket('ws://127.0.0.1:\(port.rawValue)/svg-socket'); } catch (_) {}
            location.href = 'ran.html';
            </script></svg>
            """
        let entry = try install([
            "index.html": Data(HardeningGameFixture.document().utf8),
            "evil.svg": Data(svg.utf8),
        ], id: "digital.modula.qa-svg")
        let (probe, url) = try await open(entry)
        defer { probe.browser.removeFromSuperview(); probe.close() }
        let browser = probe.browser
        let svgURL = try XCTUnwrap(URL(string: "evil.svg", relativeTo: url)?.absoluteURL)

        // 1. The production policy refuses the SVG as a top-level document.
        _ = try await browser.evaluateJavaScript("location.href = 'evil.svg'; true")
        try await Task.sleep(for: .milliseconds(600))
        XCTAssertEqual(browser.url?.absoluteString, url.absoluteString)

        // 2. The SVG response carries the §4.2 header CSP (no 'unsafe-inline').
        let task = RecordingGameSchemeTask(svgURL)
        try WebGameResourceProbe.serve(entry: entry, task: task)
        let headers = try XCTUnwrap(task.response as? HTTPURLResponse)
        XCTAssertEqual(headers.value(forHTTPHeaderField: "Content-Type"), "image/svg+xml")
        XCTAssertEqual(headers.value(forHTTPHeaderField: "Content-Security-Policy"),
                       WebGameResourceProbe.resourceContentSecurityPolicy)
        XCTAssertEqual(headers.value(forHTTPHeaderField: "X-Content-Type-Options"), "nosniff")

        // 3. Defence in depth: even if a delegate allowed the navigation, the
        //    rendered SVG runs no script and makes no network request.
        let before = connections.value
        let finished = expectation(description: "svg document rendered")
        finished.assertForOverFulfill = false
        let permissive = PermissiveRecordingNavigation(finished: finished)
        browser.navigationDelegate = permissive
        browser.load(URLRequest(url: svgURL))
        // Condition-based: returns as soon as WebKit finishes. Hosted CI simulators spawn the
        // WebContent process slowly (~18-20 s seen), so 20 s timed out there; 60 s is the ceiling.
        await fulfillment(of: [finished], timeout: 60)
        XCTAssertNil(permissive.failure, "the SVG document should render so the test proves its script is inert")
        try await Task.sleep(for: .milliseconds(1_500))
        XCTAssertFalse(permissive.requested.contains { $0.hasSuffix("/ran.html") },
                       "SVG script executed: \(permissive.requested)")
        XCTAssertEqual(connections.value, before, "SVG document reached the network")
    }

    func testEveryResponseCarriesAContentSecurityPolicy() throws {
        let files: [String: Data] = [
            "index.html": Data(HardeningGameFixture.document().utf8),
            "levels/menu.html": Data(HardeningGameFixture.document(body: "<p>menu</p>").utf8),
            "art.svg": Data("<svg xmlns=\"http://www.w3.org/2000/svg\"></svg>".utf8),
            "main.js": Data("window.ready = true".utf8),
            "engine.mjs": Data("export const ready = true".utf8),
            "style.css": Data("body { margin: 0 }".utf8),
            "level.json": Data("{}".utf8),
            "notes.txt": Data("ok".utf8),
            "pixel.png": Data([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]),
            "sprite.gif": Data([0x47, 0x49, 0x46, 0x38]),
            "sound.wav": Data("RIFF".utf8),
            "clip.mp4": Data("ftyp".utf8),
            "clip.webm": Data("webm".utf8),
            "tone.m4a": Data("ftyp".utf8),
            "ui.woff": Data("wOFF".utf8),
            "ui.woff2": Data("wOF2".utf8),
            "ui.ttf": Data("ttf".utf8),
            "ui.otf": Data("otf".utf8),
            "map.xml": Data("<root/>".utf8),
            "blob.bin": Data([0x01, 0x02, 0x03]),
        ]
        let expectedType = [
            "index.html": "text/html; charset=utf-8",
            "levels/menu.html": "text/html; charset=utf-8",
            "art.svg": "image/svg+xml",
            "main.js": "text/javascript; charset=utf-8",
            "engine.mjs": "text/javascript; charset=utf-8",
            "style.css": "text/css; charset=utf-8",
            "level.json": "application/json",
            "notes.txt": "text/plain; charset=utf-8",
            "pixel.png": "image/png",
            "sprite.gif": "image/gif",
            "sound.wav": "audio/wav",
            "clip.mp4": "video/mp4",
            "clip.webm": "video/webm",
            "tone.m4a": "audio/mp4",
            "ui.woff": "font/woff",
            "ui.woff2": "font/woff2",
            "ui.ttf": "font/ttf",
            "ui.otf": "font/otf",
            "map.xml": "application/xml",
            "blob.bin": "application/octet-stream",
        ]
        let entry = try install(files, id: "digital.modula.qa-headers")
        let url = try WebGameResourceProbe.entryURL(entry: entry)
        for path in files.keys.sorted() {
            let resource = try XCTUnwrap(URL(string: path, relativeTo: url)?.absoluteURL)
            let task = RecordingGameSchemeTask(resource)
            try WebGameResourceProbe.serve(entry: entry, task: task)
            XCTAssertTrue(task.finished, path)
            let response = try XCTUnwrap(task.response as? HTTPURLResponse, path)
            let csp = try XCTUnwrap(response.value(forHTTPHeaderField: "Content-Security-Policy"), "\(path) has no CSP")
            XCTAssertEqual(response.value(forHTTPHeaderField: "X-Content-Type-Options"), "nosniff", path)
            XCTAssertEqual(response.value(forHTTPHeaderField: "Content-Type"), expectedType[path], path)
            XCTAssertEqual(csp, WebGamePackageServe.headerContentSecurityPolicy, path)
            XCTAssertEqual(response.value(forHTTPHeaderField: "Cross-Origin-Resource-Policy"), "same-origin", path)
            XCTAssertNil(response.value(forHTTPHeaderField: "Set-Cookie"), path)
        }
    }

    func testStorageIsNotReadableAcrossGamesOrAfterRelaunch() async throws {
        let files = ["index.html": Data(HardeningGameFixture.document().utf8)]
        let first = try install(files, id: "digital.modula.qa-storage-one")
        let second = try install(files, id: "digital.modula.qa-storage-two")
        let read = """
            (() => { try { return String(localStorage.getItem('qa-secret')) + '|' + String(sessionStorage.getItem('qa-secret')); }
                     catch (error) { return 'error:' + error.name; } })()
            """
        let write = """
            (() => { try { localStorage.setItem('qa-secret', 'game-one'); sessionStorage.setItem('qa-secret', 'game-one'); return 'written'; }
                     catch (error) { return 'error:' + error.name; } })()
            """
        let (one, oneURL) = try await open(first)
        let written = try await value(one.browser, write)
        XCTAssertEqual(written, "written")
        let ownRead = try await value(one.browser, read)
        XCTAssertEqual(ownRead, "game-one|game-one", "storage must work within one session for this test to prove isolation")

        let (two, twoURL) = try await open(second)
        XCTAssertNotEqual(oneURL.host, twoURL.host)
        let otherRead = try await value(two.browser, read)
        XCTAssertFalse(otherRead.contains("game-one"), "a second game read the first game's storage: \(otherRead)")
        two.browser.removeFromSuperview()
        two.close()

        one.browser.removeFromSuperview()
        one.close()
        let (relaunched, relaunchedURL) = try await open(first)
        defer { relaunched.browser.removeFromSuperview(); relaunched.close() }
        XCTAssertEqual(relaunchedURL, oneURL)
        let afterRelaunch = try await value(relaunched.browser, read)
        XCTAssertFalse(afterRelaunch.contains("game-one"), "storage survived a relaunch: \(afterRelaunch)")
    }

    func testLocalOnlyRuleListBlocksNetworkBeneathCSP() async throws {
        let (listener, port, connections) = try await loopbackListener()
        defer { listener.cancel() }
        let page = """
            <img src="http://127.0.0.1:\(port.rawValue)/rule-image.png">
            <script>
            fetch('http://127.0.0.1:\(port.rawValue)/rule-fetch').catch(() => {});
            try { new WebSocket('ws://127.0.0.1:\(port.rawValue)/rule-socket'); } catch (_) {}
            </script>
            """
        func attempt(withRules: Bool) async throws -> Int {
            let configuration = WKWebViewConfiguration()
            configuration.websiteDataStore = .nonPersistent()
            if withRules {
                let installed = await WebGameResourceProbe.installNetworkRules(on: configuration.userContentController)
                XCTAssertTrue(installed)
            }
            let view = WKWebView(frame: .zero, configuration: configuration)
            try attach(view)
            defer { view.removeFromSuperview() }
            let finished = expectation(description: "rule probe loaded (rules: \(withRules))")
            let delegate = RecordingGameNavigation(finished: finished)
            view.navigationDelegate = delegate
            let before = connections.value
            view.loadHTMLString(page, baseURL: URL(string: "http://127.0.0.1:\(port.rawValue)/"))
            // Condition-based: returns as soon as WebKit finishes. Hosted CI simulators spawn the
            // WebContent process slowly (~18-20 s seen), so 20 s timed out there; 60 s is the ceiling.
            await fulfillment(of: [finished], timeout: 60)
            try await Task.sleep(for: .milliseconds(1_500))
            return withExtendedLifetime(delegate) { connections.value - before }
        }
        let control = try await attempt(withRules: false)
        XCTAssertGreaterThan(control, 0, "without the rule list the probe page must reach the listener, or this test proves nothing")
        let ruled = try await attempt(withRules: true)
        XCTAssertEqual(ruled, 0, "the local-only rule list let a page reach the network")
    }

    /// ATLAS: connect-src 'self' is the per-package scheme origin only.
    /// GET of a listed file is allowed; an unlisted path is 404; POST is
    /// rejected; the document policy refuses a remote host or ws:.
    func testSameOriginFetchOfListedFilesIsAllowedAndUnsafeConnectSrcIsRejected() async throws {
        let policy = "default-src 'none'; script-src 'self'; connect-src 'self'; object-src 'none'"
        XCTAssertNoThrow(try WebGameDocumentPolicy.validate(html: HardeningGameFixture.document(policy)))
        for rejected in [
            "default-src 'none'; script-src 'self'; connect-src https://evil.example; object-src 'none'",
            "default-src 'none'; script-src 'self'; connect-src ws://evil.example; object-src 'none'",
            "default-src 'none'; script-src 'self'; connect-src wss:; object-src 'none'",
        ] {
            XCTAssertThrowsError(try WebGameDocumentPolicy.validate(html: HardeningGameFixture.document(rejected)), rejected)
        }

        let listedBody = Data("{\"ok\":true}".utf8)
        let entry = try install([
            "index.html": Data(HardeningGameFixture.document(policy).utf8),
            "level.json": listedBody,
        ], id: "digital.modula.qa-connect-self")
        let url = try WebGameResourceProbe.entryURL(entry: entry)
        let listed = try XCTUnwrap(URL(string: "level.json", relativeTo: url)?.absoluteURL)
        let missing = try XCTUnwrap(URL(string: "missing.json", relativeTo: url)?.absoluteURL)

        let get = RecordingGameSchemeTask(listed)
        try WebGameResourceProbe.serve(entry: entry, task: get)
        XCTAssertTrue(get.finished)
        XCTAssertNil(get.failure)
        let getResponse = try XCTUnwrap(get.response as? HTTPURLResponse)
        XCTAssertEqual(getResponse.statusCode, 200)
        XCTAssertEqual(get.body, listedBody)
        XCTAssertNil(getResponse.value(forHTTPHeaderField: "Set-Cookie"))
        XCTAssertNil(getResponse.value(forHTTPHeaderField: "Access-Control-Allow-Credentials"))

        let notFound = RecordingGameSchemeTask(missing)
        try WebGameResourceProbe.serve(entry: entry, task: notFound)
        XCTAssertTrue(notFound.finished)
        XCTAssertNil(notFound.failure)
        XCTAssertEqual((notFound.response as? HTTPURLResponse)?.statusCode, 404)

        let posted = RecordingGameSchemeTask(listed, method: "POST")
        try WebGameResourceProbe.serve(entry: entry, task: posted)
        XCTAssertTrue(posted.finished)
        XCTAssertNil(posted.failure)
        let postResponse = try XCTUnwrap(posted.response as? HTTPURLResponse)
        XCTAssertEqual(postResponse.statusCode, 404)
        XCTAssertNil(postResponse.value(forHTTPHeaderField: "Allow"))
        XCTAssertNil(postResponse.value(forHTTPHeaderField: "Set-Cookie"))

        // The host header CSP must actually allow a same-origin fetch.
        let (probe, _) = try await open(entry)
        defer { probe.browser.removeFromSuperview(); probe.close() }
        let fetched = try await awaitPageJS(probe.browser, """
            const r = await fetch('level.json');
            const t = await r.text();
            return r.status + ':' + t;
            """) as? String
        XCTAssertEqual(fetched, #"200:{"ok":true}"#)
        let unlisted = try await awaitPageJS(probe.browser, """
            const r = await fetch('missing.json');
            return String(r.status);
            """) as? String
        XCTAssertEqual(unlisted, "404")
        let postStatus = try await awaitPageJS(probe.browser, """
            const r = await fetch('level.json', {method: 'POST'});
            return String(r.status);
            """) as? String
        XCTAssertEqual(postStatus, "404")
    }

    /// Mosaic H1 / §4.2: host header allows Phaser-style blob images; the
    /// handler follows the serve contract (GET only, 404 otherwise, Range 206,
    /// no cookies, percent-decode once, never treat %2F as a separator).
    /// WKWebView-level: blob image, package JSON/XML/audio/woff fetches, and
    /// blocked API/remote XHR+fetch. Handler unit tests: HEAD/OPTIONS/query/
    /// bare root/game.files.json/unlisted/Range/%2F/spaces/non-ASCII/cookies.
    func testPlatformSpec42ServeContractAndPhaserStyleBlobLoads() async throws {
        let pixel: [UInt8] = [0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a, 0x00, 0x00, 0x00, 0x0d,
                              0x49, 0x48, 0x44, 0x52, 0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
                              0x08, 0x06, 0x00, 0x00, 0x00, 0x1f, 0x15, 0xc4, 0x89, 0x00, 0x00, 0x00,
                              0x0d, 0x49, 0x44, 0x41, 0x54, 0x78, 0x9c, 0x63, 0xf8, 0xcf, 0xc0, 0xf0,
                              0x1f, 0x00, 0x05, 0x00, 0x01, 0xff, 0x89, 0x99, 0x3d, 0x1d, 0x00, 0x00,
                              0x00, 0x00, 0x49, 0x45, 0x4e, 0x44, 0xae, 0x42, 0x60, 0x82]
        let policy = "default-src 'none'; script-src 'self'; connect-src 'self'; img-src 'self' data: blob:; media-src 'self' blob:; font-src 'self'; object-src 'none'"
        let json = Data("{\"ok\":true}".utf8)
        let xml = Data("<font></font>".utf8)
        let ogg = Data("OggS".utf8)
        let woff = Data("wOFF".utf8)
        let audio = Data("RIFF".utf8)
        let spaced = Data("space".utf8)
        let cafe = Data("cafe".utf8)
        let nested = Data("nested".utf8)
        let entry = try install([
            "index.html": Data(HardeningGameFixture.document(policy).utf8),
            "level.json": json,
            "font.xml": xml,
            "sound.ogg": ogg,
            "sound.mp3": Data("ID3".utf8),
            "sound.m4a": Data("ftyp".utf8),
            "sound.wav": audio,
            "ui.woff": woff,
            "pixel.png": Data(pixel),
            "dir/file.png": nested,
            "notes.txt": Data("ok".utf8),
        ], id: "digital.modula.qa-spec-42")
        let url = try WebGameResourceProbe.entryURL(entry: entry)
        let origin = try XCTUnwrap(url.host)
        func pkg(_ path: String) throws -> URL {
            var components = URLComponents()
            components.scheme = url.scheme
            components.host = origin
            components.path = path.hasPrefix("/") ? path : "/" + path
            return try XCTUnwrap(components.url)
        }
        func serve(_ request: URL, method: String = "GET", headers: [String: String] = [:]) throws -> (HTTPURLResponse, Data, Error?) {
            let task = RecordingGameSchemeTask(request, method: method, headers: headers)
            try WebGameResourceProbe.serve(entry: entry, task: task)
            XCTAssertTrue(task.finished, request.absoluteString)
            let response = try XCTUnwrap(task.response as? HTTPURLResponse, request.absoluteString)
            XCTAssertEqual(response.value(forHTTPHeaderField: "Content-Security-Policy"), WebGamePackageServe.headerContentSecurityPolicy)
            XCTAssertEqual(response.value(forHTTPHeaderField: "Cross-Origin-Resource-Policy"), "same-origin")
            XCTAssertEqual(response.value(forHTTPHeaderField: "X-Content-Type-Options"), "nosniff")
            XCTAssertNil(response.value(forHTTPHeaderField: "Set-Cookie"))
            XCTAssertNil(response.value(forHTTPHeaderField: "Access-Control-Allow-Origin"))
            XCTAssertNil(response.value(forHTTPHeaderField: "Access-Control-Allow-Credentials"))
            XCTAssertNil(response.value(forHTTPHeaderField: "Allow"))
            return (response, task.body, task.failure)
        }

        // Handler unit tests
        let listed = try pkg("level.json")
        let (get, getBody, getErr) = try serve(listed)
        XCTAssertEqual(get.statusCode, 200)
        XCTAssertEqual(getBody, json)
        XCTAssertNil(getErr)
        XCTAssertEqual(get.value(forHTTPHeaderField: "Content-Type"), "application/json")

        let (missing, _, _) = try serve(try pkg("missing.json"))
        XCTAssertEqual(missing.statusCode, 404)

        for method in ["HEAD", "OPTIONS", "POST", "PUT", "DELETE"] {
            let (rejected, _, _) = try serve(listed, method: method)
            XCTAssertEqual(rejected.statusCode, 404, method)
        }

        var root = URLComponents()
        root.scheme = url.scheme
        root.host = origin
        root.path = "/"
        let (bare, _, _) = try serve(try XCTUnwrap(root.url))
        XCTAssertEqual(bare.statusCode, 404)

        let (inventory, _, _) = try serve(try pkg("game.files.json"))
        XCTAssertEqual(inventory.statusCode, 404)

        var queried = URLComponents(url: listed, resolvingAgainstBaseURL: false)
        queried?.query = "cache=1"
        let (query, _, _) = try serve(try XCTUnwrap(queried?.url))
        XCTAssertEqual(query.statusCode, 404)

        // %2F must not be decoded into a path separator.
        let encodedSlash = try XCTUnwrap(URL(string: "modula-game://\(origin)/dir%2Ffile.png"))
        XCTAssertFalse(try WebGameResourceProbe.allows(entry: entry, request: encodedSlash))
        let (slash, _, _) = try serve(encodedSlash)
        XCTAssertEqual(slash.statusCode, 404)
        let (nestedOK, nestedBody, _) = try serve(try pkg("dir/file.png"))
        XCTAssertEqual(nestedOK.statusCode, 200)
        XCTAssertEqual(nestedBody, nested)
        // One percent-decode: %69ndex.html is index.html and must match the manifest.
        let once = try XCTUnwrap(URL(string: "modula-game://\(origin)/%69ndex.html"))
        let (decoded, decodedBody, _) = try serve(once)
        XCTAssertEqual(decoded.statusCode, 200)
        XCTAssertTrue(WebGamePackageServe.isHTML(decoded.value(forHTTPHeaderField: "Content-Type")))
        XCTAssertFalse(decodedBody.isEmpty)

        // Spaces and non-ASCII names percent-decode once and match the manifest
        // exactly. These names are outside WebGamePackage.safe's path alphabet,
        // so they are served through the shared helper the same way the GUBIC
        // player does, against a synthetic inventory.
        let namedOrigin = String(repeating: "a", count: 64)
        func namedURL(_ path: String) throws -> URL {
            var components = URLComponents()
            components.scheme = "modula-game"
            components.host = namedOrigin
            components.path = path.hasPrefix("/") ? path : "/" + path
            return try XCTUnwrap(components.url)
        }
        func serveNamed(_ request: URL) throws -> (HTTPURLResponse, Data) {
            let task = RecordingGameSchemeTask(request)
            WebGamePackageServe.serve(task, scheme: "modula-game", origin: namedOrigin,
                                      files: ["a b.png": spaced, "café.png": cafe], isOpen: true)
            XCTAssertTrue(task.finished, request.absoluteString)
            return (try XCTUnwrap(task.response as? HTTPURLResponse), task.body)
        }
        let (space, spaceBody) = try serveNamed(try namedURL("a b.png"))
        XCTAssertEqual(space.statusCode, 200)
        XCTAssertEqual(spaceBody, spaced)
        XCTAssertEqual(space.value(forHTTPHeaderField: "Cross-Origin-Resource-Policy"), "same-origin")
        let (accent, accentBody) = try serveNamed(try namedURL("café.png"))
        XCTAssertEqual(accent.statusCode, 200)
        XCTAssertEqual(accentBody, cafe)

        // A single Range is 206; multi-range/malformed is 200 full (spec); unsatisfiable is 416.
        let rangeURL = try pkg("pixel.png")
        let (partial, partialBody, _) = try serve(rangeURL, headers: ["Range": "bytes=0-3"])
        XCTAssertEqual(partial.statusCode, 206)
        XCTAssertEqual(partial.value(forHTTPHeaderField: "Content-Range"), "bytes 0-3/70")
        XCTAssertEqual(partialBody, Data(pixel.prefix(4)))
        let (multi, multiBody, _) = try serve(rangeURL, headers: ["Range": "bytes=0-1,2-3"])
        XCTAssertEqual(multi.statusCode, 200)
        XCTAssertEqual(multiBody, Data(pixel))
        let (bad, badBody, _) = try serve(rangeURL, headers: ["Range": "items=0-1"])
        XCTAssertEqual(bad.statusCode, 200)
        XCTAssertEqual(badBody, Data(pixel))
        let (unsat, _, _) = try serve(rangeURL, headers: ["Range": "bytes=1000-1001"])
        XCTAssertEqual(unsat.statusCode, 416)
        XCTAssertEqual(unsat.value(forHTTPHeaderField: "Content-Range"), "bytes */70")
        XCTAssertEqual(unsat.value(forHTTPHeaderField: "Content-Type"), "text/plain; charset=utf-8")

        let (cookie, _, _) = try serve(listed, headers: ["Cookie": "session=secret", "Authorization": "Bearer x"])
        XCTAssertEqual(cookie.statusCode, 200)
        XCTAssertNil(cookie.value(forHTTPHeaderField: "Set-Cookie"))

        // WKWebView-level: package fetches, Phaser blob image, API/remote blocked.
        let (listener, port, connections) = try await loopbackListener()
        defer { listener.cancel() }
        let (probe, _) = try await open(entry)
        defer { probe.browser.removeFromSuperview(); probe.close() }
        let browser = probe.browser

        let loaded = try await awaitPageJS(browser, """
            const rows = await Promise.all([
              fetch('level.json').then(async r => r.status + ':' + await r.text()),
              fetch('font.xml').then(r => r.status + ':' + (r.headers.get('content-type') || '')),
              fetch('sound.ogg').then(r => r.status + ':' + (r.headers.get('content-type') || '')),
              fetch('sound.mp3').then(r => r.status + ':' + (r.headers.get('content-type') || '')),
              fetch('sound.m4a').then(r => r.status + ':' + (r.headers.get('content-type') || '')),
              fetch('sound.wav').then(r => r.status + ':' + (r.headers.get('content-type') || '')),
              fetch('ui.woff').then(r => r.status + ':' + (r.headers.get('content-type') || ''))
            ]);
            return rows.join('|');
            """) as? String
        XCTAssertEqual(loaded, #"200:{"ok":true}|200:application/xml|200:audio/ogg|200:audio/mpeg|200:audio/mp4|200:audio/wav|200:font/woff"#)

        let blobImage = try await awaitPageJS(browser, """
            const r = await fetch('pixel.png');
            const b = await r.blob();
            return await new Promise(resolve => {
              const img = new Image();
              img.onload = () => resolve('ok:' + img.naturalWidth + 'x' + img.naturalHeight);
              img.onerror = () => resolve('img-error');
              img.src = URL.createObjectURL(b);
            });
            """) as? String
        XCTAssertEqual(blobImage, "ok:1x1")

        let before = connections.value
        let blocked = try await awaitPageJS(browser, """
            const probeFetch = async (url, ok, blocked) => {
              try {
                const r = await fetch(url);
                return ok + ':' + r.status;
              } catch (_) {
                return blocked;
              }
            };
            const probeXHR = (url) => new Promise(resolve => {
              const x = new XMLHttpRequest();
              x.onload = () => resolve('ok:' + x.status);
              x.onerror = () => resolve('blocked');
              x.open('GET', url);
              x.send();
            });
            const rows = await Promise.all([
              probeFetch('https://api.modula.digital/v1/health', 'api-ok', 'api-blocked'),
              probeFetch('http://127.0.0.1:\(port.rawValue)/remote', 'remote-ok', 'remote-blocked'),
              probeXHR('https://api.modula.digital/v1/health'),
              probeXHR('http://127.0.0.1:\(port.rawValue)/remote')
            ]);
            return rows.join(',');
            """) as? String
        XCTAssertEqual(blocked, "api-blocked,remote-blocked,blocked,blocked")
        try await Task.sleep(for: .milliseconds(400))
        XCTAssertEqual(connections.value, before, "a game fetch or XHR reached the loopback listener")
    }

    func testByteRangeEdgesAndUnsatisfiableEmptyFile() throws {
        let payload = Data("abcdefgh".utf8)
        XCTAssertEqual(WebGamePackageServe.byteRange(header: nil, size: 8), .complete)
        XCTAssertEqual(WebGamePackageServe.byteRange(header: "bytes=0-3", size: 8), .partial(0..<4))
        XCTAssertEqual(WebGamePackageServe.byteRange(header: "bytes=0-", size: 8), .partial(0..<8))
        XCTAssertEqual(WebGamePackageServe.byteRange(header: "bytes=-3", size: 8), .partial(5..<8))
        XCTAssertEqual(WebGamePackageServe.byteRange(header: "bytes=-0", size: 8), .complete)
        XCTAssertEqual(WebGamePackageServe.byteRange(header: "bytes=5-3", size: 8), .complete)
        XCTAssertEqual(WebGamePackageServe.byteRange(header: "bytes=0-999", size: 8), .partial(0..<8))
        XCTAssertEqual(WebGamePackageServe.byteRange(header: "bytes=100-101", size: 8), .unsatisfiable)
        XCTAssertEqual(WebGamePackageServe.byteRange(header: "bytes=100-", size: 8), .unsatisfiable)
        XCTAssertEqual(WebGamePackageServe.byteRange(header: "bytes=99999999999999999999-", size: 8), .complete)
        XCTAssertEqual(WebGamePackageServe.byteRange(header: "bytes=0-99999999999999999999", size: 8), .complete)
        XCTAssertEqual(WebGamePackageServe.byteRange(header: "bytes=+0-3", size: 8), .complete)
        XCTAssertEqual(WebGamePackageServe.byteRange(header: "bytes=0-+3", size: 8), .complete)
        XCTAssertEqual(WebGamePackageServe.byteRange(header: "bytes=-+3", size: 8), .complete)
        XCTAssertEqual(WebGamePackageServe.byteRange(header: "bytes=0-", size: 0), .unsatisfiable)
        XCTAssertEqual(WebGamePackageServe.byteRange(header: "bytes=-5", size: 0), .unsatisfiable)
        XCTAssertEqual(WebGamePackageServe.byteRange(header: "bytes=0-1", size: 0), .unsatisfiable)

        let origin = String(repeating: "b", count: 64)
        func url(_ path: String) throws -> URL {
            var components = URLComponents()
            components.scheme = "modula-game"
            components.host = origin
            components.path = "/" + path
            return try XCTUnwrap(components.url)
        }
        func serve(_ path: String, range: String?, files: [String: Data]) throws -> (HTTPURLResponse, Data) {
            var headers: [String: String] = [:]
            if let range { headers["Range"] = range }
            let task = RecordingGameSchemeTask(try url(path), headers: headers)
            WebGamePackageServe.serve(task, scheme: "modula-game", origin: origin, files: files, isOpen: true)
            XCTAssertTrue(task.finished, "\(path) \(range ?? "<none>")")
            return (try XCTUnwrap(task.response as? HTTPURLResponse), task.body)
        }
        let files = ["clip.bin": payload, "empty.bin": Data()]

        let suffix = try serve("clip.bin", range: "bytes=-3", files: files)
        XCTAssertEqual(suffix.0.statusCode, 206)
        XCTAssertEqual(suffix.0.value(forHTTPHeaderField: "Content-Range"), "bytes 5-7/8")
        XCTAssertEqual(suffix.0.value(forHTTPHeaderField: "Content-Type"), "application/octet-stream")
        XCTAssertEqual(suffix.1, Data("fgh".utf8))

        let openEnd = try serve("clip.bin", range: "bytes=0-", files: files)
        XCTAssertEqual(openEnd.0.statusCode, 206)
        XCTAssertEqual(openEnd.0.value(forHTTPHeaderField: "Content-Range"), "bytes 0-7/8")
        XCTAssertEqual(openEnd.1, payload)

        let minusZero = try serve("clip.bin", range: "bytes=-0", files: files)
        XCTAssertEqual(minusZero.0.statusCode, 200)
        XCTAssertEqual(minusZero.1, payload)

        let inverted = try serve("clip.bin", range: "bytes=5-3", files: files)
        XCTAssertEqual(inverted.0.statusCode, 200)
        XCTAssertEqual(inverted.1, payload)

        let overflow = try serve("clip.bin", range: "bytes=99999999999999999999-", files: files)
        XCTAssertEqual(overflow.0.statusCode, 200)
        XCTAssertEqual(overflow.1, payload)

        let plus = try serve("clip.bin", range: "bytes=+0-3", files: files)
        XCTAssertEqual(plus.0.statusCode, 200)
        XCTAssertEqual(plus.1, payload)

        for range in ["bytes=0-", "bytes=-5", "bytes=0-1"] {
            let empty = try serve("empty.bin", range: range, files: files)
            XCTAssertEqual(empty.0.statusCode, 416, range)
            XCTAssertEqual(empty.0.value(forHTTPHeaderField: "Content-Range"), "bytes */0", range)
            XCTAssertEqual(empty.0.value(forHTTPHeaderField: "Content-Type"), "text/plain; charset=utf-8", range)
            XCTAssertTrue(empty.1.isEmpty, range)
        }
    }

    func testParsedPackagePolicyRejectsUnsafeAndRemoteSourcesAndAcceptsSamples() throws {
        // The bundled samples' declared policies still pass.
        XCTAssertNoThrow(try WebGameDocumentPolicy.validate(html: HardeningGameFixture.document(HardeningGameFixture.samplePolicy)))
        XCTAssertNoThrow(try WebGameDocumentPolicy.validate(html: HardeningGameFixture.document()))
        XCTAssertNoThrow(try WebGameDocumentPolicy.validate(
            html: "<meta http-equiv=\"Content-Security-Policy\" content=\"default-src 'none'; script-src 'self'; connect-src 'none'; object-src 'none'\">"))
        XCTAssertNoThrow(try WebGameDocumentPolicy.validate(
            html: "<meta http-equiv=\"Content-Security-Policy\" content=\"default-src 'none'; script-src 'self'; connect-src 'none'\">"))
        XCTAssertNoThrow(try WebGameDocumentPolicy.validate(
            html: "<meta http-equiv=\"Content-Security-Policy\" content=\"default-src 'none'; script-src 'self'; connect-src 'self'\">"))
        XCTAssertNoThrow(try WebGameDocumentPolicy.validate(html: HardeningGameFixture.document(
            "default-src 'none'; script-src 'self'; connect-src 'self'; img-src 'self' data: blob:; font-src 'self'; media-src 'self' blob:")))
        XCTAssertNoThrow(try WebGameDocumentPolicy.validate(html: HardeningGameFixture.document(
            "default-src 'none'; script-src 'self'; style-src 'self' 'unsafe-inline'; img-src 'self' data:; connect-src 'none'; object-src 'none'; base-uri 'none'; form-action 'none'")))
        let directives = try WebGameDocumentPolicy.parse(HardeningGameFixture.samplePolicy)
        XCTAssertEqual(directives["default-src"], ["'none'"])
        XCTAssertEqual(directives["img-src"], ["'self'", "data:"])

        let strict = HardeningGameFixture.strictPolicy
        let rejected: [String: String] = [
            "unsafe-inline script": "default-src 'none'; script-src 'self' 'unsafe-inline'; connect-src 'none'; object-src 'none'",
            "unsafe-eval script": "default-src 'none'; script-src 'self' 'unsafe-eval'; connect-src 'none'; object-src 'none'",
            "wasm-unsafe-eval": "default-src 'none'; script-src 'self' 'wasm-unsafe-eval'; connect-src 'none'; object-src 'none'",
            "remote script host": "default-src 'none'; script-src 'self' https://evil.example; connect-src 'none'; object-src 'none'",
            "bare script host": "default-src 'none'; script-src 'self' evil.example; connect-src 'none'; object-src 'none'",
            "script scheme": "default-src 'none'; script-src 'self' https:; connect-src 'none'; object-src 'none'",
            "data script": "default-src 'none'; script-src 'self' data:; connect-src 'none'; object-src 'none'",
            "wildcard script": "default-src 'none'; script-src *; connect-src 'none'; object-src 'none'",
            "remote connect": "default-src 'none'; script-src 'self'; connect-src https://api.example; object-src 'none'",
            "wildcard connect": "default-src 'none'; script-src 'self'; connect-src *; object-src 'none'",
            "ws connect": "default-src 'none'; script-src 'self'; connect-src ws:; object-src 'none'",
            "wss connect": "default-src 'none'; script-src 'self'; connect-src wss:; object-src 'none'",
            "connect-src self plus remote": "default-src 'none'; script-src 'self'; connect-src 'self' https://api.example; object-src 'none'",
            "missing default-src": "script-src 'self'; connect-src 'none'; object-src 'none'",
            "permissive default-src": "default-src 'self'; script-src 'self'; connect-src 'none'; object-src 'none'",
            "missing script-src": "default-src 'none'; connect-src 'none'; object-src 'none'",
            "missing connect-src": "default-src 'none'; script-src 'self'; object-src 'none'",
            "object-src not none": "default-src 'none'; script-src 'self'; connect-src 'none'; object-src 'self'",
            "duplicate directive": "\(strict); connect-src *",
            "second policy": "\(strict), script-src *",
            "remote image": "\(strict); img-src https://cdn.example",
            "unknown directive": "\(strict); report-uri https://collector.example",
            "unsafe-inline outside style": "\(strict); img-src 'self' 'unsafe-inline'",
            "none mixed": "default-src 'none' 'self'; script-src 'self'; connect-src 'none'; object-src 'none'",
        ]
        for (label, policy) in rejected.sorted(by: { $0.key < $1.key }) {
            XCTAssertThrowsError(try WebGameDocumentPolicy.validate(html: HardeningGameFixture.document(policy)), label)
        }
        // The old substring check accepted these; the parsed check does not.
        let substringBypasses: [String: String] = [
            "policy only in a comment": "<!doctype html><html><head><!-- <meta http-equiv=\"Content-Security-Policy\" content=\"\(strict)\"> --></head><body></body></html>",
            "policy only as text": "<!doctype html><html><head><title>\(strict) Content-Security-Policy</title></head><body></body></html>",
            "policy after a script": "<!doctype html><html><head><script src=\"main.js\"></script><meta http-equiv=\"Content-Security-Policy\" content=\"\(strict)\"></head></html>",
            "two policies": HardeningGameFixture.document(strict).replacingOccurrences(of: "<title>", with: "<meta http-equiv=\"Content-Security-Policy\" content=\"\(strict)\"><title>"),
            "unsafe-eval beside required tokens": HardeningGameFixture.document("default-src 'none'; script-src 'self' 'unsafe-eval'; connect-src 'none'; object-src 'none'"),
        ]
        for (label, html) in substringBypasses.sorted(by: { $0.key < $1.key }) {
            XCTAssertThrowsError(try WebGameDocumentPolicy.validate(html: html), label)
        }
        // And the archive parser applies it before any byte reaches WebKit.
        let weak = try HardeningGameFixture.archive(["index.html": Data(HardeningGameFixture.document(
            "default-src 'none'; script-src 'self' https://evil.example; connect-src 'none'; object-src 'none'").utf8)])
        XCTAssertThrowsError(try WebGamePackage(archive: weak, expectedSha256: WebGamePackage.digest(weak)))
        let sample = try HardeningGameFixture.archive(["index.html": Data(HardeningGameFixture.document(HardeningGameFixture.samplePolicy).utf8)])
        XCTAssertNoThrow(try WebGamePackage(archive: sample, expectedSha256: WebGamePackage.digest(sample)))
    }
}

@MainActor
final class MessagingDomainTests: XCTestCase {
    func testQuoteLinesBecomeQuoteBlock() {
        let split = MessageQuoteText.split("> Hey!\n> second\nSounds good")
        XCTAssertEqual(split.quote, "Hey!\nsecond")
        XCTAssertEqual(split.body, "Sounds good")
        XCTAssertEqual(MessageQuoteText.split(">").quote, "")
        XCTAssertEqual(MessageQuoteText.split(">").body, "")
        XCTAssertNil(MessageQuoteText.split("No quote > here").quote)
    }

    func testPreviewTextNeverShowsRawTokens() {
        XCTAssertFalse(MessagePreviewText.plain("> {{sticker:mascot:meteo}}").contains("{{"))
        XCTAssertFalse(MessagePreviewText.plain("> {{sticker:mascot:meteo}}").hasPrefix(">"))
        XCTAssertEqual(MessagePreviewText.plain("> Hey!\nYes"), "Yes")
        XCTAssertEqual(MessagePreviewText.plain(">"), "Reply")
        XCTAssertEqual(MessagePreviewText.plain("https://www.kl-cc.co.uk/menu?x=1"), "🔗 kl-cc.co.uk")
        XCTAssertEqual(MessagePreviewText.plain("Look https://www.kl-cc.co.uk/menu"), "Look kl-cc.co.uk")
        XCTAssertTrue(MessagePreviewText.plain("{{sticker:mascot:pip}}").hasPrefix("Sticker"))
    }

    func testBubbleLinkShowsDomainFirstButOpensFullURL() {
        let attributed = MessageLinkText.attributed("Menu: https://www.kl-cc.co.uk/menu")
        XCTAssertEqual(String(attributed.characters), "Menu: kl-cc.co.uk/menu")
        XCTAssertEqual(attributed.runs.compactMap(\.link).first?.absoluteString, "https://www.kl-cc.co.uk/menu")
    }

    func testFocusLayoutKeepsBarAndMenuOnScreen() {
        let screen = CGRect(x: 0, y: 0, width: 400, height: 800)
        // Bubble at the very top: shifted down so the reaction bar fits under the safe area.
        let top = MessageFocusLayout.resolve(bubble: CGRect(x: 0, y: 40, width: 400, height: 60), menuCount: 5, hasBar: true, container: screen, safeTop: 50, safeBottom: 30)
        XCTAssertGreaterThanOrEqual(40 + top.shift - MessageFocusLayout.barHeight - MessageFocusLayout.gap, 58 - 0.5)
        // Bubble at the bottom: shifted up so the menu fits above the home indicator.
        let bottom = MessageFocusLayout.resolve(bubble: CGRect(x: 0, y: 700, width: 400, height: 60), menuCount: 5, hasBar: true, container: screen, safeTop: 50, safeBottom: 30)
        let menuBottom = 700 + bottom.shift + 60 + MessageFocusLayout.gap + 5 * MessageFocusLayout.rowHeight
        XCTAssertLessThanOrEqual(menuBottom, 800 - 30 - 8 + 0.5)
        // A huge message is clipped rather than pushing the menu off screen.
        let huge = MessageFocusLayout.resolve(bubble: CGRect(x: 0, y: 0, width: 400, height: 2000), menuCount: 5, hasBar: true, container: screen, safeTop: 50, safeBottom: 30)
        XCTAssertLessThan(huge.bubbleHeight, 800)
    }

    func testConversationDecodingAndOrdering() {
        let payload: JSONValue = .object([
            "items": .array([
                .object([
                    "id": .string("c-old"),
                    "kind": .string("direct"),
                    "updatedAt": .string("2026-01-01T00:00:00Z"),
                    "unreadCount": .number(0),
                    "participants": .array([
                        .object(["id": .string("u1"), "handle": .string("sophia.chen"), "displayName": .string("Sophia Chen")])
                    ]),
                    "lastMessage": .object(["id": .string("m1"), "body": .string("Hi"), "sentAt": .string("2026-01-01T00:00:00Z")])
                ]),
                .object([
                    "id": .string("c-new"),
                    "kind": .string("direct"),
                    "updatedAt": .string("2026-09-01T00:00:00Z"),
                    "unreadCount": .number(2),
                    "participants": .array([
                        .object(["id": .string("u2"), "handle": .string("marcus"), "displayName": .string("Marcus")])
                    ])
                ])
            ]),
            "nextCursor": .string("cursor-2"),
            "hasMore": .bool(true)
        ])
        let page = MessagingPayloadDecoder.conversationPage(from: payload)
        XCTAssertEqual(page.items.count, 2)
        XCTAssertEqual(page.nextCursor, "cursor-2")
        XCTAssertTrue(page.hasMore)
        let ordered = MessagingOrdering.conversationsNewestFirst(page.items)
        XCTAssertEqual(ordered.first?.id, "c-new")
        XCTAssertEqual(ordered.first?.unreadCount, 2)
        XCTAssertTrue(ordered.first?.isUnread == true)
        XCTAssertFalse(ordered.last?.isUnread == true)
    }

    func testMessageOrderingAndOwnFlag() {
        let payload: JSONValue = .object([
            "items": .array([
                .object([
                    "id": .string("m2"),
                    "body": .string("Second"),
                    "sentAt": .string("2026-09-01T00:02:00Z"),
                    "sender": .object(["id": .string("me"), "displayName": .string("You")])
                ]),
                .object([
                    "id": .string("m1"),
                    "body": .string("First"),
                    "sentAt": .string("2026-09-01T00:01:00Z"),
                    "sender": .object(["id": .string("u1"), "displayName": .string("Sophia")])
                ])
            ])
        ])
        let page = MessagingPayloadDecoder.messagePage(from: payload, conversationID: "c1", viewerID: "me")
        let ordered = MessagingOrdering.messagesChronological(page.items)
        XCTAssertEqual(ordered.map(\.id), ["m1", "m2"])
        XCTAssertFalse(ordered[0].isOwn)
        XCTAssertTrue(ordered[1].isOwn)
    }

    func testPreparedSendDoesNotTouchTheOpenDraftWhenSendingIsUnavailable() async {
        let store = MessagingStore(
            client: GreenfieldClient(baseURL: URL(string: "https://api.modula.digital")),
            capabilities: MessagingBackendCapabilities()
        )
        store.drafts["c1"] = "Keep this"
        let sent = await store.sendPrepared(text: "https://modula.digital/post/p1", conversation: "c1")
        XCTAssertFalse(sent)
        XCTAssertEqual(store.drafts["c1"], "Keep this")
        XCTAssertEqual(store.actionError, "Couldn't send message.")
        XCTAssertEqual(MessagingBackendCapabilities.Paths.send(conversationID: "c1"), "/v1/conversations/c1/messages")
    }

    func testOptimisticSendRollbackPreservesDraft() async {
        let store = MessagingStore(
            client: GreenfieldClient(baseURL: URL(string: "https://api.modula.digital")),
            capabilities: MessagingBackendCapabilities()
        )
        store.drafts["c1"] = "Keep this"
        await store.send(conversation: "c1", viewer: MessagingFixtures.me)
        XCTAssertEqual(store.drafts["c1"], "Keep this")
        XCTAssertEqual(store.actionError, "Couldn't send message.")
    }

    func testRequestStateRestoreOnFailure() async {
        let store = MessagingStore(
            client: GreenfieldClient(baseURL: URL(string: "https://api.modula.digital"))
        )
        #if DEBUG
        store.installDebugRequests([MessagingFixtures.request])
        #endif
        let result = await store.acceptRequest(MessagingFixtures.request)
        XCTAssertNil(result)
        #if DEBUG
        XCTAssertEqual(store.requests.count, 1)
        #endif
    }

    func testDirectConversationMatchesHandleOrIDNeverInbox() {
        XCTAssertEqual(RouteParser.parse("/messages/to/andrei.modula"), .messages(.direct("andrei.modula")))
        XCTAssertNil(RouteParser.parse("/messages/to"))
        let store = MessagingStore(
            client: GreenfieldClient(baseURL: URL(string: "https://api.modula.digital"))
        )
        #if DEBUG
        store.installDebugInbox([MessagingFixtures.unreadConversation, MessagingFixtures.readConversation])
        XCTAssertEqual(store.directConversation(with: "sophia.chen")?.id, "convo-sophia")
        XCTAssertEqual(store.directConversation(with: "@Sophia.Chen")?.id, "convo-sophia")
        XCTAssertEqual(store.directConversation(with: MessagingFixtures.unreadConversation.participants[0].id)?.id, "convo-sophia")
        XCTAssertNil(store.directConversation(with: "nobody.here"))
        XCTAssertNil(store.directConversation(with: ""))
        #endif
    }

    func testGeneratedHandlesAreFilteredFromPeoplePickers() {
        XCTAssertTrue(ModulaFixtureFilter.looksGenerated("b14bmsb2xub7n73r"))
        XCTAssertTrue(ModulaFixtureFilter.looksGenerated("macbf7e269"))
        XCTAssertTrue(ModulaFixtureFilter.looksGenerated("p6smrq8pwcc"))
        XCTAssertTrue(ModulaFixtureFilter.looksGenerated("macb17863988517690"))
        XCTAssertTrue(ModulaFixtureFilter.isFixture(name: "x", handle: "vps-checked-mrpmdo4y"))
        XCTAssertFalse(ModulaFixtureFilter.looksGenerated("andrei.modula"))
        XCTAssertFalse(ModulaFixtureFilter.looksGenerated("sam2024"))
        XCTAssertFalse(ModulaFixtureFilter.looksGenerated("builders"))
        XCTAssertFalse(ModulaFixtureFilter.isFixture(name: "Digital Garden", handle: "garden.modula"))
    }

    func testLocalSearchDoesNotClaimServerHistory() {
        let store = MessagingStore(
            client: GreenfieldClient(baseURL: URL(string: "https://api.modula.digital"))
        )
        XCTAssertTrue(store.searchIsLocalOnly)
        #if DEBUG
        store.installDebugInbox([MessagingFixtures.unreadConversation, MessagingFixtures.readConversation])
        store.conversationQuery = "sophia"
        XCTAssertEqual(store.visibleConversations.map(\.id), ["convo-sophia"])
        #endif
    }

    func testArchiveHideAndFoldersLeaveTheOpenInbox() async {
        let store = MessagingStore(
            client: GreenfieldClient(baseURL: URL(string: "https://api.modula.digital"))
        )
        #if DEBUG
        store.resetInboxOrganisationForTesting()
        // Hiding is fail-closed on notifications now: an already
        // silent chat is the one that can hide without a server.
        var silentRead = MessagingFixtures.readConversation
        silentRead.notificationLevel = "none"
        store.installDebugInbox([MessagingFixtures.unreadConversation, silentRead])
        let sophia = MessagingFixtures.unreadConversation.id
        let marcus = MessagingFixtures.readConversation.id
        store.archiveLocallyForTesting(sophia)
        XCTAssertFalse(store.visibleConversations.contains(where: { $0.id == sophia }))
        XCTAssertTrue(store.visibleConversations.contains(where: { $0.id == marcus }))
        XCTAssertTrue(store.archivedConversations.contains(where: { $0.id == sophia }))
        await store.hide(marcus)
        XCTAssertFalse(store.visibleConversations.contains(where: { $0.id == marcus }))
        XCTAssertTrue(store.hiddenConversations.contains(where: { $0.id == marcus }))
        await store.unhide(marcus)
        store.setFolder("Work", for: marcus)
        XCTAssertEqual(store.folder(for: marcus), "Work")
        XCTAssertEqual(store.conversations(inFolder: "Work").map(\.id), [marcus])
        store.setMuteUntilForTesting(marcus, date: Date().addingTimeInterval(-30))
        await store.expireTimedMutesIfNeeded()
        XCTAssertNil(store.muteUntilDate(for: marcus))
        store.resetInboxOrganisationForTesting()
        #endif
    }

    func testThreadSearchScopesAndReplyGrouping() {
        let sophia = MessagingFixtures.sophia
        let me = MessagingFixtures.me
        let now = MessagingFixtures.now
        let original = Message(
            id: "m-origin", conversationID: "c1", sender: sophia,
            body: .text("Look at https://modula.digital/photo.jpg and the docs"),
            sentAt: now, delivery: .sent, isOwn: false
        )
        let reply = Message(
            id: "m-reply", conversationID: "c1", sender: me,
            body: .text("Nice catch"),
            sentAt: now.addingTimeInterval(60), delivery: .sent, isOwn: true,
            replyTo: MessageReplyPreview(id: "m-origin", senderName: sophia.displayName, body: "Look at", deleted: false)
        )
        let link = Message(
            id: "m-link", conversationID: "c1", sender: sophia,
            body: .text("Read https://modula.digital/blog"),
            sentAt: now.addingTimeInterval(90), delivery: .sent, isOwn: false
        )
        let items = [original, reply, link]
        XCTAssertTrue(MessageThreadSearchScope.links.matches(link, query: "", starredIDs: [], senderNeedle: nil))
        XCTAssertTrue(MessageThreadSearchScope.from.matches(original, query: "sophia", starredIDs: [], senderNeedle: nil))
        XCTAssertFalse(MessageThreadSearchScope.from.matches(reply, query: "sophia", starredIDs: [], senderNeedle: nil))
        XCTAssertTrue(MessageThreadSearchScope.starred.matches(reply, query: "", starredIDs: ["m-reply"], senderNeedle: nil))
        XCTAssertFalse(MessageThreadSearchScope.starred.matches(original, query: "", starredIDs: ["m-reply"], senderNeedle: nil))
        XCTAssertEqual(MessageReplyGrouping.counts(in: items)["m-origin"], 1)
        XCTAssertEqual(MessageReplyGrouping.replies(to: "m-origin", in: items).map(\.id), ["m-reply"])
    }

    func testRecentTokensRememberOrderAndLastReaction() {
        let suite = "messages.recentTokens.tests"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        MessageRecentTokenStore.remember("🔥", defaults)
        MessageRecentTokenStore.remember("👍", defaults)
        MessageRecentTokenStore.remember("🔥", defaults)
        XCTAssertEqual(MessageRecentTokenStore.load(defaults), ["🔥", "👍"])
        MessageRecentTokenStore.rememberReaction("😂", defaults)
        XCTAssertEqual(MessageRecentTokenStore.lastReaction(defaults), "😂")
        XCTAssertEqual(MessageRecentTokenStore.load(defaults).first, "😂")
        defaults.removePersistentDomain(forName: suite)
    }
}

@MainActor
final class InMailDomainTests: XCTestCase {
    func testSubjectRecipientAndBodyValidation() {
        XCTAssertNotNil(InMailValidation.subject(" "))
        XCTAssertNil(InMailValidation.subject("Partnership idea"))
        XCTAssertNotNil(InMailValidation.subject(String(repeating: "a", count: 181)))
        XCTAssertNotNil(InMailValidation.recipient(""))
        XCTAssertNil(InMailValidation.recipient("sophia.chen"))
        XCTAssertNotNil(InMailValidation.body("   "))
        XCTAssertNil(InMailValidation.body("Hello"))
    }

    func testThreadOrderingAndUnread() {
        let payload: JSONValue = .object([
            "items": .array([
                .object([
                    "id": .string("t1"),
                    "subject": .string("Partnership idea"),
                    "preview": .string("I wanted to ask"),
                    "unread": .bool(true),
                    "updatedAt": .string("2026-09-01T00:00:00Z"),
                    "participants": .array([
                        .object(["id": .string("u1"), "displayName": .string("Sophia Chen"), "handle": .string("sophia.chen")])
                    ])
                ])
            ])
        ])
        let page = InMailPayloadDecoder.page(from: payload)
        XCTAssertEqual(page.items[0].subject, "Partnership idea")
        XCTAssertTrue(page.items[0].unread)
        let messages = InMailPayloadDecoder.messages(
            from: .object([
                "messages": .array([
                    .object([
                        "id": .string("im2"),
                        "body": .string("Reply"),
                        "createdAt": .string("2026-09-01T01:00:00Z"),
                        "sender": .object(["id": .string("me"), "displayName": .string("You")])
                    ]),
                    .object([
                        "id": .string("im1"),
                        "body": .string("Hello"),
                        "createdAt": .string("2026-09-01T00:00:00Z"),
                        "sender": .object(["id": .string("u1"), "displayName": .string("Sophia")])
                    ])
                ])
            ]),
            viewerID: "me"
        )
        let ordered = messages.sorted { $0.createdAt < $1.createdAt }
        XCTAssertEqual(ordered.map(\.id), ["im1", "im2"])
        XCTAssertTrue(ordered[1].isOwn)
    }

    func testDraftPersistsWhenSendUnavailable() async {
        let store = InMailStore(client: GreenfieldClient(baseURL: URL(string: "https://api.modula.digital")))
        store.draft = InMailDraft(toHandle: "sophia.chen", subject: "Hi", body: "Body")
        let result = await store.sendDraft()
        XCTAssertNil(result)
        XCTAssertEqual(store.draft.body, "Body")
        XCTAssertEqual(store.sendState, .failed)
        XCTAssertEqual(store.sendError, "Couldn't send message.")
    }


    func testDisplaySenderNamePrefersInternalParticipantOverExternal() throws {
        let thread = InMailThread(
            id: "t-internal-first", subject: "Internal first", participants: [
                ConversationParticipant(id: "u-1", handle: "sophia.chen", displayName: "Sophia Chen", avatarURL: nil),
            ],
            preview: "p", unread: false, updatedAt: Date(),
            externalSender: InMailExternalSender(address: "outside@example.com", displayName: "Outside Person")
        )
        XCTAssertEqual(thread.displaySenderName, "Sophia Chen")
    }

    func testExternalSenderInitials() throws {
        XCTAssertEqual(InMailExternalSender(address: "msjoy.andre@gmail.com", displayName: "Ms Joy").initials, "MJ")
        XCTAssertEqual(InMailExternalSender(address: "newsletter@example.com", displayName: nil).initials, "NE")
        XCTAssertEqual(InMailExternalSender(address: "msjoy.andre@gmail.com", displayName: "").initials, "MA")
    }

    // MARK: Folders (server migration 106)

    func testFolderListDecoding() {
        let payload: JSONValue = .object([
            "folders": .array([
                .object([
                    "id": .string("f-work"), "name": .string("Work"),
                    "parentId": .null, "colour": .string("#0090FF"),
                    "counts": .object(["total": .number(3), "unread": .number(1)]),
                    "createdAt": .string("2026-09-01T00:00:00Z"),
                    "updatedAt": .string("2026-09-02T00:00:00Z")
                ]),
                // Counts are optional in the decoder: missing counts read as zero.
                .object(["id": .string("f-bare"), "name": .string("Bare")])
            ]),
            "system": .array([
                .object(["id": .string("inbox"), "total": .number(5), "unread": .number(2)]),
                .object(["id": .string("sent"), "total": .number(2), "unread": .number(0)])
            ])
        ])
        let list = InMailPayloadDecoder.folders(from: payload)
        XCTAssertEqual(list.folders.count, 2)
        XCTAssertEqual(list.folders[0].name, "Work")
        XCTAssertEqual(list.folders[0].counts, InMailFolderCounts(total: 3, unread: 1))
        XCTAssertEqual(list.folders[0].colour, "#0090FF")
        XCTAssertEqual(list.folders[1].counts, InMailFolderCounts(total: 0, unread: 0))
        XCTAssertEqual(list.system[.inbox], InMailFolderCounts(total: 5, unread: 2))
        XCTAssertEqual(list.system[.sent]?.total, 2)
        XCTAssertNil(list.system[.trash])
    }

    func testThreadDecodingReadsFolderStateAndToleratesOldPayloads() {
        let current = InMailPayloadDecoder.thread(.object([
            "id": .string("t1"), "subject": .string("Hi"),
            "folder": .string("inbox"), "category": .string("social"),
            "important": .bool(true), "unread": .bool(false),
            "updatedAt": .string("2026-09-01T00:00:00Z")
        ]))
        XCTAssertEqual(current?.folder, "inbox")
        XCTAssertEqual(current?.category, .social)
        XCTAssertTrue(current?.important ?? false)
        // Payloads from before migration 106 carry no folder fields.
        let old = InMailPayloadDecoder.thread(.object([
            "id": .string("t2"), "subject": .string("Hi"),
            "unread": .bool(true), "updatedAt": .string("2026-09-01T00:00:00Z")
        ]))
        XCTAssertNil(old?.folder)
        XCTAssertNil(old?.category)
        XCTAssertFalse(old?.important ?? true)
    }

    func testThreadDecodingReadsHasAttachments() {
        let withAttachments = InMailPayloadDecoder.thread(.object([
            "id": .string("t-att"), "subject": .string("Hi"),
            "unread": .bool(false), "updatedAt": .string("2026-09-01T00:00:00Z"),
            "hasAttachments": .bool(true)
        ]))
        XCTAssertTrue(withAttachments?.hasAttachments ?? false)
        let old = InMailPayloadDecoder.thread(.object([
            "id": .string("t-old"), "subject": .string("Hi"),
            "unread": .bool(false), "updatedAt": .string("2026-09-01T00:00:00Z")
        ]))
        XCTAssertFalse(old?.hasAttachments ?? true)
    }

    func testFolderStateDecoding() {
        let state = InMailPayloadDecoder.folderState(from: .object([
            "id": .string("t1"), "folder": .string("archive"),
            "category": .null, "important": .bool(false),
            "trashedAt": .null
        ]))
        XCTAssertEqual(state?.folder, "archive")
        XCTAssertNil(state?.category)
        XCTAssertFalse(state?.important ?? true)
    }

    func testInboxPathEncodesFilter() {
        XCTAssertEqual(
            InMailBackendCapabilities.Paths.inbox(cursor: nil, filter: InMailListFilter(folder: .system(.inbox), category: .social, importantOnly: true, unreadOnly: false)),
            "/v1/in-mail?limit=30&folder=inbox&category=social&important=true"
        )
        // Category is only sent with folder=inbox (the server rejects it otherwise).
        XCTAssertEqual(
            InMailBackendCapabilities.Paths.inbox(cursor: nil, filter: InMailListFilter(folder: .system(.sent), category: .primary)),
            "/v1/in-mail?limit=30&folder=sent"
        )
        XCTAssertEqual(
            InMailBackendCapabilities.Paths.inbox(cursor: nil, filter: InMailListFilter(folder: .custom("f-work"), category: nil)),
            "/v1/in-mail?limit=30&folder=f-work"
        )
        XCTAssertEqual(
            InMailBackendCapabilities.Paths.inbox(cursor: nil, filter: InMailListFilter(folder: .all, category: nil)),
            "/v1/in-mail?limit=30&folder=all"
        )
        // No filter: the plain unfiltered list the server serves while the
        // folders flag is off.
        XCTAssertEqual(
            InMailBackendCapabilities.Paths.inbox(cursor: nil, filter: nil),
            "/v1/in-mail?limit=30"
        )
        XCTAssertEqual(
            InMailBackendCapabilities.Paths.inbox(cursor: "c1", filter: InMailListFilter(folder: .system(.trash))),
            "/v1/in-mail?limit=30&folder=trash&cursor=c1"
        )
    }

    /// A2: the category control binds `activeFilter.category ?? .primary` —
    /// the default filter must select Primary and send it, so a nil
    /// category outside the inbox still reads as Primary in the control.
    func testDefaultFilterSelectsPrimaryCategory() {
        XCTAssertEqual(InMailListFilter().category, .primary)
        XCTAssertEqual(
            InMailBackendCapabilities.Paths.inbox(cursor: nil, filter: InMailListFilter()),
            "/v1/in-mail?limit=30&folder=inbox&category=primary"
        )
    }

    /// List bug 2026-12-02: an empty filtered view showed the global
    /// "Your In-Mail is clear" even when only the selected category was
    /// empty. The copy must narrow to the filter actually showing.
    func testEmptyCopyNarrowsToFilter() {
        // Plain inbox: no override - the caller keeps the global copy.
        XCTAssertNil(InMailListFilter.emptyCopy(for: InMailListFilter(), query: ""))
        XCTAssertNil(InMailListFilter.emptyCopy(for: InMailListFilter(folder: .all, category: nil), query: ""))
        // The reported case: an empty Social category names the category.
        XCTAssertEqual(
            InMailListFilter.emptyCopy(for: InMailListFilter(category: .social), query: "")?.title,
            "Nothing in Social"
        )
        XCTAssertEqual(
            InMailListFilter.emptyCopy(for: InMailListFilter(category: .promotions), query: "")?.message,
            "No mail in this category yet."
        )
        // The tabs that reuse this list: Sent and Important.
        XCTAssertEqual(
            InMailListFilter.emptyCopy(for: InMailListFilter(folder: .system(.sent)), query: "")?.title,
            "No sent mail yet"
        )
        XCTAssertEqual(
            InMailListFilter.emptyCopy(for: InMailListFilter(importantOnly: true), query: "")?.title,
            "No important mail"
        )
        // Flags beat the folder: Sent + Important says "No important mail",
        // Sent + Unread says "All caught up" — Sent no longer wins.
        XCTAssertEqual(
            InMailListFilter.emptyCopy(for: InMailListFilter(folder: .system(.sent), importantOnly: true), query: "")?.title,
            "No important mail"
        )
        XCTAssertEqual(
            InMailListFilter.emptyCopy(for: InMailListFilter(folder: .system(.sent), unreadOnly: true), query: "")?.title,
            "All caught up"
        )
        // A whitespace-only query is no query: it falls through to the
        // filter copy instead of "No matches".
        XCTAssertEqual(
            InMailListFilter.emptyCopy(for: InMailListFilter(category: .social), query: "   ")?.title,
            "Nothing in Social"
        )
        // Unread-only, with and without a category.
        XCTAssertEqual(
            InMailListFilter.emptyCopy(for: InMailListFilter(unreadOnly: true), query: "")?.title,
            "All caught up"
        )
        XCTAssertEqual(
            InMailListFilter.emptyCopy(for: InMailListFilter(category: .forums, unreadOnly: true), query: "")?.message,
            "No unread mail in Forums."
        )
        // Search wins over the category: the query is the narrowest filter.
        XCTAssertEqual(
            InMailListFilter.emptyCopy(for: InMailListFilter(category: .social), query: "zzzqqq")?.title,
            "No matches"
        )
        // A custom folder names itself from the folders list; one that no
        // longer resolves falls back to "Folder", not the global copy.
        XCTAssertEqual(
            InMailListFilter.emptyCopy(for: InMailListFilter(folder: .custom("folder-work"), category: nil), query: "", folders: InMailFixtures.folders.folders)?.title,
            "Work is empty"
        )
        XCTAssertEqual(
            InMailListFilter.emptyCopy(for: InMailListFilter(folder: .custom("gone"), category: nil), query: "", folders: InMailFixtures.folders.folders)?.title,
            "Folder is empty"
        )
    }

    // MARK: - A11 local search (subject/sender/preview + loaded bodies)

    /// A11: a word that lives only in a loaded message body — not in the
    /// subject, sender or preview — still finds its thread. A thread whose
    /// messages were never loaded cannot match on body text.
    func testSearchMatchesLoadedMessageBody() async {
        let fake = FakeInMailRepository()
        let thread = InMailThread(
            id: "t-body", subject: "Quarterly update", participants: [], preview: "See attached.",
            unread: false, updatedAt: InMailFixtures.now
        )
        let other = InMailThread(
            id: "t-other", subject: "Weekend plans", participants: [], preview: "Are we still on?",
            unread: false, updatedAt: InMailFixtures.now.addingTimeInterval(-60)
        )
        fake.page = InMailPage(items: [thread, other], nextCursor: nil, hasMore: false)
        let store = InMailStore(repository: fake)
        await store.refresh()
        store.installDebugMessages("t-body", items: [
            InMailMessage(
                id: "m1", subject: nil, body: "The narwhal migration starts in March.",
                sender: MessagingFixtures.sophia, createdAt: InMailFixtures.now, isOwn: false, hasFullBody: true
            )
        ])
        store.query = "narwhal"
        XCTAssertEqual(store.visibleThreads.map(\.id), ["t-body"])
        // The other thread has no loaded messages: no body match for it.
        store.query = "migration"
        XCTAssertEqual(store.visibleThreads.map(\.id), ["t-body"])
        // Subject / preview matching is unchanged.
        store.query = "weekend"
        XCTAssertEqual(store.visibleThreads.map(\.id), ["t-other"])
        store.query = "zzzz-no-match"
        XCTAssertTrue(store.visibleThreads.isEmpty)
        store.query = ""
        XCTAssertEqual(store.visibleThreads.map(\.id), ["t-body", "t-other"])
    }

    /// A11: search matches an external correspondent by display name and
    /// by bare address, not just by the thread subject or preview.
    func testSearchMatchesExternalSenderAddress() async {
        let fake = FakeInMailRepository()
        let thread = InMailThread(
            id: "t-ext", subject: "Invoice INV-2041", participants: [], preview: "Please find attached.",
            unread: false, updatedAt: InMailFixtures.now,
            externalSender: InMailExternalSender(address: "billing@acme.example", displayName: "Acme Billing")
        )
        fake.page = InMailPage(items: [thread], nextCursor: nil, hasMore: false)
        let store = InMailStore(repository: fake)
        await store.refresh()
        store.query = "acme.example"
        XCTAssertEqual(store.visibleThreads.map(\.id), ["t-ext"])
        store.query = "Acme Billing"
        XCTAssertEqual(store.visibleThreads.map(\.id), ["t-ext"])
        store.query = "billing@"
        XCTAssertEqual(store.visibleThreads.map(\.id), ["t-ext"])
    }

    // MARK: - A14 list density

    /// Account switch: reset drops the previous account's threads and re-arms
    /// `loadIfNeeded()` (its guard refuses to load over a non-idle state with
    /// threads present), so the next account's first In-Mail visit fetches
    /// its own inbox instead of showing the previous account's mail.
    func testInMailResetForAccountChangeClearsAndRearms() async {
        let fake = FakeInMailRepository()
        let threadA = InMailThread(
            id: "t-a", subject: "Account A mail", participants: [], preview: "Private.",
            unread: true, updatedAt: InMailFixtures.now
        )
        fake.page = InMailPage(items: [threadA], nextCursor: "c2", hasMore: true)
        let store = InMailStore(repository: fake)
        await store.refresh()
        XCTAssertEqual(store.threads.map(\.id), ["t-a"])
        XCTAssertEqual(store.loadState, .loaded)
        XCTAssertEqual(store.nextCursor, "c2")

        store.resetForAccountChange()
        XCTAssertTrue(store.threads.isEmpty)
        XCTAssertEqual(store.loadState, .idle)
        XCTAssertNil(store.nextCursor)
        XCTAssertFalse(store.hasMore)

        // The next account's inbox loads through the re-armed guard.
        let threadB = InMailThread(
            id: "t-b", subject: "Account B mail", participants: [], preview: "Yours.",
            unread: false, updatedAt: InMailFixtures.now
        )
        fake.page = InMailPage(items: [threadB], nextCursor: nil, hasMore: false)
        await store.loadIfNeeded()
        XCTAssertEqual(store.threads.map(\.id), ["t-b"])
    }

    /// A14: the raw values are what `@AppStorage("inmail.listDensity")`
    /// stores — they must round-trip, and a stored unknown value must read
    /// as nil (so the view's default applies) rather than crash or coerce.
    func testListDensityRawValuesRoundTrip() {
        XCTAssertEqual(InMailListDensity.comfortable.rawValue, "comfortable")
        XCTAssertEqual(InMailListDensity.compact.rawValue, "compact")
        XCTAssertEqual(InMailListDensity(rawValue: "comfortable"), .comfortable)
        XCTAssertEqual(InMailListDensity(rawValue: "compact"), .compact)
        XCTAssertNil(InMailListDensity(rawValue: "cozy"))
        XCTAssertEqual(InMailListDensity.comfortable.title, "Comfortable")
        XCTAssertEqual(InMailListDensity.compact.title, "Compact")
        XCTAssertEqual(InMailListDensity.allCases, [.comfortable, .compact])
    }

    // MARK: - A3 quote parser

    func testQuoteParserSplitsGmailQuote() {
        let body = "Sounds good — see you then.\n\nOn Tue, 1 Dec 2026 at 14:56, Andrei milea <modula.digital@modula.digital> wrote:\n> Hi\n>\n> — Ms Joy"
        let parsed = InMailQuoteParser.parse(body)
        XCTAssertEqual(parsed.main, "Sounds good — see you then.")
        XCTAssertEqual(parsed.quote?.header, "On Tue, 1 Dec 2026 at 14:56, Andrei milea <modula.digital@modula.digital> wrote:")
        XCTAssertEqual(parsed.quote?.lines, ["Hi", "", "— Ms Joy"])
    }

    func testQuoteParserLeavesBodyWithoutQuoteUntouched() {
        let body = "Hi — just checking the reply lands in the same thread."
        let parsed = InMailQuoteParser.parse(body)
        XCTAssertEqual(parsed.main, body)
        XCTAssertNil(parsed.quote)
    }

    func testQuoteParserIgnoresQuotedLinesWithoutHeader() {
        // Code-ish bodies carry `> ` lines with no "On … wrote:" header:
        // they are not a quote and must not collapse.
        let body = "Here's the diff:\n> - old line\n> + new line\nLooks right to me."
        let parsed = InMailQuoteParser.parse(body)
        XCTAssertEqual(parsed.main, body)
        XCTAssertNil(parsed.quote)
    }

    func testQuoteParserIgnoresHeaderWithoutQuotedLines() {
        let body = "On Tue, 1 Dec 2026 at 14:56, Andrei milea <modula.digital@modula.digital> wrote:\nHi there"
        let parsed = InMailQuoteParser.parse(body)
        XCTAssertEqual(parsed.main, body)
        XCTAssertNil(parsed.quote)
    }

    func testQuoteParserNestsOneLevel() {
        let body = "See below.\n\nOn Mon, 30 Nov 2026 at 09:00, Ms Joy <msjoy.andre@gmail.com> wrote:\n> Original note\n>> Nested reply\n> Back to the first level"
        let parsed = InMailQuoteParser.parse(body)
        XCTAssertEqual(parsed.main, "See below.")
        XCTAssertEqual(parsed.quote?.lines, ["Original note", "> Nested reply", "Back to the first level"])
    }

    func testQuoteParserHandlesQuoteOnlyBody() {
        let body = "On Tue, 1 Dec 2026 at 14:56, Andrei milea <modula.digital@modula.digital> wrote:\n> Hi"
        let parsed = InMailQuoteParser.parse(body)
        XCTAssertEqual(parsed.main, "")
        XCTAssertEqual(parsed.quote?.lines, ["Hi"])
    }

    func testQuoteParserHandlesAppleMailHeader() {
        let body = "Agreed.\n\nOn Dec 1, 2026, at 2:56 PM, Andrei milea wrote:\n> Hi"
        let parsed = InMailQuoteParser.parse(body)
        XCTAssertEqual(parsed.main, "Agreed.")
        XCTAssertNotNil(parsed.quote)
    }

    // MARK: - A4 thread header participants

    private func headerMessage(
        id: String, sender: ConversationParticipant, at seconds: TimeInterval,
        isOwn: Bool = false, external: InMailExternalSender? = nil
    ) -> InMailMessage {
        InMailMessage(
            id: id, subject: nil, body: "Body \(id)",
            sender: sender, createdAt: Date(timeIntervalSince1970: seconds),
            isOwn: isOwn, externalSender: external, hasFullBody: true
        )
    }

    func testHeaderPrefersDTOParticipants() {
        let sophia = ConversationParticipant(id: "u-sophia", handle: "sophia.chen", displayName: "Sophia Chen", avatarURL: nil)
        let marcus = ConversationParticipant(id: "u-marcus", handle: "marcus", displayName: "Marcus Lee", avatarURL: nil)
        let resolved = InMailThreadHeader.resolve(
            participants: [sophia, marcus], externalSender: nil, messages: []
        )
        XCTAssertEqual(resolved.map(\.name), ["Sophia Chen", "Marcus Lee"])
        XCTAssertEqual(InMailThreadHeader.displayLine(for: resolved), "Sophia Chen, Marcus Lee")
    }

    func testHeaderFallsBackToDTOExternal() {
        let msjoy = InMailExternalSender(address: "msjoy.andre@gmail.com", displayName: "Ms Joy")
        let resolved = InMailThreadHeader.resolve(participants: [], externalSender: msjoy, messages: [])
        XCTAssertEqual(resolved.map(\.name), ["Ms Joy"])
        XCTAssertEqual(resolved.first?.initials, "MJ")
    }

    func testHeaderDerivesMostRecentExternalFromMessages() {
        let stranger = ConversationParticipant(id: "unknown", handle: "", displayName: "Member", avatarURL: nil)
        let newsletter = InMailExternalSender(address: "newsletter@example.com", displayName: nil)
        let msjoy = InMailExternalSender(address: "msjoy.andre@gmail.com", displayName: "Ms Joy")
        let resolved = InMailThreadHeader.resolve(
            participants: [], externalSender: nil,
            messages: [
                headerMessage(id: "m1", sender: stranger, at: 1000, external: newsletter),
                headerMessage(id: "m2", sender: stranger, at: 2000, external: msjoy),
            ]
        )
        XCTAssertEqual(resolved.map(\.name), ["Ms Joy"])
    }

    func testHeaderDerivesMostFrequentOtherSenderFromMessages() {
        let sophia = ConversationParticipant(id: "u-sophia", handle: "sophia.chen", displayName: "Sophia Chen", avatarURL: nil)
        let marcus = ConversationParticipant(id: "u-marcus", handle: "marcus", displayName: "Marcus Lee", avatarURL: nil)
        let resolved = InMailThreadHeader.resolve(
            participants: [], externalSender: nil,
            messages: [
                headerMessage(id: "m1", sender: sophia, at: 1000),
                headerMessage(id: "m2", sender: marcus, at: 3000),
                headerMessage(id: "m3", sender: sophia, at: 2000),
            ]
        )
        XCTAssertEqual(resolved.map(\.name), ["Sophia Chen"])
    }

    func testHeaderFrequentSenderTieBreaksToMostRecent() {
        let sophia = ConversationParticipant(id: "u-sophia", handle: "sophia.chen", displayName: "Sophia Chen", avatarURL: nil)
        let marcus = ConversationParticipant(id: "u-marcus", handle: "marcus", displayName: "Marcus Lee", avatarURL: nil)
        let resolved = InMailThreadHeader.resolve(
            participants: [], externalSender: nil,
            messages: [
                headerMessage(id: "m1", sender: sophia, at: 1000),
                headerMessage(id: "m2", sender: marcus, at: 2000),
            ]
        )
        XCTAssertEqual(resolved.map(\.name), ["Marcus Lee"])
    }

    func testHeaderIgnoresOwnMessages() {
        let me = MessagingFixtures.me
        let resolved = InMailThreadHeader.resolve(
            participants: [], externalSender: nil,
            messages: [
                headerMessage(id: "m1", sender: me, at: 1000, isOwn: true),
                headerMessage(id: "m2", sender: me, at: 2000, isOwn: true),
            ]
        )
        XCTAssertTrue(resolved.isEmpty)
        XCTAssertEqual(InMailThreadHeader.displayLine(for: resolved), "")
    }

    func testHeaderEmptyWhenNothingKnown() {
        let resolved = InMailThreadHeader.resolve(participants: [], externalSender: nil, messages: [])
        XCTAssertTrue(resolved.isEmpty)
        // The line is empty, never the literal fallback string.
        XCTAssertEqual(InMailThreadHeader.displayLine(for: resolved), "")
        XCTAssertNotEqual(InMailThreadHeader.displayLine(for: resolved), "Participants unavailable")
    }

    func testFolderNameValidationAndColourParsing() {
        XCTAssertNotNil(InMailFolderValidation.name("  "))
        XCTAssertNotNil(InMailFolderValidation.name(String(repeating: "a", count: 41)))
        XCTAssertNil(InMailFolderValidation.name("Work"))
        XCTAssertNil(InMailFolderValidation.name(String(repeating: "a", count: 40)))
        XCTAssertNotNil(Color(inMailHex: "#0090FF"))
        XCTAssertNotNil(Color(inMailHex: "0090FF"))
        XCTAssertNil(Color(inMailHex: "not-a-colour"))
        XCTAssertNil(Color(inMailHex: "#12345"))
        XCTAssertEqual(InMailFolderValidation.colours.count, 8)
    }

    func testStoreSendsSelectedFilterToRepository() async {
        let fake = FakeInMailRepository()
        fake.page = InMailPage(items: [InMailFixtures.unread], nextCursor: nil, hasMore: false)
        let store = InMailStore(repository: fake)
        await store.applyFilter(InMailListFilter(folder: .system(.inbox), category: .social))
        let sent = await fake.lastFilter
        XCTAssertEqual(sent?.folder, .system(.inbox))
        XCTAssertEqual(sent?.category, .social)
        XCTAssertEqual(store.threads.map(\.id), ["mail-sophia"])
    }

    func testStoreMarksFoldersDisabledOnCapabilityError() async {
        let fake = FakeInMailRepository()
        fake.foldersError = APIError.rejected(403, "CAPABILITY_DISABLED")
        let store = InMailStore(repository: fake)
        await store.loadFolders()
        XCTAssertTrue(store.foldersDisabled)
        XCTAssertTrue(store.folders.isEmpty)
        // With the flag off, list requests carry no folder params.
        fake.page = InMailPage(items: [InMailFixtures.unread], nextCursor: nil, hasMore: false)
        await store.refresh()
        let lastFilter = await fake.lastFilter
        XCTAssertNil(lastFilter)
    }

    func testStoreMoveDropsThreadThatLeavesTheFilter() async {
        let fake = FakeInMailRepository()
        let thread = InMailThread(
            id: "t1", subject: "Hi", participants: [], preview: "", unread: false,
            updatedAt: InMailFixtures.now, folder: "inbox", category: .primary, important: false
        )
        fake.page = InMailPage(items: [thread], nextCursor: nil, hasMore: false)
        let store = InMailStore(repository: fake)
        await store.refresh()
        XCTAssertEqual(store.threads.count, 1)
        await store.moveThread("t1", to: .system(.archive))
        let move = await fake.lastMove
        XCTAssertEqual(move?.folder, .system(.archive))
        // Archived out of the inbox: gone from the list, not deleted.
        XCTAssertTrue(store.threads.isEmpty)
    }

    /// A13: the Trash swipe is the same move path as Archive, to the
    /// trash system folder — the thread leaves the inbox list.
    func testStoreMoveToTrashDropsThreadThatLeavesTheFilter() async {
        let fake = FakeInMailRepository()
        let thread = InMailThread(
            id: "t1", subject: "Hi", participants: [], preview: "", unread: false,
            updatedAt: InMailFixtures.now, folder: "inbox", category: .primary, important: false
        )
        fake.page = InMailPage(items: [thread], nextCursor: nil, hasMore: false)
        let store = InMailStore(repository: fake)
        await store.refresh()
        XCTAssertEqual(store.threads.count, 1)
        await store.moveThread("t1", to: .system(.trash))
        let move = await fake.lastMove
        XCTAssertEqual(move?.folder, .system(.trash))
        // Trashed out of the inbox: gone from the list, not deleted.
        XCTAssertTrue(store.threads.isEmpty)
    }

    /// A13: moving to trash stamps trashedAt (server moveThread sets
    /// inmail_trashed_at only for trash); the thread stays visible while
    /// the Trash folder itself is being viewed.
    func testStoreMoveToTrashStampsTrashedAt() async {
        let fake = FakeInMailRepository()
        let thread = InMailThread(
            id: "t1", subject: "Hi", participants: [], preview: "", unread: false,
            updatedAt: InMailFixtures.now, folder: "inbox", category: .primary, important: false
        )
        fake.page = InMailPage(items: [thread], nextCursor: nil, hasMore: false)
        let store = InMailStore(repository: fake)
        await store.applyFilter(InMailListFilter(folder: .system(.trash), category: nil))
        await store.moveThread("t1", to: .system(.trash))
        XCTAssertEqual(store.thread(id: "t1")?.folder, "trash")
        XCTAssertNotNil(store.thread(id: "t1")?.trashedAt)
    }

    /// A13: archiving keeps the thread in All Mail (only spam/trash leave
    /// it) and never stamps trashedAt.
    func testStoreMoveToArchiveKeepsThreadInAllMail() async {
        let fake = FakeInMailRepository()
        let thread = InMailThread(
            id: "t1", subject: "Hi", participants: [], preview: "", unread: false,
            updatedAt: InMailFixtures.now, folder: "inbox", category: .primary, important: false
        )
        fake.page = InMailPage(items: [thread], nextCursor: nil, hasMore: false)
        let store = InMailStore(repository: fake)
        await store.applyFilter(InMailListFilter(folder: .all, category: nil))
        await store.moveThread("t1", to: .system(.archive))
        XCTAssertEqual(store.thread(id: "t1")?.folder, "archive")
        XCTAssertNil(store.thread(id: "t1")?.trashedAt)
    }

    func testStoreImportantToggleAndLocalFallbackFiltering() async {
        let fake = FakeInMailRepository()
        let flagged = InMailThread(
            id: "t1", subject: "A", participants: [], preview: "", unread: true,
            updatedAt: InMailFixtures.now, folder: "inbox", category: .primary, important: true
        )
        let plain = InMailThread(
            id: "t2", subject: "B", participants: [], preview: "", unread: false,
            updatedAt: InMailFixtures.now.addingTimeInterval(-60), folder: "inbox", category: .social, important: false
        )
        fake.page = InMailPage(items: [flagged, plain], nextCursor: nil, hasMore: false)
        let store = InMailStore(repository: fake)
        await store.refresh()
        await store.setImportant("t2", important: true)
        XCTAssertTrue(store.thread(id: "t2")?.important ?? false)
        // Folders-off fallback: local filtering by folder/category/important.
        // (category nil = no category filter; the default .primary would
        // exclude the .social thread below.)
        store.markFoldersDisabledForTesting()
        XCTAssertEqual(store.localThreads(matching: InMailListFilter(folder: .system(.inbox), category: nil, importantOnly: true)).map(\.id), ["t1", "t2"])
        XCTAssertEqual(store.localThreads(matching: InMailListFilter(folder: .system(.inbox), category: .social)).map(\.id), ["t2"])
        XCTAssertEqual(store.localThreads(matching: InMailListFilter(folder: .system(.sent))).map(\.id), [])
        XCTAssertEqual(store.localThreads(matching: InMailListFilter(folder: .all)).map(\.id), ["t1", "t2"])
    }

    // MARK: Mail identity (A9)

    func testMailIdentityPath() {
        XCTAssertEqual(InMailBackendCapabilities.Paths.mailIdentity, "/v1/accounts/me/modula-mail")
    }

    func testMailIdentityDecoding() {
        let payload: JSONValue = .object([
            "mailIdentityId": .string("mi-1"),
            "address": .string("andrei@modula.digital"),
            "localPart": .string("andrei"),
            "domain": .string("modula.digital"),
            "status": .string("active"),
            "provider": .string("hestia"),
            "providerReference": .string("mail-andrei"),
            "forwarding": .object([
                "enabled": .bool(true),
                "destination": .string("forwarding@example.com"),
                "keepLocalCopy": .bool(true)
            ]),
            "quotaBytes": .number(5_368_709_120),
            "storageUsedBytes": .number(1_073_741_824),
            "requiresOperatorAdoption": .bool(false),
            "activatedAt": .string("2026-11-01T00:00:00Z"),
            "updatedAt": .string("2026-12-01T00:00:00Z")
        ])
        let identity = InMailPayloadDecoder.mailIdentity(payload)
        XCTAssertEqual(identity?.address, "andrei@modula.digital")
        XCTAssertEqual(identity?.status, .active)
        XCTAssertEqual(identity?.status.label, "Active")
        XCTAssertEqual(identity?.provider, "hestia")
        XCTAssertEqual(identity?.forwarding.enabled, true)
        XCTAssertEqual(identity?.forwarding.destination, "forwarding@example.com")
        XCTAssertEqual(identity?.forwardingSummary, "Forwards to forwarding@example.com · keeps a copy")
        XCTAssertNotNil(identity?.storageSummary)
        XCTAssertEqual(identity?.requiresOperatorAdoption, false)
        XCTAssertNotNil(identity?.activatedAt)
    }

    func testMailIdentityDecodingToleratesNullQuotaAndMissingForwarding() {
        let payload: JSONValue = .object([
            "mailIdentityId": .string("mi-2"),
            "address": .string("pending@modula.digital"),
            "localPart": .string("pending"),
            "domain": .string("modula.digital"),
            "status": .string("provisioning"),
            "provider": .null,
            "providerReference": .null,
            "quotaBytes": .null,
            "storageUsedBytes": .null,
            "requiresOperatorAdoption": .bool(false),
            "activatedAt": .null,
            "updatedAt": .string("2026-12-01T00:00:00Z")
        ])
        let identity = InMailPayloadDecoder.mailIdentity(payload)
        XCTAssertEqual(identity?.status, .provisioning)
        XCTAssertEqual(identity?.status.label, "Setting up")
        XCTAssertNil(identity?.storageSummary)
        XCTAssertEqual(identity?.forwardingSummary, "Forwarding off")
        XCTAssertNil(identity?.activatedAt)
    }

    func testMailIdentityDecodingReturnsNilForNullPayload() {
        XCTAssertNil(InMailPayloadDecoder.mailIdentity(.null))
        XCTAssertNil(InMailPayloadDecoder.mailIdentity(.object([:])))
    }

    func testMailIdentityAdoptionStatusLabel() {
        XCTAssertEqual(InMailMailIdentityStatus(rawValue: "adoption_required"), .adoptionRequired)
        XCTAssertEqual(InMailMailIdentityStatus.adoptionRequired.label, "Needs attention")
    }

    func testStoreLoadsMailIdentity() async {
        let fake = FakeInMailRepository()
        fake.mailIdentityResult = InMailFixtures.mailIdentity
        let store = InMailStore(repository: fake)
        await store.loadMailIdentityIfNeeded()
        XCTAssertEqual(store.mailIdentity?.address, "you@modula.digital")
        XCTAssertEqual(store.mailIdentityState, .loaded)
        let calls = fake.mailIdentityCalls
        XCTAssertEqual(calls, 1)
        // Second load is a no-op: the identity is fetched once per store.
        await store.loadMailIdentityIfNeeded()
        let callsAfter = fake.mailIdentityCalls
        XCTAssertEqual(callsAfter, 1)
    }

    func testStoreMailIdentityNilWhenNoMailbox() async {
        let fake = FakeInMailRepository()
        fake.mailIdentityResult = nil
        let store = InMailStore(repository: fake)
        await store.loadMailIdentity()
        XCTAssertNil(store.mailIdentity)
        XCTAssertEqual(store.mailIdentityState, .loaded)
    }

    func testStoreMailIdentityFailure() async {
        let fake = FakeInMailRepository()
        fake.mailIdentityError = APIError.invalidResponse
        let store = InMailStore(repository: fake)
        await store.loadMailIdentity()
        XCTAssertNil(store.mailIdentity)
        XCTAssertEqual(store.mailIdentityState, .failed("Couldn't load your mailbox."))
    }

    // MARK: A15 — composer From line mailbox gate (adapted on port)

    /// Internal compose needs no mailbox on the server; external needs
    /// an active one. Only a definitively loaded missing-or-inactive
    /// mailbox blocks, and only external mode reads the gate.
    func testMailboxGateActiveMissingPendingFailedAndUnloaded() async {
        let fake = FakeInMailRepository()
        fake.mailIdentityResult = InMailFixtures.mailIdentity
        let store = InMailStore(repository: fake)
        XCTAssertFalse(store.externalSendBlockedByMailbox, "unloaded: the server stays authoritative")
        await store.loadMailIdentityIfNeeded()
        XCTAssertFalse(store.externalSendBlockedByMailbox, "active mailbox")

        fake.mailIdentityResult = nil
        await store.loadMailIdentity()
        XCTAssertTrue(store.externalSendBlockedByMailbox, "loaded, no mailbox")

        fake.mailIdentityResult = InMailMailIdentity(
            id: "mi-pending", address: "you@modula.digital", localPart: "you",
            domain: "modula.digital", status: .provisioning, provider: nil,
            providerReference: nil,
            forwarding: InMailMailForwarding(enabled: false, destination: nil, keepLocalCopy: false),
            quotaBytes: nil, storageUsedBytes: nil, requiresOperatorAdoption: false,
            activatedAt: nil, updatedAt: Date()
        )
        await store.loadMailIdentity()
        XCTAssertTrue(store.externalSendBlockedByMailbox, "a pending mailbox cannot send externally")

        fake.mailIdentityError = APIError.invalidResponse
        await store.loadMailIdentity()
        XCTAssertFalse(store.externalSendBlockedByMailbox,
                       "a transient load failure must not block mail the server would accept")
    }

    /// The mailbox address is the previous identity's: account change
    /// clears it, and a slow load publishes nothing afterwards.
    func testMailIdentityDoesNotCrossAccounts() async {
        let fake = FakeInMailRepository()
        fake.mailIdentityResult = InMailFixtures.mailIdentity
        let store = InMailStore(repository: fake)
        await store.loadMailIdentity()
        XCTAssertNotNil(store.mailIdentity)
        store.resetForAccountChange()
        XCTAssertNil(store.mailIdentity)
        XCTAssertEqual(store.mailIdentityState, .idle)
        fake.mailIdentityDelayNanoseconds = 300_000_000
        let loading = Task { await store.loadMailIdentity() }
        try? await Task.sleep(nanoseconds: 50_000_000)
        store.resetForAccountChange()
        await loading.value
        XCTAssertNil(store.mailIdentity, "a slow previous-account load must publish nothing")
        XCTAssertEqual(store.mailIdentityState, .idle)
    }

    // MARK: External mail (server Phase 4 PR 5 read DTOs)

    func testExternalMessageDecoding() {
        let payload: JSONValue = .object([
            "id": .string("m-ext"),
            "body": .string("Please find attached the invoice."),
            "createdAt": .string("2026-09-01T00:00:00Z"),
            "externalSender": .object([
                "address": .string("billing@acme.example"),
                "displayName": .string("Acme Billing")
            ]),
            "hasFullBody": .bool(true),
            "attachments": .array([
                .object([
                    "id": .string("att-1"), "filename": .string("INV-2041.pdf"),
                    "mimeType": .string("application/pdf"), "byteSize": .number(182_400),
                    "url": .string("https://api.modula.digital/v1/attachments/att-1")
                ])
            ]),
            "attachmentCount": .number(1)
        ])
        let message = InMailPayloadDecoder.message(payload, viewerID: nil)
        XCTAssertNotNil(message)
        XCTAssertTrue(message?.isExternal ?? false)
        XCTAssertEqual(message?.externalSender?.address, "billing@acme.example")
        XCTAssertEqual(message?.senderDisplayName, "Acme Billing")
        XCTAssertTrue(message?.hasFullBody ?? false)
        XCTAssertEqual(message?.attachments.count, 1)
        XCTAssertEqual(message?.attachments.first?.filename, "INV-2041.pdf")
        XCTAssertEqual(message?.totalAttachmentCount, 1)
        XCTAssertNotNil(message?.attachments.first?.platformAttachment)
        // Current payloads carry no external fields: same decoder, all nil.
        let internalMessage = InMailPayloadDecoder.message(.object([
            "id": .string("m-int"), "body": .string("Hello"),
            "createdAt": .string("2026-09-01T00:00:00Z"),
            "sender": .object(["id": .string("u1"), "displayName": .string("Sophia")])
        ]), viewerID: nil)
        XCTAssertFalse(internalMessage?.isExternal ?? true)
        XCTAssertFalse(internalMessage?.hasFullBody ?? true)
        XCTAssertEqual(internalMessage?.attachments.count, 0)
        XCTAssertEqual(internalMessage?.senderDisplayName, "Sophia")
    }

    func testExternalSenderFlatFallbackAndDisplay() {
        // Payloads that carry the address without the wrapper object.
        let message = InMailPayloadDecoder.message(.object([
            "id": .string("m-flat"), "body": .string("Hi"),
            "createdAt": .string("2026-09-01T00:00:00Z"),
            "senderMailAddress": .string("someone@gmail.com")
        ]), viewerID: nil)
        XCTAssertEqual(message?.externalSender?.display, "someone@gmail.com")
        XCTAssertEqual(InMailExternalSender(address: "a@b.example", displayName: nil).display, "a@b.example")
        XCTAssertEqual(InMailExternalSender(address: "a@b.example", displayName: "Ada").display, "Ada")
    }

    func testAttachmentDecodingToleratesUnknownFields() {
        // Aliased keys, missing id (falls back to filename), missing size/url.
        let decoded = InMailPayloadDecoder.attachment(.object([
            "name": .string("notes.txt"), "contentType": .string("text/plain"),
            "size": .number(512)
        ]))
        XCTAssertEqual(decoded?.id, "notes.txt")
        XCTAssertEqual(decoded?.filename, "notes.txt")
        XCTAssertEqual(decoded?.byteSize, 512)
        XCTAssertNil(decoded?.url)
        XCTAssertNil(decoded?.platformAttachment)
        // No filename at all: dropped, never fatal.
        XCTAssertNil(InMailPayloadDecoder.attachment(.object(["id": .string("att-x")])))
        // Count beyond the imported list is reported, not dropped.
        let message = InMailPayloadDecoder.message(.object([
            "id": .string("m-many"), "body": .string("See attached."),
            "createdAt": .string("2026-09-01T00:00:00Z"),
            "attachments": .array([.object(["filename": .string("one.pdf")])]),
            "attachmentCount": .number(11)
        ]), viewerID: nil)
        XCTAssertEqual(message?.attachments.count, 1)
        XCTAssertEqual(message?.totalAttachmentCount, 11)
    }

    func testExternalThreadDecodingAndDisplayName() {
        let thread = InMailPayloadDecoder.thread(.object([
            "id": .string("t-ext"), "subject": .string("Invoice INV-2041"),
            "preview": .string("Please find attached."),
            "unread": .bool(true), "updatedAt": .string("2026-09-01T00:00:00Z"),
            "participants": .array([]),
            "externalSender": .object([
                "address": .string("billing@acme.example"),
                "displayName": .string("Acme Billing")
            ])
        ]))
        XCTAssertEqual(thread?.displaySenderName, "Acme Billing")
        XCTAssertEqual(thread?.externalSender?.address, "billing@acme.example")
        // Internal threads keep their participant name.
        XCTAssertEqual(InMailFixtures.unread.displaySenderName, "Sophia Chen")
    }

    func testExternalFixtures() {
        let chain = InMailFixtures.externalChain()
        XCTAssertTrue(chain[0].isExternal)
        XCTAssertEqual(chain[0].senderDisplayName, "Acme Billing")
        XCTAssertTrue(chain[0].hasFullBody)
        XCTAssertEqual(chain[0].totalAttachmentCount, 1)
        XCTAssertEqual(chain[0].attachments.first?.symbol, "doc.richtext")
        XCTAssertFalse(chain[1].isExternal)
        XCTAssertTrue(chain[1].isOwn)
        XCTAssertEqual(InMailFixtures.external.displaySenderName, "Acme Billing")
    }

    // MARK: Send-as (server Phase 4 PR 4 send path)

    func testEmailValidation() {
        XCTAssertEqual(InMailValidation.emailList("a@b.example, c@d.example "), ["a@b.example", "c@d.example"])
        XCTAssertEqual(InMailValidation.emailList("  , "), [])
        XCTAssertTrue(InMailValidation.isValidEmail("ada@lovelace.example"))
        XCTAssertTrue(InMailValidation.isValidEmail("first.last+tag@sub.domain.co.uk"))
        XCTAssertFalse(InMailValidation.isValidEmail("not-an-email"))
        XCTAssertFalse(InMailValidation.isValidEmail("missing-tld@domain"))
        XCTAssertFalse(InMailValidation.isValidEmail("spaces in@address.example"))
        XCTAssertFalse(InMailValidation.isValidEmail(String(repeating: "a", count: 250) + "@b.example"))
        let empty = InMailDraft(isExternal: true, toEmailText: "", ccEmailText: "")
        XCTAssertNotNil(InMailValidation.externalRecipients(empty))
        let bad = InMailDraft(isExternal: true, toEmailText: "good@example.com, bad", ccEmailText: "")
        XCTAssertNotNil(InMailValidation.externalRecipients(bad))
        let tooMany = InMailDraft(
            isExternal: true,
            toEmailText: (1...9).map { "user\($0)@example.com" }.joined(separator: ", "),
            ccEmailText: "cc1@example.com, cc2@example.com"
        )
        XCTAssertEqual(tooMany.totalRecipients, 11)
        XCTAssertNotNil(InMailValidation.externalRecipients(tooMany))
        let ok = InMailDraft(isExternal: true, toEmailText: "a@example.com", ccEmailText: "b@example.com")
        XCTAssertNil(InMailValidation.externalRecipients(ok))
        XCTAssertEqual(ok.totalRecipients, 2)
    }

    func testSendStatusDecoding() {
        let queued = InMailPayloadDecoder.message(.object([
            "id": .string("m-q"), "body": .string("Hi"),
            "createdAt": .string("2026-09-01T00:00:00Z"),
            "sendStatus": .string("queued")
        ]), viewerID: nil)
        XCTAssertEqual(queued?.sendStatus, .queued)
        XCTAssertNil(queued?.sendError)
        let failed = InMailPayloadDecoder.message(.object([
            "id": .string("m-f"), "body": .string("Hi"),
            "createdAt": .string("2026-09-01T00:00:00Z"),
            "sendStatus": .string("failed"),
            "sendError": .string("Recipient rejected")
        ]), viewerID: nil)
        XCTAssertEqual(failed?.sendStatus, .failed)
        XCTAssertEqual(failed?.sendError, "Recipient rejected")
        // Unknown statuses and internal messages: no status, never fatal.
        let unknown = InMailPayloadDecoder.message(.object([
            "id": .string("m-u"), "body": .string("Hi"),
            "createdAt": .string("2026-09-01T00:00:00Z"),
            "sendStatus": .string("teleported")
        ]), viewerID: nil)
        XCTAssertNil(unknown?.sendStatus)
        XCTAssertEqual(InMailSendStatus.sent.label, "Sent")
        XCTAssertEqual(InMailSendStatus.failed.label, "Couldn't send")
    }

    func testStoreExternalSendMapsCredentialUnavailable() async {
        let fake = FakeInMailRepository()
        fake.sendError = APIError.rejected(409, "MAILBOX_CREDENTIAL_UNAVAILABLE")
        fake.page = InMailPage(items: [InMailFixtures.unread], nextCursor: nil, hasMore: false)
        let store = InMailStore(repository: fake)
        store.draft = InMailDraft(subject: "Hi", body: "Hello", isExternal: true, toEmailText: "ada@example.com")
        let result = await store.sendDraft()
        XCTAssertNil(result)
        XCTAssertEqual(store.sendState, .failed)
        XCTAssertEqual(store.sendError, "Your mailbox isn't connected yet — try again shortly.")
        // The draft is kept, so the user can retry after reconnecting.
        XCTAssertEqual(store.draft.body, "Hello")
        XCTAssertTrue(store.draft.isExternal)
        let sent = await fake.lastSentDraft
        XCTAssertTrue(sent?.isExternal ?? false)
        XCTAssertEqual(sent?.parsedToEmails, ["ada@example.com"])
    }

    func testStoreExternalSendSucceedsAndClearsDraft() async {
        let fake = FakeInMailRepository()
        fake.page = InMailPage(items: [InMailFixtures.unread], nextCursor: nil, hasMore: false)
        let store = InMailStore(repository: fake)
        store.draft = InMailDraft(subject: "Hi", body: "Hello", isExternal: true, toEmailText: "ada@example.com", ccEmailText: "bob@example.com")
        let result = await store.sendDraft()
        XCTAssertNotNil(result)
        XCTAssertEqual(store.sendState, .sent)
        XCTAssertTrue(store.draft.body.isEmpty)
        let sent = await fake.lastSentDraft
        XCTAssertEqual(sent?.totalRecipients, 2)
    }

    /// Regression test for the 2026-12-02 double-send: one tap on reply sent
    /// "Hi" twice (two messages 85 ms apart, two SENT jobs). A second
    /// submission while the first is still in flight must be a no-op, so the
    /// repository sees exactly one call.
    func testReplyDuplicateSubmissionSendsOnce() async {
        let fake = FakeInMailRepository()
        fake.replyDelayNanoseconds = 300_000_000
        let store = InMailStore(repository: fake)
        store.replyDrafts["t1"] = "Hi"
        let first = Task { await store.reply(to: "t1") }
        try? await Task.sleep(nanoseconds: 50_000_000)
        XCTAssertTrue(store.isReplying(to: "t1"))
        // Second tap while the first is still in flight: no second POST.
        await store.reply(to: "t1")
        await first.value
        XCTAssertFalse(store.isReplying(to: "t1"))
        XCTAssertEqual(fake.replyCalls, 1)
        XCTAssertEqual(fake.replyBodies, ["Hi"])
        XCTAssertEqual(store.messages["t1"]?.count, 1)
        XCTAssertEqual(store.replyDrafts["t1"], "")
    }

    /// A reply appears at once as its own sending card while the POST is
    /// still in flight (sending, not queued: there is no local queue), then
    /// the server echo is the only copy — never a duplicate.
    func testReplyAppendsOptimisticallyThenReplacesWithServerEcho() async {
        let fake = FakeInMailRepository()
        fake.replyDelayNanoseconds = 300_000_000
        let store = InMailStore(repository: fake)
        store.replyDrafts["t1"] = "Hi"
        let sending = Task { await store.reply(to: "t1") }
        try? await Task.sleep(nanoseconds: 50_000_000)
        XCTAssertEqual(store.replyAttempts(for: "t1").count, 1)
        XCTAssertEqual(store.replyAttempts(for: "t1").first?.body, "Hi")
        XCTAssertEqual(store.replyAttempts(for: "t1").first?.state, .sending)
        XCTAssertEqual(store.messages["t1"]?.count ?? 0, 0)
        await sending.value
        XCTAssertTrue(store.replyAttempts(for: "t1").isEmpty)
        XCTAssertEqual(store.messages["t1"]?.count, 1)
        XCTAssertEqual(store.messages["t1"]?.first?.id, "reply")
        XCTAssertEqual(store.replyDrafts["t1"], "")
    }

    /// On failure no server message is invented and the card stays, failed,
    /// with the exact words. The live field is not written back into.
    func testReplyFailureRemovesOptimisticMessage() async {
        let fake = FakeInMailRepository()
        fake.replyDelayNanoseconds = 300_000_000
        fake.replyError = APIError.rejected(403, "FORBIDDEN")
        let store = InMailStore(repository: fake)
        store.replyDrafts["t1"] = "Hi"
        let sending = Task { await store.reply(to: "t1") }
        try? await Task.sleep(nanoseconds: 50_000_000)
        XCTAssertEqual(store.replyAttempts(for: "t1").first?.state, .sending)
        await sending.value
        XCTAssertEqual(store.messages["t1"]?.count ?? 0, 0)
        XCTAssertEqual(store.replyAttempts(for: "t1").first?.state, .failed)
        XCTAssertEqual(store.replyAttempts(for: "t1").first?.body, "Hi")
        XCTAssertEqual(store.replyDrafts["t1"], "")
        XCTAssertNil(store.actionError, "the failed card is the error; no banner repeats it")
    }

    /// The in-flight guard is per thread: replies to different threads do
    /// not block each other.
    func testReplyToDifferentThreadsNotBlocked() async {
        let fake = FakeInMailRepository()
        fake.replyDelayNanoseconds = 200_000_000
        let store = InMailStore(repository: fake)
        store.replyDrafts["t1"] = "Hello one"
        store.replyDrafts["t2"] = "Hello two"
        async let first: Void = store.reply(to: "t1")
        async let second: Void = store.reply(to: "t2")
        await first
        await second
        XCTAssertEqual(fake.replyCalls, 2)
        XCTAssertEqual(Set(fake.replyBodies), ["Hello one", "Hello two"])
        XCTAssertEqual(store.messages["t1"]?.count, 1)
        XCTAssertEqual(store.messages["t2"]?.count, 1)
    }

    /// A failed reply clears the in-flight flag and Retry on its card
    /// re-sends the same words with the same key.
    func testReplyFailureRestoresDraftAndClearsInFlight() async {
        let fake = FakeInMailRepository()
        fake.replyError = APIError.rejected(403, "FORBIDDEN")
        let store = InMailStore(repository: fake)
        store.replyDrafts["t1"] = "Hi"
        await store.reply(to: "t1")
        XCTAssertFalse(store.isReplying(to: "t1"))
        XCTAssertEqual(store.replyDrafts["t1"], "")
        XCTAssertEqual(store.messages["t1"]?.count ?? 0, 0)
        let attempt = store.replyAttempts(for: "t1").first
        XCTAssertNotNil(attempt)
        fake.replyError = nil
        await store.retryReply(attempt?.id ?? "")
        XCTAssertEqual(fake.replyCalls, 2)
        XCTAssertEqual(fake.replyBodies, ["Hi", "Hi"])
        XCTAssertEqual(fake.replyKeys.count, 2)
        XCTAssertEqual(fake.replyKeys.first, fake.replyKeys.last)
        XCTAssertEqual(fake.replyKeys.first, attempt?.idempotencyKey)
        XCTAssertTrue(store.replyAttempts(for: "t1").isEmpty)
        XCTAssertEqual(store.messages["t1"]?.count, 1)
        XCTAssertEqual(store.replyDrafts["t1"], "")
    }

    /// The three duplicate-send protections together: while a reply is in
    /// flight the store reports it (the composer binds `sending:` to this,
    /// so its send button disables and shows a spinner), a second submit
    /// is a no-op at the store, and exactly one POST goes out.
    func testReplyCombinedGuardsBlockDuplicateSubmission() async {
        let fake = FakeInMailRepository()
        fake.replyDelayNanoseconds = 300_000_000
        let store = InMailStore(repository: fake)
        store.replyDrafts["t1"] = "Hi"
        let first = Task { await store.reply(to: "t1") }
        try? await Task.sleep(nanoseconds: 50_000_000)
        // The composer button reads this: sending disables it.
        XCTAssertTrue(store.isReplying(to: "t1"))
        XCTAssertFalse(ModulaComposerState(text: "Hi", isEnabled: true, isSending: true).canSend)
        // Second tap while the first is still in flight: no second POST.
        await store.reply(to: "t1")
        await first.value
        XCTAssertFalse(store.isReplying(to: "t1"))
        XCTAssertEqual(fake.replyCalls, 1)
        XCTAssertEqual(fake.replyBodies, ["Hi"])
        XCTAssertEqual(store.messages["t1"]?.count, 1)
        XCTAssertEqual(store.replyDrafts["t1"], "")
    }

    /// The data loss this fixes: A is slow, B is typed, A fails. B stays in
    /// the field and A stays on its failed card, then Retry sends A only.
    func testReplyFailureKeepsTextTypedMidFlight() async {
        let fake = FakeInMailRepository()
        fake.replyDelayNanoseconds = 300_000_000
        fake.replyError = APIError.rejected(403, "FORBIDDEN")
        let store = InMailStore(repository: fake)
        store.replyDrafts["t1"] = "Hi"
        let first = Task { await store.reply(to: "t1") }
        try? await Task.sleep(nanoseconds: 50_000_000)
        XCTAssertTrue(store.isReplying(to: "t1"))
        // The user types something new while the send is failing.
        store.replyDrafts["t1"] = "Hi — plus more"
        await first.value
        XCTAssertFalse(store.isReplying(to: "t1"))
        XCTAssertEqual(store.replyDrafts["t1"], "Hi — plus more")
        XCTAssertEqual(store.messages["t1"]?.count ?? 0, 0)
        XCTAssertEqual(store.replyAttempts(for: "t1").map(\.body), ["Hi"])
        XCTAssertEqual(store.replyAttempts(for: "t1").first?.state, .failed)
        fake.replyError = nil
        fake.replyDelayNanoseconds = 0
        await store.retryReply(store.replyAttempts(for: "t1").first?.id ?? "")
        XCTAssertEqual(fake.replyBodies, ["Hi", "Hi"])
        XCTAssertEqual(fake.replyKeys.first, fake.replyKeys.last)
        XCTAssertEqual(store.replyDrafts["t1"], "Hi — plus more", "retry must not touch the live draft")
        XCTAssertEqual(store.messages["t1"]?.count, 1)
    }

    /// A retry that fails again keeps the same card and key; Delete drops a
    /// failed card, and a second failed reply is its own attempt and key.
    func testFailedReplyRetryFailureDeleteAndSeparateAttempts() async {
        let fake = FakeInMailRepository()
        fake.replyError = APIError.rejected(403, "FORBIDDEN")
        let store = InMailStore(repository: fake)
        store.replyDrafts["t1"] = "One"
        await store.reply(to: "t1")
        let first = store.replyAttempts(for: "t1").first
        await store.retryReply(first?.id ?? "")
        XCTAssertEqual(store.replyAttempts(for: "t1").count, 1)
        XCTAssertEqual(store.replyAttempts(for: "t1").first?.state, .failed)
        XCTAssertEqual(Set(fake.replyKeys).count, 1)
        store.replyDrafts["t1"] = "Two"
        await store.reply(to: "t1")
        XCTAssertEqual(store.replyAttempts(for: "t1").map(\.body), ["One", "Two"])
        XCTAssertNotEqual(store.replyAttempts(for: "t1").first?.idempotencyKey,
                          store.replyAttempts(for: "t1").last?.idempotencyKey)
        store.deleteFailedReply(first?.id ?? "")
        XCTAssertEqual(store.replyAttempts(for: "t1").map(\.body), ["Two"])
    }

    /// The native half of a lost response only: the card is unknown, a
    /// blind resend is refused, checking the thread is what unlocks the
    /// explicit send-again, and the fake models a server that honours
    /// the key and answers with the message the check already brought
    /// in, so the store keeps one copy. The real server honours the key
    /// for external replies and ignores it for internal In-Mail today,
    /// so this proves nothing about internal dedupe or exactly-once
    /// delivery until server #439 lands and carries its own test.
    func testReplyRetryKeepsOneCopyWhenServerReturnsSameMessage() async {
        let fake = FakeInMailRepository()
        fake.page = InMailPage(items: [InMailFixtures.unread], nextCursor: nil, hasMore: false)
        fake.replyError = APIError.invalidResponse
        let store = InMailStore(repository: fake)
        store.replyDrafts["mail-sophia"] = "Hi"
        await store.reply(to: "mail-sophia")
        XCTAssertEqual(store.replyAttempts(for: "mail-sophia").first?.state, .unknown(checked: false))
        await store.retryReply(store.replyAttempts(for: "mail-sophia").first?.id ?? "")
        XCTAssertEqual(fake.replyCalls, 1, "an unchecked unknown card is never resent blind")
        fake.threadMessages = [InMailMessage(id: "reply", subject: nil, body: "Hi", sender: MessagingFixtures.me, createdAt: Date(), isOwn: true)]
        await store.checkReply(store.replyAttempts(for: "mail-sophia").first?.id ?? "")
        XCTAssertEqual(store.messages["mail-sophia"]?.count, 1)
        XCTAssertEqual(store.replyAttempts(for: "mail-sophia").count, 1, "the check must not take or auto-match the card")
        XCTAssertEqual(store.replyAttempts(for: "mail-sophia").first?.state, .unknown(checked: true))
        fake.replyError = nil
        await store.retryReply(store.replyAttempts(for: "mail-sophia").first?.id ?? "")
        XCTAssertEqual(fake.replyKeys.first, fake.replyKeys.last)
        XCTAssertEqual(store.messages["mail-sophia"]?.map(\.id), ["reply"])
        XCTAssertTrue(store.replyAttempts(for: "mail-sophia").isEmpty)
    }

    /// Nothing crosses an account change: failed cards go at once, and a
    /// reply still in flight publishes neither success nor failure after it.
    func testReplyAttemptsAndInFlightReplyDoNotCrossAccounts() async {
        let fake = FakeInMailRepository()
        fake.replyError = APIError.invalidResponse
        let store = InMailStore(repository: fake)
        store.replyDrafts["t1"] = "Old account"
        await store.reply(to: "t1")
        XCTAssertEqual(store.replyAttempts.count, 1)
        store.resetForAccountChange()
        XCTAssertTrue(store.replyAttempts.isEmpty)
        fake.replyError = nil
        fake.replyDelayNanoseconds = 300_000_000
        store.replyDrafts["t1"] = "Slow"
        let sending = Task { await store.reply(to: "t1") }
        try? await Task.sleep(nanoseconds: 50_000_000)
        store.resetForAccountChange()
        store.replyDrafts["t1"] = "Next account draft"
        await sending.value
        XCTAssertTrue(store.replyAttempts.isEmpty)
        XCTAssertEqual(store.messages["t1"]?.count ?? 0, 0)
        XCTAssertEqual(store.replyDrafts["t1"], "Next account draft")
        XCTAssertNil(store.actionError)
    }

    /// Thread load failure is a state with fixed copy, Try again loads it,
    /// and a loaded thread is fetched again instead of staying stale.
    func testThreadFailureRetryAndRefetch() async {
        let fake = FakeInMailRepository()
        fake.page = InMailPage(items: [InMailFixtures.unread], nextCursor: nil, hasMore: false)
        fake.threadError = APIError.invalidResponse
        let store = InMailStore(repository: fake)
        await store.loadThread("mail-sophia")
        XCTAssertEqual(store.threadState["mail-sophia"], .failed("Couldn't load this thread."))
        fake.threadError = nil
        fake.threadMessages = [InMailMessage(id: "m1", subject: nil, body: "One", sender: MessagingFixtures.sophia, createdAt: Date(), isOwn: false)]
        await store.loadThread("mail-sophia")
        XCTAssertEqual(store.threadState["mail-sophia"], .loaded)
        XCTAssertEqual(store.messages["mail-sophia"]?.map(\.id), ["m1"])
        fake.threadMessages.append(InMailMessage(id: "m2", subject: nil, body: "Two", sender: MessagingFixtures.sophia, createdAt: Date().addingTimeInterval(60), isOwn: false))
        await store.loadThread("mail-sophia")
        XCTAssertEqual(fake.threadCalls, 3, "a loaded thread must refetch")
        XCTAssertEqual(store.messages["mail-sophia"]?.map(\.id), ["m1", "m2"])
    }

    /// Refresh, failed or not, preserves the reply draft and failed card;
    /// a failed refresh keeps the messages already loaded and says so.
    func testThreadRefreshPreservesDraftFailedCardAndLoadedMessages() async {
        let fake = FakeInMailRepository()
        fake.page = InMailPage(items: [InMailFixtures.unread], nextCursor: nil, hasMore: false)
        fake.threadMessages = [InMailMessage(id: "m1", subject: nil, body: "One", sender: MessagingFixtures.sophia, createdAt: Date(), isOwn: false)]
        let store = InMailStore(repository: fake)
        await store.loadThread("mail-sophia")
        fake.replyError = APIError.rejected(403, "FORBIDDEN")
        store.replyDrafts["mail-sophia"] = "Failed words"
        await store.reply(to: "mail-sophia")
        store.replyDrafts["mail-sophia"] = "Draft in progress"
        fake.threadError = APIError.invalidResponse
        await store.loadThread("mail-sophia")
        XCTAssertEqual(store.threadState["mail-sophia"],
                       .failed("Couldn't refresh this thread. Showing the messages already loaded."))
        XCTAssertEqual(store.messages["mail-sophia"]?.map(\.id), ["m1"])
        XCTAssertEqual(store.replyDrafts["mail-sophia"], "Draft in progress")
        XCTAssertEqual(store.replyAttempts(for: "mail-sophia").map(\.body), ["Failed words"])
    }

    /// A slow refresh whose snapshot predates a reply must not erase
    /// that reply when it lands after the acknowledgement: the composer
    /// stays live during a refresh, and wholesale replace made the sent
    /// reply vanish until a later refresh. Exactly once, and a later
    /// snapshot that carries it still holds one copy.
    func testStaleRefreshDoesNotEraseAcknowledgedReply() async {
        let fake = FakeInMailRepository()
        fake.page = InMailPage(items: [InMailFixtures.unread], nextCursor: nil, hasMore: false)
        let base = Date()
        let first = InMailMessage(id: "m1", subject: nil, body: "One", sender: MessagingFixtures.sophia, createdAt: base, isOwn: false)
        fake.threadMessages = [first]
        let store = InMailStore(repository: fake)
        await store.loadThread("mail-sophia")
        XCTAssertEqual(store.messages["mail-sophia"]?.map(\.id), ["m1"])
        // The refresh starts now and answers slowly with the snapshot
        // from before the reply; the fake's thread messages never gain
        // the reply, which is what a pre-reply server snapshot is.
        fake.threadDelayNanoseconds = 300_000_000
        let refreshing = Task { await store.loadThread("mail-sophia") }
        try? await Task.sleep(nanoseconds: 50_000_000)
        XCTAssertEqual(store.threadState["mail-sophia"], .refreshing)
        XCTAssertEqual(fake.threadCalls, 2, "the refresh must be in flight before the reply")
        fake.replyCreatedAt = base.addingTimeInterval(120)
        store.replyDrafts["mail-sophia"] = "Sent during the refresh"
        await store.reply(to: "mail-sophia")
        XCTAssertEqual(store.messages["mail-sophia"]?.map(\.id), ["m1", "reply"])
        XCTAssertTrue(store.replyAttempts(for: "mail-sophia").isEmpty)
        await refreshing.value
        XCTAssertEqual(store.threadState["mail-sophia"], .loaded)
        XCTAssertEqual(store.messages["mail-sophia"]?.map(\.id), ["m1", "reply"],
                       "a stale snapshot must not erase an acknowledged reply")
        // A load that starts after the acknowledgement is the server's
        // truth: it carries the reply, still exactly once.
        fake.threadDelayNanoseconds = 0
        fake.threadMessages = [first, InMailMessage(id: "reply", subject: nil, body: "Sent during the refresh", sender: MessagingFixtures.me, createdAt: base.addingTimeInterval(120), isOwn: true)]
        await store.loadThread("mail-sophia")
        XCTAssertEqual(store.messages["mail-sophia"]?.map(\.id), ["m1", "reply"])
    }

    /// Acknowledgement order is not time order: a retried older card
    /// whose server message predates a newer message already loaded
    /// sorts into place instead of sitting at the end.
    func testRetriedOlderReplySortsIntoPlace() async {
        let fake = FakeInMailRepository()
        fake.page = InMailPage(items: [InMailFixtures.unread], nextCursor: nil, hasMore: false)
        let base = Date()
        let first = InMailMessage(id: "m1", subject: nil, body: "One", sender: MessagingFixtures.sophia, createdAt: base, isOwn: false)
        fake.threadMessages = [first]
        let store = InMailStore(repository: fake)
        await store.loadThread("mail-sophia")
        fake.replyError = APIError.rejected(403, "FORBIDDEN")
        store.replyDrafts["mail-sophia"] = "Older words"
        await store.reply(to: "mail-sophia")
        XCTAssertEqual(store.replyAttempts(for: "mail-sophia").first?.state, .failed)
        // A newer message arrives while the card sits failed.
        fake.threadMessages = [first, InMailMessage(id: "m2", subject: nil, body: "Newer", sender: MessagingFixtures.sophia, createdAt: base.addingTimeInterval(300), isOwn: false)]
        await store.loadThread("mail-sophia")
        XCTAssertEqual(store.messages["mail-sophia"]?.map(\.id), ["m1", "m2"])
        fake.replyError = nil
        fake.replyCreatedAt = base.addingTimeInterval(60)
        await store.retryReply(store.replyAttempts(for: "mail-sophia").first?.id ?? "")
        XCTAssertEqual(store.messages["mail-sophia"]?.map(\.id), ["m1", "reply", "m2"],
                       "an acknowledged reply sorts by its server time, not its arrival")
    }

    /// A thread answer for the previous account publishes nothing, and a
    /// store-wide action error is not carried into a thread as its own.
    func testThreadLoadDoesNotCrossAccountsOrCarryActionError() async {
        let fake = FakeInMailRepository()
        fake.page = InMailPage(items: [InMailFixtures.unread], nextCursor: nil, hasMore: false)
        fake.threadMessages = [InMailMessage(id: "m1", subject: nil, body: "One", sender: MessagingFixtures.sophia, createdAt: Date(), isOwn: false)]
        fake.threadDelayNanoseconds = 300_000_000
        let store = InMailStore(repository: fake)
        let loading = Task { await store.loadThread("mail-sophia") }
        try? await Task.sleep(nanoseconds: 50_000_000)
        XCTAssertEqual(store.threadState["mail-sophia"], .loading)
        store.resetForAccountChange()
        await loading.value
        XCTAssertNil(store.messages["mail-sophia"])
        XCTAssertNil(store.threadState["mail-sophia"])
        XCTAssertTrue(store.threads.isEmpty)
    }

    /// An unavailable reply keeps the draft and sets the fixed copy the
    /// banner renders; opening a thread does not carry that error in.
    func testActionErrorFixedCopyAndThreadStartsClean() async {
        let fake = FakeInMailRepository()
        fake.page = InMailPage(items: [InMailFixtures.unread], nextCursor: nil, hasMore: false)
        let store = InMailStore(repository: fake, capabilities: InMailBackendCapabilities(list: true, thread: true, send: true, reply: false, unread: true))
        store.replyDrafts["mail-sophia"] = "Keep me"
        await store.reply(to: "mail-sophia")
        XCTAssertEqual(store.actionError, "Replies aren't available yet.")
        XCTAssertEqual(store.replyDrafts["mail-sophia"], "Keep me")
        XCTAssertTrue(store.replyAttempts.isEmpty)
        store.clearActionError()
        XCTAssertNil(store.actionError)
        await store.reply(to: "mail-sophia")
        await store.loadThread("mail-sophia")
        XCTAssertNil(store.actionError)
        XCTAssertEqual(store.replyDrafts["mail-sophia"], "Keep me")
    }

    /// An outcome this device cannot prove is unknown, never failed:
    /// transport loss, an invalid response (which can follow a 2xx),
    /// 5xx, 408 and 409 (a ledger conflict or in-progress attempt may
    /// have landed). No blind resend is possible from any of them.
    func testAmbiguousReplyOutcomesAreUnknownWithNoBlindRetry() async {
        let errors: [Error] = [
            URLError(.timedOut), URLError(.networkConnectionLost), CancellationError(),
            APIError.invalidResponse, APIError.rejected(500, "SERVER_ERROR"),
            APIError.rejected(503, "SERVER_UNAVAILABLE"), APIError.rejected(408, "REQUEST_TIMEOUT"),
            APIError.rejected(409, "IDEMPOTENCY_CONFLICT"),
        ]
        for error in errors {
            let fake = FakeInMailRepository()
            fake.replyError = error
            let store = InMailStore(repository: fake)
            store.replyDrafts["t1"] = "Hi"
            await store.reply(to: "t1")
            XCTAssertEqual(store.replyAttempts(for: "t1").first?.state, .unknown(checked: false), "\(error)")
            XCTAssertEqual(store.replyAttempts(for: "t1").first?.body, "Hi")
            await store.retryReply(store.replyAttempts(for: "t1").first?.id ?? "")
            XCTAssertEqual(fake.replyCalls, 1, "unchecked unknown must not resend: \(error)")
        }
    }

    /// Only a refusal that proves the server did not commit is failed,
    /// so only those cards may Retry at once.
    func testDefinitiveReplyRefusalsAreFailed() async {
        let errors: [APIError] = [
            .unconfigured, .unauthenticated, .secureStorage, .accountChanged,
            .dependencyRejected(409, "DEPENDENCY_UNSATISFIED", []),
            .stepUpRequired(StepUpRequirement(action: nil, maxAgeSeconds: nil)),
            .rejected(400, "VALIDATION_FAILED"), .rejected(403, "FORBIDDEN"),
            .rejected(404, "NOT_FOUND"), .rejected(422, "VALIDATION_FAILED"),
        ]
        for error in errors {
            let fake = FakeInMailRepository()
            fake.replyError = error
            let store = InMailStore(repository: fake)
            store.replyDrafts["t1"] = "Hi"
            await store.reply(to: "t1")
            XCTAssertEqual(store.replyAttempts(for: "t1").first?.state, .failed, "\(error)")
        }
    }

    /// A failed check leaves the card unchecked and locked; a successful
    /// check keeps the card (no body/time matching), unlocks an explicit
    /// send-again with the identical key, and a second ambiguous outcome
    /// locks it again until the thread is checked once more.
    func testUnknownReplyCheckFailureSuccessAndSendAgainKey() async {
        let fake = FakeInMailRepository()
        fake.page = InMailPage(items: [InMailFixtures.unread], nextCursor: nil, hasMore: false)
        fake.threadMessages = [InMailMessage(id: "m1", subject: nil, body: "One", sender: MessagingFixtures.sophia, createdAt: Date(), isOwn: false)]
        fake.replyError = URLError(.networkConnectionLost)
        let store = InMailStore(repository: fake)
        store.replyDrafts["mail-sophia"] = "Maybe sent"
        await store.reply(to: "mail-sophia")
        let attemptID = store.replyAttempts(for: "mail-sophia").first?.id ?? ""
        fake.threadError = APIError.invalidResponse
        await store.checkReply(attemptID)
        XCTAssertEqual(store.replyAttempts(for: "mail-sophia").first?.state, .unknown(checked: false),
                       "a failed reload is not a check")
        await store.retryReply(attemptID)
        XCTAssertEqual(fake.replyCalls, 1)
        fake.threadError = nil
        await store.checkReply(attemptID)
        XCTAssertEqual(store.messages["mail-sophia"]?.map(\.id), ["m1"])
        XCTAssertEqual(store.replyAttempts(for: "mail-sophia").first?.state, .unknown(checked: true))
        // Send-again, ambiguous again: same key, locked again.
        await store.retryReply(attemptID)
        XCTAssertEqual(fake.replyCalls, 2)
        XCTAssertEqual(Set(fake.replyKeys).count, 1, "the key is never re-minted")
        XCTAssertEqual(store.replyAttempts(for: "mail-sophia").first?.state, .unknown(checked: false))
        await store.checkReply(attemptID)
        fake.replyError = nil
        await store.retryReply(attemptID)
        XCTAssertEqual(fake.replyCalls, 3)
        XCTAssertEqual(Set(fake.replyKeys).count, 1)
        XCTAssertTrue(store.replyAttempts(for: "mail-sophia").isEmpty)
        XCTAssertEqual(store.messages["mail-sophia"]?.map(\.id), ["m1", "reply"])
    }

    /// A load already in flight is not this card's check: loadThread
    /// would return early, so the card stays unchecked even after that
    /// load succeeds, until a check reload of its own runs.
    func testUnknownReplyCheckDuringInFlightLoadDoesNotCount() async {
        let fake = FakeInMailRepository()
        fake.page = InMailPage(items: [InMailFixtures.unread], nextCursor: nil, hasMore: false)
        fake.threadMessages = [InMailMessage(id: "m1", subject: nil, body: "One", sender: MessagingFixtures.sophia, createdAt: Date(), isOwn: false)]
        fake.replyError = APIError.rejected(409, "IDEMPOTENCY_CONFLICT")
        let store = InMailStore(repository: fake)
        store.replyDrafts["mail-sophia"] = "Maybe sent"
        await store.reply(to: "mail-sophia")
        let attemptID = store.replyAttempts(for: "mail-sophia").first?.id ?? ""
        fake.threadDelayNanoseconds = 300_000_000
        let loading = Task { await store.loadThread("mail-sophia") }
        try? await Task.sleep(nanoseconds: 50_000_000)
        XCTAssertEqual(store.threadState["mail-sophia"], .loading)
        await store.checkReply(attemptID)
        XCTAssertEqual(store.replyAttempts(for: "mail-sophia").first?.state, .unknown(checked: false))
        await loading.value
        XCTAssertEqual(store.threadState["mail-sophia"], .loaded)
        XCTAssertEqual(store.replyAttempts(for: "mail-sophia").first?.state, .unknown(checked: false),
                       "someone else's load never unlocks a resend")
        fake.threadDelayNanoseconds = 0
        await store.checkReply(attemptID)
        XCTAssertEqual(store.replyAttempts(for: "mail-sophia").first?.state, .unknown(checked: true))
    }

    /// An unconfirmed card survives an ordinary refresh and is deletable
    /// at the person's own tap, checked or not.
    func testUnknownReplySurvivesRefreshAndIsDeletable() async {
        let fake = FakeInMailRepository()
        fake.page = InMailPage(items: [InMailFixtures.unread], nextCursor: nil, hasMore: false)
        fake.threadMessages = [InMailMessage(id: "m1", subject: nil, body: "One", sender: MessagingFixtures.sophia, createdAt: Date(), isOwn: false)]
        fake.replyError = APIError.rejected(500, "SERVER_ERROR")
        let store = InMailStore(repository: fake)
        store.replyDrafts["mail-sophia"] = "Maybe sent"
        await store.reply(to: "mail-sophia")
        await store.loadThread("mail-sophia")
        XCTAssertEqual(store.replyAttempts(for: "mail-sophia").map(\.body), ["Maybe sent"])
        XCTAssertEqual(store.replyAttempts(for: "mail-sophia").first?.state, .unknown(checked: false))
        store.deleteFailedReply(store.replyAttempts(for: "mail-sophia").first?.id ?? "")
        XCTAssertTrue(store.replyAttempts(for: "mail-sophia").isEmpty)
    }

    func testExternalDraftPersistsFields() {
        let record = PersistedInMailDraft(
            id: "inmail-primary", toHandle: "", subject: "Hi", body: "Hello", lastEdited: Date(),
            isExternal: true, toEmailText: "ada@example.com", ccEmailText: "bob@example.com"
        )
        XCTAssertTrue(record.hasContent)
        let restored = record.asComposerDraft()
        XCTAssertTrue(restored.isExternal)
        XCTAssertEqual(restored.toEmailText, "ada@example.com")
        XCTAssertEqual(restored.ccEmailText, "bob@example.com")
        XCTAssertEqual(restored.parsedToEmails, ["ada@example.com"])
        // Drafts saved before the send-as fields still decode (defaults).
        let legacy = PersistedInMailDraft(id: "old", toHandle: "sophia.chen", subject: "", body: "", lastEdited: Date())
        XCTAssertFalse(legacy.asComposerDraft().isExternal)
    }

    func testStoreDeleteFolderResetsSelectedCustomFilter() async {
        let fake = FakeInMailRepository()
        fake.folderList = InMailFixtures.folders
        let store = InMailStore(repository: fake)
        await store.loadFolders()
        await store.applyFilter(InMailListFilter(folder: .custom("folder-work"), category: nil))
        XCTAssertEqual(store.filter.folder, .custom("folder-work"))
        let deleted = await store.deleteFolder("folder-work")
        XCTAssertTrue(deleted)
        XCTAssertEqual(store.filter.folder, .system(.inbox))
        let deletedIDs = await fake.deletedFolderIDs
        XCTAssertTrue(deletedIDs.contains("folder-work"))
    }
}

/// In-memory stand-in for `GreenfieldInMailRepository`, so folder flows are
/// testable without a network round-trip. A `@MainActor` class (not an actor)
/// so `@MainActor` tests can set its state synchronously.
@MainActor
final class FakeInMailRepository: InMailRepository {
    var page = InMailPage(items: [], nextCursor: nil, hasMore: false)
    var folderList = InMailFolderList()
    var foldersError: Error?
    var lastFilter: InMailListFilter?
    var lastMove: (thread: InMailThreadID, folder: InMailFolderFilter, category: InMailCategory?)?
    var lastImportant: (thread: InMailThreadID, important: Bool)?
    var markedReadThreadIDs: [InMailThreadID] = []
    var lastUnread: (thread: InMailThreadID, unread: Bool)?
    var createdFolderNames: [String] = []
    var deletedFolderIDs: [InMailFolderID] = []
    var sendError: Error?
    var lastSentDraft: InMailDraft?
    var replyCalls = 0
    var replyBodies: [String] = []
    var replyError: Error?
    /// When > 0, `reply` waits this long before answering, so tests can
    /// observe (and re-tap during) an in-flight reply.
    var replyDelayNanoseconds: UInt64 = 0
    var replyKeys: [String] = []
    var replyMessageID = "reply"
    /// When set, the acknowledged reply carries this server time, so a
    /// test can acknowledge an older reply after newer messages.
    var replyCreatedAt: Date?
    var threadMessages: [InMailMessage] = []
    var threadError: Error?
    var threadCalls = 0
    var threadDelayNanoseconds: UInt64 = 0

    func cached() async -> InMailPage? { page.items.isEmpty ? nil : page }

    func threads(cursor: String?, filter: InMailListFilter?) async throws -> InMailPage {
        lastFilter = filter
        if let foldersError { throw foldersError }
        return page
    }

    func thread(_ id: InMailThreadID) async throws -> (InMailThread, [InMailMessage]) {
        threadCalls += 1
        if threadDelayNanoseconds > 0 { try? await Task.sleep(nanoseconds: threadDelayNanoseconds) }
        if let threadError { throw threadError }
        guard let thread = page.items.first(where: { $0.id == id }) else { throw APIError.invalidResponse }
        return (thread, threadMessages)
    }

    func send(_ draft: InMailDraft) async throws -> InMailThread {
        lastSentDraft = draft
        if let sendError { throw sendError }
        guard let thread = page.items.first else { throw APIError.invalidResponse }
        return thread
    }

    func reply(thread: InMailThreadID, body: String, idempotencyKey: String) async throws -> InMailMessage {
        replyCalls += 1
        replyBodies.append(body)
        replyKeys.append(idempotencyKey)
        // A10: the delay runs before the error, so a test can observe the
        // optimistic row mid-flight even when the send is going to fail.
        // Wait before answering (and before throwing): a real failure takes
        // time, and tests need the in-flight window to type new text.
        if replyDelayNanoseconds > 0 { try? await Task.sleep(nanoseconds: replyDelayNanoseconds) }
        if let replyError { throw replyError }
        return InMailMessage(id: replyMessageID, subject: nil, body: body, sender: MessagingFixtures.me, createdAt: replyCreatedAt ?? Date(), isOwn: true)
    }

    var mailIdentityResult: InMailMailIdentity?
    var mailIdentityError: Error?
    var mailIdentityCalls = 0
    var mailIdentityDelayNanoseconds: UInt64 = 0

    func mailIdentity() async throws -> InMailMailIdentity? {
        mailIdentityCalls += 1
        if mailIdentityDelayNanoseconds > 0 { try? await Task.sleep(nanoseconds: mailIdentityDelayNanoseconds) }
        if let mailIdentityError { throw mailIdentityError }
        return mailIdentityResult
    }

    func folders() async throws -> InMailFolderList {
        if let foldersError { throw foldersError }
        return folderList
    }

    func createFolder(name: String, parentId: InMailFolderID?, colour: String?) async throws -> InMailFolder {
        if let foldersError { throw foldersError }
        createdFolderNames.append(name)
        let folder = InMailFolder(
            id: "folder-\(name.lowercased())", name: name, parentId: parentId, colour: colour,
            counts: InMailFolderCounts(), createdAt: Date(), updatedAt: Date()
        )
        folderList.folders.append(folder)
        return folder
    }

    func updateFolder(_ id: InMailFolderID, name: String?, parentId: InMailFolderParentChange, colour: String?) async throws -> InMailFolder {
        if let foldersError { throw foldersError }
        guard let index = folderList.folders.firstIndex(where: { $0.id == id }) else { throw APIError.invalidResponse }
        let current = folderList.folders[index]
        let updated = InMailFolder(
            id: current.id,
            name: name ?? current.name,
            parentId: {
                switch parentId {
                case .unchanged: return current.parentId
                case .topLevel: return nil
                case .folder(let parent): return parent
                }
            }(),
            colour: colour ?? current.colour,
            counts: current.counts,
            createdAt: current.createdAt,
            updatedAt: Date()
        )
        folderList.folders[index] = updated
        return updated
    }

    func deleteFolder(_ id: InMailFolderID) async throws -> Int {
        if let foldersError { throw foldersError }
        deletedFolderIDs.append(id)
        folderList.folders.removeAll { $0.id == id }
        return 0
    }

    func move(thread id: InMailThreadID, to folder: InMailFolderFilter, category: InMailCategory?) async throws -> InMailThreadFolderState {
        if let foldersError { throw foldersError }
        lastMove = (thread: id, folder: folder, category: category)
        // Mirror the server (service.ts moveThread): inmail_trashed_at is
        // stamped only when the destination is trash.
        let trashedAt: Date? = {
            if case .system(.trash) = folder { return Date() }
            return nil
        }()
        return InMailThreadFolderState(id: id, folder: folder.queryValue, category: category, important: false, trashedAt: trashedAt)
    }

    func setImportant(thread id: InMailThreadID, important: Bool) async throws -> Bool {
        if let foldersError { throw foldersError }
        lastImportant = (thread: id, important: important)
        return important
    }

    func markRead(thread id: InMailThreadID) async throws {
        markedReadThreadIDs.append(id)
    }

    func markUnread(thread id: InMailThreadID, unread: Bool) async throws -> Bool {
        lastUnread = (thread: id, unread: unread)
        return unread
    }
}

@MainActor
/// The reply POST carries the attempt's Idempotency-Key exactly: the
/// repository mints nothing, so a retry of one attempt repeats its key
/// and a new attempt differs. Header only - internal server dedupe is
/// the pending server prerequisite, not claimed here.
final class InMailReplyIdempotencyTests: XCTestCase {
    private final class KeyCaptureProtocol: URLProtocol, @unchecked Sendable {
        nonisolated(unsafe) static var handler: ((URLRequest) -> (Int, String))?
        nonisolated(unsafe) static var capturedKeys: [String] = []
        nonisolated(unsafe) static var capturedPaths: [String] = []

        override class func canInit(with request: URLRequest) -> Bool { true }
        override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

        override func startLoading() {
            guard let handler = Self.handler else {
                client?.urlProtocol(self, didFailWithError: URLError(.badURL))
                return
            }
            if let key = request.value(forHTTPHeaderField: "Idempotency-Key") {
                Self.capturedKeys.append(key)
            }
            Self.capturedPaths.append("\(request.httpMethod ?? "") \(request.url?.path ?? "")")
            let (status, body) = handler(request)
            let response = HTTPURLResponse(
                url: request.url!, statusCode: status, httpVersion: nil,
                headerFields: ["Content-Type": "application/json"]
            )!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: Data(body.utf8))
            client?.urlProtocolDidFinishLoading(self)
        }

        override func stopLoading() {}
    }

    private static func tokens(_ n: Int) -> String {
        let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let access = f.string(from: Date().addingTimeInterval(15 * 60))
        let refresh = f.string(from: Date().addingTimeInterval(30 * 86_400))
        return #"{"ok":true,"data":{"accessToken":"access-\#(n)","refreshToken":"refresh-\#(n)","sessionId":"s","accessExpiresAt":"\#(access)","refreshExpiresAt":"\#(refresh)"}}"#
    }

    private func makeClient() -> GreenfieldClient {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [KeyCaptureProtocol.self]
        KeyCaptureProtocol.handler = { request in
            switch (request.httpMethod ?? "", request.url?.path ?? "") {
            case ("POST", "/v1/sessions"):
                return (201, Self.tokens(1))
            case ("GET", "/v1/accounts/me"):
                return (200, #"{"ok":true,"data":{"accountId":"acct-1","primaryHandle":"me","status":"active"}}"#)
            case ("POST", "/v1/in-mail/t1/replies"):
                let posted = ((try? JSONSerialization.jsonObject(with: request.httpBody ?? Data()) as? [String: Any])?["body"] as? String) ?? "Hi"
                let payload: [String: Any] = ["ok": true, "data": ["message": ["id": "m1", "body": posted]]]
                let data = (try? JSONSerialization.data(withJSONObject: payload)) ?? Data()
                return (200, String(decoding: data, as: UTF8.self))
            default:
                return (404, "{}")
            }
        }
        KeyCaptureProtocol.capturedKeys = []
        KeyCaptureProtocol.capturedPaths = []
        return GreenfieldClient(
            baseURL: URL(string: "https://reply-key-test-\(UUID().uuidString.prefix(8)).modula.test")!,
            transport: URLSession(configuration: config)
        )
    }

    override func tearDown() {
        KeyCaptureProtocol.handler = nil
        KeyCaptureProtocol.capturedKeys = []
        KeyCaptureProtocol.capturedPaths = []
        super.tearDown()
    }

    func testReplyPostCarriesOneIdempotencyKeyPerSubmit() async throws {
        let client = makeClient()
        _ = try await client.signIn(email: "a@b.c", password: "pw")
        let repository = GreenfieldInMailRepository(client: client)
        let attemptKey = UUID().uuidString
        let first = try await repository.reply(thread: "t1", body: "Hi", idempotencyKey: attemptKey)
        XCTAssertEqual(first.body, "Hi")
        // Retry of the same attempt: the repository must not mint a new key.
        let retry = try await repository.reply(thread: "t1", body: "Hi", idempotencyKey: attemptKey)
        XCTAssertEqual(retry.body, "Hi")
        let otherKey = UUID().uuidString
        _ = try await repository.reply(thread: "t1", body: "Hi again", idempotencyKey: otherKey)
        XCTAssertEqual(KeyCaptureProtocol.capturedKeys, [attemptKey, attemptKey, otherKey],
                       "got paths: \(KeyCaptureProtocol.capturedPaths)")
        XCTAssertEqual(KeyCaptureProtocol.capturedPaths.filter { $0 == "POST /v1/in-mail/t1/replies" }.count, 3)
    }
}

@MainActor
final class StoryDomainTests: XCTestCase {
    func testGroupingSeenUnseenAndExpiry() {
        let groups = StoryGrouping.groups(from: [StoryFixtures.unseen, StoryFixtures.seen, StoryFixtures.own])
        XCTAssertEqual(groups.count, 3)
        XCTAssertEqual(groups.first { $0.author.id == MessagingFixtures.sophia.id }?.ring, .unseen)
        XCTAssertEqual(groups.first { $0.author.id == MessagingFixtures.marcus.id }?.ring, .seen)
        XCTAssertEqual(groups.first { $0.isOwn }?.ring, .own)
        XCTAssertNotNil(StoryFixtures.unseen.expiresAt)
    }

    func testProgressPauseResumeAndAdvance() {
        let engine = StoryProgressEngine(durations: [1, 1])
        XCTAssertEqual(engine.tick(0.5), .none)
        XCTAssertEqual(engine.progress, 0.5, accuracy: 0.001)
        engine.pause()
        XCTAssertEqual(engine.tick(0.5), .none)
        XCTAssertEqual(engine.progress, 0.5, accuracy: 0.001)
        engine.resume()
        XCTAssertEqual(engine.tick(0.5), .advanced)
        XCTAssertEqual(engine.index, 1)
        engine.isAppActive = false
        let pausedAt = engine.progress
        XCTAssertEqual(engine.tick(1), .none)
        XCTAssertEqual(engine.progress, pausedAt, accuracy: 0.001)
        engine.isAppActive = true
        XCTAssertEqual(engine.next(), .finished)
    }

    func testStoryRouteDoesNotInventIdentifiers() {
        XCTAssertNil(RouteParser.parse("/stories/ "))
        XCTAssertEqual(RouteParser.parse("/stories/create"), .stories(.create))
        XCTAssertNotEqual(RouteParser.parse("/stories/create"), .stories(.story("create")))
    }

    func testRailDecoderUsesGreenfieldDTO() {
        let value: JSONValue = .object([
            "items": .array([
                .object([
                    "groupId": .string("add:actor-1"),
                    "ownerActorId": .string("actor-1"),
                    "ownerProfileId": .string("profile-1"),
                    "displayName": .string("Andrei"),
                    "handle": .string("modula_orgggg"),
                    "avatarUrl": .string("https://api.modula.digital/v1/media/profiles/a.jpg"),
                    "ringState": .string("owner"),
                    "itemCount": .number(0),
                    "unviewedCount": .number(0),
                    "isOwner": .bool(true)
                ]),
                .object([
                    "groupId": .string("group-2"),
                    "ownerProfileId": .string("profile-2"),
                    "displayName": .string("Sophia"),
                    "handle": .string("sophia"),
                    "ringState": .string("unviewed"),
                    "itemCount": .number(2),
                    "isOwner": .bool(false)
                ])
            ])
        ])
        let groups = StoryPayloadDecoder.rail(from: value)
        XCTAssertEqual(groups.count, 2)
        XCTAssertTrue(groups[0].isComposerPlaceholder)
        XCTAssertEqual(groups[0].ring, .own)
        XCTAssertEqual(groups[1].id, "group-2")
        XCTAssertEqual(groups[1].ring, .unseen)
        XCTAssertEqual(groups[1].author.displayName, "Sophia")
    }

    func testGroupDecoderUsesItemIdsAndMediaUrl() {
        let value: JSONValue = .object([
            "groupId": .string("group-2"),
            "displayName": .string("Sophia"),
            "handle": .string("sophia"),
            "isOwner": .bool(false),
            "items": .array([
                .object([
                    "itemId": .string("item-1"),
                    "mediaKind": .string("image"),
                    "mediaUrl": .string("https://api.modula.digital/v1/media/stories/item-1.jpg"),
                    "caption": .string("Hello"),
                    "viewed": .bool(false),
                    "createdAt": .string("2026-09-20T19:00:00.000Z")
                ])
            ])
        ])
        let group = StoryPayloadDecoder.group(value)
        XCTAssertEqual(group?.id, "group-2")
        XCTAssertEqual(group?.items.first?.id, "item-1")
        XCTAssertEqual(group?.items.first?.kind, .image)
        XCTAssertEqual(group?.items.first?.text, "Hello")
        XCTAssertEqual(group?.items.first?.media?.url?.lastPathComponent, "item-1.jpg")
        XCTAssertFalse(group?.items.first?.seen ?? true)
    }

    /// Prod regression: `GET /v1/stories/rail` returns the owner's real group as a summary
    /// (`itemCount` > 0, no `items`). It must not be mistaken for the "add:" composer tile.
    func testOwnRailSummaryWithItemsIsALiveStoryNotTheComposer() {
        let value: JSONValue = .object(["items": .array([.object([
            "groupId": .string("66ca2bf3-edfc-4c14-9ab6-307401d8ea47"),
            "ownerActorId": .string("actor-1"),
            "ownerProfileId": .string("profile-1"),
            "displayName": .string("Andrei"),
            "handle": .string("modula_orgggg"),
            "ringState": .string("owner"),
            "itemCount": .number(4),
            "unviewedCount": .number(4),
            "expiresAt": .string("2026-10-02T12:43:59.850Z"),
            "isOwner": .bool(true)
        ])])])
        let own = StoryPayloadDecoder.rail(from: value)[0]
        XCTAssertTrue(own.isOwn)
        XCTAssertEqual(own.itemCount, 4)
        XCTAssertTrue(own.hasStories)
        XCTAssertFalse(own.isComposerPlaceholder, "A posted story must open the viewer, not the composer")
        XCTAssertTrue(own.needsHydration)
    }

    func testStoryInsightRemainingUsesExpiryOnly() {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        XCTAssertNil(StoryInsightFacts.remaining(until: nil, now: now))
        XCTAssertEqual(StoryInsightFacts.remaining(until: now.addingTimeInterval(3 * 3600), now: now), "3 hours remaining")
        XCTAssertEqual(StoryInsightFacts.remaining(until: now.addingTimeInterval(60), now: now), "1 minute remaining")
        XCTAssertEqual(StoryInsightFacts.remaining(until: now.addingTimeInterval(-10), now: now), "This story has expired")
    }

    /// The exact envelope shape `POST /v1/stories` returns (201, `ok/data/meta`, null fields).
    func testCreateResponseEnvelopeDecodesToOwnGroup() throws {
        let body = """
        {"ok":true,"data":{"groupId":"g-1","ownerActorId":"actor-1","ownerProfileId":"profile-1",
        "displayName":"Andrei","handle":"modula_orgggg","avatarUrl":null,"visibility":"public",
        "expiresAt":"2026-10-02T12:43:59.850Z","isOwner":true,"items":[
        {"itemId":"i-1","groupId":"g-1","mediaKind":"image","mediaUrl":"https://api.modula.digital/v1/media/stories/i-1.jpg",
        "caption":null,"status":"ready","durationMs":5000,"viewed":false,"createdAt":"2026-10-01T12:42:32.745Z"},
        {"itemId":"i-2","groupId":"g-1","mediaKind":"image","mediaUrl":"https://api.modula.digital/v1/media/stories/i-2.jpg",
        "caption":"Hi","status":"ready","durationMs":5000,"viewed":false,"createdAt":"2026-10-01T12:43:59.850Z"}]},
        "meta":{"requestId":"req-1","serverTime":"2026-10-01T12:43:59.900Z"}}
        """
        let url = try XCTUnwrap(URL(string: "https://api.modula.digital/v1/stories"))
        let response = try XCTUnwrap(HTTPURLResponse(url: url, statusCode: 201, httpVersion: nil, headerFields: ["Content-Type": "application/json"]))
        let value: JSONValue = try GreenfieldClient.decodeEnvelope(Data(body.utf8), response: response, method: "POST", path: "/v1/stories")
        let group = try XCTUnwrap(StoryPayloadDecoder.group(value))
        XCTAssertEqual(group.id, "g-1")
        XCTAssertTrue(group.isOwn)
        XCTAssertEqual(group.items.map(\.id), ["i-1", "i-2"])
        XCTAssertEqual(group.items.first?.media?.url?.host, "api.modula.digital")
        XCTAssertNil(group.items.first?.text)
        XCTAssertFalse(group.isComposerPlaceholder)
        XCTAssertFalse(group.needsHydration)
    }

    /// After Share the store holds the full group; the follow-up rail refresh must keep it.
    func testRailRefreshKeepsPublishedItemsAndRehydratesWhenCountGrows() {
        let me = ConversationParticipant(id: "profile-1", handle: "me", displayName: "Me", avatarURL: nil)
        let item = StoryItem(id: "i-1", author: me, createdAt: Date(), expiresAt: nil, kind: .image, media: nil,
                             text: nil, background: nil, seen: false, isOwn: true, viewerCount: nil)
        let published = StoryGroup(id: "g-1", author: me, items: [item], isOwn: true, reportedRing: .own, itemCount: 1)
        let summary = StoryGroup(id: "g-1", author: me, items: [], isOwn: true, reportedRing: .own, itemCount: 1)

        let merged = StoryStore.merge(rail: [summary], previous: [published])
        XCTAssertEqual(merged.first?.items.map(\.id), ["i-1"])
        XCTAssertFalse(merged.first?.isComposerPlaceholder ?? true)
        XCTAssertFalse(merged.first?.needsHydration ?? true)

        var grown = summary
        grown.itemCount = 2
        let refreshed = StoryStore.merge(rail: [grown], previous: [published])
        XCTAssertTrue(refreshed.first?.items.isEmpty ?? false, "Stale items are dropped when the rail reports more")
        XCTAssertTrue(refreshed.first?.needsHydration ?? false)
        XCTAssertFalse(refreshed.first?.isComposerPlaceholder ?? true)

        let placeholder = StoryGroup(id: "add:actor-1", author: me, items: [], isOwn: true, reportedRing: .own, itemCount: 0)
        XCTAssertTrue(StoryStore.merge(rail: [placeholder], previous: [published]).first?.isComposerPlaceholder ?? false)
    }
}

@MainActor
final class ReelDomainTests: XCTestCase {
    func testCanonicalVideoPostPowersReelPlaybackAndEngagement() throws {
        let payload: JSONValue = .object(["post": .object([
            "id": .string("video-post"), "createdAt": .string("2026-09-30T12:00:00Z"),
            "author": .object(["id": .string("author"), "handle": .string("author"), "displayName": .string("Author")]),
            "kind": .string("media"), "text": .string("A real video #modula"), "saved": .bool(true),
            "content": .array([.object([
                "id": .string("block"), "type": .string("video"), "order": .number(0),
                "attachment": .object([
                    "id": .string("attachment"), "kind": .string("video"), "status": .string("ready"),
                    "mimeType": .string("video/mp4"), "filename": .string("video.mp4"),
                    "originalURL": .string("https://api.modula.digital/v1/attachments/attachment/content"),
                    "duration": .number(12)
                ])
            ])])
        ])])
        let reel = try XCTUnwrap(ReelPayloadDecoder.reel(payload))
        XCTAssertEqual(reel.postID, "video-post")
        XCTAssertEqual(reel.attachment?.id, "attachment")
        XCTAssertEqual(reel.attachment?.mimeType, "video/mp4")
        XCTAssertTrue(reel.media?.canPlayVideo == true)
        XCTAssertTrue(reel.asSocialPost().saved)
        XCTAssertEqual(reel.asSocialPost().media.first?.duration, 12)
    }

    func testSeedDecodingWithoutFakeVideo() {
        let payload: JSONValue = .object([
            "reels": .array([
                .object([
                    "id": .string("reel-1"),
                    "author": .string("Sophia"),
                    "caption": .string("Hello"),
                    "colour": .string("#369CAA"),
                    "liked": .bool(true),
                    "likeCount": .number(4),
                    "replyCount": .number(1)
                ])
            ])
        ])
        let page = ReelPayloadDecoder.page(from: payload)
        XCTAssertEqual(page.items.count, 1)
        XCTAssertEqual(page.items[0].caption, "Hello")
        XCTAssertNil(page.items[0].media?.url)
        XCTAssertNil(page.items[0].audio)
        XCTAssertTrue(page.items[0].engagement.liked)
        let post = page.items[0].asSocialPost()
        XCTAssertEqual(post.id, "reel-1")
        XCTAssertEqual(post.likeCount, 4)
    }

    func testActivePlaybackOwnershipAndRestoration() {
        let store = ReelStore(client: GreenfieldClient(baseURL: URL(string: "https://api.modula.digital")))
        #if DEBUG
        store.installDebugReels([
            ReelFixtures.preview,
            Reel(
                id: "reel-2",
                postID: "post-2",
                creator: SocialAuthor(id: "m", handle: "marcus", displayName: "Marcus", avatarURL: nil),
                media: nil,
                caption: "Two",
                audio: nil,
                posterColor: "#000000",
                engagement: PostEngagement(
                    liked: false, saved: false, reposted: false, viewerReaction: nil,
                    likeCount: 0, replyCount: 0, repostCount: 0, quoteCount: 0, reactionCount: 0
                ),
                createdAt: Date()
            )
        ])
        XCTAssertEqual(store.activeID, "reel-preview")
        store.activate("reel-2")
        XCTAssertEqual(store.activeID, "reel-2")
        XCTAssertEqual(store.restoredID, "reel-2")
        XCTAssertEqual(store.index(of: "reel-2"), 1)
        #endif
        XCTAssertTrue(ReelBackendCapabilities.production.seedList)
        XCTAssertTrue(ReelBackendCapabilities.production.videoPlayback)
        XCTAssertFalse(ReelBackendCapabilities.production.audioAttribution)
    }

    /// Account switch: reset drops the previous account's reel feed,
    /// playback position and pending remix handoff, returning the store
    /// to its initial state.
    func testReelResetForAccountChangeClearsFeed() {
        let store = ReelStore(client: GreenfieldClient(baseURL: URL(string: "https://api.modula.digital")))
        #if DEBUG
        store.installDebugReels([ReelFixtures.preview])
        XCTAssertFalse(store.items.isEmpty)
        XCTAssertNotNil(store.activeID)
        store.noteRemixHandoff(draftID: "draft-a")
        XCTAssertEqual(store.pendingRemixDraftID, "draft-a")
        store.resetForAccountChange()
        XCTAssertTrue(store.items.isEmpty)
        XCTAssertEqual(store.loadState, .idle)
        XCTAssertNil(store.activeID)
        XCTAssertNil(store.restoredID)
        XCTAssertNil(store.pendingRemixDraftID)
        #endif
    }

    /// Account switch: AudioRoomStore reset returns the store to its
    /// initial state — no current room, no lists, no preview, no actor
    /// id — so the next account never lands inside the previous
    /// account's audio room. (In-room teardown past this surface — poll
    /// task, signalling, server leave — needs a live session and is
    /// covered by the Mac compile-check / device pass, not this unit test.)
    func testAudioRoomResetForAccountChangeReturnsToInitialState() {
        let store = AudioRoomStore(client: GreenfieldClient(baseURL: URL(string: "https://example.invalid")))
        store.resetForAccountChange()
        XCTAssertNil(store.currentRoom)
        XCTAssertFalse(store.isInRoom)
        XCTAssertTrue(store.liveRooms.isEmpty)
        XCTAssertTrue(store.scheduledRooms.isEmpty)
        XCTAssertNil(store.previewRoom)
        XCTAssertNil(store.myActorID)
        XCTAssertFalse(store.handRaised)
        XCTAssertFalse(store.isMuted)
        XCTAssertFalse(store.isSpeakerOn)
        XCTAssertNil(store.errorMessage)
    }

    func testDiscoverDashboardDecodesReelsWithoutFabricatingFeed() {
        let payload: JSONValue = .object([
            "suggestedProfiles": .array([]),
            "trendingTopics": .array([]),
            "featuredModules": .array([]),
            "media": .array([]),
            "reels": .array([
                .object(["id": .string("r1"), "caption": .string("Seed"), "colour": .string("#111")])
            ])
        ])
        let dash = DiscoverPayloadDecoder.dashboard(from: payload)
        XCTAssertEqual(dash.reels.count, 1)
        XCTAssertEqual(dash.reels[0].id, "r1")
    }
}

final class ProfileCustomizationTests: XCTestCase {
    func testHeadlineLanguagesAndAccentDecode() {
        let payload: JSONValue = .object([
            "id": .string("p1"),
            "handle": .string("ada"),
            "displayName": .string("Ada"),
            "bio": .string("Notes"),
            "headline": .string("Founder of Modula"),
            "languages": .array([.string("English"), .string("Romanian")]),
            "presentation": .object(["accent": .string("violet")]),
            "location": .object(["label": .string("United Kingdom"), "visibility": .string("public")]),
            "email": .string("hidden@example.com"),
            "links": .array([
                .object([
                    "id": .string("l1"),
                    "label": .string("Site"),
                    "url": .string("https://modula.digital"),
                    "visibility": .string("public")
                ]),
                .object([
                    "id": .string("l2"),
                    "label": .string("Private"),
                    "url": .string("https://secret.example"),
                    "visibility": .string("private")
                ])
            ])
        ])
        let profile = ProfilePayloadDecoder.profile(from: payload)
        XCTAssertEqual(profile?.headline, "Founder of Modula")
        XCTAssertEqual(profile?.languages, ["English", "Romanian"])
        XCTAssertEqual(profile?.presentation.accent, .violet)
        XCTAssertTrue(ProfileFieldPrivacy.blockedKeys.contains("email"))
        let visitor = profile?.visitorVisible
        XCTAssertEqual(visitor?.publicLinks.count, 1)
        XCTAssertFalse(visitor?.links.contains(where: { $0.visibility == .private }) ?? true)
    }

    func testEditDraftIncludesPresentationWithoutClaimingWrites() {
        let profile = ModulaProfile(
            id: "p1",
            handle: "ada",
            displayName: "Ada",
            kind: "person",
            avatarURL: nil,
            coverURL: nil,
            coverColour: nil,
            bio: "Notes",
            headline: "Founder of Modula",
            pronouns: nil,
            location: nil,
            website: nil,
            languages: ["English"],
            presentation: ProfilePresentation(accent: .violet, featuredModuleIDs: ["digital.modula.vault-notes"], featuredLinkIDs: []),
            coverFocalPoint: CoverFocalPoint(x: 0.4, y: 0.6),
            followerCount: 0,
            followingCount: 0,
            moduleCount: 0,
            postCount: 0,
            joinedAt: nil,
            focusStatus: nil,
            identityClaims: [],
            links: [],
            featuredModuleIds: ["digital.modula.vault-notes"],
            isFollowing: false,
            followsViewer: false,
            version: 3,
            visibility: .public
        )
        let draft = ProfileEditDraft.from(profile)
        XCTAssertEqual(draft.headline, "Founder of Modula")
        XCTAssertEqual(draft.accent, .violet)
        XCTAssertEqual(draft.featuredModuleIDs, ["digital.modula.vault-notes"])
        XCTAssertFalse(ProfileCustomizationCapabilities.production.accentWritable)
        XCTAssertFalse(ProfileCustomizationCapabilities.production.featuredModulesWritable)
    }

    func testAppAccentAndProfileAccentRemainDistinct() {
        XCTAssertEqual(AppearanceStore.Accent.violet.hex, ProfileAccent.violet.hex)
        XCTAssertEqual(ProfileAccent.violet.title, "Violet")
    }
}

final class MediaPipelineTests: XCTestCase {
    func testMediaResourceDecoding() {
        let value: JSONValue = .object([
            "id": .string("m1"),
            "kind": .string("video"),
            "url": .string("https://cdn.example/a.mp4"),
            "posterUrl": .string("https://cdn.example/a.jpg"),
            "duration": .number(12),
            "width": .number(1080),
            "height": .number(1920)
        ])
        let media = MediaPayloadDecoder.resource(from: value, fallbackID: "m1")
        XCTAssertEqual(media?.kind, .video)
        XCTAssertTrue(media?.canPlayVideo == true)
        XCTAssertEqual(media?.duration, 12)
        XCTAssertEqual(media?.dimensions?.width, 1080)
    }
}

final class MessagingCapabilityHonestyTests: XCTestCase {
    func testProductionCapabilitiesMatchLiveVPSRoutes() {
        // Live since backend migration 075_greenfield_messaging.
        XCTAssertTrue(MessagingBackendCapabilities.production.listConversations)
        XCTAssertTrue(MessagingBackendCapabilities.production.send)
        XCTAssertTrue(MessagingBackendCapabilities.production.messageRequests)
        XCTAssertTrue(MessagingBackendCapabilities.production.readReceipts)
        XCTAssertTrue(InMailBackendCapabilities.production.list)
        XCTAssertTrue(InMailBackendCapabilities.production.reply)
        // Still not implemented server-side.
        XCTAssertFalse(MessagingBackendCapabilities.production.realtime)
        XCTAssertFalse(MessagingBackendCapabilities.production.attachments)
        XCTAssertFalse(MessagingBackendCapabilities.production.typing)
        // Migration 089 is not on production yet — v3 flags stay off until probeV3 succeeds.
        XCTAssertFalse(MessagingBackendCapabilities.production.groups)
        XCTAssertFalse(MessagingBackendCapabilities.production.mentions)
        XCTAssertFalse(MessagingBackendCapabilities.production.voiceNotes)
        XCTAssertFalse(MessagingBackendCapabilities.production.photoVideo)
        XCTAssertFalse(MessagingBackendCapabilities.production.reactionDetails)
        XCTAssertFalse(MessagingBackendCapabilities.production.groupReadReceipts)
        XCTAssertFalse(MessagingBackendCapabilities.production.historySearch)
        XCTAssertFalse(MessagingBackendCapabilities.production.presence)
        XCTAssertFalse(MessagingBackendCapabilities.production.privacyControls)
        XCTAssertFalse(MessagingBackendCapabilities.production.idempotentSend)
        XCTAssertFalse(MessagingBackendCapabilities.production.notificationReply)
        XCTAssertFalse(MessagingBackendCapabilities.production.notificationMarkRead)
        XCTAssertFalse(InMailBackendCapabilities.production.privacySettings)
        XCTAssertFalse(InMailBackendCapabilities.production.serverSearch)
        XCTAssertTrue(StoryBackendCapabilities.production.list)
        XCTAssertTrue(StoryBackendCapabilities.production.create)
        XCTAssertTrue(ReelBackendCapabilities.production.seedList)
        XCTAssertFalse(ReelBackendCapabilities.production.rankedFeed)
    }
}

// MARK: - Story upload budget and non-JSON HTTP errors

private final class StubHTTPProtocol: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var status = 200
    nonisolated(unsafe) static var contentType = "application/json"
    nonisolated(unsafe) static var body = Data()

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let response = HTTPURLResponse(
            url: request.url!, statusCode: Self.status, httpVersion: "HTTP/1.1",
            headerFields: ["Content-Type": Self.contentType]
        )!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Self.body)
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

final class GreenfieldNonJSONErrorTests: XCTestCase {
    private let nginx413 = Data("""
    <html>
    <head><title>413 Request Entity Too Large</title></head>
    <body>
    <center><h1>413 Request Entity Too Large</h1></center>
    <hr><center>nginx</center>
    </body>
    </html>
    """.utf8)

    private func response(_ status: Int, type: String = "text/html; charset=utf-8") -> HTTPURLResponse {
        HTTPURLResponse(url: URL(string: "https://native-n1.modula.digital/v1/stories")!, statusCode: status,
                        httpVersion: "HTTP/1.1", headerFields: ["Content-Type": type])!
    }

    func testNginxHTML413MapsToPayloadTooLarge() {
        XCTAssertThrowsError(
            try GreenfieldClient.decodeEnvelope(nginx413, response: response(413), method: "POST", path: "/v1/stories") as JSONValue
        ) { error in
            XCTAssertEqual(error as? APIError, .rejected(413, "PAYLOAD_TOO_LARGE"))
            XCTAssertEqual((error as? APIError)?.userFacingMessage, "That file is too large to upload. Try a smaller photo.")
        }
    }

    func testHTML5xxMapsToServerUnavailable() {
        for status in [500, 502, 503, 504] {
            XCTAssertThrowsError(
                try GreenfieldClient.decodeEnvelope(Data("<html>Bad Gateway</html>".utf8), response: response(status),
                                                    method: "GET", path: "/v1/stories/rail") as JSONValue
            ) { error in
                XCTAssertEqual(error as? APIError, .rejected(status, "SERVER_UNAVAILABLE"))
                XCTAssertEqual((error as? APIError)?.userFacingMessage, "Modula is having trouble right now. Try again in a moment.")
            }
        }
    }

    func testNonJSON429AndOtherStatuses() {
        XCTAssertEqual(GreenfieldClient.nonEnvelopeError(status: 429), .rejected(429, "RATE_LIMITED"))
        XCTAssertEqual(GreenfieldClient.nonEnvelopeError(status: 200), .invalidResponse)
        // A non-envelope 404 is a missing route, not a missing resource
        // and not an unreadable answer (Handles review, 2026-12-11).
        XCTAssertEqual(GreenfieldClient.nonEnvelopeError(status: 404), .routeNotFound)
    }

    func testJSONEnvelopeErrorsKeepServerCode() {
        let body = Data(#"{"ok":false,"error":{"code":"VALIDATION_FAILED","message":"x"}}"#.utf8)
        XCTAssertThrowsError(
            try GreenfieldClient.decodeEnvelope(body, response: response(400, type: "application/json"),
                                                method: "POST", path: "/v1/stories") as JSONValue
        ) { error in
            XCTAssertEqual(error as? APIError, .rejected(400, "VALIDATION_FAILED"))
        }
        let json5xx = Data(#"{"ok":false,"error":{"code":"SERVER_ERROR"}}"#.utf8)
        XCTAssertEqual(
            APIError.rejected(500, "SERVER_ERROR").userFacingMessage,
            "Modula is having trouble right now. Try again in a moment."
        )
        XCTAssertThrowsError(
            try GreenfieldClient.decodeEnvelope(json5xx, response: response(500, type: "application/json"),
                                                method: "POST", path: "/v1/stories") as JSONValue
        )
    }

    func testClientSurfacesProxy413AsAPIError() async {
        StubHTTPProtocol.status = 413
        StubHTTPProtocol.contentType = "text/html"
        StubHTTPProtocol.body = nginx413
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubHTTPProtocol.self]
        let client = GreenfieldClient(baseURL: URL(string: "https://stub.modula.invalid"), transport: URLSession(configuration: configuration))
        do {
            _ = try await client.publicJSON("POST", path: "/v1/stories", body: .object([:]))
            XCTFail("Expected a 413 rejection")
        } catch {
            XCTAssertEqual(error as? APIError, .rejected(413, "PAYLOAD_TOO_LARGE"))
        }
    }
}

final class StoryUploadBudgetTests: XCTestCase {
    func testBudgetDerivesFromSingleBodyConstantUnderServerLimit() {
        XCTAssertEqual(StoryUploadBudget.maximumBodyBytes, 20_000_000)
        XCTAssertLessThan(StoryUploadBudget.maximumBodyBytes, 25 * 1_048_576, "server JSON/edge body limit")
        let budget = StoryUploadBudget.imageByteBudget(captionByteCount: 0)
        XCTAssertGreaterThan(budget, 14_000_000)
        XCTAssertLessThan(Double(budget) * 4 / 3 * 1.02, Double(StoryUploadBudget.maximumBodyBytes))
        XCTAssertLessThan(StoryUploadBudget.imageByteBudget(captionByteCount: 2_000), budget)
        XCTAssertEqual(StoryUploadBudget.targetLongEdge, 3072)
        XCTAssertEqual(StoryUploadBudget.minimumLongEdge, 3072)
        XCTAssertEqual(StoryUploadBudget.preferredQuality, 0.9)
        XCTAssertEqual(StoryUploadBudget.requestTimeout, 120)
    }

    func testLargePreparedPhotoKeepsFullScreenResolutionWithinBudget() async throws {
        let source = try XCTUnwrap(StoryUITestPhoto.detailedJPEG())
        let prepared = try MediaPreparation.jpegStrippingMetadataSync(
            source, maxPixel: StoryUploadBudget.targetLongEdge, quality: StoryUploadBudget.preferredQuality
        )
        XCTAssertEqual(max(prepared.width, prepared.height), 3072)
        XCTAssertGreaterThan(prepared.data.count, 1_048_576, "fixture must exceed the old 1 MiB proxy limit")

        let body = try await StoryBackendRepository.uploadableBody(image: prepared, caption: "Golden hour", visibility: "public")
        let encoded = try JSONEncoder().encode(body)
        XCTAssertLessThanOrEqual(encoded.count, StoryUploadBudget.maximumBodyBytes)
        XCTAssertEqual(body["contentType"]?.string, "image/jpeg")
        XCTAssertEqual(body["caption"]?.string, "Golden hour")
        let data = try XCTUnwrap(body["base64"]?.string.flatMap { Data(base64Encoded: $0) })
        let decoded = try XCTUnwrap(CGImageSourceCreateWithData(data as CFData, nil))
        let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(decoded, 0, nil))
        XCTAssertEqual(max(image.width, image.height), 3072, "full-screen long edge is kept")
        XCTAssertEqual(data, prepared.data, "q0.9 3072px fits the budget, so it is sent unchanged")
        XCTAssertEqual(body["width"]?.number, Double(image.width))
        XCTAssertEqual(body["height"]?.number, Double(image.height))
        XCTAssertNil((CGImageSourceCopyPropertiesAtIndex(decoded, 0, nil) as? [CFString: Any])?[kCGImagePropertyGPSDictionary])
        print("story-fit prepared=\(prepared.data.count)B \(prepared.width)x\(prepared.height) sent=\(data.count)B \(image.width)x\(image.height) body=\(encoded.count)B")
    }

    func testQualityStepsDownBeforeResolution() throws {
        let source = try XCTUnwrap(StoryUITestPhoto.detailedJPEG())
        let full = try MediaPreparation.jpegFittingSync(source, maxBytes: .max)
        XCTAssertEqual(max(full.width, full.height), 3072)
        // A budget just under the q0.9 size must be met at 3072px by lowering quality.
        let fitted = try MediaPreparation.jpegFittingSync(source, maxBytes: full.data.count - 1)
        XCTAssertEqual(max(fitted.width, fitted.height), 3072)
        XCTAssertLessThan(fitted.data.count, full.data.count)
        // Only when 3072px at the lowest quality can't fit does resolution drop.
        let squeezed = try MediaPreparation.jpegFittingSync(source, maxBytes: 1_500_000)
        XCTAssertLessThan(max(squeezed.width, squeezed.height), 3072)
        XCTAssertLessThanOrEqual(squeezed.data.count, 1_500_000)
    }

    func testSmallPhotoIsSentUnchanged() async throws {
        let small = try MediaPreparation.jpegStrippingMetadataSync(
            try XCTUnwrap(StoryUITestPhoto.detailedJPEG(width: 200, height: 300)), maxPixel: 3072, quality: 0.9
        )
        let body = try await StoryBackendRepository.uploadableBody(image: small, caption: "  ", visibility: "followers")
        XCTAssertEqual(body["base64"]?.string, small.data.base64EncodedString())
        XCTAssertNil(body["caption"])
        XCTAssertEqual(body["visibility"]?.string, "followers")
    }

    func testFittingReportsImpossibleBudget() throws {
        let source = try XCTUnwrap(StoryUITestPhoto.detailedJPEG(width: 1200, height: 1600))
        XCTAssertThrowsError(try MediaPreparation.jpegFittingSync(source, maxBytes: 2_000)) { error in
            XCTAssertEqual(error as? MediaPreparationError, .exceedsByteBudget)
        }
        let fitted = try MediaPreparation.jpegFittingSync(source, maxBytes: 1_500_000)
        XCTAssertLessThanOrEqual(fitted.data.count, 1_500_000)
        XCTAssertEqual(max(fitted.width, fitted.height), 1600, "never upscales")
    }
}

// MARK: - Session recovery (prod: POST /v1/stories → 401 after the session was revoked)

private final class SessionRouterProtocol: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var handler: ((URLRequest) -> (Int, String))?
    nonisolated(unsafe) static var log: [String] = []
    nonisolated(unsafe) static var refreshTokens: [String] = []

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let path = request.url?.path ?? ""
        Self.log.append("\(request.httpMethod ?? "GET") \(path) \(request.value(forHTTPHeaderField: "Authorization") ?? "-")")
        if path == "/v1/sessions/refresh", let token = Self.bodyString(request, key: "refreshToken") {
            Self.refreshTokens.append(token)
        }
        let (status, body) = Self.handler?(request) ?? (500, "{}")
        if status == 0 {
            client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
            return
        }
        let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: "HTTP/1.1",
                                       headerFields: ["Content-Type": "application/json"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}

    static func bodyString(_ request: URLRequest, key: String) -> String? {
        var data = request.httpBody ?? Data()
        if data.isEmpty, let stream = request.httpBodyStream {
            stream.open()
            defer { stream.close() }
            var buffer = [UInt8](repeating: 0, count: 4096)
            while stream.hasBytesAvailable {
                let read = stream.read(&buffer, maxLength: buffer.count)
                if read <= 0 { break }
                data.append(buffer, count: read)
            }
        }
        let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        return object?[key] as? String
    }
}

final class GreenfieldSessionRecoveryTests: XCTestCase {
    private static func tokens(_ n: Int, accessMinutes: Double = 15) -> String {
        let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let access = f.string(from: Date().addingTimeInterval(accessMinutes * 60))
        let refresh = f.string(from: Date().addingTimeInterval(30 * 86_400))
        return #"{"ok":true,"data":{"accessToken":"access-\#(n)","refreshToken":"refresh-\#(n)","sessionId":"s","accessExpiresAt":"\#(access)","refreshExpiresAt":"\#(refresh)"}}"#
    }
    private static let me = #"{"ok":true,"data":{"accountId":"acct-1","primaryHandle":"me","status":"active"}}"#
    private static let unauthorized = #"{"ok":false,"error":{"code":"UNAUTHENTICATED"}}"#

    private func makeClient(baseURL: URL? = nil) -> GreenfieldClient {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [SessionRouterProtocol.self]
        SessionRouterProtocol.log = []
        SessionRouterProtocol.refreshTokens = []
        return GreenfieldClient(baseURL: baseURL ?? URL(string: "https://session-test-\(UUID().uuidString.prefix(8)).modula.test")!,
                                transport: URLSession(configuration: config))
    }

    override func tearDown() {
        SessionRouterProtocol.handler = nil
        SessionRouterProtocol.refreshTokens = []
        super.tearDown()
    }

    func testRejectedAccessTokenRefreshesOnceAndRetries() async throws {
        let client = makeClient()
        SessionRouterProtocol.handler = { request in
            let auth = request.value(forHTTPHeaderField: "Authorization")
            switch (request.httpMethod ?? "", request.url?.path ?? "") {
            case ("POST", "/v1/sessions"): return (201, Self.tokens(1))
            case ("GET", "/v1/accounts/me"): return (200, Self.me)
            case ("POST", "/v1/sessions/refresh"): return (200, Self.tokens(2))
            case ("POST", "/v1/stories"):
                return auth == "Bearer access-2" ? (201, #"{"ok":true,"data":{"groupId":"g"}}"#) : (401, Self.unauthorized)
            default: return (404, "{}")
            }
        }
        _ = try await client.signIn(email: "a@b.c", password: "pw")
        let value = try await client.authenticatedJSON("POST", path: "/v1/stories", body: .object([:]))
        XCTAssertEqual(value["groupId"]?.string, "g")
        XCTAssertEqual(SessionRouterProtocol.log.filter { $0.hasPrefix("POST /v1/sessions/refresh") }.count, 1)
        let hasSession = await client.hasSession()
        XCTAssertTrue(hasSession)
    }

    func testRevokedSessionSignsOutAndNotifiesInsteadOfLingering() async throws {
        let client = makeClient()
        let notified = expectation(description: "session invalidated")
        await client.setSessionInvalidationHandler { notified.fulfill() }
        SessionRouterProtocol.handler = { request in
            switch (request.httpMethod ?? "", request.url?.path ?? "") {
            case ("POST", "/v1/sessions"): return (201, Self.tokens(1))
            case ("GET", "/v1/accounts/me"): return (200, Self.me)
            default: return (401, Self.unauthorized) // revoked: refresh is rejected too
            }
        }
        _ = try await client.signIn(email: "a@b.c", password: "pw")
        do {
            _ = try await client.authenticatedJSON("POST", path: "/v1/stories", body: .object([:]))
            XCTFail("expected unauthenticated")
        } catch {
            XCTAssertEqual(error as? APIError, .unauthenticated)
        }
        await fulfillment(of: [notified], timeout: 2)
        let hasSession = await client.hasSession()
        XCTAssertFalse(hasSession)
    }

    func testOfflineRefreshKeepsTheSession() async throws {
        let client = makeClient()
        var offline = false
        SessionRouterProtocol.handler = { request in
            if offline { return (0, "") }
            switch (request.httpMethod ?? "", request.url?.path ?? "") {
            case ("POST", "/v1/sessions"): return (201, Self.tokens(1, accessMinutes: 0))
            case ("GET", "/v1/accounts/me"): return (200, Self.me)
            default: return (404, "{}")
            }
        }
        _ = try await client.signIn(email: "a@b.c", password: "pw")
        offline = true
        do {
            _ = try await client.authenticatedJSON("GET", path: "/v1/stories/rail")
            XCTFail("expected a network error")
        } catch {
            XCTAssertFalse(GreenfieldClient.refreshFailureEndsSession(error))
        }
        let hasSession = await client.hasSession()
        XCTAssertTrue(hasSession, "Being offline while the access token expires must not sign the user out")
    }

    func testColdOfflineRestoreUsesOnlyBoundCachedAccountAndRevocationStillEndsSession() async throws {
        let origin = URL(string: "https://offline-\(UUID().uuidString.prefix(8)).modula.test")!
        SessionRouterProtocol.handler = { request in
            switch (request.httpMethod ?? "", request.url?.path ?? "") {
            case ("POST", "/v1/sessions"): return (201, Self.tokens(1))
            case ("GET", "/v1/accounts/me"): return (200, Self.me)
            default: return (404, "{}")
            }
        }
        _ = try await makeClient(baseURL: origin).signIn(email: "a@b.c", password: "pw")
        SessionRouterProtocol.handler = { _ in (0, "") }
        let offline = makeClient(baseURL: origin)
        let restored = try await offline.restore()
        XCTAssertEqual(restored?.accountId, "acct-1")
        let offlineSession = await offline.hasSession()
        XCTAssertTrue(offlineSession)

        SessionRouterProtocol.handler = { _ in (401, Self.unauthorized) }
        let revoked = makeClient(baseURL: origin)
        do {
            _ = try await revoked.restore()
            XCTFail("A server rejection must not use the offline identity")
        } catch {
            XCTAssertEqual(error as? APIError, .unauthenticated)
        }
        let revokedSession = await revoked.hasSession()
        XCTAssertFalse(revokedSession)
    }

    func testConcurrent401sShareOneRefreshAndNeverReplayTheToken() async throws {
        let client = makeClient()
        SessionRouterProtocol.handler = { request in
            let auth = request.value(forHTTPHeaderField: "Authorization")
            switch (request.httpMethod ?? "", request.url?.path ?? "") {
            case ("POST", "/v1/sessions"): return (201, Self.tokens(1))
            case ("GET", "/v1/accounts/me"): return (200, Self.me)
            case ("POST", "/v1/sessions/refresh"): return (200, Self.tokens(2))
            case ("GET", "/v1/stories/rail"):
                return auth == "Bearer access-2" ? (200, #"{"ok":true,"data":{"items":[]}}"#) : (401, Self.unauthorized)
            default: return (404, "{}")
            }
        }
        _ = try await client.signIn(email: "a@b.c", password: "pw")
        SessionRouterProtocol.log = []
        SessionRouterProtocol.refreshTokens = []
        try await withThrowingTaskGroup(of: Void.self) { group in
            for _ in 1...8 {
                group.addTask {
                    _ = try await client.authenticatedJSON("GET", path: "/v1/stories/rail")
                }
            }
            try await group.waitForAll()
        }
        XCTAssertEqual(SessionRouterProtocol.log.filter { $0.hasPrefix("POST /v1/sessions/refresh") }.count, 1)
        XCTAssertEqual(SessionRouterProtocol.refreshTokens, ["refresh-1"], "the same refresh token must be presented only once")
        let hasSession = await client.hasSession()
        XCTAssertTrue(hasSession)
    }

    func testRefreshReuse401SignsOutOnceWithNoRetryLoop() async throws {
        let client = makeClient()
        let reuse = #"{"ok":false,"error":{"code":"UNAUTHENTICATED","message":"Refresh token reuse detected","retryable":false}}"#
        let notified = expectation(description: "session invalidated once")
        notified.expectedFulfillmentCount = 1
        notified.assertForOverFulfill = true
        await client.setSessionInvalidationHandler { notified.fulfill() }
        SessionRouterProtocol.handler = { request in
            switch (request.httpMethod ?? "", request.url?.path ?? "") {
            case ("POST", "/v1/sessions"): return (201, Self.tokens(1))
            case ("GET", "/v1/accounts/me"): return (200, Self.me)
            case ("POST", "/v1/sessions/refresh"): return (401, reuse)
            default: return (401, Self.unauthorized)
            }
        }
        _ = try await client.signIn(email: "a@b.c", password: "pw")
        SessionRouterProtocol.log = []
        SessionRouterProtocol.refreshTokens = []
        await withTaskGroup(of: Void.self) { group in
            for _ in 1...8 {
                group.addTask {
                    do {
                        _ = try await client.authenticatedJSON("GET", path: "/v1/stories/rail")
                        XCTFail("expected the session to end")
                    } catch {
                        XCTAssertEqual(error as? APIError, .unauthenticated)
                    }
                }
            }
        }
        await fulfillment(of: [notified], timeout: 2)
        XCTAssertEqual(SessionRouterProtocol.log.filter { $0.hasPrefix("POST /v1/sessions/refresh") }.count, 1)
        XCTAssertEqual(SessionRouterProtocol.refreshTokens, ["refresh-1"])
        let hasSession = await client.hasSession()
        XCTAssertFalse(hasSession)
        // A later call must not start another refresh.
        SessionRouterProtocol.log = []
        do { _ = try await client.authenticatedJSON("GET", path: "/v1/stories/rail") } catch { }
        XCTAssertTrue(SessionRouterProtocol.log.filter { $0.hasPrefix("POST /v1/sessions/refresh") }.isEmpty)
    }

    func testStepUpRequired401DoesNotRefreshOrSignOut() async throws {
        let client = makeClient()
        SessionRouterProtocol.handler = { request in
            switch (request.httpMethod ?? "", request.url?.path ?? "") {
            case ("POST", "/v1/sessions"): return (201, Self.tokens(1))
            case ("GET", "/v1/accounts/me"): return (200, Self.me)
            case ("DELETE", let path) where path.hasPrefix("/v1/modules/"):
                return (401, #"{"ok":false,"error":{"code":"STEP_UP_REQUIRED"}}"#)
            default: return (404, "{}")
            }
        }
        _ = try await client.signIn(email: "a@b.c", password: "pw")
        SessionRouterProtocol.log = []
        do {
            _ = try await client.authenticatedJSON("DELETE", path: "/v1/modules/modula.example/install", body: .object(["choice": .string("deleteData")]))
            XCTFail("expected STEP_UP_REQUIRED")
        } catch let api as APIError {
            XCTAssertNotNil(api.requiresStepUp)
            XCTAssertEqual(api.code, "STEP_UP_REQUIRED")
        }
        XCTAssertTrue(SessionRouterProtocol.log.filter { $0.hasPrefix("POST /v1/sessions/refresh") }.isEmpty)
        let hasSession = await client.hasSession()
        XCTAssertTrue(hasSession, "step-up must not sign the session out")
    }

    func testRevokeSession404IsTreatedAsAlreadyGone() async throws {
        let client = makeClient()
        SessionRouterProtocol.handler = { request in
            switch (request.httpMethod ?? "", request.url?.path ?? "") {
            case ("POST", "/v1/sessions"): return (201, Self.tokens(1))
            case ("GET", "/v1/accounts/me"): return (200, Self.me)
            case ("DELETE", "/v1/sessions/sess-missing"):
                return (404, #"{"ok":false,"error":{"code":"NOT_FOUND","message":"Session not found"}}"#)
            default: return (404, "{}")
            }
        }
        _ = try await client.signIn(email: "a@b.c", password: "pw")
        try await client.revokeSession(id: "sess-missing")
        let hasSession = await client.hasSession()
        XCTAssertTrue(hasSession, "a missing other session must not sign this one out")
    }
}


// MARK: - Home pagination vs refresh race

private final class DelayedFeedProtocol: URLProtocol, @unchecked Sendable {
    /// cursor (or "first") → (delay seconds, body)
    nonisolated(unsafe) static var responses: [String: (Double, String)] = [:]
    /// cursor → HTTP status (default 200).
    nonisolated(unsafe) static var statuses: [String: Int] = [:]

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let items = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)?.queryItems ?? []
        let key = items.first(where: { $0.name == "cursor" })?.value ?? "first"
        let (delay, body) = Self.responses[key] ?? (0, #"{"ok":true,"data":{"items":[]}}"#)
        DispatchQueue.global().asyncAfter(deadline: .now() + delay) { [self] in
            let response = HTTPURLResponse(url: request.url!, statusCode: Self.statuses[key] ?? 200, httpVersion: "HTTP/1.1",
                                           headerFields: ["Content-Type": "application/json"])!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: Data(body.utf8))
            client?.urlProtocolDidFinishLoading(self)
        }
    }
    override func stopLoading() {}
}

@MainActor
final class HomePaginationRaceTests: XCTestCase {
    private static func page(_ ids: [String], cursor: String?) -> String {
        let posts = ids.map { #"{"id":"\#($0)","createdAt":"2026-10-01T12:00:00.000Z","kind":"text","text":"\#($0)","author":{"id":"a","handle":"a","displayName":"A"}}"# }
        let next = cursor.map { #","nextCursor":"\#($0)","hasMore":true"# } ?? #","hasMore":false"#
        return #"{"ok":true,"data":{"items":[\#(posts.joined(separator: ","))]\#(next)}}"#
    }

    func testRefreshDuringLoadMoreKeepsTheRefreshedFeed() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [DelayedFeedProtocol.self]
        let client = GreenfieldClient(baseURL: URL(string: "https://home-race.modula.test")!, transport: URLSession(configuration: config))
        let posts = PostStateStore()
        let store = HomeStore(client: client, posts: posts, postActions: PostActionController(client: client, state: posts))

        DelayedFeedProtocol.responses = ["first": (0, Self.page(["old-1", "old-2"], cursor: "c1"))]
        await store.refresh(.forYou, signedIn: false)
        XCTAssertEqual(store.state(for: .forYou).items.map(\.id), ["old-1", "old-2"])

        DelayedFeedProtocol.responses = [
            "c1": (0.6, Self.page(["old-3"], cursor: "c2")),
            "first": (0, Self.page(["new-1"], cursor: "n1"))
        ]
        let more = Task { await store.loadMore(.forYou) }
        try await Task.sleep(for: .milliseconds(100))
        await store.refresh(.forYou, signedIn: false)
        await more.value

        let state = store.state(for: .forYou)
        XCTAssertEqual(state.items.map(\.id), ["new-1"], "A stale next page must not overwrite the refreshed feed")
        XCTAssertEqual(state.nextCursor, "n1")
        XCTAssertEqual(state.loadState, .loaded)
    }

    func testFailedNextPageCanBeRetried() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [DelayedFeedProtocol.self]
        let client = GreenfieldClient(baseURL: URL(string: "https://home-retry.modula.test")!, transport: URLSession(configuration: config))
        let posts = PostStateStore()
        let store = HomeStore(client: client, posts: posts, postActions: PostActionController(client: client, state: posts))
        defer { DelayedFeedProtocol.statuses = [:] }

        DelayedFeedProtocol.responses = [
            "first": (0, Self.page(["p-1", "p-2"], cursor: "c1")),
            "c1": (0, #"{"ok":false,"error":{"code":"internal","message":"boom"}}"#)
        ]
        DelayedFeedProtocol.statuses = ["c1": 500]
        await store.refresh(.forYou, signedIn: false)
        await store.loadMore(.forYou)
        var state = store.state(for: .forYou)
        XCTAssertNotNil(state.loadMoreError, "a failed page must surface a retryable footer")
        XCTAssertEqual(state.nextCursor, "c1", "the cursor is kept so retry asks for the same page")
        XCTAssertEqual(state.loadState, .loaded)

        DelayedFeedProtocol.statuses = [:]
        DelayedFeedProtocol.responses["c1"] = (0, Self.page(["p-3"], cursor: nil))
        await store.loadMore(.forYou)
        state = store.state(for: .forYou)
        XCTAssertNil(state.loadMoreError)
        XCTAssertEqual(state.items.map(\.id), ["p-1", "p-2", "p-3"])
        XCTAssertFalse(state.hasMore)
    }
}

@MainActor
final class ProductHubInstalledStateTests: XCTestCase {
    func testSigningOutClearsThePreviousAccountsInstalledModules() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [SessionRouterProtocol.self]
        let client = GreenfieldClient(baseURL: URL(string: "https://hub-\(UUID().uuidString.prefix(8)).modula.test")!,
                                      transport: URLSession(configuration: config))
        let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let tokens = #"{"ok":true,"data":{"accessToken":"a","refreshToken":"r","sessionId":"s","accessExpiresAt":"\#(f.string(from: Date().addingTimeInterval(900)))","refreshExpiresAt":"\#(f.string(from: Date().addingTimeInterval(86_400)))"}}"#
        SessionRouterProtocol.handler = { request in
            switch (request.httpMethod ?? "", request.url?.path ?? "") {
            case ("POST", "/v1/sessions"): return (201, tokens)
            case ("GET", "/v1/accounts/me"): return (200, #"{"ok":true,"data":{"accountId":"acct","primaryHandle":"me","status":"active"}}"#)
            case ("GET", "/v1/registry/products"): return (200, #"{"ok":true,"data":{"items":[]}}"#)
            case ("GET", "/v1/modules/installed"): return (200, #"{"ok":true,"data":{"items":[{"moduleId":"digital.modula.vault-notes"}]}}"#)
            case ("DELETE", "/v1/sessions/current"): return (200, #"{"ok":true,"data":{"revoked":true}}"#)
            default: return (404, "{}")
            }
        }
        defer { SessionRouterProtocol.handler = nil }
        let store = ProductHubStore(client: client)
        _ = try await client.signIn(email: "a@b.c", password: "pw")
        await store.load()
        XCTAssertEqual(store.installedIDs, ["digital.modula.vault-notes"])
        try await client.signOut()
        await store.load()
        XCTAssertTrue(store.installedIDs.isEmpty, "Signed out must not show another account's modules as installed")
    }
}
@MainActor
final class GreenfieldSignOutRetryTests: XCTestCase {
    /// How the mock DELETE /v1/sessions/current behaves. These are statics
    /// because SessionRouterProtocol runs its handler on a CFNetwork thread:
    /// a closure created on the MainActor that captures MainActor state (even
    /// a nested `.filter { }` over the protocol log) traps with an executor
    /// assertion when the protocol invokes it off the main thread. The handler
    /// below only touches these nonisolated statics, so it is safe anywhere.
    nonisolated(unsafe) static var deleteFailureBudget = 0
    nonisolated(unsafe) static var deleteFailureResponse: (Int, String) = (0, "")
    nonisolated(unsafe) static var deleteRequestsSeen = 0

    /// Client signed in against SessionRouterProtocol. The DELETE fails
    /// `failures` times with `failure` (status 0 = URLError(.notConnectedToInternet))
    /// and then succeeds with `{revoked:true}`.
    private func signedInClient(
        failures: Int = 0,
        failure: (Int, String) = (0, "")
    ) async throws -> GreenfieldClient {
        Self.deleteFailureBudget = failures
        Self.deleteFailureResponse = failure
        Self.deleteRequestsSeen = 0
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [SessionRouterProtocol.self]
        let client = GreenfieldClient(baseURL: URL(string: "https://signout-\(UUID().uuidString.prefix(8)).modula.test")!,
                                      transport: URLSession(configuration: config))
        let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let tokens = #"{"ok":true,"data":{"accessToken":"a","refreshToken":"r","sessionId":"s","accessExpiresAt":"\#(f.string(from: Date().addingTimeInterval(900)))","refreshExpiresAt":"\#(f.string(from: Date().addingTimeInterval(86_400)))"}}"#
        SessionRouterProtocol.handler = { request in
            switch (request.httpMethod ?? "", request.url?.path ?? "") {
            case ("POST", "/v1/sessions"): return (201, tokens)
            case ("GET", "/v1/accounts/me"): return (200, #"{"ok":true,"data":{"accountId":"acct","primaryHandle":"me","status":"active"}}"#)
            case ("DELETE", "/v1/sessions/current"):
                GreenfieldSignOutRetryTests.deleteRequestsSeen += 1
                if GreenfieldSignOutRetryTests.deleteFailureBudget > 0 {
                    GreenfieldSignOutRetryTests.deleteFailureBudget -= 1
                    return GreenfieldSignOutRetryTests.deleteFailureResponse
                }
                return (200, #"{"ok":true,"data":{"revoked":true}}"#)
            default: return (404, "{}")
            }
        }
        _ = try await client.signIn(email: "a@b.c", password: "pw")
        return client
    }

    private func deleteAttempts() -> Int { Self.deleteRequestsSeen }

    func testSignOutRetriesDeleteAfterConnectivityFailures() async throws {
        defer { SessionRouterProtocol.handler = nil }
        let client = try await signedInClient(failures: 2)
        try await client.signOut()
        XCTAssertEqual(deleteAttempts(), 3, "sign-out must retry the revocation DELETE while the bearer is still held")
        let restored = try await client.restore()
        XCTAssertNil(restored, "local tokens must be cleared after sign-out")
    }

    func testSignOutStillSignsOutLocallyWhenRevocationKeepsFailing() async throws {
        defer { SessionRouterProtocol.handler = nil }
        let client = try await signedInClient(failures: 99)
        do {
            try await client.signOut()
            XCTFail("Expected sign-out to report the unconfirmed revocation")
        } catch let error as URLError {
            XCTAssertEqual(error.code, .notConnectedToInternet)
        }
        XCTAssertEqual(deleteAttempts(), 3, "sign-out must make all bounded revocation attempts before giving up")
        let restored = try await client.restore()
        XCTAssertNil(restored, "local sign-out must complete even when revocation never confirms")
    }

    func testSignOutDoesNotRetryDefinitiveRejections() async throws {
        defer { SessionRouterProtocol.handler = nil }
        let client = try await signedInClient(failures: 99, failure: (401, #"{"ok":false,"error":{"code":"UNAUTHENTICATED"}}"#))
        do {
            try await client.signOut()
            XCTFail("Expected sign-out to report the rejected revocation")
        } catch let error as APIError {
            XCTAssertEqual(error, .rejected(401, "UNAUTHENTICATED"))
        }
        XCTAssertEqual(deleteAttempts(), 1, "a definitive rejection can never succeed with the same bearer, so it must not be retried")
        let restored = try await client.restore()
        XCTAssertNil(restored, "local sign-out must complete even when revocation is rejected")
    }
}

final class ModuleHostAvailabilityTests: XCTestCase {
    private func manifest(_ id: String, runtime: String = "react-native", bridge: String = "0.1.0") throws -> ModuleManifest {
        let json = #"{"id":"\#(id)","name":"Vault Notes","version":"1.0.0","runtime":"\#(runtime)","entry":"vault","permissions":[],"minHostVersion":"0.1.0","minBridgeVersion":"\#(bridge)"}"#
        return try JSONDecoder().decode(ModuleManifest.self, from: Data(json.utf8))
    }

    func testUnavailableModulesExplainWhyInsteadOfABareState() throws {
        let manifests = [try manifest("vault"), try manifest("future", bridge: "0.9.0"), try manifest("expo", runtime: "expo")]
        XCTAssertNil(ModuleRuntimeController.unavailableReason(for: "vault", in: manifests))
        XCTAssertEqual(ModuleRuntimeController.unavailableReason(for: "missing", in: manifests), "This module isn’t included in this version of Modula.")
        XCTAssertEqual(ModuleRuntimeController.unavailableReason(for: "future", in: manifests), "Vault Notes needs a newer version of Modula. Update the app to open it.")
        XCTAssertEqual(ModuleRuntimeController.unavailableReason(for: "expo", in: manifests), "Vault Notes uses a runtime this app doesn’t support.")
    }
}

final class StoryViewerSegmentTests: XCTestCase {
    /// Viewer opened on a partial group (1 item); hydration brings 3. The bar must show
    /// 3 segments and keep the item being watched, with its progress.
    func testEngineResizesWhenTheGroupGainsItemsAndKeepsTheCurrentItem() {
        let engine = StoryProgressEngine(count: 1)
        _ = engine.tick(1)
        XCTAssertEqual(engine.segmentCount, 1)
        engine.resize(count: 3, keepingIndex: 2) // the watched item is now third
        XCTAssertEqual(engine.segmentCount, 3)
        XCTAssertEqual(engine.index, 2)
        XCTAssertEqual(engine.progress, 0, accuracy: 0.0001)
        _ = engine.tick(1)
        let progress = engine.progress
        engine.resize(count: 4, keepingIndex: 2)
        XCTAssertEqual(engine.segmentCount, 4)
        XCTAssertEqual(engine.progress, progress, accuracy: 0.0001, "same item keeps its progress")
        XCTAssertEqual(engine.next(), .advanced, "the new trailing item is reachable")
        engine.resize(count: 1, keepingIndex: nil)
        XCTAssertEqual(engine.index, 0, "shrinking clamps the index")
    }
}

final class StoryViewerFailedMediaTests: XCTestCase {
    private func item(_ id: String, kind: StoryKind = .image) -> StoryItem {
        StoryItem(id: id, author: MessagingFixtures.me, createdAt: Date(), expiresAt: nil, kind: kind, media: nil,
                  text: nil, background: nil, seen: false, isOwn: false, viewerCount: nil)
    }

    func testTapNavigationStaysAvailableWhenTheImageFailed() {
        let story = item("s1")
        XCTAssertFalse(StoryViewerGate.allowsTapNavigation(item: story, loadedID: nil, failedID: nil), "still loading")
        XCTAssertTrue(StoryViewerGate.allowsTapNavigation(item: story, loadedID: "s1", failedID: nil))
        XCTAssertTrue(StoryViewerGate.allowsTapNavigation(item: story, loadedID: nil, failedID: "s1"),
                      "a failed image must not trap the viewer")
        XCTAssertFalse(StoryViewerGate.allowsTapNavigation(item: story, loadedID: nil, failedID: "other"))
        XCTAssertFalse(StoryViewerGate.allowsTapNavigation(item: item("v", kind: .video), loadedID: "v", failedID: "v"))
    }
}

final class HomeStoryTrayTests: XCTestCase {
    func testHomeTrayHasNoSecondCreateEntry() {
        let me = MessagingFixtures.me
        let friend = ConversationParticipant(id: "f", handle: "f", displayName: "F", avatarURL: nil)
        let placeholder = StoryGroup(id: "add:actor-1", author: me, items: [], isOwn: true, reportedRing: .own, itemCount: 0)
        let ownLive = StoryGroup(id: "g-own", author: me, items: [], isOwn: true, reportedRing: .own, itemCount: 2)
        let friendGroup = StoryGroup(id: "g-f", author: friend, items: [], isOwn: false, reportedRing: .unseen, itemCount: 1)
        XCTAssertEqual(StoryStore.homeTrayGroups([placeholder, friendGroup]).map(\.id), ["g-f"],
                       "the header + is Home's only create control")
        XCTAssertEqual(StoryStore.homeTrayGroups([ownLive, friendGroup]).map(\.id), ["g-own", "g-f"],
                       "a live own story stays in the tray")
    }
}

// MARK: - Product Hub: store listing, install state and lifecycle (Phase D)

private func bodyJSON(_ request: URLRequest) -> JSONValue? {
    var data = request.httpBody
    if data == nil, let stream = request.httpBodyStream {
        stream.open(); defer { stream.close() }
        var buffer = Data(); var chunk = [UInt8](repeating: 0, count: 4096)
        while stream.hasBytesAvailable { let n = stream.read(&chunk, maxLength: chunk.count); if n <= 0 { break }; buffer.append(chunk, count: n) }
        data = buffer
    }
    return data.flatMap { try? JSONDecoder().decode(JSONValue.self, from: $0) }
}

final class ModuleStoreTests: XCTestCase {
    private static let vault = CatalogueProduct(
        moduleId: "digital.modula.vault-notes", productKind: "module", name: "Vault Notes", description: "Notes",
        publisherId: "modula", publisherName: "Modula", latestVersion: "1.7.0", status: "published", installable: true,
        platforms: ["ios"], betaClassification: nil, installability: .init(status: "available", reasonCode: nil, reason: nil))

    private static let vault180 = CatalogueProduct(
        moduleId: "digital.modula.vault-notes", productKind: "module", name: "Vault Notes", description: "Notes",
        publisherId: "modula", publisherName: "Modula", latestVersion: "1.8.0", status: "published", installable: true,
        platforms: ["ios"], betaClassification: nil, installability: .init(status: "available", reasonCode: nil, reason: nil))

    private func state(_ status: String?, version: String? = "1.7.0", op: ModuleOperation? = nil, bundled: Bool = true,
                       bundledVersion: String? = "1.7.0", signedIn: Bool = true, product: CatalogueProduct = vault) -> ModulePrimaryAction {
        ModuleDetailPresentation(product: product,
                                 installation: status.map { ModuleInstallation(moduleId: product.moduleId, status: $0, version: version) },
                                 operation: op, bundled: bundled, bundledVersion: bundledVersion, signedIn: signedIn).primaryAction
    }

    func testPrimaryActionFollowsServerInstallState() {
        XCTAssertEqual(state(nil), .install, "Bundled code alone is not an installation")
        XCTAssertEqual(state(nil, signedIn: false), .signIn)
        XCTAssertEqual(state("enabled"), .open)
        XCTAssertEqual(state("installing"), .installing)
        XCTAssertEqual(state("uninstalling"), .uninstalling)
        XCTAssertEqual(state("removed"), .install)
        XCTAssertEqual(state("uninstalled"), .install, "Legacy 'uninstalled' rows are not installs")
        XCTAssertEqual(state("enabled", version: "1.6.0"), .update)
        XCTAssertEqual(state("enabled", version: "1.7.0", product: Self.vault180), .update,
                       "A newer registry release is offered even when the bundled module code is labelled older")
        XCTAssertEqual(state("enabled", version: "1.7.0", bundledVersion: "1.6.0"), .open, "Up to date with the registry's latest")
        XCTAssertEqual(state(nil, op: .installing), .installing)
        XCTAssertEqual(state(nil, bundled: false), .install,
                       "A published iOS module installs on runtime capability, not a bundled id")
        XCTAssertEqual(state("enabled", bundled: false), .open)
        let local = CatalogueProduct(
            moduleId: "digital.modula.basic-echo", productKind: "module", name: "Basic Echo", description: "Local",
            publisherId: "modula", publisherName: "Modula", latestVersion: "0.1.0", status: "published", installable: true,
            platforms: ["ios"], betaClassification: "local-development", installability: .init(status: "installable", reasonCode: nil, reason: nil))
        XCTAssertEqual(state(nil, bundled: false, product: local ), .install,
                       "A declarative local package can install without bundled React Native code")
        XCTAssertEqual(state(nil, bundled: false, signedIn: false, product: local ), .signIn)
        XCTAssertEqual(state("enabled", version: "0.1.0", bundled: false, product: local ), .open)
        XCTAssertEqual(state("enabled", version: "0.1.0", bundled: false, bundledVersion: nil, product: CatalogueProduct(
            moduleId: local.moduleId, productKind: local.productKind, name: local.name, description: local.description,
            publisherId: local.publisherId, publisherName: local.publisherName, latestVersion: "0.1.1", status: local.status,
            installable: true, platforms: local.platforms, betaClassification: "local-development",
            installability: local.installability) ), .update)
        XCTAssertTrue(ModuleVersion.isOlder("1.9.2", than: "1.10.0"))
        XCTAssertFalse(ModuleVersion.isOlder("1.7.0", than: "1.7"))
    }

    func testRuntimeCapabilityGate() {
        func product(kind: String, platforms: [String]) -> CatalogueProduct {
            CatalogueProduct(moduleId: "example.thing", productKind: kind, name: "Thing", description: "",
                             publisherId: "example", publisherName: "Example", latestVersion: "1.0.0",
                             status: "published", installable: true, platforms: platforms,
                             betaClassification: nil,
                             installability: .init(status: "available", reasonCode: nil, reason: nil))
        }
        // Packaged kinds this host dispatches, bundled or not.
        XCTAssertTrue(ModuleHostRuntime.canRun(product(kind: "module", platforms: ["ios"]), hasBundledCode: false))
        XCTAssertTrue(ModuleHostRuntime.canRun(product(kind: "game", platforms: ["iOS"]), hasBundledCode: false))
        XCTAssertTrue(ModuleHostRuntime.canRun(product(kind: "modules", platforms: []), hasBundledCode: false),
                      "No declared platforms is not a declaration against iOS")
        // Declared for other platforms only: never offered here.
        XCTAssertFalse(ModuleHostRuntime.canRun(product(kind: "module", platforms: ["android"]), hasBundledCode: false))
        XCTAssertFalse(ModuleHostRuntime.canRun(product(kind: "module", platforms: ["web"]), hasBundledCode: true))
        // Panel and theme gained a complete native package verifier
        // (#717), so they run packaged like modules and games. Kinds
        // still without one stay fail-closed unless code for them
        // genuinely ships in the app.
        XCTAssertTrue(ModuleHostRuntime.canRun(product(kind: "panel", platforms: ["ios"]), hasBundledCode: false))
        XCTAssertTrue(ModuleHostRuntime.canRun(product(kind: "theme", platforms: ["ios"]), hasBundledCode: false))
        XCTAssertFalse(ModuleHostRuntime.canRun(product(kind: "plugin", platforms: ["ios"]), hasBundledCode: false))
        XCTAssertTrue(ModuleHostRuntime.canRun(product(kind: "plugin", platforms: ["ios"]), hasBundledCode: true))
        XCTAssertEqual(state(nil, bundled: false, product: product(kind: "module", platforms: ["android"])), .unavailable)
        XCTAssertEqual(state(nil, bundled: false, product: product(kind: "plugin", platforms: ["ios"])), .unavailable)
    }

    func testEligibilityFreshnessExpires() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        XCTAssertTrue(ModuleEligibilityFreshness.isFresh(checkedAt: now, now: now))
        XCTAssertTrue(ModuleEligibilityFreshness.isFresh(checkedAt: now.addingTimeInterval(-14 * 60), now: now))
        XCTAssertFalse(ModuleEligibilityFreshness.isFresh(checkedAt: now.addingTimeInterval(-15 * 60), now: now),
                       "A revocation must be noticed, not cached for the session")
        XCTAssertFalse(ModuleEligibilityFreshness.isFresh(checkedAt: now.addingTimeInterval(60), now: now),
                       "A future stamp is not fresh evidence")
    }

    func testListingDecodesMarketplaceAndToleratesMissingFields() throws {
        let json = #"""
        {"moduleId":"digital.modula.vault-notes","name":"Vault Notes","description":"D","latestVersion":"1.7.0","trust":"firstParty",
         "publisher":{"displayName":"Modula","website":"https://modula.digital"},
         "permissions":[{"permission":"functions:register","risk":"high","reason":"Actions"},{"permission":"events:subscribe","risk":"medium","reason":"Events"}],
         "compatibility":{"platforms":["ios"],"minimumModulaHostVersion":"0.1.0"},
         "marketplace":{"category":{"state":"declared","value":"Productivity"},"ageRating":{"state":"declared","value":"4+"},
           "syncSupport":{"state":"declared","value":true},"privacy":{"state":"undeclared","value":"x"},
           "previews":[{"id":"p1","type":"image","source":"https://cdn.modula.digital/a.png","width":1170,"height":2532},{"id":"bad","type":"image","source":"http://insecure/a.png"}],
           "rating":{"average":4.5,"count":12},"installations":{"count":3},"chart":{"rank":1,"category":"Productivity"},
           "release":{"publishedAt":"2026-08-24T00:00:00.000Z","sizeBytes":4200000,"notes":["One","Two"]},
           "icon":"https://cdn.modula.digital/icon.png"}}
        """#
        let value = try JSONDecoder().decode(JSONValue.self, from: Data(json.utf8))
        let listing = try XCTUnwrap(ModuleListing(json: value))
        XCTAssertEqual(listing.category, "Productivity")
        XCTAssertNil(listing.privacy, "Undeclared values are not shown as facts")
        XCTAssertEqual(listing.highRiskCount, 1)
        XCTAssertEqual(listing.previews.map(\.id), ["p1"], "Only https previews are loaded")
        XCTAssertEqual(listing.ratingCount, 12)
        XCTAssertEqual(listing.sizeBytes, 4_200_000)
        XCTAssertEqual(listing.releaseNotes, ["One", "Two"])
        XCTAssertNotNil(listing.publishedAt)
        XCTAssertEqual(listing.iconURL?.host, "cdn.modula.digital")
        let minimal = try XCTUnwrap(ModuleListing(json: .object(["moduleId": .string("x.y")])))
        XCTAssertEqual(minimal.permissions, [])
        XCTAssertNil(ModuleListing(json: .object([:])))
    }

    func testArtworkComesOnlyFromTheRegistryListing() throws {
        var listing = try XCTUnwrap(ModuleListing(json: .object(["moduleId": .string("digital.modula.vault-notes")])))
        listing.iconURL = URL(string: "https://cdn.modula.digital/icon.png")
        listing.previews = [.init(id: "p1", source: URL(string: "https://cdn.modula.digital/a.png")!, alt: "List", aspect: nil)]
        let remote = ModuleArtwork(listing: listing)
        XCTAssertEqual(remote.icon, .remote(URL(string: "https://cdn.modula.digital/icon.png")!))
        XCTAssertNil(remote.cover, "Missing cover falls back to the neutral placeholder")
        XCTAssertEqual(remote.screenshots.map(\.alt), ["List"])
        let none = ModuleArtwork(listing: nil)
        XCTAssertNil(none.icon); XCTAssertNil(none.cover); XCTAssertTrue(none.screenshots.isEmpty)
        XCTAssertNil(ModuleArtSource("asset:VaultNotesIcon"), "Bundled asset references are not artwork sources")
        XCTAssertNil(ModuleArtSource("javascript:alert(1)"))
        XCTAssertNotNil(ModuleArtSource("https://cdn.modula.digital/cover.jpg"))
    }

    func testRegistryPresentationFromLatestVersionDrivesArtwork() throws {
        let json = #"""
        {"moduleId":"digital.modula.vault-notes","latestVersion":"1.8.0",
         "presentation":{"version":"1.8.0",
           "icon":{"url":"https://api.modula.digital/v1/registry/releases/r%3A1.8.0/assets/icon","sha256":"77bf","width":1024,"height":1024,"available":true},
           "cover":{"url":"https://api.modula.digital/v1/registry/releases/r%3A1.8.0/assets/cover","sha256":"cef9","width":1600,"height":900,"available":true},
           "screenshots":[{"url":"https://api.modula.digital/v1/registry/releases/r%3A1.8.0/assets/s1","sha256":"s1","width":1280,"height":720,"alt":"Shot"},
                          {"url":"http://insecure/s2","sha256":"s2"}]},
         "marketplace":{"icon":"https://cdn.modula.digital/old-icon.png","cover":"https://cdn.modula.digital/old-cover.png"}}
        """#
        let value = try JSONDecoder().decode(JSONValue.self, from: Data(json.utf8))
        let listing = try XCTUnwrap(ModuleListing(json: value))
        XCTAssertEqual(listing.iconURL?.lastPathComponent, "icon", "Registry presentation wins over legacy marketplace art")
        XCTAssertEqual(listing.coverURL?.lastPathComponent, "cover")
        XCTAssertEqual(listing.previews.map(\.alt), ["Shot"], "Only https screenshots are loaded")

        let product = try XCTUnwrap(GreenfieldDiscoverRepository.decodeProduct(value))
        XCTAssertEqual(product.presentation?.version, "1.8.0")
        let fromList = ModuleArtwork(listing: nil, product: product)
        XCTAssertEqual(fromList.icon, .remote(URL(string: "https://api.modula.digital/v1/registry/releases/r%3A1.8.0/assets/icon")!))
        XCTAssertEqual(fromList.cover, .remote(URL(string: "https://api.modula.digital/v1/registry/releases/r%3A1.8.0/assets/cover")!))
        XCTAssertEqual(fromList.screenshots.count, 1)

        let catalogue = try JSONDecoder().decode(CatalogueProduct.self, from: Data(#"""
        {"moduleId":"m","productKind":"module","name":"M","description":"","publisherId":"p","publisherName":"P","status":"published",
         "installable":true,"platforms":[],"presentation":{"icon":{"url":"https://api.modula.digital/a/icon","available":false},"cover":null}}
        """#.utf8))
        let missing = ModuleArtwork(listing: nil, product: catalogue)
        XCTAssertNil(missing.icon, "Unavailable assets fall back to the placeholder")
        XCTAssertNil(missing.cover)
    }

    func testBundledManifestsCarryNoInventedPresentationBlock() throws {
        let url = try XCTUnwrap(Bundle.main.url(forResource: "manifests", withExtension: "json"))
        let raw = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [[String: Any]])
        XCTAssertFalse(raw.isEmpty)
        XCTAssertTrue(raw.allSatisfy { $0["presentation"] == nil })
        XCTAssertNoThrow(try JSONDecoder().decode([ModuleManifest].self, from: Data(contentsOf: url)))
        XCTAssertNil(UIImage(named: "VaultNotesIcon"), "The app bundles no module artwork")
    }

    @MainActor
    func testInstallEnablesAndUninstallSettlesAgainstServer() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [SessionRouterProtocol.self]
        SessionRouterProtocol.log = []
        defer { SessionRouterProtocol.handler = nil }
        let client = GreenfieldClient(baseURL: URL(string: "https://store-test-\(UUID().uuidString.prefix(8)).modula.test")!,
                                      transport: URLSession(configuration: config))
        let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let tokens = #"{"ok":true,"data":{"accessToken":"a","refreshToken":"r","sessionId":"s","accessExpiresAt":"\#(f.string(from: Date().addingTimeInterval(900)))","refreshExpiresAt":"\#(f.string(from: Date().addingTimeInterval(86_400)))"}}"#
        let lock = NSLock()
        nonisolated(unsafe) var status: String? = nil
        nonisolated(unsafe) var polls = 0
        nonisolated(unsafe) var installBody: JSONValue?
        nonisolated(unsafe) var uninstallBody: JSONValue?
        SessionRouterProtocol.handler = { request in
            lock.lock(); defer { lock.unlock() }
            switch (request.httpMethod ?? "", request.url?.path ?? "") {
            case ("POST", "/v1/sessions"): return (201, tokens)
            case ("GET", "/v1/accounts/me"): return (200, #"{"ok":true,"data":{"accountId":"acct-1","primaryHandle":"me","status":"active"}}"#)
            case ("POST", "/v1/modules/digital.modula.vault-notes/install"):
                installBody = bodyJSON(request); status = "installing"; polls = 0
                return (202, #"{"ok":true,"data":{"installationId":"i1","status":"installing"}}"#)
            case ("POST", "/v1/modules/digital.modula.vault-notes/enable"):
                status = "enabled"; return (202, #"{"ok":true,"data":{"status":"enabling"}}"#)
            case ("DELETE", "/v1/modules/digital.modula.vault-notes/install"):
                uninstallBody = bodyJSON(request); status = "uninstalling"; polls = 0
                return (202, #"{"ok":true,"data":{"status":"uninstalling"}}"#)
            case ("GET", "/v1/modules/installed"):
                polls += 1
                if status == "installing", polls >= 2 { status = "installedDisabled" }
                if status == "uninstalling", polls >= 2 { status = "removed" }
                let items = status == nil || status == "removed" ? "[]" : #"[{"installationId":"i1","moduleId":"digital.modula.vault-notes","status":"\#(status!)","version":"1.7.0"}]"#
                return (200, #"{"ok":true,"data":{"items":\#(items)}}"#)
            default: return (404, #"{"ok":false,"error":{"code":"NOT_FOUND"}}"#)
            }
        }
        _ = try await client.signIn(email: "a@b.c", password: "pw")
        let store = ProductHubStore(client: client)
        store.bundledCodeIDs = ["digital.modula.vault-notes"]
        store.settlePollInterval = .milliseconds(5)

        let installed = await store.install("digital.modula.vault-notes", permissions: ["functions:register"])
        XCTAssertTrue(installed, store.lifecycleErrors.description)
        XCTAssertEqual(store.installations["digital.modula.vault-notes"]?.status, "enabled")
        XCTAssertTrue(store.installedIDs.contains("digital.modula.vault-notes"))
        XCTAssertNil(store.operations["digital.modula.vault-notes"])
        XCTAssertEqual(installBody?["platform"]?.string, "ios")
        XCTAssertEqual(installBody?["approvedPermissions"]?.array?.compactMap(\.string), ["functions:register"])
        XCTAssertTrue(installBody?["idempotencyKey"]?.string?.hasPrefix("ios-install-") == true)
        XCTAssertEqual(SessionRouterProtocol.log.filter { $0.hasPrefix("POST /v1/modules/digital.modula.vault-notes/enable") }.count, 1,
                       "A disabled installation is enabled exactly once")

        let removed = await store.uninstall("digital.modula.vault-notes")
        XCTAssertTrue(removed)
        XCTAssertEqual(uninstallBody?["choice"]?.string, "keepData")
        XCTAssertFalse(store.installedIDs.contains("digital.modula.vault-notes"))
    }

    @MainActor
    func testInstallFailureSurfacesMessageAndClearsOperation() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [SessionRouterProtocol.self]
        defer { SessionRouterProtocol.handler = nil }
        let client = GreenfieldClient(baseURL: URL(string: "https://store-fail-\(UUID().uuidString.prefix(8)).modula.test")!,
                                      transport: URLSession(configuration: config))
        let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let tokens = #"{"ok":true,"data":{"accessToken":"a","refreshToken":"r","sessionId":"s","accessExpiresAt":"\#(f.string(from: Date().addingTimeInterval(900)))","refreshExpiresAt":"\#(f.string(from: Date().addingTimeInterval(86_400)))"}}"#
        SessionRouterProtocol.handler = { request in
            switch (request.httpMethod ?? "", request.url?.path ?? "") {
            case ("POST", "/v1/sessions"): return (201, tokens)
            case ("GET", "/v1/accounts/me"): return (200, #"{"ok":true,"data":{"accountId":"acct-1","primaryHandle":"me","status":"active"}}"#)
            case ("POST", "/v1/modules/digital.modula.vault-notes/install"): return (403, #"{"ok":false,"error":{"code":"CAPABILITY_DISABLED"}}"#)
            case ("GET", "/v1/modules/installed"): return (200, #"{"ok":true,"data":{"items":[]}}"#)
            default: return (404, #"{"ok":false,"error":{"code":"NOT_FOUND"}}"#)
            }
        }
        _ = try await client.signIn(email: "a@b.c", password: "pw")
        let store = ProductHubStore(client: client)
        store.bundledCodeIDs = ["digital.modula.vault-notes"]
        let ok = await store.install("digital.modula.vault-notes", permissions: [])
        XCTAssertFalse(ok)
        XCTAssertNil(store.operations["digital.modula.vault-notes"])
        XCTAssertNotNil(store.lifecycleErrors["digital.modula.vault-notes"])
    }
}


final class MessagingV3ContractTests: XCTestCase {
    func testCapabilitiesV3RequiresVersion3() throws {
        XCTAssertNil(MessagingPayloadDecoder.capabilitiesV3(from: try decode(#"{"version":2,"groups":true}"#)))
        XCTAssertNil(MessagingPayloadDecoder.capabilitiesV3(from: try decode(#"{"groups":true}"#)))
    }

    func testCapabilitiesV3ReadsPhotoVideoAndKeepsV2Flags() throws {
        let json = """
        {"version":3,"groups":true,"maxGroupMembers":32,"mentions":true,"voiceNotes":true,
         "voiceNoteMaxMs":900000,"voiceNoteMimeTypes":["audio/mp4"],"photoVideo":true,
         "maxAttachmentsPerMessage":1,"reactionDetails":true,"groupReadReceipts":true,
         "historySearch":true,"presence":true,"presenceOnlineWindowMs":70000,
         "realtime":{"socketPath":"/v1/messaging/socket","heartbeatMs":25000,"singleInstance":true},
         "privacyControls":["readReceipts","typingIndicators","presenceVisibility","notificationPreview"],
         "idempotentSend":true,"notificationActions":["reply","markRead"]}
        """
        let caps = try XCTUnwrap(MessagingPayloadDecoder.capabilitiesV3(from: try decode(json)))
        XCTAssertTrue(caps.groups)
        XCTAssertEqual(caps.maxGroupMembers, 32)
        XCTAssertTrue(caps.mentions)
        XCTAssertTrue(caps.voiceNotes)
        XCTAssertTrue(caps.photoVideo, "the native pipeline landed 2026-12-14; the server flag is read, not forced off")
        XCTAssertFalse(caps.files, "files stay off until the server advertises them")
        XCTAssertFalse(caps.e2eeMedia)
        XCTAssertTrue(caps.reactionDetails)
        XCTAssertTrue(caps.historySearch)
        XCTAssertTrue(caps.presence)
        XCTAssertTrue(caps.privacyControls)
        XCTAssertTrue(caps.idempotentSend)
        XCTAssertTrue(caps.notificationReply)
        XCTAssertTrue(caps.notificationMarkRead)
        XCTAssertEqual(caps.realtimeSocketPath, "/v1/messaging/socket")
        XCTAssertTrue(caps.realtime)
        XCTAssertTrue(caps.reactions)
        XCTAssertTrue(caps.typing)
        XCTAssertEqual(MessagingBackendCapabilities.Paths.capabilities, "/v1/messaging/capabilities")
    }

    func testSendBodyOmitsV3KeysUntilSet() {
        let plain = MessageDraft(conversationID: "c1", text: "hi")
        XCTAssertEqual(GreenfieldMessagingRepository.sendBody(plain), ["text": .string("hi")])
        let voice = MessageDraft(
            conversationID: "c1",
            text: "",
            kind: .voice,
            clientMessageId: "12345678-1234-1234-1234-1234567890ab",
            attachments: [MessageDraftAttachment(attachmentId: "att1", durationMs: 1200, waveform: [0, 0.5, 1.2, -1])]
        )
        let body = GreenfieldMessagingRepository.sendBody(voice)
        XCTAssertEqual(body["kind"], .string("voice"))
        XCTAssertEqual(body["clientMessageId"]?.string?.count, 36)
        XCTAssertEqual(body["attachments"]?.array?.count, 1)
        XCTAssertEqual(body["attachments"]?.array?.first?["waveform"]?.array, [.number(0), .number(0.5), .number(1), .number(0)])
    }

    func testPrivacyAndReceiptsAndSearchDecoders() throws {
        let privacy = MessagingPayloadDecoder.privacy(try decode(#"{"readReceipts":false,"typingIndicators":false,"presenceVisibility":"nobody","notificationPreview":"name_only","version":4}"#))
        XCTAssertFalse(privacy.readReceipts)
        XCTAssertFalse(privacy.typingIndicators)
        XCTAssertEqual(privacy.presenceVisibility, .nobody)
        XCTAssertEqual(privacy.notificationPreview, .nameOnly)
        XCTAssertEqual(privacy.version, 4)

        let person = #"{"id":"a1","handle":"ada","displayName":"Ada","avatarUrl":null}"#
        let receipts = MessagingPayloadDecoder.receipts(try decode("""
        {"readBy":[{"participant":\(person),"readAt":"2026-11-10T10:00:00Z"}],"notYet":[\(person)],"hiddenCount":1,"receiptsDisabled":false}
        """))
        XCTAssertEqual(receipts.readBy.count, 1)
        XCTAssertEqual(receipts.notYet.count, 1)
        XCTAssertEqual(receipts.hiddenCount, 1)
        XCTAssertFalse(receipts.receiptsDisabled)

        let page = MessagingPayloadDecoder.searchPage(from: try decode(#"{"items":[{"messageId":"m1","conversationId":"c1","conversationKind":"direct","snippet":"hello","kind":"text","sentAt":"2026-11-10T10:00:00Z","isOwn":true}],"nextCursor":"c","hasMore":true}"#))
        XCTAssertEqual(page.items.count, 1)
        XCTAssertEqual(page.items.first?.id, "m1")
        XCTAssertTrue(page.hasMore)
    }

    func testFlagStorePersistsNotificationActions() {
        UserDefaults.standard.removeObject(forKey: MessagingV3FlagStore.key)
        var caps = MessagingBackendCapabilities.production
        caps.idempotentSend = true
        caps.notificationMarkRead = true
        MessagingV3FlagStore.save(caps)
        XCTAssertTrue(MessagingV3FlagStore.idempotentSend)
        XCTAssertTrue(MessagingV3FlagStore.notificationMarkRead)
        UserDefaults.standard.removeObject(forKey: MessagingV3FlagStore.key)
        XCTAssertFalse(MessagingV3FlagStore.idempotentSend)
    }

    private func decode(_ raw: String) throws -> JSONValue {
        try JSONDecoder().decode(JSONValue.self, from: Data(raw.utf8))
    }
}

final class MessagingFeatures4Tests: XCTestCase {
    private func json(_ s: String) throws -> JSONValue { try JSONDecoder().decode(JSONValue.self, from: Data(s.utf8)) }

    func testFeatures4OffWhenMissingOrDisabled() throws {
        let caps = try XCTUnwrap(MessagingPayloadDecoder.capabilitiesV3(from: try json(#"{"version":3,"pinnedMessages":{"enabled":false}}"#)))
        XCTAssertEqual(caps.features4, MessagingFeatures4())
        XCTAssertFalse(caps.features4.pinnedMessages)
        XCTAssertTrue(caps.features4.notificationLevels.isEmpty)
    }

    func testFeatures4DecodesEnabledBlocks() throws {
        let raw = """
        {"version":3,"pinnedMessages":{"enabled":true,"max":10,"groupAdminsOnly":true},"savedMessages":{"enabled":true},
         "editHistory":{"enabled":true},"disappearingMessages":{"enabled":true,"ttlOptionsSeconds":[3600,86400]},
         "chatPins":{"enabled":true,"max":10},"notificationLevels":{"enabled":true,"levels":["all","mentions","none"]}}
        """
        let f4 = try XCTUnwrap(MessagingPayloadDecoder.capabilitiesV3(from: try json(raw))).features4
        XCTAssertTrue(f4.pinnedMessages && f4.savedMessages && f4.editHistory && f4.chatPins && f4.disappearing)
        XCTAssertEqual(f4.disappearingOptions, [3600, 86400])
        XCTAssertEqual(f4.notificationLevels, ["all", "mentions", "none"])
        XCTAssertEqual(MessagingFeatures4.ttlTitle(86400), "1 day")
    }
}

final class MessagingFeatures4UITests: XCTestCase {
    private func json(_ s: String) throws -> JSONValue { try JSONDecoder().decode(JSONValue.self, from: Data(s.utf8)) }

    func testLimitsDecode() throws {
        let raw = """
        {"version":3,"scheduledMessages":{"enabled":true,"minLeadSeconds":10,"maxLeadDays":365,"maxPending":50},
         "chatFolders":{"enabled":true,"maxFolders":20},"quickReplies":{"enabled":true,"max":50},
         "forwarding":{"enabled":true,"maxTargets":5,"kinds":["text"]},
         "chatThemes":{"enabled":true,"themes":["default","coral","ocean","forest","sunset","midnight","lavender","mono"]}}
        """
        let f4 = try XCTUnwrap(MessagingPayloadDecoder.capabilitiesV3(from: try json(raw))).features4
        XCTAssertTrue(f4.scheduled && f4.chatFolders && f4.quickReplies && f4.forwarding)
        XCTAssertEqual(f4.forwardingMaxTargets, 5)
        XCTAssertEqual(f4.forwardingKinds, ["text"])
        XCTAssertEqual(f4.chatFoldersMax, 20)
        XCTAssertEqual(f4.chatThemes.count, 8)
        for id in f4.chatThemes where id != "default" { XCTAssertNotNil(ChatThemePalette.accent(id), id) }
        XCTAssertNil(ChatThemePalette.accent("default"))
    }

    func testForwardingWithoutKindsIsOff() throws {
        let f4 = try XCTUnwrap(MessagingPayloadDecoder.capabilitiesV3(from: try json(#"{"version":3,"forwarding":{"enabled":true,"maxTargets":5,"kinds":[]}}"#))).features4
        XCTAssertFalse(f4.forwarding)
    }

    func testScheduledFolderQuickReplyPinSavedDecode() throws {
        let s = try XCTUnwrap(MessagingFeatures4Decoder.scheduled(try json(
            #"{"id":"s1","conversationId":"c1","text":"hi","sendAt":"2026-11-16T09:00:00Z","state":"failed","sentMessageId":null,"failureReason":"blocked"}"#)))
        XCTAssertEqual(s.state, .failed)
        XCTAssertTrue(s.isOpen)
        XCTAssertNil(MessagingFeatures4Decoder.scheduled(try json(#"{"id":"s1","conversationId":"c1"}"#)))
        let f = try XCTUnwrap(MessagingFeatures4Decoder.folder(try json(#"{"id":"f","name":"Work","emoji":null,"sortOrder":2,"conversationIds":["a","b"]}"#)))
        XCTAssertEqual(f.conversationIDs, ["a", "b"])
        XCTAssertNil(f.emoji)
        let q = try XCTUnwrap(MessagingFeatures4Decoder.quickReply(try json(#"{"id":"q","shortcut":"omw","text":"On my way"}"#)))
        XCTAssertEqual(q.shortcut, "omw")
        let p = try XCTUnwrap(MessagingFeatures4Decoder.pin(try json(#"{"messageId":"m","message":{"body":"Hello","sender":{"displayName":"Ana"}}}"#)))
        XCTAssertEqual(p.text, "Hello")
        XCTAssertEqual(p.senderName, "Ana")
        let saved = try XCTUnwrap(MessagingFeatures4Decoder.saved(try json(#"{"messageId":"m","conversationId":"c","savedAt":"2026-11-15T10:00:00Z","message":{"body":"x"}}"#)))
        XCTAssertEqual(saved.conversationID, "c")
    }

    func testForwardResultsKeepOrderAndReasons() throws {
        let results = MessagingFeatures4Decoder.forwardResults(try json(
            #"{"results":[{"conversationId":"a","ok":true,"message":{}},{"conversationId":"b","ok":false,"error":{"code":"FORBIDDEN","reason":"blocked"}}]}"#))
        XCTAssertEqual(results.map(\.conversationID), ["a", "b"])
        XCTAssertTrue(results[0].ok)
        XCTAssertEqual(results[1].reason, "blocked")
        XCTAssertEqual(ForwardFailureText.text("blocked"), "Can't forward: blocked")
        XCTAssertEqual(ForwardFailureText.text("SERVER_ERROR"), "Didn't send")
    }

    func testFolderSortingIsStable() {
        let a = ChatFolder(id: "1", name: "b", emoji: nil, sortOrder: 1, conversationIDs: [])
        let b = ChatFolder(id: "2", name: "a", emoji: nil, sortOrder: 1, conversationIDs: [])
        let c = ChatFolder(id: "3", name: "z", emoji: nil, sortOrder: 0, conversationIDs: [])
        XCTAssertEqual(MessagingFeatures4Decoder.sorted([a, b, c]).map(\.id), ["3", "2", "1"])
    }

    func testQuickReplyMatcher() {
        let replies = [QuickReply(id: "1", shortcut: "omw", text: "On my way"), QuickReply(id: "2", shortcut: "ok", text: "OK!"),
                       QuickReply(id: "3", shortcut: "thanks", text: "Thank you")]
        XCTAssertEqual(QuickReplyMatcher.matches(replies, text: "/o").map(\.shortcut), ["ok", "omw"])
        XCTAssertEqual(QuickReplyMatcher.matches(replies, text: "/").count, 3)
        XCTAssertTrue(QuickReplyMatcher.matches(replies, text: "omw").isEmpty)
        XCTAssertTrue(QuickReplyMatcher.matches(replies, text: "/omw now").isEmpty)
        XCTAssertEqual(QuickReplyMatcher.matches(replies, text: "/OMW").map(\.shortcut), ["omw"])
        XCTAssertTrue(QuickReplyMatcher.isValidShortcut("on_my-way1"))
        XCTAssertFalse(QuickReplyMatcher.isValidShortcut("on my way"))
        XCTAssertFalse(QuickReplyMatcher.isValidShortcut(String(repeating: "a", count: 25)))
    }

    func testSchedulePresetsStayInsideWindow() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/London")!
        // Sunday 15 Nov 2026, 13:00 London.
        let now = calendar.date(from: DateComponents(year: 2026, month: 11, day: 15, hour: 13))!
        let presets = ScheduleSendPresets.presets(now: now, calendar: calendar)
        XCTAssertEqual(presets.map(\.title), ["In 1 hour", "Tonight, 8 PM", "Tomorrow, 9 AM"]) // Monday 9 AM == tomorrow
        let window = ScheduleSendPresets.window(now: now, minLead: 10, maxLeadDays: 365)
        XCTAssertTrue(presets.allSatisfy { window.contains($0.date) })
        // Late evening: no "Tonight".
        let late = calendar.date(from: DateComponents(year: 2026, month: 11, day: 17, hour: 19, minute: 30))!
        XCTAssertFalse(ScheduleSendPresets.presets(now: late, calendar: calendar).contains { $0.title == "Tonight, 8 PM" })
        // A 1-hour max window drops everything past it.
        XCTAssertTrue(ScheduleSendPresets.presets(now: now, calendar: calendar, maxLeadDays: 0).allSatisfy { window.contains($0.date) })
    }

    func testDisappearingNoteAndThemeConversationDecode() throws {
        XCTAssertEqual(DisappearingNote.text(ttlSeconds: 86400), "Messages now disappear after 1 day")
        XCTAssertEqual(DisappearingNote.text(ttlSeconds: nil), "Disappearing messages turned off")
        let errorText = MessagingStore.f4Error(APIError.rejected(403, "FORBIDDEN"), fallback: "x")
        XCTAssertEqual(errorText, "Only group admins can change this.")
        XCTAssertEqual(MessagingStore.f4Error(APIError.rejected(403, "CAPABILITY_DISABLED"), fallback: "x"), "This isn't available right now.")
    }
}

// MARK: - t169u component unification

/// Mirrors `scripts/verify-boundaries.py`: one segmented control, one sheet style, no accent action buttons.
final class ModulaComponentUnificationTests: XCTestCase {
    private struct Rule {
        let pattern: String
        let label: String
        var allowedFiles: Set<String> = []
    }

    private let rules: [Rule] = [
        Rule(pattern: #"\.pickerStyle\(\.segmented\)"#, label: "system segmented Picker"),
        Rule(pattern: #"\b(?:ModulaTabStrip|ModulaTabIndicator|ModulaEffectTabs|DiscoverScopeGlass|MessagesGlassScopeControl|ModulaMetricPicker)\b"#,
             label: "removed bespoke segmented variant"),
        Rule(pattern: #"matchedGeometryEffect\(id:\s*"[^"]*(?:pill|tab|segment|chip|scope|filter|thumb|mode)"#,
             label: "bespoke sliding selection indicator", allowedFiles: ["ModulaTabsAndSpaces.swift"]),
        Rule(pattern: #"modulaAccentCTA|\.borderedProminent\b"#, label: "accent-filled action button"),
        Rule(pattern: #"\.tint\((?:app|environment)\.appearance\.liveAccent\)"#, label: "accent-tinted control"),
        Rule(pattern: #"modulaGlass\([^\n]*tint:\s*(?:app\.appearance\.liveAccent|accent)\b[^\n]*prominent:\s*true"#,
             label: "accent-filled glass button"),
        Rule(pattern: #"\.presentationCornerRadius\("#, label: "bespoke sheet corner radius"),
        Rule(pattern: #"\.presentationDragIndicator\("#, label: "bespoke sheet grabber",
             allowedFiles: ["ModulaGlass.swift", "ModulaSheet.swift"]),
    ]

    private var sourceRoot: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appending(path: "Modula")
    }

    func testSourceTreeHasOneSegmentedControlAndNoAccentButtons() throws {
        guard let enumerator = FileManager.default.enumerator(at: sourceRoot, includingPropertiesForKeys: nil) else {
            throw XCTSkip("Source tree not reachable from the test host")
        }
        let compiled = try rules.map { ($0, try NSRegularExpression(pattern: $0.pattern)) }
        var violations: [String] = []
        var scanned = 0
        for case let url as URL in enumerator where url.pathExtension == "swift" {
            guard let text = try? String(contentsOf: url, encoding: .utf8) else { continue }
            scanned += 1
            let code = text.split(separator: "\n", omittingEmptySubsequences: false)
                .map { $0.trimmingCharacters(in: .whitespaces).hasPrefix("//") ? "" : String($0) }
                .joined(separator: "\n")
            let range = NSRange(code.startIndex..., in: code)
            for (rule, regex) in compiled where !rule.allowedFiles.contains(url.lastPathComponent) {
                for match in regex.matches(in: code, range: range) {
                    let prefix = (code as NSString).substring(to: match.range.location)
                    let line = prefix.reduce(1) { $1 == "\n" ? $0 + 1 : $0 }
                    violations.append("\(rule.label): \(url.lastPathComponent):\(line)")
                }
            }
        }
        if scanned == 0 { throw XCTSkip("Source tree not reachable from the test host") }
        XCTAssertEqual(violations, [], violations.joined(separator: "\n"))
    }

    func testSegmentedControlScrollsPastFiveSegments() {
        XCTAssertEqual(ModulaSegmentedControl<Int>.maxFixedSegments, 5)
    }

    /// Home's text tabs are top-level navigation: their floor is a
    /// full touch target plus the underline, never the 36 pt chrome
    /// height the capsule rests at.
    func testTextTabsKeepAFullTouchTarget() {
        XCTAssertGreaterThanOrEqual(ModulaSegmentedControl<Int>.textTabMinimumHeight, 44)
        XCTAssertGreaterThan(ModulaSegmentedControl<Int>.textTabMinimumHeight,
                             ModulaSegmentedControl<Int>.minimumHeight(compact: false, accessibilitySize: false))
    }

    /// The Filters menu offers exactly the filters the lower bar did,
    /// All first, so clearing is always the first row.
    func testHomeFeedFiltersKeepTheirCasesAndOrder() {
        XCTAssertEqual(HomeFeedFilter.allCases.map(\.title),
                       ["All", "Photos", "Videos", "Links", "Modules", "Thoughts"])
    }

    @MainActor
    func testPrimaryButtonColoursAreNeutralNotAccent() {
        let light = UITraitCollection(userInterfaceStyle: .light)
        let dark = UITraitCollection(userInterfaceStyle: .dark)
        let fill = UIColor(Color.modulaPrimaryFill)
        let label = UIColor(Color.modulaOnPrimary)
        // Solid black on light, solid white on dark; label inverted.
        XCTAssertEqual(fill.resolvedColor(with: light), UIColor.label.resolvedColor(with: light))
        XCTAssertEqual(fill.resolvedColor(with: dark), UIColor.label.resolvedColor(with: dark))
        XCTAssertEqual(label.resolvedColor(with: light), UIColor.systemBackground.resolvedColor(with: light))
        XCTAssertEqual(label.resolvedColor(with: dark), UIColor.systemBackground.resolvedColor(with: dark))
    }
}

// MARK: - Speed + enhancements round (t173u / t174u)

final class SpeedEnhancementsTests: XCTestCase {
    private func post(_ id: String, extra: [String: JSONValue] = [:]) -> SocialPost? {
        var fields: [String: JSONValue] = [
            "id": .string(id),
            "createdAt": .string("2026-11-15T12:00:00.000Z"),
            "kind": .string("text"),
            "text": .string("hello"),
        ]
        for (key, value) in extra { fields[key] = value }
        return SocialPayloadDecoder.post(.object(fields))
    }

    func testPinnedDecodesOnlyFromServerFlags() {
        XCTAssertEqual(post("a")?.isPinned, false)
        XCTAssertEqual(post("b", extra: ["pinned": .bool(true)])?.isPinned, true)
        XCTAssertEqual(post("c", extra: ["isPinned": .bool(true)])?.isPinned, true)
        XCTAssertEqual(post("d", extra: ["pinnedAt": .string("2026-11-01T00:00:00Z")])?.isPinned, true)
    }

    func testPinnedPostsLeadInOriginalOrder() throws {
        let a = try XCTUnwrap(post("a"))
        let b = try XCTUnwrap(post("b", extra: ["pinned": .bool(true)]))
        let c = try XCTUnwrap(post("c"))
        let d = try XCTUnwrap(post("d", extra: ["pinned": .bool(true)]))
        XCTAssertEqual(ProfilePinnedOrdering.pinnedFirst([a, b, c, d]).map(\.id), ["b", "d", "a", "c"])
        XCTAssertEqual(ProfilePinnedOrdering.pinnedFirst([a, c]).map(\.id), ["a", "c"])
    }

    func testSignpostEndWithoutBeginIsHarmless() {
        ModulaSignpost.end("ChatOpen", "never-begun")
        ModulaSignpost.begin("ChatOpen", "t")
        ModulaSignpost.end("ChatOpen", "t")
        ModulaSignpost.end("ChatOpen", "t")
        XCTAssertEqual(ModulaSignpost.measure("ImageDecode") { 42 }, 42)
    }
}


// MARK: - Audit 5 / C7: In-Mail list request ownership

/// List and folders answers in call order, each optionally held at a gate
/// (AuditRequestGate, DiscoverTests) so slow/fresh is an order the test
/// chooses. `clearMemory` deliberately does nothing: in the store it is a
/// fire-and-forget task, and these tests pin that correctness never depends
/// on it having run.
actor ScriptedInMailRepository: InMailRepository {
    enum Failure: Sendable { case rejected, transient, foldersDisabled }

    struct ListResponse: Sendable {
        var hold: String?
        var page: InMailPage?
        var failure: Failure?
    }

    struct FoldersResponse: Sendable {
        var hold: String?
        var list: InMailFolderList?
        var failure: Failure?
    }

    private let gate: AuditRequestGate
    private var listResponses: [ListResponse]
    private var foldersResponses: [FoldersResponse]
    private let cachedPage: InMailPage?
    private var listCalls: [String] = []
    private var foldersCalls = 0

    init(gate: AuditRequestGate, list: [ListResponse] = [], folders: [FoldersResponse] = [],
         cachedPage: InMailPage? = nil) {
        self.gate = gate
        self.listResponses = list
        self.foldersResponses = folders
        self.cachedPage = cachedPage
    }

    func recordedListCalls() -> [String] { listCalls }
    func recordedFoldersCalls() -> Int { foldersCalls }
    func cached() async -> InMailPage? { cachedPage }
    func clearMemory() async {}

    private func throwFailure(_ failure: Failure?) throws {
        switch failure {
        case .rejected: throw APIError.rejected(400, "VALIDATION_FAILED")
        case .transient: throw APIError.rejected(500, "SERVER_UNAVAILABLE")
        case .foldersDisabled: throw APIError.rejected(403, "CAPABILITY_DISABLED")
        case nil: return
        }
    }

    func threads(cursor: String?, filter: InMailListFilter?) async throws -> InMailPage {
        let scope = filter.map { String(describing: $0.folder) } ?? "unfiltered"
        listCalls.append("\(cursor ?? "first")|\(scope)")
        guard !listResponses.isEmpty else { throw APIError.invalidResponse }
        let response = listResponses.removeFirst()
        if let hold = response.hold { await gate.hold(hold) }
        try throwFailure(response.failure)
        return response.page ?? InMailPage(items: [], nextCursor: nil, hasMore: false)
    }

    func folders() async throws -> InMailFolderList {
        foldersCalls += 1
        guard !foldersResponses.isEmpty else { throw APIError.invalidResponse }
        let response = foldersResponses.removeFirst()
        if let hold = response.hold { await gate.hold(hold) }
        try throwFailure(response.failure)
        return response.list ?? InMailFolderList()
    }

    func thread(_ id: InMailThreadID) async throws -> (InMailThread, [InMailMessage]) { throw APIError.invalidResponse }
    func send(_ draft: InMailDraft) async throws -> InMailThread { throw APIError.invalidResponse }
    func reply(thread: InMailThreadID, body: String, idempotencyKey: String) async throws -> InMailMessage { throw APIError.invalidResponse }
    func createFolder(name: String, parentId: InMailFolderID?, colour: String?) async throws -> InMailFolder { throw APIError.invalidResponse }
    func updateFolder(_ id: InMailFolderID, name: String?, parentId: InMailFolderParentChange, colour: String?) async throws -> InMailFolder { throw APIError.invalidResponse }
    func deleteFolder(_ id: InMailFolderID) async throws -> Int { throw APIError.invalidResponse }
    func move(thread id: InMailThreadID, to folder: InMailFolderFilter, category: InMailCategory?) async throws -> InMailThreadFolderState { throw APIError.invalidResponse }
    func setImportant(thread id: InMailThreadID, important: Bool) async throws -> Bool { throw APIError.invalidResponse }
    func markRead(thread id: InMailThreadID) async throws { throw APIError.invalidResponse }
    func markUnread(thread id: InMailThreadID, unread: Bool) async throws -> Bool { throw APIError.invalidResponse }
    func mailIdentity() async throws -> InMailMailIdentity? { throw APIError.invalidResponse }
}


/// WRITTEN, NOT EXECUTED on the VPS (no Xcode toolchain); the Mac session
/// owns the first run.
@MainActor
final class InMailRequestOwnershipTests: XCTestCase {
    private func thread(_ id: String) -> InMailThread {
        InMailThread(id: id, subject: id, participants: [], preview: "",
                     unread: false, updatedAt: Date(timeIntervalSince1970: 1_700_000_000))
    }

    private func page(_ ids: [String], cursor: String? = nil) -> InMailPage {
        InMailPage(items: ids.map(thread), nextCursor: cursor, hasMore: cursor != nil)
    }

    private static var sent: InMailListFilter { InMailListFilter(folder: .system(.sent), category: nil) }

    /// A slow Sent page cannot land in the inbox that replaced it, and the
    /// inbox rows go the moment Sent is chosen, not when its page arrives.
    func testStaleRefreshSuccessIsDroppedAndRowsClearOnFolderChange() async {
        let gate = AuditRequestGate()
        let fake = ScriptedInMailRepository(gate: gate, list: [
            .init(page: page(["inbox-1"])),
            .init(hold: "sent", page: page(["sent-1"])),
            .init(page: page(["inbox-2"])),
        ])
        let store = InMailStore(repository: fake)
        await store.refresh()
        let stale = Task { await store.applyFilter(Self.sent) }
        await gate.waitForArrival("sent")
        XCTAssertTrue(store.threads.isEmpty)
        await store.applyFilter(InMailListFilter())
        await gate.release("sent")
        await stale.value
        XCTAssertEqual(store.threads.map(\.id), ["inbox-2"])
        XCTAssertEqual(store.loadState, .loaded)
    }

    /// A stale failure fails nothing and banners nothing.
    func testStaleRefreshFailureIsDropped() async {
        let gate = AuditRequestGate()
        let fake = ScriptedInMailRepository(gate: gate, list: [
            .init(hold: "sent", failure: .rejected),
            .init(page: page(["inbox-1"])),
        ])
        let store = InMailStore(repository: fake)
        let stale = Task { await store.applyFilter(Self.sent) }
        await gate.waitForArrival("sent")
        await store.applyFilter(InMailListFilter())
        await gate.release("sent")
        await stale.value
        XCTAssertEqual(store.threads.map(\.id), ["inbox-1"])
        XCTAssertEqual(store.loadState, .loaded)
        XCTAssertNil(store.actionError)
    }

    /// The transient retry repeats the captured request, never the live
    /// filter, and its late answer is still dropped.
    func testTransientRetryKeepsTheCapturedFilter() async {
        let gate = AuditRequestGate()
        let fake = ScriptedInMailRepository(gate: gate, list: [
            .init(hold: "sent", failure: .transient),
            .init(page: page(["inbox-1"])),
            .init(page: page(["sent-1"])),
        ])
        let store = InMailStore(repository: fake)
        let stale = Task { await store.applyFilter(Self.sent) }
        await gate.waitForArrival("sent")
        await store.applyFilter(InMailListFilter())
        await gate.release("sent")
        await stale.value
        let calls = await fake.recordedListCalls()
        XCTAssertEqual(calls.count, 3)
        XCTAssertTrue(calls[2].contains("sent"), calls[2])
        XCTAssertEqual(store.threads.map(\.id), ["inbox-1"])
    }

    /// A page in flight for the old folder appends nothing to the new one.
    func testStaleLoadMoreIsDropped() async {
        let gate = AuditRequestGate()
        let fake = ScriptedInMailRepository(gate: gate, list: [
            .init(page: page(["inbox-1"], cursor: "c1")),
            .init(hold: "more", page: page(["inbox-2"])),
            .init(page: page(["sent-1"])),
        ])
        let store = InMailStore(repository: fake)
        await store.refresh()
        let paging = Task { await store.loadMore() }
        await gate.waitForArrival("more")
        await store.applyFilter(Self.sent)
        await gate.release("more")
        await paging.value
        XCTAssertEqual(store.threads.map(\.id), ["sent-1"])
        XCTAssertFalse(store.loadingMore)
        XCTAssertNil(store.actionError)
    }

    /// The previous account's in-flight list cannot repopulate the next
    /// account's inbox.
    func testAccountSwitchDropsTheInFlightList() async {
        let gate = AuditRequestGate()
        let fake = ScriptedInMailRepository(gate: gate, list: [
            .init(hold: "old", page: page(["old-account"])),
            .init(page: page(["new-account"])),
        ])
        let store = InMailStore(repository: fake)
        let stale = Task { await store.refresh() }
        await gate.waitForArrival("old")
        store.resetForAccountChange()
        await store.refresh()
        await gate.release("old")
        await stale.value
        XCTAssertEqual(store.threads.map(\.id), ["new-account"])
        XCTAssertEqual(store.loadState, .loaded)
    }

    /// Cold start with two callers: the second joins the folders load, so
    /// no list goes out with folder params before the flag is known.
    func testColdFoldersCallerJoinsTheLoadInFlight() async {
        let gate = AuditRequestGate()
        let fake = ScriptedInMailRepository(
            gate: gate,
            list: [.init(page: page(["a"])), .init(page: page(["a"]))],
            folders: [.init(hold: "folders", failure: .foldersDisabled)]
        )
        let store = InMailStore(repository: fake)
        let first = Task { await store.loadIfNeeded() }
        await gate.waitForArrival("folders")
        let second = Task { await store.loadIfNeeded() }
        // Let the second caller reach the join before folders answers.
        await Task.yield()
        await gate.release("folders")
        await first.value
        await second.value
        let foldersCalls = await fake.recordedFoldersCalls()
        let listCalls = await fake.recordedListCalls()
        XCTAssertEqual(foldersCalls, 1)
        XCTAssertTrue(listCalls.allSatisfy { $0.hasSuffix("unfiltered") }, "\(listCalls)")
        XCTAssertTrue(store.foldersDisabled)
        XCTAssertEqual(store.threads.map(\.id), ["a"])
    }

    /// A direct refresh that meets the folders flag learns it and serves
    /// the plain list instead of failing.
    func testFoldersOffRefreshFallsBackUnfiltered() async {
        let gate = AuditRequestGate()
        let fake = ScriptedInMailRepository(gate: gate, list: [
            .init(failure: .foldersDisabled),
            .init(page: page(["a"])),
        ])
        let store = InMailStore(repository: fake)
        await store.refresh()
        let calls = await fake.recordedListCalls()
        XCTAssertEqual(calls.count, 2)
        XCTAssertTrue(calls[1].hasSuffix("unfiltered"), calls[1])
        XCTAssertTrue(store.foldersDisabled)
        XCTAssertEqual(store.threads.map(\.id), ["a"])
        XCTAssertEqual(store.loadState, .loaded)
    }

    /// The unfiltered cached page answers neither a filtered request nor
    /// the next account, even if the cache clear has not run yet.
    func testCachedPageIsNeitherWrongFolderNorWrongAccount() async {
        let gate = AuditRequestGate()
        let filtered = ScriptedInMailRepository(
            gate: gate, list: [.init(failure: .rejected)], cachedPage: page(["cached"]))
        let filteredStore = InMailStore(repository: filtered)
        await filteredStore.refresh()
        XCTAssertTrue(filteredStore.threads.isEmpty)
        guard case .failed = filteredStore.loadState else {
            return XCTFail("expected failed, got \(filteredStore.loadState)")
        }

        let fake = ScriptedInMailRepository(
            gate: gate,
            list: [
                .init(failure: .foldersDisabled),
                .init(page: page(["old-account"])),
                .init(failure: .rejected),
            ],
            folders: [.init(failure: .foldersDisabled)],
            cachedPage: page(["old-account"])
        )
        let store = InMailStore(repository: fake)
        await store.refresh()
        XCTAssertEqual(store.threads.map(\.id), ["old-account"])
        store.resetForAccountChange()
        await store.loadFoldersIfNeeded()
        await store.refresh()
        XCTAssertTrue(store.threads.isEmpty)
        guard case .failed = store.loadState else {
            return XCTFail("expected failed, got \(store.loadState)")
        }
    }
}

// MARK: - Screen pass B: Activity flow and In-Mail links

final class ActivityRowOpenTargetTests: XCTestCase {
    private func event(destination: ActivityDestination, kind: ActivityEventKind = .system) -> ActivityEvent {
        ActivityEvent(
            id: "n1", kind: kind, actor: nil, actors: [], createdAt: Date(), isRead: false,
            subject: nil, preview: nil, destination: destination,
            descriptionText: "update", groupHint: nil, requestID: nil
        )
    }

    func testRealDestinationsAreKept() {
        XCTAssertEqual(ActivityRowOpenTarget.resolve(event: event(destination: .post("p1")), mode: .all),
                       .destination(.post("p1", .root)))
        XCTAssertEqual(ActivityRowOpenTarget.resolve(event: event(destination: .module("m1")), mode: .all),
                       .destination(.productHub(.module("m1", .overview))))
        XCTAssertEqual(ActivityRowOpenTarget.resolve(event: event(destination: .activityRequests, kind: .followRequest), mode: .all),
                       .destination(.activity(.requests)))
    }

    func testDestinationlessAndSelfRequestRowsOpenDetail() {
        XCTAssertEqual(ActivityRowOpenTarget.resolve(event: event(destination: .none), mode: .all), .detail("n1"))
        XCTAssertEqual(ActivityRowOpenTarget.resolve(event: event(destination: .activityRequests, kind: .followRequest), mode: .requests),
                       .detail("n1"))
    }
}

final class InMailPlainTextLinksTests: XCTestCase {
    func testOnlyExplicitWebAddressesLink() {
        let text = "See https://example.com/a?b=1, or www.example.com, mail a@example.com, modula://x, javascript:alert(1)"
        XCTAssertEqual(InMailPlainTextLinks.urls(in: text).map(\.absoluteString), ["https://example.com/a?b=1"])
    }

    func testPunctuationAndBrackets() {
        XCTAssertEqual(InMailPlainTextLinks.urls(in: "(https://example.com/x).").map(\.absoluteString),
                       ["https://example.com/x"])
        XCTAssertEqual(InMailPlainTextLinks.urls(in: "https://example.com/x_(y) end").map(\.absoluteString),
                       ["https://example.com/x_(y)"])
        XCTAssertTrue(InMailPlainTextLinks.urls(in: "https://nodot/x").isEmpty)
    }

    func testPlainTextIsUnchanged() {
        let text = "*not markup* https://example.com/a.  Next line"
        XCTAssertEqual(String(InMailPlainTextLinks.attributed(text).characters), text)
    }
}

final class UtilityPanelHostTests: XCTestCase {
    func testBoundedArithmeticAndConversions() {
        XCTAssertEqual(UtilityPanelLogic.calculate(2, "+", 3), 5)
        XCTAssertNil(UtilityPanelLogic.calculate(1, "÷", 0))
        XCTAssertNil(UtilityPanelLogic.calculate(1, "eval", 1))
        XCTAssertEqual(UtilityPanelLogic.convert(1, from: "km", to: "m"), 1_000)
        XCTAssertEqual(UtilityPanelLogic.convert(0, from: "°C", to: "°F"), 32)
        XCTAssertNil(UtilityPanelLogic.convert(.greatestFiniteMagnitude, from: "°C", to: "°F"))
        XCTAssertNil(UtilityPanelLogic.convert(1, from: "km", to: "kg"))
        // Every admitted category renders units, symbols never repeat
        // across categories, and definitions hold exactly.
        XCTAssertEqual(UtilityPanelLogic.converterCategories.count, 12)
        let allUnits = UtilityPanelLogic.converterCategories.flatMap { UtilityPanelLogic.units(for: $0) }
        XCTAssertTrue(UtilityPanelLogic.converterCategories.allSatisfy { !UtilityPanelLogic.units(for: $0).isEmpty })
        XCTAssertEqual(Set(allUnits).count, allUnits.count)
        XCTAssertTrue(UtilityPanelLogic.units(for: "currency").isEmpty)
        XCTAssertEqual(UtilityPanelLogic.convert(1, from: "US gal", to: "US fl oz") ?? 0, 128, accuracy: 1e-9)
        XCTAssertEqual(UtilityPanelLogic.convert(1, from: "ha", to: "m\u{00B2}"), 10_000)
        XCTAssertEqual(UtilityPanelLogic.convert(1, from: "acre", to: "ft\u{00B2}") ?? 0, 43_560, accuracy: 1e-6)
        XCTAssertEqual(UtilityPanelLogic.convert(36, from: "km/h", to: "m/s") ?? 0, 10, accuracy: 1e-12)
        XCTAssertEqual(UtilityPanelLogic.convert(1, from: "week", to: "day"), 7)
        XCTAssertEqual(UtilityPanelLogic.convert(1, from: "GiB", to: "B"), 1_073_741_824)
        XCTAssertEqual(UtilityPanelLogic.convert(1, from: "GB", to: "B"), 1_000_000_000)
        XCTAssertEqual(UtilityPanelLogic.convert(1, from: "atm", to: "Pa"), 101_325)
        XCTAssertEqual(UtilityPanelLogic.convert(1, from: "kWh", to: "kJ"), 3_600)
        XCTAssertEqual(UtilityPanelLogic.convert(1, from: "hp (mech)", to: "W") ?? 0,
                       745.6998715822702, accuracy: 1e-9)
        XCTAssertEqual(UtilityPanelLogic.convert(1, from: "turn", to: "\u{00B0}"), 360)
        XCTAssertEqual(UtilityPanelLogic.convert(Double.pi, from: "rad", to: "\u{00B0}") ?? 0, 180, accuracy: 1e-12)
        XCTAssertNil(UtilityPanelLogic.convert(1, from: "L", to: "m\u{00B2}"))
        XCTAssertNil(UtilityPanelLogic.convert(1, from: "unknown", to: "unknown"))
        XCTAssertNil(UtilityPanelLogic.convert(.greatestFiniteMagnitude, from: "TB", to: "B"))
        XCTAssertEqual(UtilityPanelLogic.clock(61), "01:01")
        // Huge results stay bounded and parseable, and history drops whole
        // oldest lines rather than truncating one at the state cap.
        XCTAssertLessThan(UtilityPanelLogic.format(1e308).count, 24)
        XCTAssertNotNil(Double(UtilityPanelLogic.format(1e308)))
        let long = (0..<10).map { String(repeating: "\($0)", count: 80) }.joined(separator: "\n")
        let history = UtilityPanelLogic.history(adding: "1 + 1 = 2", to: long)
        XCTAssertLessThanOrEqual(history.count, 500)
        XCTAssertTrue(history.hasPrefix("1 + 1 = 2\n"))
        XCTAssertTrue(history.split(separator: "\n").dropFirst().allSatisfy { $0.count == 80 })
    }

    func testPrivateStateIsScopedAndPurgedWithAccount() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store = UtilityPanelStateStore(accountID: "a", moduleID: "timer", cacheRoot: root)
        store.update(["timer.end": "123"], current: [:])
        XCTAssertEqual(store.load()["timer.end"], "123")
        XCTAssertTrue(UtilityPanelStateStore(accountID: "b", moduleID: "timer", cacheRoot: root).load().isEmpty)
        XCTAssertTrue(UtilityPanelStateStore(accountID: nil, moduleID: "timer", cacheRoot: root).load().isEmpty)
        try ModuleArtifactStore(root: root).purgeAllAccounts()
        XCTAssertTrue(store.load().isEmpty)
    }

    /// Two utilities alive at once hold stale snapshots; a merge-on-save
    /// must never let the second write delete the first's state.
    func testSiblingUtilitiesDoNotClobberEachOther() {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let timer = UtilityPanelStateStore(accountID: "a", moduleID: "m", cacheRoot: root)
        let calc = UtilityPanelStateStore(accountID: "a", moduleID: "m", cacheRoot: root)
        let timerSnapshot = timer.load()
        let calcSnapshot = calc.load()
        timer.update(["timer.end": "999"], current: timerSnapshot)
        let merged = calc.update(["calc.history": "1 + 1 = 2"], current: calcSnapshot)
        XCTAssertEqual(merged["timer.end"], "999")
        XCTAssertEqual(timer.load(), ["timer.end": "999", "calc.history": "1 + 1 = 2"])
        // A nil change deletes only its own key.
        timer.update(["timer.end": nil], current: timerSnapshot)
        XCTAssertEqual(timer.load(), ["calc.history": "1 + 1 = 2"])
        // Over the 64-key cap the just-written key survives, deterministically.
        var many: [String: String?] = [:]
        for index in 0..<70 { many[String(format: "k%02d", index)] = "v" }
        timer.update(many, current: [:])
        let after = timer.update(["zz.end": "1"], current: [:])
        XCTAssertEqual(after.count, 64)
        XCTAssertEqual(after["zz.end"], "1")
        XCTAssertEqual(timer.load(), after)
    }

    /// The server validator's contract, enforced again at parse: a package
    /// that never passed ingest gets no softer host.
    func testUtilityParseIsFailClosed() throws {
        func frontend(children: [[String: Any]], states: [String: Any]? = nil,
                      capabilities: [String] = ["ui.utilityTimer@1", "ui.utilityCalculator@1", "ui.utilityConverter@1"]) throws -> Data {
            var view: [String: Any] = ["id": "home", "kind": "dashboard",
                                       "root": ["type": "section", "children": children]]
            if let states { view["states"] = states }
            return try JSONSerialization.data(withJSONObject: [
                "schema": "modula.frontend.1.0", "frontendSchemaVersion": "1.0.0",
                "productId": "p", "releaseVersion": "1.0.0", "entry": "home",
                "accessibility": ["declaration": "host-baseline-with-product-semantics",
                                  "screenReader": true, "scalableText": true,
                                  "keyboardNavigation": true, "reduceMotion": true],
                "capabilities": ["required": capabilities], "views": [view],
            ])
        }
        func parse(_ data: Data) throws -> ProductUIDocument {
            try ProductUIDocument.parse(data: data, productId: "p", version: "1.0.0")
        }
        let timer: [String: Any] = ["id": "timer", "type": "utilityTimer", "text": "Timer", "presets": [60, 300]]
        let calc: [String: Any] = ["id": "calc", "type": "utilityCalculator", "text": "Calculator",
                                   "accessibility": ["label": "Calculator", "role": "group"]]
        let conv: [String: Any] = ["id": "conv", "type": "utilityConverter", "category": "length"]
        XCTAssertNoThrow(try parse(frontend(children: [timer, calc, conv])))
        XCTAssertNoThrow(try parse(frontend(children: [], states: ["empty": timer])))
        for category in UtilityPanelLogic.converterCategories {
            var node = conv; node["category"] = category
            XCTAssertNoThrow(try parse(frontend(children: [node])), category)
        }

        func with(_ node: [String: Any], _ key: String, _ value: Any) -> [String: Any] {
            var copy = node; copy[key] = value; return copy
        }
        let rejected: [(String, [[String: Any]])] = [
            ("duplicate id", [timer, with(calc, "id", "timer")]),
            ("17 utilities", (0..<17).map { ["id": "u\($0)", "type": "utilityTimer"] }),
            ("per-record template", [["type": "recordList", "children": [timer]]]),
            ("list template", [["type": "list", "children": [timer]]]),
            ("fallback is walked", [["type": "section", "fallback": with(timer, "presets", [999_999])]]),
            ("presets not an array", [with(timer, "presets", "60")]),
            ("empty presets", [with(timer, "presets", [Int]())]),
            ("fractional preset", [with(timer, "presets", [1.5])]),
            ("duplicate presets", [with(timer, "presets", [60, 60])]),
            ("smuggled formula", [with(calc, "formula", "1+1")]),
            ("smuggled factor", [with(conv, "factor", 2)]),
            ("smuggled children", [with(timer, "children", [[String: Any]]())]),
            ("presets on a calculator", [with(calc, "presets", [60])]),
            ("category on a timer", [with(timer, "category", "length")]),
            ("currency category", [with(conv, "category", "currency")]),
            ("text is an object", [with(timer, "text", ["en": "Timer"])]),
            ("text too long", [with(timer, "text", String(repeating: "x", count: 121))]),
            ("accessibility tree", [with(timer, "accessibility", ["label": "T", "tree": ["deep": true]])]),
            ("accessibility label too long", [with(timer, "accessibility", ["label": String(repeating: "x", count: 201)])]),
            ("unknown utility kind", [["id": "x", "type": "utilityClock"]]),
            ("unsafe id", [with(timer, "id", "../timer")]),
        ]
        for (name, children) in rejected {
            XCTAssertThrowsError(try parse(frontend(children: children)), name) { error in
                guard case ProductUIDocument.ParseError.invalidUtility = error else {
                    return XCTFail("\(name): wrong error \(error)")
                }
            }
        }
        // Document-wide: a state cannot reuse a root id, and an undeclared
        // capability is rejected however well-formed the node is.
        XCTAssertThrowsError(try parse(frontend(children: [timer], states: ["empty": timer])))
        XCTAssertThrowsError(try parse(frontend(children: [timer], capabilities: [])))
    }
}

// MARK: - Downloadable panels and themes (2026-12-13)

final class PanelThemePackageTests: XCTestCase {
    private let panelID = "digital.modula.panel.calculator"
    private let themeID = "digital.modula.themes.north-sea"

    private func frontend(version: String) throws -> Data {
        try JSONSerialization.data(withJSONObject: [
            "schema": "modula.frontend.1.0", "frontendSchemaVersion": "1.0.0",
            "productId": panelID, "releaseVersion": version, "entry": "home",
            "accessibility": ["declaration": "host-baseline-with-product-semantics",
                              "screenReader": true, "scalableText": true,
                              "keyboardNavigation": true, "reduceMotion": true],
            "capabilities": ["required": ["ui.utilityCalculator@1"]],
            "views": [["id": "home", "kind": "dashboard",
                       "root": ["type": "section", "children": [[
                           "id": "calc", "type": "utilityCalculator", "text": "Calculator",
                           "accessibility": ["label": "Calculator", "role": "group"],
                       ]]]]],
        ], options: [.sortedKeys])
    }

    private func themeJSON(version: String = "1.0.0") -> Data {
        Data("""
        {"schema":"modula.theme.1","id":"\(themeID)","version":"\(version)","themeAPI":1,
         "name":{"en-GB":"North Sea","ro":"Marea Nordului"},
         "summary":{"en-GB":"Deep teal water and sea-glass light."},
         "accent":"#2F7F8C","onAccent":"#FFFFFF",
         "light":{"canvas":"#EEF5F6","surface":"#FFFFFF","elevated":"#DEECEE","textPrimary":"#10242A","textSecondary":"#3E5A61","textSecondaryHighContrast":"#243E45","textTertiary":"#506C73"},
         "dark":{"canvas":"#0C1B20","surface":"#14282F","elevated":"#172E37","textPrimary":"#EAF5F7","textSecondary":"#B9D2D8","textSecondaryHighContrast":"#D8E9ED","textTertiary":"#93B3BB"}}
        """.utf8)
    }

    /// A real ustar archive with a `modula.package-files.1` inventory.
    private func archive(_ files: [String: Data]) throws -> Data {
        var all = files
        let inventory: [String: Any] = ["schema": "modula.package-files.1",
                                        "files": files.mapValues(WebGamePackage.digest)]
        all["package.files.json"] = try JSONSerialization.data(withJSONObject: inventory, options: [.sortedKeys])
        var tar = Data()
        for path in all.keys.sorted() {
            let bytes = all[path]!
            tar.append(Self.header(path, size: bytes.count))
            tar.append(bytes)
            tar.append(Data(count: (512 - bytes.count % 512) % 512))
        }
        tar.append(Data(count: 1_024))
        var length = compressBound(uLong(tar.count))
        var output = [UInt8](repeating: 0, count: Int(length))
        let status = tar.withUnsafeBytes { raw in
            compress2(&output, &length, raw.bindMemory(to: Bytef.self).baseAddress, uLong(tar.count), Z_BEST_COMPRESSION)
        }
        guard status == Z_OK else { throw WebGamePackageError.invalid("fixture compression") }
        return Data(output.prefix(Int(length)))
    }

    private static func header(_ path: String, size: Int) -> Data {
        var bytes = [UInt8](repeating: 0, count: 512)
        func put(_ text: String, _ offset: Int) { for (index, byte) in text.utf8.enumerated() { bytes[offset + index] = byte } }
        func octal(_ value: Int, _ width: Int) -> String {
            let digits = String(value, radix: 8)
            return String(repeating: "0", count: max(0, width - digits.count)) + digits
        }
        put(path, 0); put("0000644\0", 100); put("0000000\0", 108); put("0000000\0", 116)
        put(octal(size, 11) + "\0", 124); put("00000000000\0", 136); put("        ", 148)
        put("0", 156); put("ustar\0", 257); put("00", 263)
        put(octal(bytes.reduce(0) { $0 + Int($1) }, 6) + "\0 ", 148)
        return Data(bytes)
    }

    private func plan(requested: String, rows: [(id: String, category: String, media: String,
                                                 deps: [String], caps: [String])]) throws -> PackageInstallPlan {
        let signature = Data(repeating: 251, count: 64).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
        let packages: [JSONValue] = rows.enumerated().map { index, row in
            let digest = String(repeating: String(index + 1), count: 64)
            return .object([
                "schemaVersion": .string("modula.package.1"), "packageId": .string(row.id),
                "publisherId": .string("modula"), "category": .string(row.category),
                "version": .string("1.0.0"), "releaseId": .string("release-\(row.id)"),
                "artifact": .object([
                    "sha256": .string(digest), "compressedSizeBytes": .number(1024),
                    "installedSizeEstimateBytes": .number(4096), "mediaType": .string(row.media),
                    "download": .object(["pathOrUrl": .string("/v1/registry/artifacts/\(digest)"),
                                           "authorization": .string("bearer"), "range": .bool(true)]),
                ]),
                "signature": .object(["algorithm": .string("Ed25519"), "keyId": .string("qa-key"),
                                       "signature": .string(signature),
                                       "statementDigest": .string(String(repeating: "b", count: 64))]),
                "trust": .object(["verified": .bool(true), "publisherVerified": .bool(true), "revoked": .bool(false)]),
                "minimumHostVersion": .string(">=1.0.0"), "platforms": .array([.string("ios")]),
                "dependencies": .array(row.deps.map { .object(["packageId": .string($0)]) }),
                "requiredCapabilities": .array(row.caps.map(JSONValue.string)),
                "cachePolicy": .string("retain-while-owned"), "sharing": .string("account-private"),
            ])
        }
        let lock: JSONValue = .object([
            "schemaVersion": .string("modula.package-lock.1"), "requested": .array([.string(requested)]),
            "packages": .array(packages), "aggregateCompressedBytes": .number(1024),
            "aggregateInstalledEstimateBytes": .number(4096), "newDownloadBytes": .number(1024),
            "reusedArtifactDigests": .array([]),
        ])
        return try XCTUnwrap(PackageInstallPlan(
            json: .object(["lock": lock, "lockSha256": .string(CanonicalJSON.sha256Hex(lock))]),
            requested: requested))
    }

    @MainActor
    func testPlanShapesAreRootOnlyAndFailClosed() throws {
        let gzip = "application/gzip"
        func valid(_ plan: PackageInstallPlan, _ id: String, _ kind: String) -> Bool {
            (try? ProductHubStore.validateSupportedPackagePlan(plan, moduleID: id, productKind: kind)) != nil
        }
        // The parser admits the new categories, and root-only plans pass.
        XCTAssertTrue(valid(try plan(requested: panelID, rows: [
            (panelID, "panel", gzip, [], ["ui.utilityCalculator@1"])]), panelID, "panel"))
        XCTAssertTrue(valid(try plan(requested: themeID, rows: [
            (themeID, "theme", gzip, [], [])]), themeID, "theme"))
        // A panel or theme as a module dependency, an extra package, a
        // dependency of their own, wrong media, a theme requiring
        // anything, and an unhosted panel capability all fail closed.
        let moduleID = "digital.modula.module"
        XCTAssertFalse(valid(try plan(requested: moduleID, rows: [
            (moduleID, "module", gzip, [panelID], []), (panelID, "panel", gzip, [], [])]), moduleID, "module"))
        XCTAssertFalse(valid(try plan(requested: moduleID, rows: [
            (moduleID, "module", gzip, [themeID], []), (themeID, "theme", gzip, [], [])]), moduleID, "module"))
        XCTAssertFalse(valid(try plan(requested: panelID, rows: [
            (panelID, "panel", gzip, [], []), (moduleID, "module", gzip, [], [])]), panelID, "panel"))
        XCTAssertFalse(valid(try plan(requested: themeID, rows: [
            (themeID, "theme", "application/zip", [], [])]), themeID, "theme"))
        XCTAssertFalse(valid(try plan(requested: themeID, rows: [
            (themeID, "theme", gzip, [], ["ui.utilityTimer@1"])]), themeID, "theme"))
        XCTAssertFalse(valid(try plan(requested: panelID, rows: [
            (panelID, "panel", gzip, [], ["ui.unknown@9"])]), panelID, "panel"))
        XCTAssertEqual(PackageMediaCompatibility.dispatch(
            schemaVersion: PackageMediaCompatibility.packageSchemaVersion,
            category: "panel", mediaType: gzip), .panelContent)
        XCTAssertNil(PackageMediaCompatibility.dispatch(
            schemaVersion: PackageMediaCompatibility.packageSchemaVersion,
            category: "theme", mediaType: "application/json"))
    }

    @MainActor
    func testPanelArchiveLifecycleRollbackAndPurge() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("panel-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let first = try frontend(version: "1.0.0")
        let firstArchive = try archive([
            PanelContentPackage.frontendPath: first, "LICENSE": Data("MIT".utf8),
            "art/icon.png": Data([137, 80, 78, 71]),
        ])
        let package = try PanelContentPackage(archive: firstArchive,
                                              expectedSha256: WebGamePackage.digest(firstArchive))
        // Script, HTML, CSS, SVG and text members are refused however
        // valid the inventory; tampered bytes never parse.
        for member in ["app.js", "index.html", "style.css", "art.svg", "readme.txt"] {
            let bad = try archive([PanelContentPackage.frontendPath: first, member: Data("x".utf8)])
            XCTAssertThrowsError(try PanelContentPackage(
                archive: bad, expectedSha256: WebGamePackage.digest(bad)), member)
        }
        var tampered = firstArchive; tampered[tampered.startIndex] ^= 0xff
        XCTAssertThrowsError(try PanelContentPackage(
            archive: tampered, expectedSha256: WebGamePackage.digest(tampered)))

        func manifest(_ version: String) -> ModuleManifest {
            ModuleManifest(id: panelID, name: "Calculator", version: version, runtime: "declarative",
                           entry: "product-ui", permissions: [], minHostVersion: ">=1.0.0",
                           minBridgeVersion: "0.1.0", collections: [])
        }
        let controller = ModuleActivationController(store: ModuleArtifactStore(root: root))
        let second = try frontend(version: "1.1.0")
        // Frontend substitution: another release's frontend over this archive.
        XCTAssertThrowsError(try controller.stageVerified(
            accountID: "a", moduleId: panelID, version: "1.1.0", releaseId: "sub",
            frontend: second, frontendSha256: WebGamePackage.digest(second),
            mediaType: ProductUIDocument.mediaType, hostManifest: manifest("1.1.0"), descriptor: nil,
            panelArchive: firstArchive, panelPackageSha256: package.sha256))
        try controller.stageVerified(
            accountID: "a", moduleId: panelID, version: "1.0.0", releaseId: "panel-1",
            frontend: first, frontendSha256: WebGamePackage.digest(first),
            mediaType: ProductUIDocument.mediaType, hostManifest: manifest("1.0.0"), descriptor: nil,
            panelArchive: firstArchive, panelPackageSha256: package.sha256)
        let active = try controller.activate(accountID: "a", moduleId: panelID)
        XCTAssertEqual(active.panelPackageSha256, package.sha256)
        XCTAssertNil(active.modulePackageSha256)
        XCTAssertEqual(try controller.store.frontendData(for: active), first)

        let secondArchive = try archive([PanelContentPackage.frontendPath: second])
        try controller.stageVerified(
            accountID: "a", moduleId: panelID, version: "1.1.0", releaseId: "panel-2",
            frontend: second, frontendSha256: WebGamePackage.digest(second),
            mediaType: ProductUIDocument.mediaType, hostManifest: manifest("1.1.0"), descriptor: nil,
            panelArchive: secondArchive, panelPackageSha256: WebGamePackage.digest(secondArchive))
        controller.failNextActivationHealth = true
        XCTAssertThrowsError(try controller.activate(accountID: "a", moduleId: panelID))
        XCTAssertEqual(controller.active(accountID: "a", moduleId: panelID)?.releaseId, "panel-1")
        try controller.store.purgeAccount("a")
        XCTAssertNil(controller.active(accountID: "a", moduleId: panelID))
    }

    @MainActor
    func testThemeArchiveUpdateWaitsAndRevocationNamesThemeJSON() throws {
        let bytes = themeJSON()
        let good = try archive(["theme.json": bytes, "LICENSE": Data("MIT".utf8)])
        let package = try ThemeContentPackage(archive: good, expectedSha256: WebGamePackage.digest(good))
        XCTAssertEqual(package.themeJSON, bytes)
        XCTAssertEqual(package.themeSHA256, WebGamePackage.digest(bytes))
        XCTAssertNotEqual(package.themeSHA256, package.sha256, "theme.json digest, never the archive")
        // Artwork and frontends never ride in a theme archive.
        for member in ["cover.png", "frontend/frontend.manifest.json", "app.js"] {
            let bad = try archive(["theme.json": bytes, member: Data("x".utf8)])
            XCTAssertThrowsError(try ThemeContentPackage(
                archive: bad, expectedSha256: WebGamePackage.digest(bad)), member)
        }

        let store = DownloadedThemeStore(root: FileManager.default.temporaryDirectory
            .appendingPathComponent("theme-hub-\(UUID().uuidString)", isDirectory: true))
        try store.install(data: package.themeJSON, expectedSHA256: package.themeSHA256,
                          expectedID: themeID, expectedVersion: "1.0.0",
                          trustVerified: true, revoked: false)
        XCTAssertNil(try store.snapshot().applied, "installing never applies")
        let update = themeJSON(version: "1.1.0")
        let updateArchive = try archive(["theme.json": update])
        let updatePackage = try ThemeContentPackage(
            archive: updateArchive, expectedSha256: WebGamePackage.digest(updateArchive))
        try store.install(data: updatePackage.themeJSON, expectedSHA256: updatePackage.themeSHA256,
                          expectedID: themeID, expectedVersion: "1.1.0",
                          trustVerified: true, revoked: false)
        var entry = try XCTUnwrap(store.snapshot().entries.first)
        XCTAssertEqual(entry.release.version, "1.0.0", "the update waits")
        XCTAssertEqual(entry.pending?.version, "1.1.0")
        XCTAssertEqual(ProductHubStore.themeRevocationDigest(entry: entry, version: "1.1.0"),
                       updatePackage.themeSHA256)
        XCTAssertNotEqual(ProductHubStore.themeRevocationDigest(entry: entry, version: "1.1.0"),
                          updatePackage.sha256)
        try store.revoke(id: themeID,
                         sha256: try XCTUnwrap(ProductHubStore.themeRevocationDigest(entry: entry, version: "1.1.0")))
        entry = try XCTUnwrap(store.snapshot().entries.first)
        XCTAssertNil(entry.pending, "a revoked update stops waiting")
        XCTAssertEqual(entry.release.version, "1.0.0")
    }

    func testReviewNoticesNameUtilityStateAndThemeNothing() {
        let panel = PackageReviewNotices.notices(productKind: "panel",
                                                 requiredCapabilities: ["ui.utilityTimer@1"])
        XCTAssertEqual(panel.count, 1)
        XCTAssertTrue(panel[0].contains("private state"))
        XCTAssertTrue(panel[0].contains("deleted with the panel or the account"))
        XCTAssertTrue(PackageReviewNotices.notices(productKind: "theme", requiredCapabilities: [])
            .first?.contains("requests nothing") == true)
        XCTAssertTrue(PackageReviewNotices.notices(productKind: "module",
                                                   requiredCapabilities: ["ui.utilityTimer@1"]).isEmpty)
    }

    // MARK: B1 — a panel is never staged frontend-only

    /// One panel on a stub registry whose hosted frontend WOULD stage
    /// through the old module path (real frontend, matching digest),
    /// and whose package plan is always absent (404). Every plan-less
    /// caller below therefore proves the gate, not a broken fixture.
    private final class PanelServer: @unchecked Sendable {
        let id: String
        let frontends: [String: Data]
        let latest: String
        private let lock = NSLock()
        private var installed: String
        private(set) var frontendRequests = 0

        init(id: String, frontends: [String: Data], installed: String, latest: String) {
            self.id = id; self.frontends = frontends
            self.installed = installed; self.latest = latest
        }

        static func text(_ value: JSONValue) -> String {
            String(decoding: (try? JSONEncoder().encode(value)) ?? Data(), as: UTF8.self)
        }
        static func ok(_ data: JSONValue) -> (Int, String) {
            (200, text(.object(["ok": .bool(true), "data": data])))
        }
        static func descriptor(id: String, version: String) -> JSONValue {
            var body: [String: JSONValue] = [
                "descriptorVersion": .string("1.0.0"), "moduleId": .string(id),
                "version": .string(version),
                "registryReleaseId": .string("panel-\(version)"),
                "trust": .object(["signatureState": .string("verified"),
                                  "revoked": .bool(false), "quarantined": .bool(false)]),
            ]
            body["descriptorSha256"] = .string(CanonicalJSON.sha256Hex(.object(body)))
            return .object(body)
        }

        func response(_ request: URLRequest) -> (Int, String) {
            lock.lock(); defer { lock.unlock() }
            let path = request.url?.path ?? ""
            let method = request.httpMethod ?? ""
            if method == "POST", path == "/v1/sessions" {
                let f = ISO8601DateFormatter()
                f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
                return (201, Self.text(.object(["ok": .bool(true), "data": .object([
                    "accessToken": .string("a"), "refreshToken": .string("r"),
                    "sessionId": .string("s"),
                    "accessExpiresAt": .string(f.string(from: Date().addingTimeInterval(900))),
                    "refreshExpiresAt": .string(f.string(from: Date().addingTimeInterval(86_400))),
                ])])))
            }
            if path == "/v1/accounts/me" {
                return Self.ok(.object(["accountId": .string("acct-panel"),
                                        "primaryHandle": .string("me"),
                                        "status": .string("active")]))
            }
            if path == "/v1/registry/products" {
                return Self.ok(.object(["items": .array([.object([
                    "moduleId": .string(id), "productKind": .string("panel"),
                    "name": .string("Calculator"), "description": .string("A panel."),
                    "publisherId": .string("modula"), "publisherName": .string("Modula"),
                    "latestVersion": .string(latest), "status": .string("published"),
                    "installable": .bool(true), "platforms": .array([.string("ios")]),
                ])])]))
            }
            if path == "/v1/modules/installed" {
                return Self.ok(.object(["items": .array([.object([
                    "moduleId": .string(id), "status": .string("enabled"),
                    "version": .string(installed)])])]))
            }
            if path == "/v1/modules/\(id)/installation-descriptor" {
                return Self.ok(.object([
                    "moduleId": .string(id), "enabled": .bool(true),
                    "currentRelease": .object(["version": .string(installed),
                                               "releaseId": .string("panel-\(installed)")])]))
            }
            if path == "/v1/modules/\(id)/frontend" {
                frontendRequests += 1
                guard let data = frontends[installed],
                      let json = try? JSONDecoder().decode(JSONValue.self, from: data),
                      let hosted = HostedModuleFrontend(json: .object([
                          "productId": .string(id), "version": .string(installed),
                          "frontend": json])) else { return (404, "{}") }
                return Self.ok(.object([
                    "productId": .string(id), "version": .string(installed),
                    "frontend": json,
                    "artifact": .object(["sha256": .string(WebGamePackage.digest(hosted.frontend))])]))
            }
            if method == "POST", path == "/v1/modules/\(id)/update" {
                if let version = SessionRouterProtocol.bodyString(request, key: "version") {
                    installed = version
                }
                return Self.ok(.object(["status": .string("enabled"),
                                        "descriptor": Self.descriptor(id: id, version: installed)]))
            }
            if method == "POST", path == "/v1/modules/\(id)/permissions/review" {
                return Self.ok(.object([:]))
            }
            // No package plan, no versions list: the plan-less world.
            return (404, #"{"ok":false,"error":{"code":"NOT_FOUND"}}"#)
        }
    }

    @MainActor
    private func panelFixture(installed: String, latest: String) async throws
        -> (store: ProductHubStore, controller: ModuleActivationController,
            server: PanelServer, root: URL) {
        let server = PanelServer(
            id: panelID,
            frontends: ["1.0.0": try frontend(version: "1.0.0"),
                        "1.1.0": try frontend(version: "1.1.0")],
            installed: installed, latest: latest)
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [SessionRouterProtocol.self]
        SessionRouterProtocol.handler = { server.response($0) }
        let client = GreenfieldClient(
            baseURL: URL(string: "https://panel-b1-\(UUID().uuidString.prefix(8)).modula.test")!,
            transport: URLSession(configuration: config))
        _ = try await client.signIn(email: "a@b.c", password: "pw")
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("panel-b1-\(UUID().uuidString)")
        let controller = ModuleActivationController(store: ModuleArtifactStore(root: root))
        let store = ProductHubStore(client: client)
        store.accountID = "acct-panel"
        store.activation = controller
        store.localDevRoots = []
        store.offlineGameCatalogueRoot = root.appendingPathComponent("offline")
        store.settlePollInterval = .milliseconds(5)
        await store.load()
        XCTAssertEqual(store.product(panelID)?.productKind, "panel")
        XCTAssertEqual(store.installations[panelID]?.version, installed)
        return (store, controller, server, root)
    }

    @MainActor
    private func stagePanelCache(_ controller: ModuleActivationController, version: String,
                                 panelPackage: Bool = false,
                                 modulePackage: Bool = false) throws {
        let bytes = try frontend(version: version)
        let packageArchive = try archive([PanelContentPackage.frontendPath: bytes,
                                   "LICENSE": Data("MIT".utf8)])
        let digest = WebGamePackage.digest(packageArchive)
        try controller.stageVerified(
            accountID: "acct-panel", moduleId: panelID, version: version,
            releaseId: "panel-\(version)", frontend: bytes,
            frontendSha256: WebGamePackage.digest(bytes),
            mediaType: ProductUIDocument.mediaType,
            hostManifest: ModuleManifest(
                id: panelID, name: "Calculator", version: version, runtime: "declarative",
                entry: "product-ui", permissions: [], minHostVersion: ">=1.0.0",
                minBridgeVersion: "0.1.0", collections: []),
            descriptor: nil,
            moduleArchive: modulePackage ? packageArchive : nil,
            modulePackageSha256: modulePackage ? digest : nil,
            panelArchive: panelPackage ? packageArchive : nil,
            panelPackageSha256: panelPackage ? digest : nil)
        _ = try controller.activate(accountID: "acct-panel", moduleId: panelID)
    }

    /// B1, every reachable plan-less caller: permission approval, update,
    /// version switch and the detail-open sequence (missing bytes →
    /// `preparePackagePlan` nil → `activateVerifiedFrontend`). None may
    /// fetch the hosted frontend, stage anything, or leave a cache that
    /// looks ready; a same-version frontend-only cache counts as missing
    /// bytes for the reviewed redownload detail and the choke point share.
    @MainActor
    func testPanelWithoutReviewedPlanNeverStagesFrontendOnly() async throws {
        defer { SessionRouterProtocol.handler = nil }
        var roots: [URL] = []
        defer { roots.forEach { try? FileManager.default.removeItem(at: $0) } }

        // allowPermissions: plans are ephemeral, refresh restores none.
        var f = try await panelFixture(installed: "1.0.0", latest: "1.0.0"); roots.append(f.root)
        _ = await f.store.allowPermissions(panelID, permissions: ["ui.utilityCalculator@1"])
        XCTAssertNil(f.controller.active(accountID: "acct-panel", moduleId: panelID),
                     "permission approval staged a frontend-only panel")
        XCTAssertEqual(f.server.frontendRequests, 0)
        XCTAssertNotNil(f.store.lifecycleErrors[panelID])

        // Already-verified panel bytes stay exactly as they are.
        try stagePanelCache(f.controller, version: "1.0.0", panelPackage: true)
        let verified = try XCTUnwrap(f.controller.active(accountID: "acct-panel", moduleId: panelID))
        _ = await f.store.allowPermissions(panelID, permissions: ["ui.utilityCalculator@1"])
        XCTAssertEqual(f.controller.active(accountID: "acct-panel", moduleId: panelID)?.panelPackageSha256,
                       verified.panelPackageSha256)
        XCTAssertEqual(f.server.frontendRequests, 0)
        XCTAssertNil(f.store.lifecycleErrors[panelID])
        XCTAssertFalse(ProductHubStore.needsReviewedRedownload(
            productKind: "panel", installedVersion: "1.0.0", cached: verified))

        // update with no discovered plan (404): the server moves, no
        // frontend-only 1.1.0 is staged behind it.
        f = try await panelFixture(installed: "1.0.0", latest: "1.1.0"); roots.append(f.root)
        _ = await f.store.update(panelID)
        XCTAssertEqual(f.store.installations[panelID]?.version, "1.1.0")
        XCTAssertNil(f.controller.active(accountID: "acct-panel", moduleId: panelID),
                     "a plan-less update staged a frontend-only panel")
        XCTAssertEqual(f.server.frontendRequests, 0)
        XCTAssertNotNil(f.store.lifecycleErrors[panelID])

        // switchVersion with no approved or discovered plan.
        f = try await panelFixture(installed: "1.0.0", latest: "1.1.0"); roots.append(f.root)
        let preview = try XCTUnwrap(ModuleVersionPreview(json: .object([
            "moduleId": .string(panelID), "fromVersion": .string("1.0.0"),
            "toVersion": .string("1.1.0"), "direction": .string("upgrade"),
            "allowed": .bool(true),
            "descriptor": PanelServer.descriptor(id: panelID, version: "1.1.0"),
        ])))
        _ = await f.store.switchVersion(panelID, preview: preview)
        XCTAssertEqual(f.store.installations[panelID]?.version, "1.1.0")
        XCTAssertNil(f.controller.active(accountID: "acct-panel", moduleId: panelID),
                     "a plan-less switch staged a frontend-only panel")
        XCTAssertEqual(f.server.frontendRequests, 0)
        XCTAssertNotNil(f.store.lifecycleErrors[panelID])

        // Detail open / choke point: a frontend-only cache AT the
        // installed version is missing bytes, so detail offers the
        // reviewed redownload and the choke point routes to the page.
        // With no plan to review, activation stages nothing and the
        // post-activation test still refuses to open it.
        f = try await panelFixture(installed: "1.0.0", latest: "1.0.0"); roots.append(f.root)
        try stagePanelCache(f.controller, version: "1.0.0")
        var cached = try XCTUnwrap(f.controller.active(accountID: "acct-panel", moduleId: panelID))
        XCTAssertNil(cached.panelPackageSha256)
        XCTAssertTrue(ProductHubStore.needsReviewedRedownload(
            productKind: "panel", installedVersion: "1.0.0", cached: cached),
            "same-version frontend-only panel must count as missing bytes")
        XCTAssertEqual(f.store.installGate(for: panelID), .untrustedRelease)
        let plan = try await f.store.preparePackagePlan(panelID, version: "1.0.0")
        XCTAssertNil(plan)
        await f.store.activateVerifiedFrontend(panelID, accountID: "acct-panel")
        XCTAssertEqual(f.server.frontendRequests, 0)
        cached = try XCTUnwrap(f.controller.active(accountID: "acct-panel", moduleId: panelID))
        XCTAssertNil(cached.panelPackageSha256, "nothing was staged over it")
        XCTAssertTrue(ProductHubStore.needsReviewedRedownload(
            productKind: "panel", installedVersion: "1.0.0", cached: cached),
            "detail must still refuse to open it")

        // A module package under a panel id is missing panel bytes too,
        // and digests only ever count for their own kind (N1).
        f = try await panelFixture(installed: "1.0.0", latest: "1.0.0"); roots.append(f.root)
        try stagePanelCache(f.controller, version: "1.0.0", modulePackage: true)
        cached = try XCTUnwrap(f.controller.active(accountID: "acct-panel", moduleId: panelID))
        XCTAssertTrue(ProductHubStore.needsReviewedRedownload(
            productKind: "panel", installedVersion: "1.0.0", cached: cached))
        XCTAssertEqual(f.store.installGate(for: panelID), .untrustedRelease)
        XCTAssertNil(ProductHubStore.kindMatchingPackageDigest(productKind: "panel", release: cached))
        XCTAssertEqual(ProductHubStore.kindMatchingPackageDigest(productKind: "module", release: cached),
                       cached.modulePackageSha256)
        XCTAssertNil(ProductHubStore.kindMatchingPackageDigest(productKind: "theme", release: cached))
        XCTAssertNil(ProductHubStore.kindMatchingPackageDigest(productKind: nil, release: cached))
        // Modules keep their plan-less same-version cache; absent and
        // other-version caches are missing for every kind.
        XCTAssertFalse(ProductHubStore.needsReviewedRedownload(
            productKind: "module", installedVersion: "1.0.0", cached: cached))
        XCTAssertTrue(ProductHubStore.needsReviewedRedownload(
            productKind: "module", installedVersion: "1.1.0", cached: cached))
        XCTAssertTrue(ProductHubStore.needsReviewedRedownload(
            productKind: "panel", installedVersion: "1.0.0", cached: nil))

        // The plan gate itself: only a real panel-category root-only
        // plan for this id is reviewed panel authority.
        let gzip = "application/gzip"
        XCTAssertFalse(ProductHubStore.hasReviewedPanelPlan(nil, moduleID: panelID))
        XCTAssertTrue(ProductHubStore.hasReviewedPanelPlan(
            try self.plan(requested: panelID, rows: [(panelID, "panel", gzip, [], [])]),
            moduleID: panelID))
        XCTAssertFalse(ProductHubStore.hasReviewedPanelPlan(
            try self.plan(requested: panelID, rows: [(panelID, "module", gzip, [], [])]),
            moduleID: panelID))
        XCTAssertFalse(ProductHubStore.hasReviewedPanelPlan(
            try self.plan(requested: panelID, rows: [(panelID, "theme", gzip, [], [])]),
            moduleID: panelID))
        XCTAssertFalse(ProductHubStore.hasReviewedPanelPlan(
            try self.plan(requested: panelID, rows: [
                (panelID, "panel", gzip, [], []),
                ("digital.modula.module", "module", gzip, [], [])]),
            moduleID: panelID), "an extra package is not a reviewed panel plan")
    }
}
