import Foundation
import UIKit

@MainActor @objc final class ModulaBridge: NSObject {
    @objc static let shared = ModulaBridge()
    weak var runtime: ModuleRuntimeController?
    var client: GreenfieldClient?
    /// Called only after the shell confirms its own authentication is invalid.
    var authenticationInvalidated: (() -> Void)?
    weak var navigation: NavigationCoordinator?
    /// Per-surface bridge quotas (docs/architecture/rn-host-v1.md section 4).
    /// Replaceable in tests; production uses the documented defaults.
    var bridgeQuota = ModuleBridgeQuotaTracker()
    var quotaNow: () -> Date = Date.init

    @objc func request(_ wire: String, completion: @escaping (String) -> Void) {
        guard wire.utf8.count <= 300_000,
              let data = wire.data(using: .utf8), let value = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              Set(value.keys) == ["version", "moduleID", "surfaceToken", "action", "params"],
              value["version"] as? String == ModuleRuntimeController.bridgeVersion,
              let token = value["surfaceToken"] as? String, let moduleID = value["moduleID"] as? String,
              let action = value["action"] as? String,
              let params = value["params"] as? [String: Any], let runtime else {
            self.runtime?.reject("REQUEST_DENIED")
            completion(Self.reply(error: .requestDenied)); return
        }
        // The session is resolved natively from the surface-bound token; a JS-supplied
        // native session ID or another module's identity resolves to nothing.
        guard let session = runtime.session(forToken: token, moduleID: moduleID) else {
            runtime.reject("REQUEST_DENIED")
            completion(Self.reply(error: .requestDenied)); return
        }
        guard runtime.authorize(session) else {
            runtime.reject("SESSION_EXPIRED")
            completion(Self.reply(error: session.state == .expired ? .sessionExpired : .sessionRevoked)); return
        }
        // The RN vocabulary only. A declarative capability is
        // unsupported here however well the renderer implements it.
        guard ModuleCapabilityBroker.rnBridgeActions.contains(action) else {
            runtime.reject("UNSUPPORTED_ACTION"); completion(Self.reply(error: .unsupportedAction)); return
        }
        guard session.grantedCapabilities.contains(action) else {
            runtime.reject("PERMISSION_DENIED")
            if !session.deniedCapabilities.contains(action) { session.deniedCapabilities.append(action) }
            completion(Self.reply(error: .permissionDenied)); return
        }
        // Quotas after authorisation and permission, before any executor: a
        // denied caller learns nothing about limits, and an admitted request
        // is counted once. Backend and Finance actions also hold an in-flight
        // slot until their single reply; the wrapper releases it exactly once
        // and refuses an oversize reply instead of truncating JSON.
        let needsSlot = action.hasPrefix("backend.records.") || FinanceBridge.isScoped(action)
            || RNBridgeV1.backendActions.contains(action)
        guard bridgeQuota.admit(sessionID: session.id, needsSlot: needsSlot, action: action, now: quotaNow()) else {
            runtime.reject("HOST_RATE_LIMITED")
            completion(Self.reply(error: .hostRateLimited)); return
        }
        let completion = bridgeQuota.completion(sessionID: session.id, needsSlot: needsSlot, completion)
        if RNBridgeV1.actions.contains(action) {
            bridgeV1(action: action, params: params, session: session,
                     runtime: runtime, completion: completion)
            return
        }
        if action.hasPrefix("backend.records.") {
            guard let operation = ModuleBackendRequest.parse(action: action, params: params, manifest: session.manifest),
                  let accountID = session.accountID, let client else {
                runtime.reject("INVALID_BACKEND_REQUEST")
                completion(Self.reply(error: .invalidBackendRequest)); return
            }
            // records.own@1 sessions: the action-level grant is not
            // enough -- the exact per-collection expansion decides,
            // and the reply is normalised to the canonical contract.
            if session.declaresRecordsOwn {
                guard let collection = params["collection"] as? String,
                      RecordsOwn.allows(action: action, collection: collection,
                                        grants: session.recordsOwnGrants) else {
                    runtime.reject("PERMISSION_DENIED")
                    if !session.deniedCapabilities.contains(action) { session.deniedCapabilities.append(action) }
                    completion(Self.reply(error: .permissionDenied)); return
                }
            }
            Task {
                do {
                    let value = try await client.moduleRequest(method: operation.method, path: operation.path, body: operation.body, expectedAccountID: accountID)
                    guard runtime.authorize(session, renew: false) else { completion(Self.reply(error: .sessionRevoked)); return }
                    if session.declaresRecordsOwn {
                        guard let collection = params["collection"] as? String,
                              let normalized = RecordsOwn.normalizedReply(
                                action: action, collection: collection,
                                value: RNBridgeV1.sanitizedForJavaScript(value)) else {
                            completion(Self.reply(error: .backendRequestFailed)); return
                        }
                        completion(Self.reply(data: normalized.foundation))
                    } else {
                        completion(Self.reply(data: value.foundation))
                    }
                } catch {
                    let code = HostErrorCode(error)
                    if code == .backendUnauthenticated { await self.shellAuthenticationCheck(client) }
                    guard runtime.authorize(session, renew: false) else { completion(Self.reply(error: .sessionRevoked)); return }
                    completion(Self.reply(error: code))
                }
            }
            return
        }
        if FinanceBridge.isScoped(action) {
            // Second enforcement of the module-id scope (ModulePolicy is the
            // first): Finance actions belong to the Finance module alone.
            guard session.manifest.id == FinanceBridge.moduleID else {
                runtime.reject("PERMISSION_DENIED")
                completion(Self.reply(error: .permissionDenied)); return
            }
            finance(action: action, params: params, session: session, runtime: runtime, completion: completion)
            return
        }
        guard action == "navigation.open" || params.isEmpty else {
            runtime.reject("INVALID_PAYLOAD"); completion(Self.reply(error: .invalidPayload)); return
        }
        switch action {
        case "diagnostics.ready": runtime.ready(session)
        case "diagnostics.dataReady": runtime.dataReady(session)
        case "diagnostics.fail": runtime.fail(session, countTowardsBreaker: true)
        case "haptics.selection": HapticEngine.shared.play(.selection)
        case "navigation.open":
            guard let route = Self.route(params), let navigation else {
                completion(Self.reply(error: .invalidRoute)); return
            }
            navigation.openFromModule(route)
        default:
            runtime.reject("UNSUPPORTED_ACTION")
            completion(Self.reply(error: .unsupportedAction)); return
        }
        completion(Self.reply())
    }

    /// Bridge v1 dispatch. Parsing and path building live in
    /// `RNBridgeV1`; this owns authorisation rechecks, the account-
    /// checked client and the host UI, exactly like the record actions.
    private func bridgeV1(action: String, params: [String: Any], session: ModuleSession,
                          runtime: ModuleRuntimeController, completion: @escaping (String) -> Void) {
        func invalid() {
            runtime.reject("INVALID_PAYLOAD"); completion(Self.reply(error: .invalidPayload))
        }
        switch action {
        case RNBridgeV1.recordsQuery, RNBridgeV1.functionInvoke:
            // records.own@1 sessions take the governed expansion for
            // the query too: mediaRoles/continueWatching refuse in v1
            // and the collection must carry the exact read grant.
            let operation = action == RNBridgeV1.recordsQuery
                ? (session.declaresRecordsOwn
                    ? RecordsOwn.queryRequest(params: params, manifest: session.manifest,
                                              grants: session.recordsOwnGrants)
                    : RNBridgeV1.recordsQueryRequest(params: params, manifest: session.manifest))
                : RNBridgeV1.functionInvokeRequest(params: params, manifest: session.manifest)
            guard let operation, let accountID = session.accountID, let client else {
                runtime.reject("INVALID_BACKEND_REQUEST")
                completion(Self.reply(error: .invalidBackendRequest)); return
            }
            Task {
                do {
                    let value = try await client.moduleRequest(method: operation.method, path: operation.path, body: operation.body, expectedAccountID: accountID)
                    guard runtime.authorize(session, renew: false) else { completion(Self.reply(error: .sessionRevoked)); return }
                    if action == RNBridgeV1.functionInvoke {
                        // Only a completed output reaches JS. A host
                        // dispatch is a failure in v1, never a poll.
                        guard case .completed(let output) = ProductUIFunctionInvokeContract.outcome(of: value)
                        else { completion(Self.reply(error: .backendRequestFailed)); return }
                        completion(Self.reply(data: output.foundation))
                    } else if session.declaresRecordsOwn {
                        guard let collection = params["collection"] as? String,
                              let normalized = RecordsOwn.normalizedReply(
                                action: action, collection: collection,
                                value: RNBridgeV1.sanitizedForJavaScript(value)) else {
                            completion(Self.reply(error: .backendRequestFailed)); return
                        }
                        completion(Self.reply(data: normalized.foundation))
                    } else {
                        completion(Self.reply(data: RNBridgeV1.sanitizedForJavaScript(value).foundation))
                    }
                } catch {
                    let code = HostErrorCode(error)
                    if code == .backendUnauthenticated { await self.shellAuthenticationCheck(client) }
                    guard runtime.authorize(session, renew: false) else { completion(Self.reply(error: .sessionRevoked)); return }
                    completion(Self.reply(error: code))
                }
            }
        case RNBridgeV1.settingsOwn:
            guard let accountID = session.accountID,
                  let operation = RNBridgeV1.settingsOperation(params: params) else { invalid(); return }
            switch operation {
            case .get:
                completion(Self.reply(data: RNContributionSettingsStore
                    .read(accountID: accountID, moduleID: session.manifest.id)
                    .mapValues(\.foundation)))
            case .clear:
                RNContributionSettingsStore.remove(accountID: accountID, moduleID: session.manifest.id)
                completion(Self.reply(data: [String: Any]()))
            case .set(let values):
                guard let stored = RNContributionSettingsStore.write(
                    values, accountID: accountID, moduleID: session.manifest.id)
                else { invalid(); return }
                completion(Self.reply(data: stored.mapValues(\.foundation)))
            }
        case RNBridgeV1.surfaceClose:
            guard params.isEmpty else { invalid(); return }
            completion(Self.reply(data: ["closed": runtime.requestSurfaceClose(session)]))
        case RNBridgeV1.surfaceResize:
            guard let height = RNBridgeV1.resizeHeight(params: params) else { invalid(); return }
            let decided = runtime.requestSurfaceResize(session, height: height)
            completion(Self.reply(data: ["height": decided.map { $0 as Any } ?? NSNull()]))
        case RNBridgeV1.shareHost:
            guard let text = RNBridgeV1.shareText(params: params) else { invalid(); return }
            // Presented is not shared: the person may cancel the sheet.
            completion(Self.reply(data: ["presented": PostSharing.presentSystemSheet(items: [text])]))
        case RNBridgeV1.diagnosticsLog:
            guard let entry = RNBridgeV1.logEntry(params: params) else { invalid(); return }
            ModulaLog.bridge.info(
                "contribution \(session.manifest.id, privacy: .public) \(entry.level, privacy: .public) \(entry.code, privacy: .public)")
            completion(Self.reply())
        default:
            runtime.reject("UNSUPPORTED_ACTION")
            completion(Self.reply(error: .unsupportedAction))
        }
    }

    /// A module 401 may be a module-scoped rejection (installation/permission). The client
    /// refreshes once and keeps its session when that refresh succeeds; only sign the app
    /// out when the shell's own session is actually gone.
    private func shellAuthenticationCheck(_ client: GreenfieldClient) async {
        if await client.hasSession() == false { authenticationInvalidated?() }
    }

    /// Finance dispatch. Backend actions go through the closed
    /// `FinanceBackendRequest` vocabulary and the account-checked
    /// `moduleRequest`; biometrics call the real system service and sharing
    /// presents the real system sheet — never the capability broker, whose
    /// biometrics/share answers are placeholders.
    private func finance(action: String, params: [String: Any], session: ModuleSession,
                         runtime: ModuleRuntimeController, completion: @escaping (String) -> Void) {
        func invalid() {
            runtime.reject("INVALID_PAYLOAD"); completion(Self.reply(error: .invalidPayload))
        }
        switch action {
        case "haptics.confirmation":
            guard params.isEmpty else { invalid(); return }
            HapticEngine.shared.play(.confirmation)
            completion(Self.reply())
        case "finance.preferences.get":
            guard params.isEmpty, let accountID = session.accountID else { invalid(); return }
            completion(Self.reply(data: FinanceDevicePreferences.read(accountID: accountID)))
        case "finance.preferences.update":
            guard let accountID = session.accountID,
                  let stored = FinanceDevicePreferences.write(params, accountID: accountID) else { invalid(); return }
            completion(Self.reply(data: stored))
        case "finance.biometric.confirm":
            // The host chooses the prompt text from a closed set; JS never
            // supplies what Face ID says.
            let reasons = ["open": "Open Finance",
                           "recordPayment": "Record this payment in Finance",
                           "enable": "Turn on Face ID for Finance"]
            guard Set(params.keys) == ["purpose"], let purpose = params["purpose"] as? String,
                  let reason = reasons[purpose] else { invalid(); return }
            let service = SystemBiometricAuthService()
            switch service.availability() {
            case .available:
                Task {
                    let result = await service.authenticate(reason: reason)
                    guard runtime.authorize(session, renew: false) else {
                        completion(Self.reply(error: .sessionRevoked)); return
                    }
                    let state = switch result {
                    case .success: "confirmed"
                    case .cancelled: "cancelled"
                    case .unavailable: "unavailable"
                    case .failed: "failed"
                    }
                    completion(Self.reply(data: ["confirmed": result == .success, "state": state]))
                }
            case .notEnrolled:
                completion(Self.reply(data: ["confirmed": false, "state": "notEnrolled"]))
            case .lockedOut:
                completion(Self.reply(data: ["confirmed": false, "state": "lockedOut"]))
            case .unavailable:
                completion(Self.reply(data: ["confirmed": false, "state": "unavailable"]))
            }
        default:
            guard let operation = FinanceBackendRequest.parse(action: action, params: params,
                                                              moduleID: session.manifest.id),
                  let accountID = session.accountID, let client else {
                runtime.reject("INVALID_BACKEND_REQUEST")
                completion(Self.reply(error: .invalidBackendRequest)); return
            }
            // The server creates or rotates the share link before the host can
            // validate or present it (server-side ordering, separate fix), so
            // refuse before the request when no sheet could be presented at
            // all: a previous link is never revoked for a sheet nobody saw.
            if operation.presentsShareSheet, !PostSharing.canPresentSystemSheet {
                completion(Self.reply(data: ["presented": false, "linkUpdated": false, "expiresAt": NSNull()]))
                return
            }
            Task {
                do {
                    let value = try await client.moduleRequest(method: operation.method, path: operation.path, body: operation.body, expectedAccountID: accountID)
                    guard runtime.authorize(session, renew: false) else { completion(Self.reply(error: .sessionRevoked)); return }
                    if operation.presentsShareSheet {
                        // The one-time share token stays host-side. The reply
                        // says only what the host knows: whether the sheet was
                        // presented (the person may cancel it, so never
                        // "shared") and that the server link was updated. A
                        // rejected URL below has still rotated the link
                        // server-side; the module reloads the invoice on error
                        // so the active-link state it shows stays true.
                        guard let raw = value["url"]?.string, let url = URL(string: raw),
                              url.scheme == "https", url.host != nil, url.user == nil, url.password == nil,
                              url.path.hasPrefix("/v1/finance/invoices/share/") else {
                            completion(Self.reply(error: .backendRequestFailed)); return
                        }
                        let presented = PostSharing.presentSystemSheet(items: [url])
                        let expiresAt: Any = value["expiresAt"]?.string.map { $0 as Any } ?? NSNull()
                        completion(Self.reply(data: ["presented": presented, "linkUpdated": true,
                                                      "expiresAt": expiresAt]))
                        return
                    }
                    completion(Self.reply(data: value.foundation))
                } catch {
                    let code = HostErrorCode(error)
                    if code == .backendUnauthenticated { await self.shellAuthenticationCheck(client) }
                    guard runtime.authorize(session, renew: false) else { completion(Self.reply(error: .sessionRevoked)); return }
                    completion(Self.reply(error: code))
                }
            }
        }
    }

    static func route(_ params: [String: Any]) -> AppRoute? {
        guard let route = params["route"] as? String else { return nil }
        let expected: Set<String> = route == "profile" ? ["route", "userId"] : route == "post" ? ["route", "postId"] : ["route"]
        guard Set(params.keys) == expected else { return nil }
        switch route {
        case "home": return .home("following")
        case "settings": return .settings(.root)
        case "productHub": return .productHub(.featured)
        case "profile":
            guard let id = params["userId"] as? String, validID(id) else { return nil }
            return .profile(id, .overview)
        case "post":
            guard let id = params["postId"] as? String, validID(id) else { return nil }
            return .post(id, .root)
        default: return nil
        }
    }
    nonisolated static func validID(_ value: String) -> Bool {
        !value.isEmpty && value.count <= 120 && value.range(of: "^[A-Za-z0-9._:-]+$", options: .regularExpression) != nil
    }
    nonisolated static func reply(data: Any = NSNull(), error: HostErrorCode? = nil) -> String {
        let result: [String: Any] = error.map {
            ["ok": false, "error": ["code": $0.rawValue, "message": $0.message]]
        } ?? ["ok": true, "data": data]
        guard let bytes = try? JSONSerialization.data(withJSONObject: result), let wire = String(data: bytes, encoding: .utf8) else {
            return "{\"ok\":false,\"error\":{\"code\":\"ENCODING_FAILED\",\"message\":\"The host couldn’t encode the reply.\"}}"
        }
        return wire
    }
}

/// Stable host error codes (packages/module-contracts/schemas/host-reply.schema.json).
/// Messages are fixed host text; backend/transport text never reaches JavaScript.
enum HostErrorCode: String, Sendable {
    case requestDenied = "REQUEST_DENIED", permissionDenied = "PERMISSION_DENIED"
    case sessionExpired = "SESSION_EXPIRED", sessionRevoked = "SESSION_REVOKED"
    case invalidBackendRequest = "INVALID_BACKEND_REQUEST", invalidPayload = "INVALID_PAYLOAD"
    case invalidRoute = "INVALID_ROUTE", unsupportedAction = "UNSUPPORTED_ACTION"
    case backendUnauthenticated = "BACKEND_UNAUTHENTICATED", backendForbidden = "BACKEND_FORBIDDEN"
    case backendNotFound = "BACKEND_NOT_FOUND", backendConflict = "BACKEND_CONFLICT"
    case backendValidationFailed = "BACKEND_VALIDATION_FAILED", backendRateLimited = "BACKEND_RATE_LIMITED"
    case backendUnavailable = "BACKEND_UNAVAILABLE", backendRequestFailed = "BACKEND_REQUEST_FAILED"
    case networkUnavailable = "NETWORK_UNAVAILABLE", encodingFailed = "ENCODING_FAILED"
    case hostRateLimited = "HOST_RATE_LIMITED", responseTooLarge = "RESPONSE_TOO_LARGE"

    /// Maps transport/backend failures to a code.
    init(_ error: Error) {
        if case APIError.unauthenticated = error { self = .backendUnauthenticated; return }
        if case APIError.accountChanged = error { self = .sessionRevoked; return }
        if case APIError.rejected(let status, _) = error {
            switch status {
            case 401: self = .backendUnauthenticated
            case 403: self = .backendForbidden
            case 404: self = .backendNotFound
            case 409, 412: self = .backendConflict
            case 400, 422: self = .backendValidationFailed
            case 429: self = .backendRateLimited
            case 500...599: self = .backendUnavailable
            default: self = .backendRequestFailed
            }
            return
        }
        if error is URLError { self = .networkUnavailable; return }
        self = .backendRequestFailed
    }

    var message: String {
        switch self {
        case .requestDenied: "The host rejected this request."
        case .permissionDenied: "This module doesn’t have permission for that."
        case .sessionExpired: "The module session expired."
        case .sessionRevoked: "The module session ended."
        case .invalidBackendRequest: "The module backend request is invalid."
        case .invalidPayload: "The request payload is invalid."
        case .invalidRoute: "That destination isn’t available."
        case .unsupportedAction: "This action isn’t supported."
        case .backendUnauthenticated: "Your session couldn’t be confirmed."
        case .backendForbidden: "This module isn’t allowed to do that."
        case .backendNotFound: "That item no longer exists."
        case .backendConflict: "This item changed elsewhere. Reload and try again."
        case .backendValidationFailed: "The server rejected this change."
        case .backendRateLimited: "Too many requests. Try again shortly."
        case .backendUnavailable: "The service is unavailable. Try again later."
        case .backendRequestFailed: "The request failed."
        case .networkUnavailable: "You appear to be offline."
        case .encodingFailed: "The host couldn’t encode the reply."
        case .hostRateLimited: "This module is asking too often. Try again shortly."
        case .responseTooLarge: "That reply was too large to show."
        }
    }
}

/// Per-surface request, in-flight and reply-size quotas for the RN bridge.
/// Thread-safe because replies can arrive off the main actor; keyed by the
/// native session ID, which never reaches JavaScript. This bounds a runaway
/// or looping bundled module — it is not isolation and not a sandbox
/// (docs/architecture/rn-host-v1.md section 3).
final class ModuleBridgeQuotaTracker: @unchecked Sendable {
    struct Limits: Sendable {
        var maxRequestsPerWindow = 240
        var windowSeconds: TimeInterval = 10
        var maxInFlight = 8
        var maxReplyBytes = 8_000_000
        /// Host-UI and log actions get their own caps inside the window:
        /// 240 requests is a fine data budget and a terrible share-sheet
        /// or app-log budget.
        var maxSharePerWindow = 3
        var maxLogPerWindow = 30
    }
    let limits: Limits
    private let lock = NSLock()
    private var requestTimes: [String: [Date]] = [:]
    private var actionTimes: [String: [Date]] = [:]
    private var inFlight: [String: Int] = [:]

    init(limits: Limits = Limits()) { self.limits = limits }

    /// Counts one admitted request, and holds an in-flight slot when asked.
    /// A refusal counts nothing and holds nothing.
    func admit(sessionID: String, needsSlot: Bool, action: String? = nil, now: Date) -> Bool {
        lock.lock(); defer { lock.unlock() }
        // Sessions are short-lived; do not retain every surface ever opened.
        if requestTimes.count > 64 {
            requestTimes = requestTimes.filter { entry in
                entry.key == sessionID
                    || entry.value.contains { now.timeIntervalSince($0) < limits.windowSeconds }
            }
            inFlight = inFlight.filter { $0.key == sessionID || $0.value > 0 }
            actionTimes = actionTimes.filter { entry in
                entry.value.contains { now.timeIntervalSince($0) < limits.windowSeconds }
            }
        }
        let actionCap: (key: String, limit: Int)? = {
            switch action ?? "" {
            case RNBridgeV1.shareHost: return ("\(sessionID)|share", limits.maxSharePerWindow)
            case RNBridgeV1.diagnosticsLog: return ("\(sessionID)|log", limits.maxLogPerWindow)
            default: return nil
            }
        }()
        let cappedTimes = actionCap.map { cap in
            actionTimes[cap.key, default: []].filter { now.timeIntervalSince($0) < limits.windowSeconds }
        }
        if let actionCap, let cappedTimes, cappedTimes.count >= actionCap.limit { return false }
        let times = requestTimes[sessionID, default: []]
            .filter { now.timeIntervalSince($0) < limits.windowSeconds }
        requestTimes[sessionID] = times
        guard times.count < limits.maxRequestsPerWindow else { return false }
        if needsSlot {
            guard inFlight[sessionID, default: 0] < limits.maxInFlight else { return false }
            inFlight[sessionID, default: 0] += 1
        }
        requestTimes[sessionID] = times + [now]
        if let actionCap, let cappedTimes { actionTimes[actionCap.key] = cappedTimes + [now] }
        return true
    }

    private func release(sessionID: String) {
        lock.lock(); defer { lock.unlock() }
        inFlight[sessionID] = max(0, inFlight[sessionID, default: 0] - 1)
    }

    /// Wraps a reply so it is delivered once, the slot is released once, and
    /// an oversize reply becomes a stable error instead of truncated JSON.
    func completion(sessionID: String, needsSlot: Bool,
                    _ completion: @escaping (String) -> Void) -> (String) -> Void {
        let once = NSLock()
        var finished = false
        let maxReplyBytes = limits.maxReplyBytes
        return { [self] reply in
            once.lock()
            let first = !finished
            finished = true
            once.unlock()
            guard first else { return }
            if needsSlot { release(sessionID: sessionID) }
            completion(reply.utf8.count <= maxReplyBytes
                       ? reply : ModulaBridge.reply(error: .responseTooLarge))
        }
    }
}
