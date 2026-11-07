import Foundation
import Observation

/// Publisher API surface owned by Mosaic. Prism only consumes it.
///
/// Expected GreenField paths (remap here if Mosaic publishes a different contract):
/// - GET  /v1/publisher/modules
/// - GET  /v1/publisher/modules/:id
/// - GET  /v1/publisher/modules/:id/versions
/// - GET  /v1/publisher/modules/:id/releases
/// - POST /v1/publisher/modules/:id/releases
/// - GET  /v1/publisher/releases/:releaseId
/// - GET  /v1/publisher/releases/:releaseId/validation
/// - GET  /v1/publisher/releases/:releaseId/signature
/// - GET  /v1/publisher/releases/:releaseId/review
/// - POST /v1/publisher/releases/:releaseId/review
/// - POST /v1/publisher/releases/:releaseId/publish
/// - GET  /v1/publisher/releases/:releaseId/history
/// - GET  /v1/publisher/releases/:releaseId/logs
/// - POST /v1/publisher/jobs/:jobId/cancel
/// - POST /v1/publisher/jobs/:jobId/resume
///
/// A missing collection endpoint is `unavailable`, not an empty catalogue and
/// not a published release.
protocol BuilderPublishingClient: Sendable {
    func modules() async throws -> [BuilderModuleSummary]
    func module(id: String) async throws -> BuilderModuleSummary
    func versions(moduleId: String) async throws -> [BuilderVersion]
    func history(moduleId: String) async throws -> [BuilderHistoryEvent]
    func release(id: String) async throws -> BuilderReleaseDetail
    func createRelease(_ request: BuilderCreateReleaseRequest) async throws -> BuilderReleaseDetail
    func submitForReview(releaseId: String) async throws -> BuilderReleaseDetail
    func publish(releaseId: String) async throws -> BuilderReleaseDetail
    func cancelJob(id: String) async throws -> BuilderReleaseDetail?
    func resumeJob(id: String) async throws -> BuilderReleaseDetail?
}

struct GreenfieldBuilderClient: BuilderPublishingClient {
    let client: GreenfieldClient

    func modules() async throws -> [BuilderModuleSummary] {
        let json = try await get("/v1/publisher/modules")
        return BuilderJSON.modules(from: json)
    }

    func module(id: String) async throws -> BuilderModuleSummary {
        let json = try await get("/v1/publisher/modules/\(id)")
        if let module = BuilderJSON.module(from: BuilderJSON.unwrap(json) ?? json) {
            return module
        }
        throw APIError.invalidResponse
    }

    func versions(moduleId: String) async throws -> [BuilderVersion] {
        let json = try await get("/v1/publisher/modules/\(moduleId)/versions")
        return BuilderJSON.versions(from: json)
    }

    func history(moduleId: String) async throws -> [BuilderHistoryEvent] {
        let json = try await get("/v1/publisher/modules/\(moduleId)/releases")
        let fromReleases = BuilderJSON.history(from: json)
        if !fromReleases.isEmpty { return fromReleases }
        if let extra = try? await get("/v1/publisher/modules/\(moduleId)/history") {
            return BuilderJSON.history(from: extra)
        }
        return fromReleases
    }

    func release(id: String) async throws -> BuilderReleaseDetail {
        var detail = try BuilderJSON.release(from: try await get("/v1/publisher/releases/\(id)"))
        if detail.issues.isEmpty {
            if let extra = try? await get("/v1/publisher/releases/\(id)/validation") {
                let issues = BuilderJSON.issues(from: extra)
                if !issues.isEmpty { detail.issues = issues }
                if detail.status == nil, let status = BuilderJSON.status(from: extra) {
                    detail.rawStatus = BuilderJSON.string(extra, "status", "state", "validationStatus")
                    detail.status = status
                }
            }
        }
        if detail.signatureStatus == nil {
            if let extra = try? await get("/v1/publisher/releases/\(id)/signature") {
                detail.signatureRawStatus = BuilderJSON.string(extra, "status", "state", "signatureStatus")
                detail.signatureStatus = BuilderStatusKind.parse(detail.signatureRawStatus)
            }
        }
        if detail.logs.isEmpty {
            if let extra = try? await get("/v1/publisher/releases/\(id)/logs") {
                let logs = BuilderJSON.logs(from: extra)
                if !logs.isEmpty { detail.logs = logs }
            }
        }
        if detail.reviewNotes == nil {
            if let extra = try? await get("/v1/publisher/releases/\(id)/review") {
                detail.reviewNotes = BuilderJSON.string(extra, "notes", "reviewNotes", "summary")
            }
        }
        return detail
    }

    func createRelease(_ request: BuilderCreateReleaseRequest) async throws -> BuilderReleaseDetail {
        let body = JSONValue.object([
            "source": .string("github_release"),
            "repository": .string(request.repository),
            "tag": .string(request.tag),
            "notes": .string(request.notes),
        ])
        let json = try await client.authenticatedJSON(
            "POST",
            path: "/v1/publisher/modules/\(request.moduleId)/releases",
            body: body,
            idempotencyKey: Self.idempotencyKey("create", request.moduleId, request.tag)
        )
        return try BuilderJSON.release(from: json, fallbackModuleId: request.moduleId)
    }

    func submitForReview(releaseId: String) async throws -> BuilderReleaseDetail {
        let json = try await client.authenticatedJSON(
            "POST",
            path: "/v1/publisher/releases/\(releaseId)/review",
            body: .object([:]),
            idempotencyKey: Self.idempotencyKey("review", releaseId)
        )
        return try BuilderJSON.release(from: json)
    }

    func publish(releaseId: String) async throws -> BuilderReleaseDetail {
        let json = try await client.authenticatedJSON(
            "POST",
            path: "/v1/publisher/releases/\(releaseId)/publish",
            body: .object([:]),
            idempotencyKey: Self.idempotencyKey("publish", releaseId)
        )
        return try BuilderJSON.release(from: json)
    }

    func cancelJob(id: String) async throws -> BuilderReleaseDetail? {
        let json = try await client.authenticatedJSON(
            "POST",
            path: "/v1/publisher/jobs/\(id)/cancel",
            body: .object([:]),
            idempotencyKey: Self.idempotencyKey("cancel", id)
        )
        return try? BuilderJSON.release(from: json)
    }

    func resumeJob(id: String) async throws -> BuilderReleaseDetail? {
        let json = try await client.authenticatedJSON(
            "POST",
            path: "/v1/publisher/jobs/\(id)/resume",
            body: .object([:]),
            idempotencyKey: Self.idempotencyKey("resume", id)
        )
        return try? BuilderJSON.release(from: json)
    }

    private func get(_ path: String) async throws -> JSONValue {
        try await client.authenticatedJSON("GET", path: path)
    }

    private static func idempotencyKey(_ parts: String...) -> String {
        let raw = parts.joined(separator: "-").replacingOccurrences(of: "/", with: "-")
        let trimmed = String(raw.prefix(180))
        return trimmed.count >= 8 ? trimmed : "builder-\(trimmed)-key"
    }
}

enum BuilderJSON {
    static func modules(from json: JSONValue) -> [BuilderModuleSummary] {
        list(json).compactMap(module(from:))
    }

    static func module(from json: JSONValue) -> BuilderModuleSummary? {
        let root = unwrap(json) ?? json
        guard let moduleId = string(root, "moduleId", "module_id", "id") else { return nil }
        let raw = string(root, "status", "latestReleaseStatus", "releaseStatus", "state")
        return BuilderModuleSummary(
            moduleId: moduleId,
            name: string(root, "name", "title", "displayName") ?? moduleId,
            summary: string(root, "summary", "description"),
            latestVersion: string(root, "latestVersion", "version"),
            latestReleaseId: string(root, "latestReleaseId", "releaseId"),
            rawStatus: raw,
            status: BuilderStatusKind.parse(raw)
        )
    }

    static func versions(from json: JSONValue) -> [BuilderVersion] {
        list(json).compactMap { item in
            guard let version = string(item, "version", "name", "tag") else { return nil }
            let raw = string(item, "status", "state")
            return BuilderVersion(
                version: version,
                releaseId: string(item, "releaseId", "id"),
                rawStatus: raw,
                status: BuilderStatusKind.parse(raw),
                createdAt: string(item, "createdAt", "publishedAt", "timestamp"),
                sourceTag: string(item, "tag", "sourceTag", "gitTag"),
                sourceRepository: string(item, "repository", "sourceRepository")
            )
        }
    }

    static func history(from json: JSONValue) -> [BuilderHistoryEvent] {
        list(json).compactMap { item in
            let title = string(item, "title", "version", "event", "name") ?? string(item, "releaseId", "id")
            guard let title else { return nil }
            let raw = string(item, "status", "state")
            return BuilderHistoryEvent(
                title: title,
                detail: string(item, "detail", "summary", "message", "notes"),
                rawStatus: raw,
                status: BuilderStatusKind.parse(raw),
                timestamp: string(item, "timestamp", "createdAt", "occurredAt"),
                releaseId: string(item, "releaseId", "id")
            )
        }
    }

    static func release(from json: JSONValue, fallbackModuleId: String? = nil) throws -> BuilderReleaseDetail {
        let root = unwrap(json) ?? json
        guard let releaseId = string(root, "releaseId", "id") else { throw APIError.invalidResponse }
        let raw = string(root, "status", "state")
        let signatureRaw = string(root, "signatureStatus") ?? string(root["signature"], "status", "state")
        let job = root["job"]
        return BuilderReleaseDetail(
            releaseId: releaseId,
            moduleId: string(root, "moduleId", "module_id") ?? fallbackModuleId ?? "",
            version: string(root, "version"),
            rawStatus: raw,
            status: BuilderStatusKind.parse(raw),
            sourceRepository: string(root, "repository", "sourceRepository") ?? string(root["source"], "repository"),
            sourceTag: string(root, "tag", "sourceTag") ?? string(root["source"], "tag"),
            signatureRawStatus: signatureRaw,
            signatureStatus: BuilderStatusKind.parse(signatureRaw),
            jobId: string(root, "jobId") ?? string(job, "id"),
            jobRawStatus: string(root, "jobStatus") ?? string(job, "status", "state"),
            canCancelJob: bool(root, "canCancel") || bool(job, "canCancel"),
            canResumeJob: bool(root, "canResume") || bool(job, "canResume"),
            issues: issues(from: root),
            logs: logs(from: root),
            reviewNotes: string(root, "notes", "reviewNotes", "summary"),
            history: history(from: root)
        )
    }

    static func issues(from json: JSONValue) -> [BuilderValidationIssue] {
        let raw = json["errors"]?.array ?? json["issues"]?.array ?? json["items"]?.array ?? []
        return raw.compactMap { item in
            if let message = item.string { return BuilderValidationIssue(code: nil, message: message, path: nil) }
            guard let message = string(item, "message", "detail", "description") else { return nil }
            return BuilderValidationIssue(code: string(item, "code"), message: message, path: string(item, "path", "field"))
        }
    }

    static func logs(from json: JSONValue) -> [BuilderLogLine] {
        let raw = json["logs"]?.array ?? json["lines"]?.array ?? json["items"]?.array ?? []
        return raw.compactMap { item in
            if let message = item.string { return BuilderLogLine(timestamp: nil, level: nil, message: message) }
            guard let message = string(item, "message", "text", "line") else { return nil }
            return BuilderLogLine(
                timestamp: string(item, "timestamp", "time", "createdAt"),
                level: string(item, "level", "severity"),
                message: message
            )
        }
    }

    static func status(from json: JSONValue) -> BuilderStatusKind? {
        BuilderStatusKind.parse(string(json, "status", "state", "validationStatus"))
    }

    static func unwrap(_ json: JSONValue) -> JSONValue? {
        json["module"] ?? json["release"] ?? json["data"] ?? json["item"]
    }

    static func list(_ json: JSONValue) -> [JSONValue] {
        json["items"]?.array
            ?? json["modules"]?.array
            ?? json["versions"]?.array
            ?? json["releases"]?.array
            ?? json["events"]?.array
            ?? json["data"]?.array
            ?? json.array
            ?? []
    }

    static func string(_ json: JSONValue?, _ keys: String...) -> String? {
        guard let json else { return nil }
        for key in keys {
            if let value = json[key]?.string?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty {
                return value
            }
        }
        return nil
    }

    static func bool(_ json: JSONValue?, _ key: String) -> Bool {
        json?[key]?.bool == true
    }
}

@MainActor @Observable
final class BuilderStore {
    private let client: any BuilderPublishingClient
    var session: BuilderSessionState = .idle
    var modules: [BuilderModuleSummary] = []
    var selectedModule: BuilderModuleSummary?
    var versions: [BuilderVersion] = []
    var history: [BuilderHistoryEvent] = []
    var release: BuilderReleaseDetail?
    var lastAction: String = ""

    init(client: any BuilderPublishingClient) {
        self.client = client
    }

    func refresh(_ route: BuilderConsoleRoute, signedIn: Bool) async {
        guard signedIn else {
            session = .unauthorized(.signedOut)
            clearData()
            return
        }
        session = .loading
        do {
            switch route {
            case .myModules:
                modules = try await client.modules()
                session = modules.isEmpty ? .empty : .ready
            case .moduleDetails(let id):
                selectedModule = try await client.module(id: id)
                session = .ready
            case .versions(let id):
                selectedModule = try? await client.module(id: id)
                versions = try await client.versions(moduleId: id)
                session = .ready
            case .createRelease(let id):
                selectedModule = try? await client.module(id: id)
                session = .ready
            case .releaseHistory(let id):
                selectedModule = try? await client.module(id: id)
                history = try await client.history(moduleId: id)
                session = .ready
            case .releaseValidation(_, let releaseId), .signatureStatus(_, let releaseId),
                    .publicationReview(_, let releaseId), .buildLogs(_, let releaseId),
                    .failedRelease(_, let releaseId):
                release = try await client.release(id: releaseId)
                session = .ready
            }
        } catch {
            apply(error)
        }
    }

    func createRelease(_ request: BuilderCreateReleaseRequest) async -> BuilderReleaseDetail? {
        session = .loading
        do {
            let created = try await client.createRelease(request)
            release = created
            session = .ready
            lastAction = "Submitted \(request.tag) for validation. This is not a public publication."
            return created
        } catch {
            apply(error)
            return nil
        }
    }

    func submitForReview(releaseId: String) async {
        session = .loading
        do {
            release = try await client.submitForReview(releaseId: releaseId)
            session = .ready
            lastAction = "Submitted for publication review."
        } catch {
            apply(error)
        }
    }

    func publish(releaseId: String) async {
        session = .loading
        do {
            let published = try await client.publish(releaseId: releaseId)
            release = published
            if published.isPublished {
                lastAction = "The backend reported this release as published."
            } else if let raw = published.rawStatus, !raw.isEmpty {
                lastAction = "The backend returned status “\(raw)”. It is not shown as published."
            } else {
                lastAction = "The backend did not return a published status."
            }
            session = .ready
        } catch {
            apply(error)
        }
    }

    func cancelJob() async {
        guard let jobId = release?.jobId else { return }
        session = .loading
        do {
            if let updated = try await client.cancelJob(id: jobId) { release = updated }
            lastAction = "Asked the backend to cancel this job."
            session = .ready
        } catch {
            apply(error)
        }
    }

    func resumeJob() async {
        guard let jobId = release?.jobId else { return }
        session = .loading
        do {
            if let updated = try await client.resumeJob(id: jobId) { release = updated }
            lastAction = "Asked the backend to resume this job."
            session = .ready
        } catch {
            apply(error)
        }
    }

    private func clearData() {
        modules = []
        selectedModule = nil
        versions = []
        history = []
        release = nil
    }

    private func apply(_ error: Error) {
        session = Self.session(for: error)
        if case .unauthorized = session { clearData() }
    }

    nonisolated static func session(for error: Error) -> BuilderSessionState {
        guard let error = error as? APIError else {
            return .failed(error.localizedDescription)
        }
        switch error {
        case .unauthenticated, .rejected(401, _):
            return .unauthorized(.signedOut)
        case .rejected(403, _), .rejected(_, "FORBIDDEN"), .rejected(_, "PERMISSION_DENIED"),
                .rejected(_, "NOT_A_PUBLISHER"), .rejected(_, "PUBLISHER_UNAUTHORIZED"):
            return .unauthorized(.notAPublisher)
        case .rejected(404, _):
            return .unavailable("The publisher API did not return this resource. Builder Console will not invent a published state.")
        case .unconfigured:
            return .unavailable("Greenfield is not configured, so publisher data cannot be loaded.")
        default:
            return .failed(error.userFacingMessage)
        }
    }
}
