import Foundation

/// Authenticated Builder Console destinations. These are registry release-management
/// surfaces, not the local Developer Studio preview workflow.
enum BuilderConsoleRoute: Hashable, Sendable {
    case myModules
    case moduleDetails(String)
    case versions(String)
    case createRelease(String)
    case releaseHistory(String)
    case releaseValidation(moduleId: String, releaseId: String)
    case signatureStatus(moduleId: String, releaseId: String)
    case publicationReview(moduleId: String, releaseId: String)
    case buildLogs(moduleId: String, releaseId: String)
    case failedRelease(moduleId: String, releaseId: String)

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
        case .releaseValidation(_, let releaseId): "builder.validation.\(releaseId)"
        case .signatureStatus(_, let releaseId): "builder.signature.\(releaseId)"
        case .publicationReview(_, let releaseId): "builder.review.\(releaseId)"
        case .buildLogs(_, let releaseId): "builder.logs.\(releaseId)"
        case .failedRelease(_, let releaseId): "builder.failed.\(releaseId)"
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

    var releaseId: String? {
        switch self {
        case .releaseValidation(_, let id), .signatureStatus(_, let id), .publicationReview(_, let id),
                .buildLogs(_, let id), .failedRelease(_, let id):
            id
        default:
            nil
        }
    }
}

/// Release status derived only from backend tokens. Unknown values are displayed
/// raw and never treated as published.
enum BuilderStatusKind: Equatable, Sendable {
    case validating
    case validationFailed
    case signatureMissing
    case signatureInvalid
    case signatureVerified
    case publicationReview
    case published
    case cancelled
    case resumed
    case failed
    case unknown(String)

    var isPublished: Bool {
        if case .published = self { return true }
        return false
    }

    var label: String {
        switch self {
        case .validating: "Validation in progress"
        case .validationFailed: "Validation failed"
        case .signatureMissing: "Signature missing"
        case .signatureInvalid: "Signature invalid"
        case .signatureVerified: "Signature verified"
        case .publicationReview: "Publication review"
        case .published: "Published"
        case .cancelled: "Cancelled"
        case .resumed: "Resumed"
        case .failed: "Failed"
        case .unknown(let raw): raw
        }
    }

    /// Maps a backend status string. Only the exact token `published` is published.
    static func parse(_ raw: String?) -> BuilderStatusKind? {
        guard let raw else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let normalized = trimmed.lowercased().replacingOccurrences(of: "-", with: "_")
        switch normalized {
        case "published":
            return .published
        case "validating", "validation_in_progress", "validation_running":
            return .validating
        case "validation_failed":
            return .validationFailed
        case "signature_missing", "unsigned":
            return .signatureMissing
        case "signature_invalid":
            return .signatureInvalid
        case "signature_verified", "signed":
            return .signatureVerified
        case "publication_review", "pending_review", "in_review", "review":
            return .publicationReview
        case "cancelled", "canceled":
            return .cancelled
        case "resumed", "running", "queued":
            return .resumed
        case "failed", "error":
            return .failed
        default:
            return .unknown(trimmed)
        }
    }
}

struct BuilderModuleSummary: Equatable, Identifiable, Sendable {
    var id: String { moduleId }
    var moduleId: String
    var name: String
    var summary: String?
    var latestVersion: String?
    var latestReleaseId: String?
    var rawStatus: String?
    var status: BuilderStatusKind?

    var isPublished: Bool { status?.isPublished == true }
}

struct BuilderVersion: Equatable, Identifiable, Sendable {
    var id: String { version }
    var version: String
    var releaseId: String?
    var rawStatus: String?
    var status: BuilderStatusKind?
    var createdAt: String?
    var sourceTag: String?
    var sourceRepository: String?

    var isPublished: Bool { status?.isPublished == true }
}

struct BuilderValidationIssue: Equatable, Identifiable, Sendable {
    var id: String { "\(code ?? "issue")-\(message)-\(path ?? "")" }
    var code: String?
    var message: String
    var path: String?
}

struct BuilderReleaseDetail: Equatable, Identifiable, Sendable {
    var id: String { releaseId }
    var releaseId: String
    var moduleId: String
    var version: String?
    var rawStatus: String?
    var status: BuilderStatusKind?
    var sourceRepository: String?
    var sourceTag: String?
    var signatureRawStatus: String?
    var signatureStatus: BuilderStatusKind?
    var jobId: String?
    var jobRawStatus: String?
    var canCancelJob: Bool
    var canResumeJob: Bool
    var issues: [BuilderValidationIssue]
    var logs: [BuilderLogLine]
    var reviewNotes: String?
    var history: [BuilderHistoryEvent]

    var isPublished: Bool { status?.isPublished == true }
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
    var releaseId: String?

    var isPublished: Bool { status?.isPublished == true }
}

struct BuilderCreateReleaseRequest: Equatable, Sendable {
    var moduleId: String
    var repository: String
    var tag: String
    var notes: String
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
