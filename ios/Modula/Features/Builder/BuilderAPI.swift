import Foundation
import Observation

/// Mosaic publisher API. Prism only consumes these routes — never `/v1/admin/registry/*`.
///
/// GET  /v1/publisher/modules
/// GET  /v1/publisher/modules/:moduleId
/// GET  /v1/publisher/modules/:moduleId/versions
/// GET  /v1/publisher/modules/:moduleId/github-releases
/// GET  /v1/publisher/modules/:moduleId/release-jobs
/// POST /v1/publisher/modules/:moduleId/release-jobs    body { sourceRepository, releaseTag } → 202 job
/// GET  /v1/publisher/release-jobs/:jobId                status, validation issues, signature, permission diff, review
/// GET  /v1/publisher/release-jobs/:jobId/logs
/// POST /v1/publisher/release-jobs/:jobId/validate
/// POST /v1/publisher/release-jobs/:jobId/publish        body { permissionChangeAcknowledged: true }
/// POST /v1/publisher/release-jobs/:jobId/cancel
/// POST /v1/publisher/release-jobs/:jobId/resume
///
/// A missing collection endpoint is `unavailable`, not an empty catalogue and
/// not a published release.
protocol BuilderPublishingClient: Sendable {
    func modules() async throws -> [BuilderModuleSummary]
    func module(id: String) async throws -> BuilderModuleSummary
    func versions(moduleId: String) async throws -> [BuilderVersion]
    func githubReleases(moduleId: String) async throws -> [BuilderGitHubRelease]
    func jobs(moduleId: String) async throws -> [BuilderReleaseJob]
    func job(id: String) async throws -> BuilderReleaseJob
    func logs(jobId: String) async throws -> [BuilderLogLine]
    func createJob(_ request: BuilderCreateJobRequest) async throws -> BuilderReleaseJob
    func validate(jobId: String) async throws -> BuilderReleaseJob
    func publish(jobId: String, permissionChangeAcknowledged: Bool) async throws -> BuilderReleaseJob
    func cancel(jobId: String) async throws -> BuilderReleaseJob?
    func resume(jobId: String) async throws -> BuilderReleaseJob?
}

struct GreenfieldBuilderClient: BuilderPublishingClient {
    let client: GreenfieldClient

    func modules() async throws -> [BuilderModuleSummary] {
        BuilderJSON.modules(from: try await get("/v1/publisher/modules"))
    }

    func module(id: String) async throws -> BuilderModuleSummary {
        let json = try await get("/v1/publisher/modules/\(id)")
        if let module = BuilderJSON.module(from: BuilderJSON.unwrap(json) ?? json) {
            return module
        }
        throw APIError.invalidResponse
    }

    func versions(moduleId: String) async throws -> [BuilderVersion] {
        BuilderJSON.versions(from: try await get("/v1/publisher/modules/\(moduleId)/versions"))
    }

    func githubReleases(moduleId: String) async throws -> [BuilderGitHubRelease] {
        BuilderJSON.githubReleases(from: try await get("/v1/publisher/modules/\(moduleId)/github-releases"))
    }

    func jobs(moduleId: String) async throws -> [BuilderReleaseJob] {
        BuilderJSON.jobs(from: try await get("/v1/publisher/modules/\(moduleId)/release-jobs"))
    }

    func job(id: String) async throws -> BuilderReleaseJob {
        var detail = try BuilderJSON.job(from: try await get("/v1/publisher/release-jobs/\(id)"))
        if detail.logs.isEmpty {
            detail.logs = (try? await logs(jobId: id)) ?? []
        }
        return detail
    }

    func logs(jobId: String) async throws -> [BuilderLogLine] {
        BuilderJSON.logs(from: try await get("/v1/publisher/release-jobs/\(jobId)/logs"))
    }

    func createJob(_ request: BuilderCreateJobRequest) async throws -> BuilderReleaseJob {
        let body = JSONValue.object([
            "sourceRepository": .string(request.sourceRepository),
            "releaseTag": .string(request.releaseTag),
        ])
        let json = try await client.authenticatedJSON(
            "POST",
            path: "/v1/publisher/modules/\(request.moduleId)/release-jobs",
            body: body,
            idempotencyKey: Self.idempotencyKey("create", request.moduleId, request.releaseTag)
        )
        return try BuilderJSON.job(from: json, fallbackModuleId: request.moduleId)
    }

    func validate(jobId: String) async throws -> BuilderReleaseJob {
        let json = try await client.authenticatedJSON(
            "POST",
            path: "/v1/publisher/release-jobs/\(jobId)/validate",
            body: .object([:]),
            idempotencyKey: Self.idempotencyKey("validate", jobId)
        )
        return try BuilderJSON.job(from: json)
    }

    func publish(jobId: String, permissionChangeAcknowledged: Bool) async throws -> BuilderReleaseJob {
        let json = try await client.authenticatedJSON(
            "POST",
            path: "/v1/publisher/release-jobs/\(jobId)/publish",
            body: .object(["permissionChangeAcknowledged": .bool(permissionChangeAcknowledged)]),
            idempotencyKey: Self.idempotencyKey("publish", jobId)
        )
        return try BuilderJSON.job(from: json)
    }

    func cancel(jobId: String) async throws -> BuilderReleaseJob? {
        let json = try await client.authenticatedJSON(
            "POST",
            path: "/v1/publisher/release-jobs/\(jobId)/cancel",
            body: .object([:]),
            idempotencyKey: Self.idempotencyKey("cancel", jobId)
        )
        return try? BuilderJSON.job(from: json)
    }

    func resume(jobId: String) async throws -> BuilderReleaseJob? {
        let json = try await client.authenticatedJSON(
            "POST",
            path: "/v1/publisher/release-jobs/\(jobId)/resume",
            body: .object([:]),
            idempotencyKey: Self.idempotencyKey("resume", jobId)
        )
        return try? BuilderJSON.job(from: json)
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
        let raw = string(root, "status", "latestJobStatus", "latestReleaseStatus", "state")
        return BuilderModuleSummary(
            moduleId: moduleId,
            name: string(root, "name", "title", "displayName") ?? moduleId,
            summary: string(root, "summary", "description"),
            latestVersion: string(root, "latestVersion", "version") ?? string(root, "latestPublishedVersion"),
            latestJobId: string(root, "latestJobId", "jobId") ?? string(root["recentJobs"]?.array?.first, "jobId", "id"),
            rawStatus: raw,
            status: BuilderStatusKind.parse(raw)
        )
    }

    static func versions(from json: JSONValue) -> [BuilderVersion] {
        list(json).compactMap { item in
            guard let version = string(item, "version", "name", "tag") else { return nil }
            let origin = string(item, "origin")
            let raw: String?
            if origin == "job" {
                raw = string(item, "jobState", "status", "state")
            } else {
                raw = string(item, "releaseState", "jobState", "status", "state")
            }
            return BuilderVersion(
                version: version,
                jobId: string(item, "jobId", "id"),
                rawStatus: raw,
                status: BuilderStatusKind.parse(raw),
                createdAt: string(item, "createdAt", "publishedAt", "timestamp"),
                sourceTag: string(item, "releaseTag", "tag", "sourceTag", "gitTag"),
                sourceRepository: string(item, "sourceRepository", "repository")
            )
        }
    }

    static func githubReleases(from json: JSONValue) -> [BuilderGitHubRelease] {
        list(json).compactMap { item in
            guard let tag = string(item, "releaseTag", "tag", "name") else { return nil }
            return BuilderGitHubRelease(
                tag: tag,
                repository: string(item, "sourceRepository", "repository"),
                title: string(item, "title", "name"),
                publishedAt: string(item, "publishedAt", "createdAt"),
                commitSha: string(item, "commitSha", "commit", "sha"),
                valid: item["valid"]?.bool,
                invalidReason: string(item, "invalidReason")
            )
        }
    }

    static func jobs(from json: JSONValue) -> [BuilderReleaseJob] {
        list(json).compactMap { item in try? job(from: item) }
    }

    static func history(from jobs: [BuilderReleaseJob]) -> [BuilderHistoryEvent] {
        jobs.map { job in
            BuilderHistoryEvent(
                title: job.version ?? job.jobId,
                detail: [job.sourceRepository, job.sourceTag].compactMap { $0 }.joined(separator: " @ "),
                rawStatus: job.rawStatus,
                status: job.status,
                timestamp: job.createdAt,
                jobId: job.jobId
            )
        }
    }

    static func job(from json: JSONValue, fallbackModuleId: String? = nil) throws -> BuilderReleaseJob {
        let root = unwrap(json) ?? json
        guard let jobId = string(root, "jobId", "id") else { throw APIError.invalidResponse }
        let raw = string(root, "status", "state")
        let preview = root["preview"] ?? root["candidate"]
        let delta = root["permissionDelta"] ?? root["permissionDiff"] ?? root["permissionsDiff"] ?? preview?["permissionDiff"]
        let diff = permissionDiff(delta)
        let validation = root["validation"] ?? preview?["validation"]
        var parsedIssues = issues(from: root)
        if parsedIssues.isEmpty, let validation {
            parsedIssues = issues(from: validation)
        }
        if parsedIssues.isEmpty, let checks = validation?["checks"]?.array {
            parsedIssues = checks.compactMap { check in
                guard string(check, "status") == "failed" else { return nil }
                return BuilderValidationIssue(
                    code: string(check, "code", "id"),
                    message: string(check, "message") ?? string(check, "id") ?? "Check failed",
                    path: string(check, "id")
                )
            }
        }
        let actionsJSON = root["actions"]
        let actions = actionsJSON.map {
            BuilderJobActions(
                canValidate: bool($0, "canValidate"),
                canPublish: bool($0, "canPublish"),
                canCancel: bool($0, "canCancel"),
                canResume: bool($0, "canResume")
            )
        }
        let previewIdentity = string(preview?["identity"], "name", "moduleId")
            ?? string(root, "identity", "previewIdentity")
            ?? string(preview, "identity")
        let digests = preview?["digests"]
        var parsedLogs = logs(from: root)
        if parsedLogs.isEmpty {
            parsedLogs = logs(from: .object(["entries": root["logSummary"] ?? .array([])]))
        }
        return BuilderReleaseJob(
            jobId: jobId,
            moduleId: string(root, "moduleId", "module_id") ?? fallbackModuleId ?? "",
            version: string(root, "version") ?? string(preview, "version"),
            identity: previewIdentity,
            permissions: permissionNames(root["permissions"] ?? preview?["permissions"]),
            packageDigest: string(root, "packageDigest") ?? string(preview, "packageDigest") ?? string(digests, "package"),
            manifestDigest: string(root, "manifestDigest") ?? string(preview, "manifestDigest") ?? string(digests, "manifest"),
            frontendDigest: string(root, "frontendDigest") ?? string(preview, "frontendDigest") ?? string(digests, "frontend"),
            rawStatus: raw,
            status: BuilderStatusKind.parse(raw),
            sourceRepository: string(root, "sourceRepository", "repository") ?? string(root["source"], "repository"),
            sourceTag: string(root, "releaseTag", "sourceTag", "tag") ?? string(root["source"], "tag"),
            sourceCommit: string(root, "sourceCommit", "commit", "commitSha") ?? string(preview, "sourceCommit", "commit"),
            issues: parsedIssues,
            logs: parsedLogs,
            canCancelJob: actions?.canCancel ?? (bool(root, "canCancel") || bool(root["job"], "canCancel")),
            canResumeJob: actions?.canResume ?? (bool(root, "canResume") || bool(root["job"], "canResume")),
            materialPermissionChanges: delta?["reviewRequired"]?.bool ?? root["materialPermissionChanges"]?.bool ?? preview?["materialPermissionChanges"]?.bool,
            signatureRawStatus: string(root, "signatureStatus")
                ?? string(root["signature"], "status", "state", "result")
                ?? root["signature"]?.string,
            permissionDiffSummary: diff.summary,
            addedPermissions: diff.added,
            removedPermissions: diff.removed,
            reviewNotes: string(root["review"], "notes", "summary", "detail") ?? string(root, "reviewNotes"),
            createdAt: string(root, "createdAt", "updatedAt", "timestamp"),
            actions: actions,
            permissionReviewRequired: delta?["reviewRequired"]?.bool,
            permissionChangeAcknowledged: root["permissionChangeAcknowledged"]?.bool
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
        let raw = json["entries"]?.array
            ?? json["logSummary"]?.array
            ?? json["logs"]?.array
            ?? json["lines"]?.array
            ?? json["items"]?.array
            ?? []
        return raw.compactMap { item in
            if let message = item.string { return BuilderLogLine(timestamp: nil, level: nil, message: message) }
            guard let message = string(item, "message", "text", "line") else { return nil }
            return BuilderLogLine(
                timestamp: string(item, "at", "timestamp", "time", "createdAt"),
                level: string(item, "level", "severity"),
                message: message
            )
        }
    }

    static func unwrap(_ json: JSONValue) -> JSONValue? {
        json["module"] ?? json["job"] ?? json["release"] ?? json["data"] ?? json["item"]
    }

    static func list(_ json: JSONValue) -> [JSONValue] {
        json["items"]?.array
            ?? json["modules"]?.array
            ?? json["versions"]?.array
            ?? json["releases"]?.array
            ?? json["jobs"]?.array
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

    static func strings(_ json: JSONValue?) -> [String] {
        json?.array?.compactMap(\.string) ?? []
    }

    static func bool(_ json: JSONValue?, _ key: String) -> Bool {
        json?[key]?.bool == true
    }

    static func permissionDiff(_ json: JSONValue?) -> (summary: String?, added: [String], removed: [String]) {
        guard let json else { return (nil, [], []) }
        if let summary = json.string { return (summary, [], []) }
        let added = permissionNames(json["added"] ?? json["addedPermissions"])
        let removed = permissionNames(json["removed"] ?? json["removedPermissions"])
        let summary = string(json, "summary", "reason", "detail", "description")
            ?? (json["reviewRequired"]?.bool == true ? "Permission review required" : nil)
        return (summary, added, removed)
    }

    static func permissionNames(_ json: JSONValue?) -> [String] {
        json?.array?.compactMap { item in
            item.string ?? string(item, "permission", "name", "id")
        } ?? []
    }
}

@MainActor @Observable
final class BuilderStore {
    private let client: any BuilderPublishingClient
    var session: BuilderSessionState = .idle
    var modules: [BuilderModuleSummary] = []
    var selectedModule: BuilderModuleSummary?
    var versions: [BuilderVersion] = []
    var githubReleases: [BuilderGitHubRelease] = []
    var history: [BuilderHistoryEvent] = []
    var job: BuilderReleaseJob?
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
                githubReleases = try await client.githubReleases(moduleId: id)
                session = .ready
            case .releaseHistory(let id):
                selectedModule = try? await client.module(id: id)
                versions = try await client.versions(moduleId: id)
                history = BuilderJSON.history(from: try await client.jobs(moduleId: id))
                session = .ready
            case .releaseValidation(_, let jobId), .signatureStatus(_, let jobId),
                    .publicationReview(_, let jobId), .buildLogs(_, let jobId),
                    .failedRelease(_, let jobId):
                job = try await client.job(id: jobId)
                session = .ready
            }
        } catch {
            apply(error)
        }
    }

    func refreshJob() async {
        guard let jobId = job?.jobId else { return }
        do {
            var updated = try await client.job(id: jobId)
            if updated.logs.isEmpty {
                updated.logs = (try? await client.logs(jobId: jobId)) ?? updated.logs
            }
            job = updated
            session = .ready
        } catch {
            apply(error)
        }
    }

    func createJob(_ request: BuilderCreateJobRequest) async -> BuilderReleaseJob? {
        session = .loading
        do {
            let created = try await client.createJob(request)
            job = created
            session = .ready
            lastAction = "Created a release job for \(request.releaseTag). This is not a public publication."
            return created
        } catch {
            apply(error)
            return nil
        }
    }

    func validate() async {
        guard let current = job, current.allowsValidation else {
            lastAction = "Validation can be started from created, signature missing, signature invalid, validation failed, or failed — not from signature verified."
            return
        }
        let jobId = current.jobId
        session = .loading
        do {
            job = try await client.validate(jobId: jobId)
            lastAction = "Started validation. Waiting for the publisher API to report results."
            session = .ready
            await refreshJob()
        } catch {
            apply(error)
        }
    }

    func publish(permissionChangeAcknowledged: Bool) async {
        guard let current = job, current.isPublishable else {
            lastAction = "Publication is available only after validation succeeds and the signature is verified."
            return
        }
        if current.permissionReviewRequired == true, !permissionChangeAcknowledged {
            lastAction = "Publication requires acknowledging material permission changes (PERMISSION_EXPANSION_UNACKNOWLEDGED)."
            return
        }
        session = .loading
        do {
            let published = try await client.publish(
                jobId: current.jobId,
                permissionChangeAcknowledged: permissionChangeAcknowledged
            )
            job = published
            if published.isPublished {
                lastAction = "The backend reported this release as published."
            } else if published.status == .fetching || published.status == .publishing {
                lastAction = "The publisher API queued this job. Fetching or publishing means it is waiting for the runner, not that it is published."
            } else if let raw = published.rawStatus, !raw.isEmpty {
                lastAction = "The backend returned status “\(raw)”. It is not shown as published."
            } else {
                lastAction = "The backend did not return a published status."
            }
            session = .ready
            if published.status?.isActive == true {
                await refreshJob()
            }
        } catch {
            apply(error)
        }
    }

    func cancelJob() async {
        guard let current = job, current.allowsCancel else {
            lastAction = "This job cannot be cancelled."
            return
        }
        let jobId = current.jobId
        session = .loading
        do {
            if let updated = try await client.cancel(jobId: jobId) { job = updated }
            lastAction = "Asked the backend to cancel this job."
            session = .ready
            await refreshJob()
        } catch {
            apply(error)
        }
    }

    func resumeJob() async {
        guard let current = job, current.allowsResume else {
            lastAction = "This job cannot be resumed (RESUME_NOT_ALLOWED)."
            return
        }
        let jobId = current.jobId
        session = .loading
        do {
            if let updated = try await client.resume(jobId: jobId) { job = updated }
            lastAction = "Asked the backend to resume this job. Acknowledgement is cleared and must be sent again if review is required. The console will show the status the publisher API returns and will not publish automatically."
            session = .ready
            await refreshJob()
        } catch {
            apply(error)
        }
    }

    private func clearData() {
        modules = []
        selectedModule = nil
        versions = []
        githubReleases = []
        history = []
        job = nil
    }

    private func apply(_ error: Error) {
        if isConflict(error), var current = job {
            current.rawStatus = "conflicted"
            current.status = .conflicted
            job = current
            session = .ready
            lastAction = "The publisher API reported a concurrency conflict (\(Self.publisherConsoleCode(from: error) ?? "CONFLICT"))."
            return
        }
        if Self.publisherConsoleCode(from: error) == "PERMISSION_EXPANSION_UNACKNOWLEDGED" {
            session = .ready
            lastAction = Self.message(forPublisherConsoleCode: "PERMISSION_EXPANSION_UNACKNOWLEDGED")
            return
        }
        session = Self.session(for: error)
        if case .failed(let message) = session {
            lastAction = message
        }
        if case .unauthorized = session { clearData() }
    }

    private func isConflict(_ error: Error) -> Bool {
        guard let error = error as? APIError else { return false }
        switch error {
        case .rejected(_, "CONFLICT"), .rejected(_, "CONCURRENT_CONFLICT"),
                .rejected(_, "VERSION_CONFLICT"), .rejected(_, "JOB_IN_FLIGHT"),
                .rejected(_, "IDEMPOTENCY_KEY_CONFLICT"):
            return true
        default:
            return false
        }
    }

    nonisolated static func session(for error: Error) -> BuilderSessionState {
        guard let error = error as? APIError else {
            return .failed(error.localizedDescription)
        }
        switch error {
        case .unauthenticated, .rejected(401, _):
            return .unauthorized(.signedOut)
        case .rejected(403, _), .rejected(_, "FORBIDDEN"), .rejected(_, "PERMISSION_DENIED"),
                .rejected(_, "NOT_A_PUBLISHER"), .rejected(_, "PUBLISHER_UNAUTHORIZED"),
                .rejected(_, "FORBIDDEN_NOT_PUBLISHER"):
            return .unauthorized(.notAPublisher)
        case .rejected(404, _), .rejected(_, "MODULE_NOT_FOUND"), .rejected(_, "JOB_NOT_FOUND"):
            return .unavailable("The publisher API did not return this resource. Builder Console will not invent a published state.")
        case .unconfigured:
            return .unavailable("Greenfield is not configured, so publisher data cannot be loaded.")
        case .rejected(_, "CONFLICT"), .rejected(_, "CONCURRENT_CONFLICT"),
                .rejected(_, "VERSION_CONFLICT"), .rejected(_, "JOB_IN_FLIGHT"),
                .rejected(_, "IDEMPOTENCY_KEY_CONFLICT"):
            return .failed("The publisher API reported a concurrency conflict.")
        default:
            if let code = publisherConsoleCode(from: error) {
                return .failed(message(forPublisherConsoleCode: code, fallback: error.userFacingMessage))
            }
            return .failed(error.userFacingMessage)
        }
    }

    nonisolated static func publisherConsoleCode(from error: Error) -> String? {
        guard let error = error as? APIError, case .rejected(_, let code) = error else { return nil }
        switch code {
        case "UNAUTHENTICATED", "INVALID_REQUEST", "FORBIDDEN_NOT_PUBLISHER", "MODULE_NOT_FOUND",
                "JOB_NOT_FOUND", "INVALID_SOURCE_RELEASE", "INVALID_JOB_STATE", "VERSION_CONFLICT",
                "JOB_IN_FLIGHT", "VALIDATION_FAILED", "SIGNATURE_MISSING", "SIGNATURE_INVALID",
                "SIGNATURE_REVOKED", "PERMISSION_EXPANSION_UNACKNOWLEDGED", "IDEMPOTENCY_KEY_CONFLICT",
                "CANCEL_NOT_ALLOWED", "RESUME_NOT_ALLOWED", "GITHUB_UNAVAILABLE", "INTERNAL_ERROR":
            return code
        default:
            return nil
        }
    }

    nonisolated static func message(forPublisherConsoleCode code: String, fallback: String? = nil) -> String {
        let detail: String
        switch code {
        case "FORBIDDEN_NOT_PUBLISHER":
            detail = "This account is not an authorized publisher for this module"
        case "INVALID_JOB_STATE":
            detail = "The publisher API rejected that action because the job is not in a valid state for it"
        case "PERMISSION_EXPANSION_UNACKNOWLEDGED":
            detail = "Publication requires acknowledging material permission changes"
        case "RESUME_NOT_ALLOWED":
            detail = "This job cannot be resumed"
        case "CANCEL_NOT_ALLOWED":
            detail = "This job cannot be cancelled"
        case "SIGNATURE_MISSING":
            detail = "The publisher API reports the signature is missing"
        case "SIGNATURE_INVALID", "SIGNATURE_REVOKED":
            detail = "The publisher API reports the signature cannot be used"
        case "VALIDATION_FAILED":
            detail = "The publisher API reported that validation failed"
        case "INVALID_SOURCE_RELEASE":
            detail = "The selected GitHub release is not a valid source for a console job"
        case "GITHUB_UNAVAILABLE":
            detail = "GitHub is unavailable, so this publisher action cannot continue"
        default:
            detail = fallback ?? "The publisher API rejected this request"
        }
        return "\(detail) (\(code))."
    }
}
