import Foundation

/// Draft settings schema for module-declared settings (Settings Step M).
///
/// A module declares its settings in its manifest under `settings`, plus an
/// optional `settingsEntry` escape hatch (a local path into the module, e.g.
/// its own Product UI settings screen) shown as "More settings".
///
/// DRAFT — the contract has not landed: `module-manifest.schema.json` in
/// module-contracts does not define `settings` yet (it sets
/// `additionalProperties: false`), and the Forge template does not emit it.
/// This file is the native half built against that draft. The Settings
/// section only ships real values once the contract lands AND a module
/// declares settings; today no bundled manifest declares any, so no
/// Settings row appears for any real module. Do not invent settings for a
/// module — a manifest that declares none gets no section at all (§16.4).
///
/// Value store (Q12, my call, builder-verified shape): per account, per
/// module, in the module's own data area — see `ModuleSettingsStore`.
/// Whether the module reads the same values Settings writes is NOT yet
/// proven for any module (no bridge read path exists today), so a declared
/// schema alone does not make a section live; see the Step M report.
enum ModuleSettingType: String, Codable, Hashable, Sendable {
    case toggle
    case picker
    case text
}

/// A single setting value as stored. Only the shapes the schema allows:
/// a toggle stores a bool, a picker/text stores a string.
enum ModuleSettingValue: Codable, Hashable, Sendable {
    case bool(Bool)
    case string(String)

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let bool = try? container.decode(Bool.self) {
            self = .bool(bool)
        } else if let string = try? container.decode(String.self) {
            self = .string(string)
        } else {
            throw DecodingError.typeMismatch(
                ModuleSettingValue.self,
                DecodingError.Context(
                    codingPath: decoder.codingPath,
                    debugDescription: "Setting value must be a bool or a string."
                )
            )
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .bool(let value): try container.encode(value)
        case .string(let value): try container.encode(value)
        }
    }

    var boolValue: Bool? {
        if case .bool(let value) = self { return value }
        return nil
    }

    var stringValue: String? {
        if case .string(let value) = self { return value }
        return nil
    }
}

struct ModuleSettingOption: Codable, Hashable, Sendable {
    let id: String
    let title: String
}

/// One setting a module declares in its manifest. The native page renders
/// these generically — the same uniform look for every module, which is the
/// iOS pattern: no per-module UI work.
struct ModuleSettingDeclaration: Codable, Hashable, Sendable {
    let id: String
    let title: String
    let type: ModuleSettingType
    let `default`: ModuleSettingValue
    let description: String?
    let options: [ModuleSettingOption]?

    /// The declaration is only renderable when its shape is self-consistent:
    /// a toggle needs a bool default, a picker needs a string default that is
    /// one of its (non-empty) options, text needs a string default.
    var isValid: Bool {
        guard !id.isEmpty, !title.isEmpty else { return false }
        switch type {
        case .toggle:
            return `default`.boolValue != nil && options == nil
        case .picker:
            guard let options, !options.isEmpty,
                  let current = `default`.stringValue,
                  options.contains(where: { $0.id == current }) else { return false }
            return true
        case .text:
            return `default`.stringValue != nil && options == nil
        }
    }
}

extension ModuleManifest {
    /// The Settings section exists for a module only when it declares
    /// settings (a non-empty `settings` schema) or a `settingsEntry`
    /// escape hatch. Anything else gets no row, no menu entry, no route.
    var declaresSettings: Bool {
        if let settingsEntry, !settingsEntry.isEmpty { return true }
        guard let settings else { return false }
        return settings.contains { $0.isValid }
    }

    /// Only the declarations that are renderable. An invalid entry is
    /// dropped, never rendered as a fake control.
    var validSettings: [ModuleSettingDeclaration] {
        (settings ?? []).filter { $0.isValid }
    }
}

/// Installed-version resolution for the Modules list and the general /
/// updates sections. The installed version is the active cached release
/// version, falling back to the bundled manifest version. The catalogue's
/// `latestVersion` is NEVER an installed version — it belongs on the
/// Updates section only. (Step M correctness fix: the general section used
/// to show `product.latestVersion` as "Version".)
enum ModuleInstalledVersion {
    static func installed(activeReleaseVersion: String?, manifestVersion: String?) -> String? {
        if let activeReleaseVersion, !activeReleaseVersion.isEmpty { return activeReleaseVersion }
        if let manifestVersion, !manifestVersion.isEmpty { return manifestVersion }
        return nil
    }
}
