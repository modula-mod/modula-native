import CryptoKit
import Foundation
import Network
import Observation
import SwiftUI
import UIKit

// MARK: - Shared decoding

enum GreenfieldValueDecoder {
    /// Re-decodes an untyped Greenfield `data` payload into a typed model.
    static func decode<T: Decodable>(_ type: T.Type, from value: JSONValue) throws -> T {
        try JSONDecoder().decode(T.self, from: JSONEncoder().encode(value))
    }
}

// MARK: - Service status (`GET /v1/status`)

enum ServiceComponentState: String, Decodable, Sendable {
    case operational, degraded, outage, unknown

    init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = ServiceComponentState(rawValue: raw) ?? .unknown
    }

    var title: String {
        switch self {
        case .operational: "Operational"
        case .degraded: "Degraded"
        case .outage: "Outage"
        case .unknown: "No signal"
        }
    }

    var symbol: String {
        switch self {
        case .operational: "checkmark.circle.fill"
        case .degraded: "exclamationmark.triangle.fill"
        case .outage: "xmark.octagon.fill"
        case .unknown: "questionmark.circle"
        }
    }

    var tint: Color {
        switch self {
        case .operational: .green
        case .degraded: .orange
        case .outage: .red
        case .unknown: .secondary
        }
    }

    /// Radar energy: sweep only when there is a live, healthy signal.
    var radarEnergy: Double {
        switch self {
        case .operational: 1
        case .degraded: 0.55
        case .outage, .unknown: 0
        }
    }
}

struct ServiceStatusComponent: Decodable, Identifiable, Sendable, Equatable {
    let id: String
    let name: String
    let state: ServiceComponentState
    let latencyMs: Int?
    let lastSeenAt: String?
    let ageSeconds: Int?
    let pending: Int?

    var symbol: String {
        switch id {
        case "api": "server.rack"
        case "database": "cylinder.split.1x2"
        case "worker": "gearshape.2"
        case "jobs": "list.bullet.rectangle"
        case "mail": "envelope"
        default: "circle.grid.cross"
        }
    }

    /// Short measured detail, never invented: latency, heartbeat age or queue depth.
    var detail: String {
        if let latencyMs { return "\(latencyMs) ms" }
        if id == "worker", let ageSeconds { return "Heartbeat \(ServiceStatusFormat.age(ageSeconds)) ago" }
        if let pending { return pending == 0 ? "Queue clear" : "\(pending) waiting" }
        return state == .unknown ? "No heartbeat yet" : state.title
    }
}

struct ServiceStatusRelease: Decodable, Sendable, Equatable {
    let commit: String?
    let builtAt: String?
}

struct ServiceStatusSnapshot: Decodable, Sendable, Equatable {
    let status: ServiceComponentState
    let checkedAt: String
    let release: ServiceStatusRelease?
    let components: [ServiceStatusComponent]

    var checkedDate: Date? { ServiceStatusFormat.date(checkedAt) }
}

enum ServiceStatusFormat {
    static func age(_ seconds: Int) -> String {
        if seconds < 60 { return "\(seconds)s" }
        if seconds < 3_600 { return "\(seconds / 60)m" }
        return "\(seconds / 3_600)h"
    }

    static func date(_ iso: String) -> Date? {
        // Reuse the app-wide cached ISO-8601 parser instead of allocating per call.
        ModulaISODate.parse(iso)
    }
}

/// Device network path, measured with `NWPathMonitor`.
@MainActor @Observable
final class DeviceNetworkMonitor {
    struct Snapshot: Equatable, Sendable {
        var satisfied: Bool
        var interface: String
        var expensive: Bool
        var constrained: Bool

        var summary: String {
            guard satisfied else { return "Offline" }
            var parts = [interface]
            if constrained { parts.append("Low Data Mode") }
            if expensive { parts.append("metered") }
            return parts.joined(separator: " · ")
        }
    }

    private(set) var snapshot: Snapshot?
    private var monitor: NWPathMonitor?

    func start() {
        guard monitor == nil else { return }
        let monitor = NWPathMonitor()
        monitor.pathUpdateHandler = { [weak self] path in
            let next = Self.snapshot(for: path)
            Task { @MainActor in self?.snapshot = next }
        }
        monitor.start(queue: DispatchQueue(label: "digital.modula.settings.path"))
        self.monitor = monitor
    }

    func stop() {
        monitor?.cancel()
        monitor = nil
    }

    nonisolated static func snapshot(for path: NWPath) -> Snapshot {
        let interface: String
        if path.usesInterfaceType(.wifi) { interface = "Wi-Fi" }
        else if path.usesInterfaceType(.cellular) { interface = "Cellular" }
        else if path.usesInterfaceType(.wiredEthernet) { interface = "Ethernet" }
        else if path.status == .satisfied { interface = "Connected" }
        else { interface = "Offline" }
        return Snapshot(satisfied: path.status == .satisfied, interface: interface, expensive: path.isExpensive, constrained: path.isConstrained)
    }
}

@MainActor @Observable
final class ServiceStatusModel {
    enum Phase: Equatable {
        case idle, loading
        case loaded(ServiceStatusSnapshot, roundTripMs: Int)
        case failed(String)
    }

    private(set) var phase: Phase = .idle
    private(set) var lastRefresh: Date?

    var snapshot: ServiceStatusSnapshot? {
        if case .loaded(let snapshot, _) = phase { return snapshot }
        return nil
    }

    var overall: ServiceComponentState {
        switch phase {
        case .loaded(let snapshot, _): snapshot.status
        case .failed: .outage
        case .idle, .loading: .unknown
        }
    }

    func refresh(client: GreenfieldClient) async {
        if case .loaded = phase {} else { phase = .loading }
        let started = ContinuousClock.now
        do {
            let value = try await client.publicJSON("GET", path: "/v1/status")
            let elapsed = ContinuousClock.now - started
            let snapshot = try GreenfieldValueDecoder.decode(ServiceStatusSnapshot.self, from: value)
            let ms = Int(elapsed.components.seconds * 1_000) + Int(elapsed.components.attoseconds / 1_000_000_000_000_000)
            phase = .loaded(snapshot, roundTripMs: max(ms, 0))
        } catch {
            phase = .failed((error as? LocalizedError)?.errorDescription ?? "Modula could not be reached.")
        }
        lastRefresh = .now
    }
}

// MARK: - Support (`/v1/support/*`)

struct SupportContactInfo: Decodable, Sendable, Equatable {
    struct Limits: Decodable, Sendable, Equatable {
        let subjectMax: Int
        let messageMax: Int
        let perHour: Int
    }

    let supportEmail: String
    let categories: [String]
    let inAppCases: Bool
    let limits: Limits
    let diagnosticKeys: [String]
}

struct SupportCaseSummary: Decodable, Identifiable, Sendable, Equatable {
    let caseId: String
    let reference: String
    let category: String
    let subject: String
    let state: String
    let createdAt: String
    var id: String { caseId }
    var createdDate: Date? { ServiceStatusFormat.date(createdAt) }
}

struct SupportCaseList: Decodable, Sendable {
    let items: [SupportCaseSummary]
}

enum SupportCategory: String, CaseIterable, Identifiable, Sendable {
    case help, bug, account, privacy, safety, feedback
    var id: String { rawValue }

    var title: String {
        switch self {
        case .help: "Question"
        case .bug: "Something’s broken"
        case .account: "Account & sign-in"
        case .privacy: "Privacy & data"
        case .safety: "Safety concern"
        case .feedback: "Feedback"
        }
    }

    var symbol: String {
        switch self {
        case .help: "questionmark.bubble"
        case .bug: "ant"
        case .account: "person.crop.circle.badge.exclamationmark"
        case .privacy: "hand.raised"
        case .safety: "shield.lefthalf.filled"
        case .feedback: "lightbulb"
        }
    }
}

/// Mirrors the server limits so the form can validate before sending.
struct SupportCaseDraft: Equatable, Sendable {
    static let subjectRange = 3...140
    static let messageRange = 10...5_000

    var category: SupportCategory = .help
    var subject = ""
    var message = ""
    /// Off until the person chooses diagnostics (find 258A). Turning it
    /// on captures one set of values through `setAttachDiagnostics`;
    /// nothing here is recomputed at send time.
    var attachDiagnostics = false
    var diagnosticsCapture: SupportDiagnosticsCapture?

    var trimmedSubject: String { subject.trimmingCharacters(in: .whitespacesAndNewlines) }
    var trimmedMessage: String { message.trimmingCharacters(in: .whitespacesAndNewlines) }

    var subjectProblem: String? {
        Self.subjectRange.contains(trimmedSubject.count) ? nil : "Use 3–140 characters."
    }

    var messageProblem: String? {
        Self.messageRange.contains(trimmedMessage.count) ? nil : "Describe it in at least 10 characters."
    }

    var isValid: Bool { subjectProblem == nil && messageProblem == nil }

    /// Turn diagnostics on or off. Turning them on collects exactly
    /// once, for the account and identity in `scope`; asking again
    /// while that capture is still current collects nothing new.
    /// Turning them off discards the capture outright, and there is
    /// no capture at all without a signed-in scope.
    mutating func setAttachDiagnostics(
        _ enabled: Bool,
        scope: SupportDiagnosticsScope?,
        collect: (SupportDiagnosticsScope) -> SupportDiagnosticsCapture
    ) {
        guard enabled, let scope else {
            discardDiagnostics()
            return
        }
        if attachDiagnostics, diagnosticsCapture?.scope == scope { return }
        let fresh = collect(scope)
        guard fresh.scope == scope else {
            discardDiagnostics()
            return
        }
        diagnosticsCapture = fresh
        attachDiagnostics = true
    }

    /// The one deliberate way to replace a capture. A refresh never
    /// quietly adopts a different account or identity: if the scope
    /// has moved, the old capture goes and the person chooses again.
    mutating func refreshDiagnostics(
        scope: SupportDiagnosticsScope?,
        collect: (SupportDiagnosticsScope) -> SupportDiagnosticsCapture
    ) {
        guard attachDiagnostics else { return }
        guard let scope, diagnosticsCapture?.scope == scope else {
            discardDiagnostics()
            return
        }
        let fresh = collect(scope)
        guard fresh.scope == scope else {
            discardDiagnostics()
            return
        }
        diagnosticsCapture = fresh
    }

    mutating func discardDiagnostics() {
        attachDiagnostics = false
        diagnosticsCapture = nil
    }

    /// Account or identity switch: a capture made for someone else
    /// is not kept, let alone sent.
    mutating func diagnosticsScopeChanged(to scope: SupportDiagnosticsScope?) {
        if diagnosticsCapture == nil || diagnosticsCapture?.scope != scope { discardDiagnostics() }
    }

    /// False when diagnostics are switched on but there is no capture
    /// for the current scope. The composer blocks and explains rather
    /// than computing unseen values or dropping the choice silently.
    func diagnosticsAreSendable(currentScope: SupportDiagnosticsScope?) -> Bool {
        !attachDiagnostics || (diagnosticsCapture != nil && diagnosticsCapture?.scope == currentScope)
    }

    /// Sends the captured values verbatim, and only while the capture
    /// still belongs to the current account and identity. Fail-closed
    /// even if a caller skips `diagnosticsAreSendable`: a missing or
    /// stale capture contributes no diagnostics, never fresh ones.
    func body(currentScope: SupportDiagnosticsScope?) -> JSONValue {
        var object: [String: JSONValue] = [
            "category": .string(category.rawValue),
            "subject": .string(trimmedSubject),
            "message": .string(trimmedMessage),
        ]
        if attachDiagnostics, let capture = diagnosticsCapture,
           capture.scope == currentScope, !capture.items.isEmpty {
            object["diagnostics"] = .object(Dictionary(uniqueKeysWithValues: capture.items.map { ($0.key, JSONValue.string($0.value)) }))
        }
        return .object(object)
    }
}

/// Who a diagnostics capture was made for: the signed-in account and,
/// when acting as another identity, that identity. `nil` identity is
/// the account's own primary identity.
struct SupportDiagnosticsScope: Equatable, Sendable {
    let accountID: String
    let actingIdentityID: String?
}

/// An allowed diagnostic that is not in a capture, with the plain
/// reason. Shown to the person; never sent.
struct SupportDiagnosticMissing: Identifiable, Equatable, Sendable {
    enum Reason: Equatable, Sendable {
        /// Allowed by the server, but this app has no collector for it.
        case notCollected
        /// A real collector exists, but it had no value at capture time.
        case unavailableWhenCaptured

        var label: String {
            switch self {
            case .notCollected: "Not collected by this app"
            case .unavailableWhenCaptured: "Not available when captured"
            }
        }
    }

    let key: String
    let label: String
    let reason: Reason
    var id: String { key }
}

/// One frozen set of diagnostics: the values reviewed are the values
/// sent, until the person explicitly refreshes or discards them.
/// This is deliberately not a checksum-bound support package — no
/// hash, no receipt, no new fields (find 258A, not 258).
struct SupportDiagnosticsCapture: Equatable, Sendable {
    let scope: SupportDiagnosticsScope
    let items: [SupportDiagnostic]
    let missing: [SupportDiagnosticMissing]
    let capturedAt: Date
}

/// One device fact the member can review before it is attached to a support case.
struct SupportDiagnostic: Identifiable, Equatable, Sendable {
    let key: String
    let label: String
    let value: String
    var id: String { key }
}

enum SupportDiagnostics {
    /// Every diagnostic the server allows, with the label the person
    /// sees, in review order. One list, so the captured rows and the
    /// not-included rows can never drift apart. `runtimeState` is
    /// allowed by the server but has no collector in this app, so a
    /// capture lists it as not collected rather than inventing a value.
    static let catalogue: [(key: String, label: String)] = [
        ("appVersion", "App version"),
        ("appBuild", "Build"),
        ("buildConfiguration", "Configuration"),
        ("platform", "Platform"),
        ("osVersion", "iOS version"),
        ("deviceModel", "Device"),
        ("locale", "Language"),
        ("timeZone", "Time zone"),
        ("apiHost", "Server"),
        ("networkPath", "Network"),
        ("lowPowerMode", "Low Power Mode"),
        ("reduceMotion", "Reduce Motion"),
        ("dynamicType", "Text size"),
        ("theme", "Theme"),
        ("installedModules", "Modules loaded"),
        ("runtimeState", "Runtime state"),
        ("storageFree", "Free storage"),
    ]

    /// Keys the server accepts. Anything else is dropped client-side too.
    static let allowedKeys: [String] = catalogue.map { $0.key }

    /// Allowed keys this app deliberately does not collect.
    static let notCollectedKeys: Set<String> = ["runtimeState"]

    struct Inputs: Sendable {
        var appVersion: String?
        var appBuild: String?
        var debugBuild: Bool
        var osVersion: String
        var deviceModel: String
        var locale: String
        var timeZone: String
        var apiHost: String?
        var networkPath: String?
        var lowPowerMode: Bool
        var reduceMotion: Bool
        var dynamicType: String
        var theme: String
        var installedModules: Int
        var storageFreeBytes: Int64?
    }

    static func make(_ inputs: Inputs, allowed: [String] = allowedKeys) -> [SupportDiagnostic] {
        var items: [SupportDiagnostic] = []
        func add(_ key: String, _ value: String?) {
            guard let value, !value.isEmpty, allowed.contains(key),
                  let label = catalogue.first(where: { $0.key == key })?.label else { return }
            items.append(SupportDiagnostic(key: key, label: label, value: String(value.prefix(200))))
        }
        add("appVersion", inputs.appVersion)
        add("appBuild", inputs.appBuild)
        add("buildConfiguration", inputs.debugBuild ? "Debug" : "Release")
        add("platform", "iOS")
        add("osVersion", inputs.osVersion)
        add("deviceModel", inputs.deviceModel)
        add("locale", inputs.locale)
        add("timeZone", inputs.timeZone)
        add("apiHost", inputs.apiHost)
        add("networkPath", inputs.networkPath)
        add("lowPowerMode", inputs.lowPowerMode ? "On" : "Off")
        add("reduceMotion", inputs.reduceMotion ? "On" : "Off")
        add("dynamicType", inputs.dynamicType)
        add("theme", inputs.theme)
        add("installedModules", String(inputs.installedModules))
        if let free = inputs.storageFreeBytes {
            add("storageFree", ByteCountFormatter.string(fromByteCount: free, countStyle: .file))
        }
        return items
    }

    /// Freeze one capture. The not-included list is derived, never
    /// hand-written: every allowed catalogue entry that produced no
    /// value, and only those. A key the server does not allow for
    /// this case is neither sent nor listed as missing, and a server
    /// key outside the catalogue is ignored rather than collected.
    static func capture(
        _ inputs: Inputs,
        allowed: [String] = allowedKeys,
        scope: SupportDiagnosticsScope,
        capturedAt: Date = .now
    ) -> SupportDiagnosticsCapture {
        let items = make(inputs, allowed: allowed)
        let capturedKeys = Set(items.map { $0.key })
        let missing = catalogue.compactMap { entry -> SupportDiagnosticMissing? in
            guard allowed.contains(entry.key), !capturedKeys.contains(entry.key) else { return nil }
            return SupportDiagnosticMissing(
                key: entry.key,
                label: entry.label,
                reason: notCollectedKeys.contains(entry.key) ? .notCollected : .unavailableWhenCaptured
            )
        }
        return SupportDiagnosticsCapture(scope: scope, items: items, missing: missing, capturedAt: capturedAt)
    }

    @MainActor static func deviceModelIdentifier() -> String {
        var info = utsname()
        uname(&info)
        let mirror = Mirror(reflecting: info.machine)
        let id = mirror.children.reduce(into: "") { result, element in
            guard let value = element.value as? Int8, value != 0 else { return }
            result.append(Character(UnicodeScalar(UInt8(value))))
        }
        return id.isEmpty ? UIDevice.current.model : id
    }

    static func freeStorageBytes() -> Int64? {
        let url = URL(fileURLWithPath: NSHomeDirectory())
        let values = try? url.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        return values?.volumeAvailableCapacityForImportantUsage
    }
}

extension DynamicTypeSize {
    /// Human label for Dynamic Type sizes (instead of `String(describing:)`).
    var settingsLabel: String {
        switch self {
        case .xSmall: "Extra Small"
        case .small: "Small"
        case .medium: "Medium"
        case .large: "Default"
        case .xLarge: "Large"
        case .xxLarge: "Extra Large"
        case .xxxLarge: "Extra Extra Large"
        case .accessibility1: "Accessibility 1"
        case .accessibility2: "Accessibility 2"
        case .accessibility3: "Accessibility 3"
        case .accessibility4: "Accessibility 4"
        case .accessibility5: "Accessibility 5"
        @unknown default: "System"
        }
    }
}

// MARK: - Account data export (`/v1/account/data-exports`)
//
// Server semantics, verified against modula-latest main 028b832d (Settings
// audit S09): creating an export is deduplicated only by
// (account, type, idempotency key); `advance` collects the Greenfield core
// and records domains synchronously in that one call, while module-service,
// object-storage and external domains stay PENDING until their own service
// claims them — no worker advances an export in the background. A request is
// stamped to expire 7 days after it is created. Status is readable by id
// (`GET /v1/account/data-requests/:id`, owner only) and, with the companion
// server PR, as the account's current export
// (`GET /v1/account/data-exports/current`), which also enforces readiness
// and expiry when artifacts are handed out. This model therefore persists
// the idempotency key before the create call and the request id as soon as
// it is known, resumes from the server when the page reopens, advances once
// per user-visible check instead of pretending to poll progress, and never
// claims the export keeps running while the user is away.

struct AccountDataRequestRow: Decodable, Sendable, Equatable {
    let dataRequestId: String
    let state: String
    /// Present on the by-id and create responses (whole row), absent on the
    /// current-export status. Verified against the signed-in account when sent.
    let accountId: String?
    let expiresAt: String?

    enum CodingKeys: String, CodingKey {
        case dataRequestId = "data_request_id"
        case state
        case accountId = "account_id"
        case expiresAt = "expires_at"
    }

    var expiryDate: Date? { expiresAt.flatMap(AccountExportModel.parseServerDate) }
}

struct AccountDataRequestEnvelope: Decodable, Sendable {
    let request: AccountDataRequestRow
}

struct AccountDataCurrentExportEnvelope: Decodable, Sendable {
    let request: AccountDataRequestRow?
}

/// What this device remembers about an export between page visits. The
/// account is stored only as a hash, so a record left behind by one identity
/// can never be resumed by another; the account-switch purge removes the
/// key outright as well. The idempotency key is a deduplication token, not a
/// credential, and the request id is useless without the owner's session —
/// the server answers status and artifacts for the owning account only.
struct AccountExportPending: Codable, Equatable, Sendable {
    let accountHash: String
    var idempotencyKey: String?
    var requestID: String?
}

enum AccountExportPendingStore {
    static let key = "account.dataExport.pending.v1"

    static func accountHash(_ accountID: String) -> String {
        SHA256.hash(data: Data(accountID.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    /// The pending record for this account, or nil. A record belonging to a
    /// different account, or one whose stored values no longer validate, is
    /// removed rather than trusted.
    static func load(accountID: String, defaults: UserDefaults = .standard) -> AccountExportPending? {
        guard let data = defaults.data(forKey: key) else { return nil }
        guard var pending = try? JSONDecoder().decode(AccountExportPending.self, from: data),
              pending.accountHash == accountHash(accountID) else {
            defaults.removeObject(forKey: key)
            return nil
        }
        if let requestID = pending.requestID, AccountExportModel.safeID(requestID) == nil {
            pending.requestID = nil
        }
        if let idempotencyKey = pending.idempotencyKey, !GreenfieldClient.isSafeIdempotencyKey(idempotencyKey) {
            pending.idempotencyKey = nil
        }
        guard pending.requestID != nil || pending.idempotencyKey != nil else {
            defaults.removeObject(forKey: key)
            return nil
        }
        return pending
    }

    static func save(_ pending: AccountExportPending, defaults: UserDefaults = .standard) {
        guard let data = try? JSONEncoder().encode(pending) else { return }
        defaults.set(data, forKey: key)
    }

    static func clear(defaults: UserDefaults = .standard) {
        defaults.removeObject(forKey: key)
    }
}

enum AccountExportState: Equatable {
    case idle
    case working(String)
    /// Collected as far as Modula itself can collect it; the remaining parts
    /// are waiting on their own services. Nothing runs in the background.
    case waiting
    /// Ready on the server and not yet downloaded to this device.
    case available(expires: Date)
    case ready(URL, artifactCount: Int, bytes: Int)
    case failed(String)
}

@MainActor @Observable
final class AccountExportModel {
    private(set) var state: AccountExportState = .idle
    private var request: AccountDataRequestRow?
    private var restoredAccountID: String?
    private let defaults: UserDefaults
    private let temporaryDirectory: URL

    init(defaults: UserDefaults = .standard, temporaryDirectory: URL = FileManager.default.temporaryDirectory) {
        self.defaults = defaults
        self.temporaryDirectory = temporaryDirectory
    }

    nonisolated static func stepLabel(_ serverState: String) -> String {
        switch serverState {
        case "DISCOVERING": "Finding your data"
        case "COLLECTING": "Collecting your data"
        case "READY": "Packaging"
        default: "Preparing export"
        }
    }

    nonisolated enum Status: Equatable, Sendable {
        case collecting
        case ready(expires: Date)
        case failed
        case expired
        case unknown

        var isReady: Bool { if case .ready(_) = self { true } else { false } }
    }

    /// One reading of a server row. Fail closed: a row without a parseable
    /// expiry, or past it, is expired whatever its state says, and only the
    /// server's READY counts as ready — an export is never COMPLETED.
    nonisolated static func status(of row: AccountDataRequestRow, now: Date = .now) -> Status {
        guard let expires = row.expiryDate, expires > now else { return .expired }
        switch row.state {
        case "DISCOVERING", "COLLECTING": return .collecting
        case "READY": return .ready(expires: expires)
        case "FAILED", "CANCELLED": return .failed
        default: return .unknown
        }
    }

    nonisolated static func parseServerDate(_ value: String) -> Date? {
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = fractional.date(from: value) { return date }
        let plain = ISO8601DateFormatter()
        plain.formatOptions = [.withInternetDateTime]
        return plain.date(from: value)
    }

    /// Page opened: find the export this account already has instead of
    /// offering to start a second one. The server's current export wins when
    /// that endpoint exists; until it is deployed the request id persisted on
    /// this device is read back by id. A collecting export is advanced once,
    /// which is all the server can do in one call.
    func restore(client: GreenfieldClient, force: Bool = false) async {
        guard let accountID = await client.currentAccountID() else { return }
        guard force || restoredAccountID != accountID else { return }
        if restoredAccountID != accountID {
            // A different identity is signed in under this page: nothing of
            // the previous one is shown, resumed or kept on disk.
            abandonForAccountChange()
        }
        restoredAccountID = accountID
        // No export file from an earlier visit or session lingers here.
        AccountExportTemporaryFiles.sweep(in: temporaryDirectory)
        state = .working("Checking for an export")
        do {
            if let row = try await currentRequest(client: client, accountID: accountID) {
                try await adopt(row, client: client, accountID: accountID, downloadWhenReady: false)
            } else {
                request = nil
                state = .idle
            }
        } catch ExportError.accountChanged {
            abandonForAccountChange()
        } catch {
            state = .failed("Couldn’t check whether you already have an export. Check your connection and try again.")
        }
    }

    /// Prepare an export. With no existing request the idempotency key is
    /// persisted before the create call, so a lost response, a page leave or
    /// a relaunch retries the same request instead of creating another.
    /// `replacingExisting` is the explicit “prepare a new export” choice and
    /// is the only path that mints a new key over a known request.
    func start(client: GreenfieldClient, replacingExisting: Bool = false) async {
        guard let accountID = await client.currentAccountID() else { return }
        discardTemporaryFile()
        if !replacingExisting, let existing = request,
           Self.status(of: existing) == .collecting || Self.status(of: existing).isReady {
            state = .working(Self.stepLabel(existing.state))
            do {
                try await adopt(existing, client: client, accountID: accountID, downloadWhenReady: true)
            } catch ExportError.accountChanged {
                abandonForAccountChange()
            } catch {
                state = .failed(Self.message(for: error))
            }
            return
        }
        state = .working("Requesting export")
        let pending = replacingExisting ? nil : AccountExportPendingStore.load(accountID: accountID, defaults: defaults)
        // Reuse a key only when no request id was ever learned for it: that is
        // exactly the lost-response case the server deduplicates.
        let key = (pending?.requestID == nil ? pending?.idempotencyKey : nil)
            ?? "export-\(UUID().uuidString.lowercased())"
        AccountExportPendingStore.save(
            AccountExportPending(accountHash: AccountExportPendingStore.accountHash(accountID), idempotencyKey: key, requestID: nil),
            defaults: defaults
        )
        request = nil
        do {
            try await requireAccount(accountID, client: client)
            let created = try await client.authenticatedJSON("POST", path: "/v1/account/data-exports", body: .object([:]), idempotencyKey: key)
            try await requireAccount(accountID, client: client)
            let row = try GreenfieldValueDecoder.decode(AccountDataRequestRow.self, from: created)
            try verify(row, accountID: accountID)
            AccountExportPendingStore.save(
                AccountExportPending(accountHash: AccountExportPendingStore.accountHash(accountID), idempotencyKey: key, requestID: row.dataRequestId),
                defaults: defaults
            )
            try await adopt(row, client: client, accountID: accountID, downloadWhenReady: true)
        } catch ExportError.accountChanged {
            abandonForAccountChange()
        } catch {
            state = .failed(Self.message(for: error))
        }
    }

    /// Check a collecting export again: one advance call, then the truth.
    func checkAgain(client: GreenfieldClient) async {
        guard let accountID = await client.currentAccountID() else { return }
        guard let existing = request, Self.status(of: existing) == .collecting else {
            await restore(client: client, force: true)
            return
        }
        state = .working("Checking your export")
        do {
            try await adopt(existing, client: client, accountID: accountID, downloadWhenReady: false)
        } catch ExportError.accountChanged {
            abandonForAccountChange()
        } catch {
            state = .failed(Self.message(for: error))
        }
    }

    func download(client: GreenfieldClient) async {
        guard let accountID = await client.currentAccountID(), let existing = request else { return }
        state = .working("Packaging")
        do {
            try await adopt(existing, client: client, accountID: accountID, downloadWhenReady: true)
        } catch ExportError.accountChanged {
            abandonForAccountChange()
        } catch {
            state = .failed(Self.message(for: error))
        }
    }

    /// The share sheet finished, however it finished: the temporary copy is
    /// deleted and the export goes back to ready-to-download on the server.
    func shareFinished() {
        discardTemporaryFile()
    }

    /// Delete the downloaded temporary file, if there is one. Called when the
    /// share sheet finishes and when the page is left, so a complete copy of
    /// the account never lingers in the container.
    func discardTemporaryFile() {
        guard case .ready(let url, _, _) = state else { return }
        AccountExportTemporaryFiles.discard(url)
        if let request, case .ready(let expires) = Self.status(of: request) {
            state = .available(expires: expires)
        } else {
            state = .idle
        }
    }

    // MARK: - Server calls

    private func currentRequest(client: GreenfieldClient, accountID: String) async throws -> AccountDataRequestRow? {
        do {
            try await requireAccount(accountID, client: client)
            let value = try await client.authenticatedJSON("GET", path: "/v1/account/data-exports/current")
            try await requireAccount(accountID, client: client)
            let row = try GreenfieldValueDecoder.decode(AccountDataCurrentExportEnvelope.self, from: value).request
            guard let row else {
                // The server has no current export for this account, so a
                // record on this device is stale (expired or never created).
                AccountExportPendingStore.clear(defaults: defaults)
                return nil
            }
            try verify(row, accountID: accountID)
            remember(row, accountID: accountID)
            return row
        } catch let error as APIError where Self.isMissingCurrentEndpoint(error) {
            // The current-export endpoint is not deployed yet: resume from
            // the request id this device persisted, if it has one.
            return try await persistedRequest(client: client, accountID: accountID)
        }
    }

    /// An undeployed route answers a non-envelope 404 (the client's
    /// `routeNotFound`; before that case existed it arrived as
    /// `invalidResponse`, which stays accepted), or an envelope 404.
    /// Anything else is a real failure.
    nonisolated static func isMissingCurrentEndpoint(_ error: APIError) -> Bool {
        switch error {
        case .rejected(404, _), .routeNotFound, .invalidResponse: true
        default: false
        }
    }

    private func persistedRequest(client: GreenfieldClient, accountID: String) async throws -> AccountDataRequestRow? {
        guard let pending = AccountExportPendingStore.load(accountID: accountID, defaults: defaults),
              let id = pending.requestID.flatMap(Self.safeID) else { return nil }
        do {
            try await requireAccount(accountID, client: client)
            let value = try await client.authenticatedJSON("GET", path: "/v1/account/data-requests/\(id)")
            try await requireAccount(accountID, client: client)
            let row = try GreenfieldValueDecoder.decode(AccountDataRequestEnvelope.self, from: value).request
            try verify(row, accountID: accountID)
            return row
        } catch APIError.rejected(404, _) {
            // Not this account's request, or gone: forget it rather than
            // offering to resume something the server will not answer for.
            AccountExportPendingStore.clear(defaults: defaults)
            return nil
        }
    }

    /// Take a server row as the current export and show what it means.
    /// Collecting rows are advanced exactly once: the server collects its own
    /// domains synchronously in that call, and whatever is still pending
    /// afterwards belongs to a service that has not answered, so polling
    /// would only pretend to make progress.
    private func adopt(_ row: AccountDataRequestRow, client: GreenfieldClient, accountID: String, downloadWhenReady: Bool) async throws {
        var current = row
        if Self.status(of: current) == .collecting {
            state = .working(Self.stepLabel(current.state))
            guard let id = Self.safeID(current.dataRequestId) else { throw ExportError.invalid }
            try await requireAccount(accountID, client: client)
            let advanced = try await client.authenticatedJSON("POST", path: "/v1/account/data-requests/\(id)/advance", body: .object([:]))
            try await requireAccount(accountID, client: client)
            current = try GreenfieldValueDecoder.decode(AccountDataRequestEnvelope.self, from: advanced).request
            try verify(current, accountID: accountID)
        }
        request = current
        switch Self.status(of: current) {
        case .collecting:
            state = .waiting
        case .ready(let expires):
            if downloadWhenReady {
                try await fetchArtifacts(current, client: client, accountID: accountID)
            } else {
                state = .available(expires: expires)
            }
        case .failed:
            state = .failed("That export could not be completed. Prepare a new one when you are ready.")
        case .expired:
            request = nil
            AccountExportPendingStore.clear(defaults: defaults)
            state = .failed("That export has expired, so it can no longer be downloaded. Prepare a new one when you are ready.")
        case .unknown:
            state = .failed("Modula returned an export state this version does not understand, so nothing was downloaded.")
        }
    }

    private func fetchArtifacts(_ row: AccountDataRequestRow, client: GreenfieldClient, accountID: String) async throws {
        guard case .ready(_) = Self.status(of: row), let id = Self.safeID(row.dataRequestId) else {
            throw ExportError.invalid
        }
        state = .working("Packaging")
        try await requireAccount(accountID, client: client)
        let artifacts = try await client.authenticatedJSON("GET", path: "/v1/account/data-requests/\(id)/artifacts")
        try await requireAccount(accountID, client: client)
        // The file must be this request's finished export, not whatever a
        // confused response carried.
        guard artifacts["requestId"]?.string == row.dataRequestId,
              artifacts["state"]?.string == "READY",
              let parts = artifacts["artifacts"]?.array else { throw ExportError.invalid }
        let data = try JSONEncoder.exportEncoder.encode(artifacts)
        let url = try AccountExportTemporaryFiles.write(data, in: temporaryDirectory)
        do {
            try await requireAccount(accountID, client: client)
        } catch {
            AccountExportTemporaryFiles.discard(url)
            throw error
        }
        state = .ready(url, artifactCount: parts.count, bytes: data.count)
    }

    private func remember(_ row: AccountDataRequestRow, accountID: String) {
        let existing = AccountExportPendingStore.load(accountID: accountID, defaults: defaults)
        AccountExportPendingStore.save(
            AccountExportPending(
                accountHash: AccountExportPendingStore.accountHash(accountID),
                idempotencyKey: existing?.requestID == row.dataRequestId ? existing?.idempotencyKey : nil,
                requestID: row.dataRequestId
            ),
            defaults: defaults
        )
    }

    private func verify(_ row: AccountDataRequestRow, accountID: String) throws {
        guard Self.safeID(row.dataRequestId) != nil else { throw ExportError.invalid }
        if let owner = row.accountId, owner != accountID { throw ExportError.accountChanged }
    }

    /// The client can change identity under an in-flight page. Every call is
    /// checked before and after, so one identity's export is never requested,
    /// persisted or written to disk for another.
    private func requireAccount(_ accountID: String, client: GreenfieldClient) async throws {
        guard await client.currentAccountID() == accountID else { throw ExportError.accountChanged }
    }

    private func abandonForAccountChange() {
        if case .ready(let url, _, _) = state { AccountExportTemporaryFiles.discard(url) }
        request = nil
        state = .idle
    }

    private nonisolated static func message(for error: Error) -> String {
        if error is ExportError { return "Modula returned an export this version could not verify, so nothing was downloaded." }
        return (error as? LocalizedError)?.errorDescription ?? "The export could not be completed. Try again."
    }

    nonisolated static func safeID(_ value: String) -> String? {
        value.range(of: "^[A-Za-z0-9-]{8,80}$", options: .regularExpression) == nil ? nil : value
    }

    private nonisolated enum ExportError: Error { case invalid, accountChanged }
}

private extension JSONEncoder {
    static var exportEncoder: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return encoder
    }
}

enum SettingsEnvironmentInfo {
    /// Host of the configured Greenfield API (never a token or path).
    static var apiHost: String {
        (Bundle.main.object(forInfoDictionaryKey: "ModulaAPIURL") as? String)
            .flatMap { URL(string: $0) }?
            .host ?? "unconfigured"
    }
}
