import Foundation

/// Data for Developer Studio's declarative previews and local installations.
/// A preview owns a throwaway snapshot. An installation lives next to the
/// account's release slots so updates preserve it and uninstall removes it.
@MainActor
final class StudioLocalData {
    struct Row: Codable, Equatable {
        var id: String
        var revision: Int
        var data: [String: JSONValue]
        var createdAt: String
        var updatedAt: String
        var deletedAt: String?
    }

    private struct Snapshot: Codable {
        let module: String
        let account: String?
        var collections: [String: [Row]] = [:]
        var settings: [String: JSONValue] = [:]
    }

    enum Failure: LocalizedError {
        case access, conflict, unavailable, full
        var errorDescription: String? {
            switch self {
            case .access: "Check the local installation and its permissions, then reopen the project."
            case .conflict: "This record has changed. Reopen it before saving."
            case .unavailable: "Local data is unavailable. Unlock your iPhone and reopen the project."
            case .full: "This local project has reached its storage limit."
            }
        }
    }

    private let module: String
    private let account: String?
    private let permissions: Set<String>
    private let file: URL?
    private var memory: Snapshot
    private static let maxBytes = 4 * 1024 * 1024

    init(module: String, account: String?, permissions: [String], file: URL?) {
        self.module = module
        self.account = account
        self.permissions = Set(permissions)
        self.file = file
        self.memory = Snapshot(module: module, account: account)
    }

    private func snapshot() throws -> Snapshot {
        guard let file else { return memory }
        guard let account, !account.isEmpty else { throw Failure.access }
        do {
            let bytes = try Data(contentsOf: file, options: .mappedIfSafe)
            guard bytes.count <= Self.maxBytes else { throw Failure.full }
            let value = try JSONDecoder().decode(Snapshot.self, from: bytes)
            guard value.module == module, value.account == account else { throw Failure.access }
            return value
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            return Snapshot(module: module, account: account)
        } catch let failure as Failure {
            throw failure
        } catch {
            throw Failure.unavailable
        }
    }

    private func commit(_ value: Snapshot) throws {
        let bytes = try JSONEncoder().encode(value)
        guard bytes.count <= Self.maxBytes else { throw Failure.full }
        if let file {
            // Never recreate an installation removed while an editor was open.
            do {
                #if os(iOS)
                try bytes.write(to: file, options: [.atomic, .completeFileProtection])
                #else
                try bytes.write(to: file, options: .atomic)
                #endif
            } catch { throw Failure.unavailable }
        } else {
            memory = value
        }
    }

    private func allows(_ type: String, _ operation: String) -> Bool {
        permissions.contains("records:module.\(module).\(type):\(operation)")
    }

    func rows(type: String) throws -> [Row] {
        guard allows(type, "read") else { throw Failure.access }
        return try snapshot().collections[type] ?? []
    }

    func settings() throws -> [String: JSONValue] {
        guard permissions.contains("settings:read") else { throw Failure.access }
        return try snapshot().settings
    }

    func saveSettings(_ patch: [String: JSONValue]) throws {
        guard permissions.contains("settings:write") else { throw Failure.access }
        var state = try snapshot()
        state.settings.merge(patch) { _, value in value }
        try commit(state)
    }

    /// The caller validates the same typed form and required fields as a
    /// Greenfield write. Revision checks use the latest on-disk snapshot.
    func apply(type: String, family: String, id: String?, revision: Int?, body: JSONValue) throws {
        guard allows(type, "read"), allows(type, "write") else { throw Failure.access }
        var state = try snapshot()
        var rows = state.collections[type] ?? []
        let now = Date().ISO8601Format()
        if family == "record.create" {
            guard id == nil, revision == nil, case .object(let data) = body["data"] else { throw Failure.access }
            rows.insert(Row(id: UUID().uuidString, revision: 1, data: data, createdAt: now, updatedAt: now), at: 0)
        } else {
            guard let id, let index = rows.firstIndex(where: { $0.id == id }),
                  rows[index].revision == revision, rows[index].revision < Int.max else { throw Failure.conflict }
            var row = rows.remove(at: index)
            switch family {
            case "record.update", "record.toggle":
                guard row.deletedAt == nil, case .object(let patch) = body["data"] else { throw Failure.conflict }
                row.data.merge(patch) { _, value in value }
            case "record.delete":
                guard row.deletedAt == nil else { throw Failure.conflict }
                row.deletedAt = now
            case "record.restore":
                guard row.deletedAt != nil, body["sourceRevision"]?.number == Double(row.revision) else { throw Failure.conflict }
                row.deletedAt = nil
            default: throw Failure.access
            }
            row.revision += 1
            row.updatedAt = now
            rows.insert(row, at: 0)
        }
        state.collections[type] = rows
        try commit(state)
    }
}

extension StudioLocalData {
    /// Only the native editor opts into a memory preview. An installed
    /// package cannot select its data provider in its own document.
    static func forSession(_ session: ModuleSession, preview: Bool) -> StudioLocalData? {
        let manifest = session.manifest
        if preview, session.cachedRelease == nil {
            return StudioLocalData(module: manifest.id, account: nil, permissions: manifest.permissions, file: nil)
        }
        guard let release = session.cachedRelease, release.releaseId.hasPrefix("local:"),
              release.descriptor == nil, release.frontendMediaType == ProductUIDocument.mediaType,
              manifest.runtime == "declarative", manifest.entry == "product-ui" else { return nil }
        let root = release.directory.deletingLastPathComponent()
        return StudioLocalData(module: manifest.id, account: session.accountID,
                               permissions: manifest.permissions, file: root.appendingPathComponent("studio-data-v1.json"))
    }
}
