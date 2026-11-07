import Foundation

/// Authenticated Builder Console destinations. These are registry release-management
/// surfaces, not the local Developer Studio preview workflow.
enum BuilderConsoleRoute: Hashable, Sendable {
    case myModules
    case moduleDetails(String)
    case versions(String)
    case createRelease(String)
    case releaseHistory(String)
    case releaseValidation(moduleId: String, jobId: String)
    case signatureStatus(moduleId: String, jobId: String)
    case publicationReview(moduleId: String, jobId: String)
    case buildLogs(moduleId: String, jobId: String)
    case failedRelease(moduleId: String, jobId: String)

    var title: String {
        switch self {
        case .myModules: "My Modules"
        case .moduleDetails: "Module Details"
        case .versions: "Versions"
        case .createRelease: "Create Release"
        case .releaseHistory: "Release History"
        case .releaseValidation: "Release Validation"
        case .signatureStatus: "Signature Status"
        case .publicationReview: "Publication Review"
        case .buildLogs: "Build Logs"
        case .failedRelease: "Failed Release"
        }
    }

    var accessibilityIdentifier: String {
        switch self {
        case .myModules: "builder.my-modules"
        case .moduleDetails(let id): "builder.module.\(id)"
        case .versions(let id): "builder.versions.\(id)"
        case .createRelease(let id): "builder.create-release.\(id)"
        case .releaseHistory(let id): "builder.history.\(id)"
        case .releaseValidation(_, let jobId): "builder.validation.\(jobId)"
        case .signatureStatus(_, let jobId): "builder.signature.\(jobId)"
        case .publicationReview(_, let jobId): "builder.review.\(jobId)"
        case .buildLogs(_, let jobId): "builder.logs.\(jobId)"
        case .failedRelease(_, let jobId): "builder.failed.\(jobId)"
        }
    }

    var moduleId: String? {
        switch self {
        case .myModules: nil
        case .moduleDetails(let id), .versions(let id), .createRelease(let id), .releaseHistory(let id):
            id
        case .releaseValidation(let id, _), .signatureStatus(let id, _), .publicationReview(let id, _),
                .buildLogs(let id, _), .failedRelease(let id, _):
            id
        }
    }

    var jobId: String? {
        switch self {
        case .releaseValidation(_, let id), .signatureStatus(_, let id), .publicationReview(_, let id),
                .buildLogs(_, let id), .failedRelease(_, let id):
            id
        default:
            nil
        }
    }
}

/// Mosaic publisher job states, rendered exactly. Unknown values stay raw and
/// are never treated as published.
enum BuilderStatusKind: Equatable, Sendable {
    case created
    case fetching
    case validating
    case signatureMissing
    case signatureInvalid
    case signatureVerified
    case validationFailed
    case readyForReview
    case publishing
    case published
    case cancelled
    case failed
    case conflicted
    case unknown(String)

    var isPublished: Bool {
        if case .published = self { return true }
        return false
    }

    /// Publication is allowed only in `ready_for_review`.
    var isPublishable: Bool {
        if case .readyForReview = self { return true }
        return false
    }

    var blocksPublication: Bool {
        switch self {
        case .signatureMissing, .signatureInvalid, .validationFailed: true
        default: false
        }
    }

    var isActive: Bool {
        switch self {
        case .created, .fetching, .validating, .signatureVerified, .publishing: true
        default: false
        }
    }

    /// POST validate is allowed from these states. `signature_verified` is a runner
    /// waypoint toward `ready_for_review` — do not POST validate from it.
    var canStartValidation: Bool {
        switch self {
        case .created, .signatureMissing, .signatureInvalid, .validationFailed, .failed: true
        default: false
        }
    }

    var label: String {
        switch self {
        case .created: "Created"
        case .fetching: "Fetching"
        case .validating: "Validation in progress"
        case .signatureMissing: "Signature missing"
        case .signatureInvalid: "Signature invalid"
        case .signatureVerified: "Signature verified"
        case .validationFailed: "Validation failed"
        case .readyForReview: "Publication review"
        case .publishing: "Publishing"
        case .published: "Published"
        case .cancelled: "Cancelled"
        case .failed: "Failed"
        case .conflicted: "Concurrent conflict"
        case .unknown(let raw): raw
        }
    }

    var accessibilityToken: String {
        switch self {
        case .created: "created"
        case .fetching: "fetching"
        case .validating: "validating"
        case .signatureMissing: "signature-missing"
        case .signatureInvalid: "signature-invalid"
        case .signatureVerified: "signature-verified"
        case .validationFailed: "validation-failed"
        case .readyForReview: "review"
        case .publishing: "publishing"
        case .published: "published"
        case .cancelled: "cancelled"
        case .failed: "failed"
        case .conflicted: "conflicted"
        case .unknown: "unknown"
        }
    }

    /// Maps a backend status string. Only the exact token `published` is published.
    static func parse(_ raw: String?) -> BuilderStatusKind? {
        guard let raw else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let normalized = trimmed.lowercased().replacingOccurrences(of: "-", with: "_")
        switch normalized {
        case "created": return .created
        case "fetching": return .fetching
        case "validating": return .validating
        case "signature_missing": return .signatureMissing
        case "signature_invalid": return .signatureInvalid
        case "signature_verified": return .signatureVerified
        case "validation_failed": return .validationFailed
        case "ready_for_review": return .readyForReview
        case "publishing": return .publishing
        case "published": return .published
        case "cancelled": return .cancelled
        case "failed": return .failed
        case "conflicted": return .conflicted
        default: return .unknown(trimmed)
        }
    }
}

struct BuilderModuleSummary: Equatable, Identifiable, Sendable {
    var id: String { moduleId }
    var moduleId: String
    var name: String
    var summary: String?
    var latestVersion: String?
    var latestJobId: String?
    var rawStatus: String?
    var status: BuilderStatusKind?

    var isPublished: Bool { status?.isPublished == true }
}

struct BuilderVersion: Equatable, Identifiable, Sendable {
    var id: String { version }
    var version: String
    var jobId: String?
    var rawStatus: String?
    var status: BuilderStatusKind?
    var createdAt: String?
    var sourceTag: String?
    var sourceRepository: String?

    var isPublished: Bool { status?.isPublished == true }
}

struct BuilderGitHubRelease: Equatable, Identifiable, Sendable {
    var id: String { "\(repository ?? "")@\(tag)" }
    var tag: String
    var repository: String?
    var title: String?
    var publishedAt: String?
    var commitSha: String?
    var valid: Bool?
    var invalidReason: String?
}

struct BuilderValidationIssue: Equatable, Identifiable, Sendable {
    var id: String { "\(code ?? "issue")-\(message)-\(path ?? "")" }
    var code: String?
    var message: String
    var path: String?
}

struct BuilderReleaseJob: Equatable, Identifiable, Sendable {
    var id: String { jobId }
    var jobId: String
    var moduleId: String
    var version: String?
    var identity: String?
    var permissions: [String]
    var packageDigest: String?
    var manifestDigest: String?
    var frontendDigest: String?
    var rawStatus: String?
    var status: BuilderStatusKind?
    var sourceRepository: String?
    var sourceTag: String?
    var sourceCommit: String?
    var issues: [BuilderValidationIssue]
    var logs: [BuilderLogLine]
    var canCancelJob: Bool
    var canResumeJob: Bool
    var materialPermissionChanges: Bool?
    var signatureRawStatus: String?
    var permissionDiffSummary: String?
    var addedPermissions: [String]
    var removedPermissions: [String]
    var reviewNotes: String?
    var createdAt: String?
    var actions: BuilderJobActions?
    var permissionReviewRequired: Bool?
    var permissionChangeAcknowledged: Bool?

    var isPublished: Bool { status?.isPublished == true }

    /// Prefer `job.actions` when the publisher API included them.
    var isPublishable: Bool {
        if let actions {
            return actions.canPublish && !isPublished && !(status?.blocksPublication ?? false)
        }
        return status?.isPublishable == true && !(status?.blocksPublication ?? false)
    }

    var allowsValidation: Bool {
        if let actions { return actions.canValidate }
        return status?.canStartValidation == true
    }

    var allowsCancel: Bool {
        if let actions { return actions.canCancel }
        return canCancelJob && !isPublished && status != .cancelled && status != .conflicted
    }

    /// Resume is only valid from `cancelled` unless the payload provides `actions.canResume`.
    var allowsResume: Bool {
        if let actions { return actions.canResume && !isPublished && status != .conflicted }
        return status == .cancelled && !isPublished
    }
}

struct BuilderJobActions: Equatable, Sendable {
    var canValidate: Bool
    var canPublish: Bool
    var canCancel: Bool
    var canResume: Bool
}

struct BuilderLogLine: Equatable, Identifiable, Sendable {
    var id: String { "\(timestamp ?? "")-\(message)-\(level ?? "")" }
    var timestamp: String?
    var level: String?
    var message: String
}

struct BuilderHistoryEvent: Equatable, Identifiable, Sendable {
    var id: String { "\(timestamp ?? "")-\(title)-\(rawStatus ?? "")" }
    var title: String
    var detail: String?
    var rawStatus: String?
    var status: BuilderStatusKind?
    var timestamp: String?
    var jobId: String?

    var isPublished: Bool { status?.isPublished == true }
}

struct BuilderCreateJobRequest: Equatable, Sendable {
    var moduleId: String
    var sourceRepository: String
    var releaseTag: String
}

enum BuilderAuthorization: Equatable, Sendable {
    case signedOut
    case notAPublisher
}

enum BuilderSessionState: Equatable, Sendable {
    case idle
    case loading
    case unauthorized(BuilderAuthorization)
    case unavailable(String)
    case empty
    case ready
    case failed(String)
}
