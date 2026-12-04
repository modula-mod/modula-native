import Foundation

/// Per-account, per-module settings values, stored in the module's own data
/// area: `<ModuleCache>/<accountID>/<moduleId>/settings.json` — the same
/// per-account module root the artifact store already uses
/// (`ModuleArtifactStore.moduleRoot(accountID:moduleId:)`), so the values
/// live with the module, not in a host-owned preferences store (Q12).
///
/// Read path (open, NOT yet proven): nothing in the module runtimes reads
/// this file today. The React Native bridge has no storage read, and the
/// Product UI runtime's `settings.update` action only records `lastAction`
/// — it does not write or read settings. Until a runtime read path lands,
/// a module cannot see what Settings writes, so per §16.2 a settings
/// section must not be presented as live for any module. The store below
/// is the host half; it is exercised by unit tests, and no real module
/// declares settings today, so no row ships on the back of it.
enum ModuleSettingsStoreError: Error, Equatable, Sendable {
    /// The stored JSON cannot be parsed at all.
    case corruptStore
    /// The stored values do not match the declared schema (unknown key, or
    /// a value of the wrong type for its declaration).
    case schemaMismatch
    case writeFailed
}

struct ModuleSettingsStore: Sendable {
    /// Root of the per-account module data area (defaults to the artifact
    /// store root). Tests inject a temporary directory.
    let root: URL

    init(root: URL? = nil) {
        self.root = root ?? ModuleArtifactStore().root
    }

    func fileURL(accountID: String, moduleId: String) -> URL {
        ModuleArtifactStore(root: root)
            .moduleRoot(accountID: accountID, moduleId: moduleId)
            .appendingPathComponent("settings.json", isDirectory: false)
    }

    /// Loads stored values, validated against the declared schema.
    /// - Returns: `nil` when nothing has been stored yet (the caller then
    ///   uses each declaration's default — that is not an error).
    /// - Throws: `.corruptStore` / `.schemaMismatch` when the file exists
    ///   but cannot be trusted; the UI shows the honest error state.
    func load(accountID: String, moduleId: String, declarations: [ModuleSettingDeclaration]) throws -> [String: ModuleSettingValue]? {
        let url = fileURL(accountID: accountID, moduleId: moduleId)
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        guard let data = try? Data(contentsOf: url),
              let stored = try? JSONDecoder().decode([String: ModuleSettingValue].self, from: data) else {
            throw ModuleSettingsStoreError.corruptStore
        }
        let declared = Dictionary(uniqueKeysWithValues: declarations.map { ($0.id, $0) })
        for (id, value) in stored {
            guard let declaration = declared[id] else { throw ModuleSettingsStoreError.schemaMismatch }
            switch (declaration.type, value) {
            case (.toggle, .bool), (.picker, .string), (.text, .string):
                if declaration.type == .picker,
                   let current = value.stringValue,
                   !(declaration.options ?? []).contains(where: { $0.id == current }) {
                    throw ModuleSettingsStoreError.schemaMismatch
                }
            default:
                throw ModuleSettingsStoreError.schemaMismatch
            }
        }
        return stored
    }

    /// Effective value for one declaration: the stored value when present,
    /// otherwise the declared default. Never a value the module did not
    /// declare — unknown keys are rejected at load, not surfaced here.
    func value(for declaration: ModuleSettingDeclaration, in stored: [String: ModuleSettingValue]?) -> ModuleSettingValue {
        stored?[declaration.id] ?? declaration.`default`
    }

    func save(_ values: [String: ModuleSettingValue], accountID: String, moduleId: String) throws {
        let url = fileURL(accountID: accountID, moduleId: moduleId)
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            let data = try JSONEncoder().encode(values)
            try data.write(to: url, options: .atomic)
        } catch {
            throw ModuleSettingsStoreError.writeFailed
        }
    }
}
