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
            latestVersion: string(root, "latestVersion", "version"),
            latestJobId: string(root, "latestJobId", "jobId"),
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
                commitSha: string(item, "commitSha", "commit", "sha")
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
        let diff = permissionDiff(root["permissionDiff"] ?? root["permissionsDiff"] ?? preview?["permissionDiff"])
        let validation = root["validation"] ?? preview?["validation"]
        var parsedIssues = issues(from: root)
        if parsedIssues.isEmpty, let validation {
            parsedIssues = issues(from: validation)
        }
        return BuilderReleaseJob(
            jobId: jobId,
            moduleId: string(root, "moduleId", "module_id") ?? fallbackModuleId ?? "",
            version: string(root, "version") ?? string(preview, "version"),
            identity: string(root, "identity", "previewIdentity") ?? string(preview, "identity"),
            permissions: strings(root["permissions"] ?? preview?["permissions"]),
            packageDigest: string(root, "packageDigest") ?? string(preview, "packageDigest"),
            manifestDigest: string(root, "manifestDigest") ?? string(preview, "manifestDigest"),
            frontendDigest: string(root, "frontendDigest") ?? string(preview, "frontendDigest"),
            rawStatus: raw,
            status: BuilderStatusKind.parse(raw),
            sourceRepository: string(root, "sourceRepository", "repository") ?? string(root["source"], "repository"),
            sourceTag: string(root, "releaseTag", "sourceTag", "tag") ?? string(root["source"], "tag"),
            sourceCommit: string(root, "sourceCommit", "commit", "commitSha") ?? string(preview, "sourceCommit", "commit"),
            issues: parsedIssues,
            logs: logs(from: root),
            canCancelJob: bool(root, "canCancel") || bool(root["job"], "canCancel"),
            canResumeJob: bool(root, "canResume") || bool(root["job"], "canResume"),
            materialPermissionChanges: root["materialPermissionChanges"]?.bool ?? preview?["materialPermissionChanges"]?.bool,
            signatureRawStatus: string(root, "signatureStatus")
                ?? string(root["signature"], "status", "state", "result")
                ?? root["signature"]?.string,
            permissionDiffSummary: diff.summary,
            addedPermissions: diff.added,
            removedPermissions: diff.removed,
            reviewNotes: string(root["review"], "notes", "summary", "detail") ?? string(root, "reviewNotes"),
            createdAt: string(root, "createdAt", "updatedAt", "timestamp")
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
        return (
            string(json, "summary", "detail", "description"),
            strings(json["added"] ?? json["addedPermissions"]),
            strings(json["removed"] ?? json["removedPermissions"])
        )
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
        guard let jobId = job?.jobId else { return }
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
        session = .loading
        do {
            let published = try await client.publish(
                jobId: current.jobId,
                permissionChangeAcknowledged: permissionChangeAcknowledged
            )
            job = published
            if published.isPublished {
                lastAction = "The backend reported this release as published."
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
        guard let jobId = job?.jobId else { return }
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
        guard let jobId = job?.jobId else { return }
        session = .loading
        do {
            if let updated = try await client.resume(jobId: jobId) { job = updated }
            lastAction = "Asked the backend to resume this job. The console will show the status the publisher API returns and will not publish automatically."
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
            lastAction = "The publisher API reported a concurrency conflict."
            return
        }
        session = Self.session(for: error)
        if case .unauthorized = session { clearData() }
    }

    private func isConflict(_ error: Error) -> Bool {
        guard let error = error as? APIError else { return false }
        switch error {
        case .rejected(409, _), .rejected(_, "CONFLICT"), .rejected(_, "CONCURRENT_CONFLICT"):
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
                .rejected(_, "NOT_A_PUBLISHER"), .rejected(_, "PUBLISHER_UNAUTHORIZED"):
            return .unauthorized(.notAPublisher)
        case .rejected(404, _):
            return .unavailable("The publisher API did not return this resource. Builder Console will not invent a published state.")
        case .unconfigured:
            return .unavailable("Greenfield is not configured, so publisher data cannot be loaded.")
        case .rejected(409, _), .rejected(_, "CONFLICT"), .rejected(_, "CONCURRENT_CONFLICT"):
            return .failed("The publisher API reported a concurrency conflict.")
        default:
            return .failed(error.userFacingMessage)
        }
    }
}
