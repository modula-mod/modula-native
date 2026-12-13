import CryptoKit
import Foundation
import SwiftUI

/// Single code-side source for the brand accent: values come from the generated design contract.
/// (Assets.xcassets/AccentColor mirrors the same value for system tinting.)
enum ModulaColor {
    static let accentHex = GeneratedDesignContract.accentDefault
    static let accent = GeneratedDesignContract.accentDefaultColor
    // No background token here: canvases are ModulaPalette's, per theme.
    static let primaryText = Color.primary
    static let secondaryText = Color.secondary
}

// MARK: - Downloadable themes (Tier D, semantic tokens only)
//
// A theme package is one strict `theme.json`: no code, CSS, fonts, URLs,
// layout, navigation or asset replacement. Both schemes are required, so a
// forced-dark leaf (Reels, calls) inside a light app still resolves a real
// palette, and the progressive edge blur settles into the theme canvas
// through ModulaPalette exactly as it does for the eight built-in canvases.
//
// Deliberately NOT themeable: success/warning/danger, separators, Focus and
// presence meaning, verification marks, privacy/security warnings, touch
// targets, Dynamic Type, motion and report/block controls. The shell keeps
// those, and the person's accessibility settings always win (increased
// contrast picks the theme's high-contrast text, which validation holds to
// a stricter floor; Reduce Transparency stays a shell decision).
//
// This is the consumer and the on-device lifecycle. It installs only bytes
// a caller has already verified through the registry trust gate (digest,
// exact id/version, trust verified, not revoked) — it designs nothing
// about how signatures come to exist, and until server theme distribution
// and the Hub install path exist, no theme is downloadable in production.

struct DownloadedTheme: Codable, Equatable, Sendable, Identifiable {
    struct Tokens: Codable, Equatable, Sendable {
        var canvas: String
        var surface: String
        var elevated: String
        var textPrimary: String
        var textSecondary: String
        var textSecondaryHighContrast: String
        var textTertiary: String
    }

    var schema: String
    var id: String
    var version: String
    /// Shell theme-API the package needs. This shell speaks 1.
    var themeAPI: Int
    var name: [String: String]
    var summary: [String: String]
    /// One accent across both schemes: hundreds of surfaces read the live
    /// accent directly, so a per-scheme accent would disagree with itself.
    var accent: String
    var onAccent: String
    var light: Tokens
    var dark: Tokens

    var displayName: String { name["en-GB"] ?? id }
    var displaySummary: String { summary["en-GB"] ?? "" }
}

enum DownloadedThemeError: Error, Equatable, LocalizedError {
    case invalid(String)
    case untrusted
    case revoked
    case digestMismatch
    case notInstalled
    /// The on-disk index exists but does not decode. Never treated as an
    /// empty index: that would forget the revocation list on the next save.
    case corruptIndex
    /// An account-change purge did not finish. The marker it left keeps
    /// every theme from running or being written until the purge succeeds.
    case purgePending

    var errorDescription: String? {
        switch self {
        case .invalid(let reason): "This theme was not installed: \(reason)."
        case .untrusted: "This theme could not be verified, so it was not installed."
        case .revoked: "This theme release has been revoked."
        case .digestMismatch: "This theme did not match its verified digest, so it was not installed."
        case .notInstalled: "This theme is not installed."
        case .corruptIndex: "Downloaded theme data on this iPhone is damaged, so no downloaded theme is running. Built-in canvases are in use."
        case .purgePending: "Downloaded themes from the previous account could not be removed yet, so none of them is running."
        }
    }
}

/// Strict, fail-closed validation. Unknown keys reject the package rather
/// than being ignored, so a vocabulary addition is always a reviewed shell
/// release. The same rules run in `scripts/validate-theme.mjs` for builders;
/// this Swift validator is the one that decides on device.
enum DownloadedThemeValidator {
    static let schema = "modula.theme.1"
    static let themeAPI = 1
    static let maximumBytes = 64 * 1_024

    static func decode(_ data: Data) throws -> DownloadedTheme {
        guard !data.isEmpty, data.count <= maximumBytes else {
            throw DownloadedThemeError.invalid("package size")
        }
        guard let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            throw DownloadedThemeError.invalid("not a JSON object")
        }
        let top: Set<String> = ["schema", "id", "version", "themeAPI", "name", "summary",
                                "accent", "onAccent", "light", "dark"]
        guard Set(object.keys) == top else { throw DownloadedThemeError.invalid("unknown or missing fields") }
        let tokenKeys: Set<String> = ["canvas", "surface", "elevated", "textPrimary", "textSecondary",
                                      "textSecondaryHighContrast", "textTertiary"]
        for mode in ["light", "dark"] {
            guard let tokens = object[mode] as? [String: Any], Set(tokens.keys) == tokenKeys else {
                throw DownloadedThemeError.invalid("\(mode) tokens")
            }
        }
        guard var theme = try? JSONDecoder().decode(DownloadedTheme.self, from: data) else {
            throw DownloadedThemeError.invalid("field types")
        }
        guard theme.schema == schema else { throw DownloadedThemeError.invalid("schema") }
        guard theme.themeAPI == themeAPI else { throw DownloadedThemeError.invalid("theme API \(theme.themeAPI)") }
        guard isValidID(theme.id) else { throw DownloadedThemeError.invalid("id") }
        guard isValidVersion(theme.version) else { throw DownloadedThemeError.invalid("version") }
        try validate(strings: theme.name, maximum: 60, field: "name")
        try validate(strings: theme.summary, maximum: 200, field: "summary")
        theme.accent = try hex(theme.accent, "accent")
        theme.onAccent = try hex(theme.onAccent, "onAccent")
        theme.light = try normalized(theme.light, mode: "light")
        theme.dark = try normalized(theme.dark, mode: "dark")
        try validate(theme.light, dark: false, accent: theme.accent)
        try validate(theme.dark, dark: true, accent: theme.accent)
        guard contrast(theme.onAccent, theme.accent) >= 4.5 else {
            throw DownloadedThemeError.invalid("onAccent contrast")
        }
        return theme
    }

    private static func validate(_ tokens: DownloadedTheme.Tokens, dark: Bool, accent: String) throws {
        let mode = dark ? "dark" : "light"
        let backgrounds = [tokens.canvas, tokens.surface, tokens.elevated]
        // A light theme is light and a dark theme is dark: forced-scheme
        // leaves and system colours assume it.
        for background in backgrounds {
            let value = luminance(background)
            guard dark ? value <= 0.09 : value >= 0.35 else {
                throw DownloadedThemeError.invalid("\(mode) background luminance")
            }
        }
        // Canvas, surface and elevated must stay distinguishable.
        guard contrast(tokens.canvas, tokens.surface) >= 1.04,
              contrast(tokens.surface, tokens.elevated) >= 1.04 else {
            throw DownloadedThemeError.invalid("\(mode) surfaces are indistinguishable")
        }
        // WCAG floors against every background the shell can compose:
        // primary and high-contrast secondary 7:1, secondary and tertiary
        // 4.5:1 (tertiary carries small text). The built-in canvases clear
        // these; a downloaded theme may not skin readability away.
        let floors: [(String, String, Double)] = [
            ("textPrimary", tokens.textPrimary, 7),
            ("textSecondary", tokens.textSecondary, 4.5),
            ("textSecondaryHighContrast", tokens.textSecondaryHighContrast, 7),
            ("textTertiary", tokens.textTertiary, 4.5),
        ]
        for (field, colour, floor) in floors {
            for background in backgrounds where contrast(colour, background) < floor {
                throw DownloadedThemeError.invalid("\(mode) \(field) contrast")
            }
        }
        for background in backgrounds
        where contrast(tokens.textSecondaryHighContrast, background) < contrast(tokens.textSecondary, background) {
            throw DownloadedThemeError.invalid("\(mode) high contrast is weaker than standard")
        }
        // Accent is a UI component colour, never the only signal: 3:1 on
        // every background, elevated included — accent controls sit on
        // elevated cards, and the first North Sea package was 2.67:1 there.
        for background in backgrounds where contrast(accent, background) < 3 {
            throw DownloadedThemeError.invalid("\(mode) accent contrast")
        }
        // The shell keeps success/warning/danger, so the package must also
        // prove it cannot swallow them: a saturated orange canvas passed
        // the text and accent floors above while sitting exactly on the
        // warning colour. Every shell semantic is floored against every
        // theme background, and the shell separator (an alpha colour) is
        // checked as the composite it actually draws.
        for (field, colour, floor) in shellSemantics(dark: dark) {
            for background in backgrounds where contrast(colour, background) < floor {
                throw DownloadedThemeError.invalid("\(mode) shell \(field) contrast")
            }
        }
        for background in backgrounds
        where contrast(separatorComposite(over: background, dark: dark), background) < 1.15 {
            throw DownloadedThemeError.invalid("\(mode) shell separator contrast")
        }
    }

    /// The shell semantics as they actually draw: `GeneratedDesignContract`
    /// (and the direct `Color.red`/`.orange`/`.green` surfaces) use UIKit
    /// systemRed/systemOrange/systemGreen, pinned here at their standard
    /// values per scheme so validation is deterministic off device too.
    ///
    /// Floors are the built-in canvases' own worst cases, rounded up: in
    /// light, Paper's elevated gives success 1.81, warning 1.79, danger
    /// 2.89; in dark, Dim's elevated gives 5.47 / 5.38 / 3.24. A theme may
    /// therefore never make a warning harder to see than a built-in canvas
    /// does. 3:1 in light is not available to ask for — systemOrange is
    /// 2.20:1 on white and no light background can reach 3:1 against it —
    /// so raising that floor is a shell-wide semantic-colour change, not
    /// something a theme validator can impose on packages alone.
    static func shellSemantics(dark: Bool) -> [(field: String, hex: String, floor: Double)] {
        dark
            ? [("success", "#30D158", 5), ("warning", "#FF9F0A", 5), ("danger", "#FF453A", 3)]
            : [("success", "#34C759", 1.8), ("warning", "#FF9500", 1.8), ("danger", "#FF3B30", 2.9)]
    }

    /// The shell separator over a theme background: black at 8% in light,
    /// white at 10% in dark (the standard `GeneratedDesignContract` themes).
    static func separatorComposite(over background: String, dark: Bool) -> String {
        let value = UInt64(background.dropFirst(), radix: 16) ?? 0
        let ink: Double = dark ? 255 : 0
        let alpha = dark ? 0.10 : 0.08
        let channels = [16, 8, 0].map { shift -> Int in
            let base = Double((value >> UInt64(shift)) & 255)
            return Int((ink * alpha + base * (1 - alpha)).rounded())
        }
        return String(format: "#%02X%02X%02X", channels[0], channels[1], channels[2])
    }

    private static func normalized(_ tokens: DownloadedTheme.Tokens, mode: String) throws -> DownloadedTheme.Tokens {
        DownloadedTheme.Tokens(
            canvas: try hex(tokens.canvas, "\(mode).canvas"),
            surface: try hex(tokens.surface, "\(mode).surface"),
            elevated: try hex(tokens.elevated, "\(mode).elevated"),
            textPrimary: try hex(tokens.textPrimary, "\(mode).textPrimary"),
            textSecondary: try hex(tokens.textSecondary, "\(mode).textSecondary"),
            textSecondaryHighContrast: try hex(tokens.textSecondaryHighContrast, "\(mode).textSecondaryHighContrast"),
            textTertiary: try hex(tokens.textTertiary, "\(mode).textTertiary"))
    }

    private static func hex(_ raw: String, _ field: String) throws -> String {
        let value = raw.uppercased()
        guard value.count == 7, value.hasPrefix("#"), value.dropFirst().allSatisfy(\.isHexDigit) else {
            throw DownloadedThemeError.invalid("\(field) is not an opaque #RRGGBB colour")
        }
        return value
    }

    private static func validate(strings: [String: String], maximum: Int, field: String) throws {
        guard Set(strings.keys).isSubset(of: ["en-GB", "ro"]), strings["en-GB"] != nil else {
            throw DownloadedThemeError.invalid("\(field) localisations")
        }
        for value in strings.values {
            let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, trimmed.count <= maximum,
                  !value.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) else {
                throw DownloadedThemeError.invalid(field)
            }
        }
    }

    private static func isValidID(_ id: String) -> Bool {
        guard (3...128).contains(id.count), id.contains("."),
              !id.hasPrefix("."), !id.hasSuffix("."), !id.contains("..") else { return false }
        return id.allSatisfy { $0.isLowercase || $0.isNumber || $0 == "." || $0 == "-" }
            && id.allSatisfy { $0.isASCII }
    }

    private static func isValidVersion(_ version: String) -> Bool {
        // ASCII only, exactly the Node mirror's grammar: Character.isNumber
        // also accepts non-ASCII digits the builder validator rejects.
        let digit: (Character) -> Bool = { $0.isASCII && $0.isNumber }
        let parts = version.split(separator: "-", maxSplits: 1, omittingEmptySubsequences: false)
        let core = parts[0].split(separator: ".", omittingEmptySubsequences: false)
        guard core.count == 3, core.allSatisfy({ !$0.isEmpty && $0.allSatisfy(digit) }) else { return false }
        guard parts.count == 1 else {
            return !parts[1].isEmpty && parts[1].allSatisfy {
                ($0.isASCII && ($0.isLetter || $0.isNumber)) || $0 == "." || $0 == "-"
            }
        }
        return true
    }

    /// WCAG relative luminance / contrast for a validated `#RRGGBB`.
    static func luminance(_ hex: String) -> Double {
        let value = UInt64(hex.dropFirst(), radix: 16) ?? 0
        func linear(_ channel: UInt64) -> Double {
            let srgb = Double(channel) / 255
            return srgb <= 0.04045 ? srgb / 12.92 : pow((srgb + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear((value >> 16) & 255)
            + 0.7152 * linear((value >> 8) & 255)
            + 0.0722 * linear(value & 255)
    }

    static func contrast(_ first: String, _ second: String) -> Double {
        let a = luminance(first), b = luminance(second)
        return (max(a, b) + 0.05) / (min(a, b) + 0.05)
    }
}

/// On-device theme lifecycle: verified bytes in, previous version kept for
/// rollback, revocation stops a release running and falls back to a
/// built-in canvas, remove deletes the bytes. Every load re-checks the
/// digest and re-validates the tokens, so tampered files fail closed.
/// Account change purges the whole root (one identity per device).
struct DownloadedThemeStore: Sendable {
    struct Release: Codable, Equatable, Sendable {
        var id: String
        var version: String
        var sha256: String
    }

    struct Entry: Equatable, Sendable, Identifiable {
        var theme: DownloadedTheme
        var release: Release
        var isRevoked: Bool
        var hasPrevious: Bool
        /// An installed update the person has not chosen yet. It draws
        /// nothing until `usePendingUpdate` — upgrade only if you want.
        var pending: Release?
        var id: String { theme.id }
    }

    private struct Index: Codable {
        var active: [String: Release] = [:]
        var previous: [String: Release] = [:]
        var pending: [String: Release] = [:]
        var appliedID: String?
        var revoked: [String] = []

        private enum CodingKeys: String, CodingKey { case active, previous, pending, appliedID, revoked }

        init() {}

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            active = try container.decode([String: Release].self, forKey: .active)
            previous = try container.decode([String: Release].self, forKey: .previous)
            // Absent in indexes written before pending updates existed.
            pending = try container.decodeIfPresent([String: Release].self, forKey: .pending) ?? [:]
            appliedID = try container.decodeIfPresent(String.self, forKey: .appliedID)
            revoked = try container.decode([String].self, forKey: .revoked)
        }
    }

    let root: URL

    init(root: URL? = nil) {
        if let root {
            self.root = root
        } else {
            let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? FileManager.default.temporaryDirectory
            self.root = base.appendingPathComponent("Modula/DownloadedThemes", isDirectory: true)
        }
    }

    static func sha256(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    /// Installs one release whose trust the registry gate has already
    /// verified. Anything less — unverified, revoked, a digest or
    /// id/version that does not match the verified facts, bad tokens —
    /// installs nothing and leaves the current theme untouched.
    ///
    /// Installing never changes what is drawn. A first install becomes the
    /// installed release, unapplied; a different release of an installed
    /// theme — applied or not — waits as a pending update until the person
    /// chooses it with `usePendingUpdate`. Change is offered, never imposed.
    @discardableResult
    func install(data: Data, expectedSHA256: String, expectedID: String, expectedVersion: String,
                 trustVerified: Bool, revoked: Bool) throws -> DownloadedTheme {
        guard trustVerified else { throw DownloadedThemeError.untrusted }
        guard !revoked else { throw DownloadedThemeError.revoked }
        let digest = Self.sha256(data)
        guard digest == expectedSHA256.lowercased() else { throw DownloadedThemeError.digestMismatch }
        let theme = try DownloadedThemeValidator.decode(data)
        guard theme.id == expectedID, theme.version == expectedVersion else {
            throw DownloadedThemeError.invalid("package does not match the verified release")
        }
        var index = try loadIndex()
        guard !index.revoked.contains(revocationKey(id: theme.id, sha256: digest)) else {
            throw DownloadedThemeError.revoked
        }
        let release = Release(id: theme.id, version: theme.version, sha256: digest)
        let directory = directory(for: release)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let file = directory.appendingPathComponent("theme.json")
        if let existing = try? Data(contentsOf: file) {
            guard Self.sha256(existing) == digest else { throw DownloadedThemeError.digestMismatch }
        } else {
            try data.write(to: file, options: .atomic)
        }
        if let current = index.active[theme.id] {
            // The same bytes again change nothing; anything else waits.
            if current.sha256 != digest { index.pending[theme.id] = release }
        } else {
            index.active[theme.id] = release
            index.pending[theme.id] = nil
        }
        try save(index)
        return theme
    }

    /// The person's explicit choice to move to the waiting update. The
    /// release being left is retained, so going back is the same move in
    /// reverse. Whether the theme is applied does not change.
    @discardableResult
    func usePendingUpdate(id: String) throws -> DownloadedTheme {
        var index = try loadIndex()
        guard let current = index.active[id], let pending = index.pending[id] else {
            throw DownloadedThemeError.notInstalled
        }
        guard !index.revoked.contains(revocationKey(id: id, sha256: pending.sha256)) else {
            throw DownloadedThemeError.revoked
        }
        guard let theme = load(pending) else { throw DownloadedThemeError.digestMismatch }
        index.previous[id] = current
        index.active[id] = pending
        index.pending[id] = nil
        try save(index)
        return theme
    }

    /// One index read for both answers. Throws on a corrupt index or a
    /// pending purge so the caller can say so, instead of presenting an
    /// empty shelf as if nothing had ever been installed.
    func snapshot() throws -> (applied: DownloadedTheme?, entries: [Entry]) {
        let index = try loadIndex()
        func usable(_ release: Release?) -> Release? {
            guard let release,
                  !index.revoked.contains(revocationKey(id: release.id, sha256: release.sha256)),
                  load(release) != nil else { return nil }
            return release
        }
        let entries = index.active.values.sorted { $0.id < $1.id }.compactMap { release -> Entry? in
            guard let theme = load(release) else { return nil }
            return Entry(theme: theme, release: release,
                         isRevoked: index.revoked.contains(revocationKey(id: release.id, sha256: release.sha256)),
                         // Only a previous release that could actually run
                         // earns a button; revoked/missing/tampered do not.
                         hasPrevious: usable(index.previous[release.id]) != nil,
                         pending: usable(index.pending[release.id]))
        }
        // A revoked, missing or tampered applied release resolves to nil,
        // never to a guess — and never to the pending update.
        var applied: DownloadedTheme?
        if let id = index.appliedID, let release = index.active[id],
           !index.revoked.contains(revocationKey(id: id, sha256: release.sha256)) {
            applied = load(release)
        }
        return (applied, entries)
    }

    func entries() -> [Entry] { (try? snapshot())?.entries ?? [] }

    /// The applied theme, or nil for the built-in canvases.
    func applied() -> DownloadedTheme? { (try? snapshot())?.applied ?? nil }

    func apply(id: String?) throws {
        var index = try loadIndex()
        if let id {
            guard let release = index.active[id], load(release) != nil else {
                throw DownloadedThemeError.notInstalled
            }
            guard !index.revoked.contains(revocationKey(id: id, sha256: release.sha256)) else {
                throw DownloadedThemeError.revoked
            }
        }
        index.appliedID = id
        try save(index)
    }

    /// Goes back to the retained previous release. The release being left
    /// becomes the previous one, so rolling forward again is the same move.
    @discardableResult
    func rollback(id: String) throws -> DownloadedTheme {
        var index = try loadIndex()
        guard let current = index.active[id], let previous = index.previous[id] else {
            throw DownloadedThemeError.notInstalled
        }
        guard !index.revoked.contains(revocationKey(id: id, sha256: previous.sha256)) else {
            throw DownloadedThemeError.revoked
        }
        guard let theme = load(previous) else { throw DownloadedThemeError.digestMismatch }
        index.active[id] = previous
        index.previous[id] = current
        try save(index)
        return theme
    }

    /// Records a registry revocation. A revoked applied theme stops
    /// running at once and the built-in canvas takes over; the bytes stay
    /// until the person removes them, and the release can never reapply.
    /// A revoked waiting update stops waiting.
    func revoke(id: String, sha256: String) throws {
        var index = try loadIndex()
        let digest = sha256.lowercased()
        let key = revocationKey(id: id, sha256: digest)
        if !index.revoked.contains(key) { index.revoked.append(key) }
        if index.appliedID == id, index.active[id]?.sha256 == digest {
            index.appliedID = nil
        }
        if index.pending[id]?.sha256 == digest { index.pending[id] = nil }
        try save(index)
    }

    /// Bytes first, index second, and a failed delete throws with the index
    /// untouched — never an entry quietly dropped while its bytes stay.
    /// If the save after a successful delete fails, the entry points at
    /// missing bytes, which every load already resolves to no theme, and
    /// removing again finishes the job.
    func remove(id: String) throws {
        var index = try loadIndex()
        guard index.active[id] != nil else { throw DownloadedThemeError.notInstalled }
        let directory = root.appendingPathComponent(Self.sha256(Data(id.utf8)), isDirectory: true)
        if FileManager.default.fileExists(atPath: directory.path) {
            try FileManager.default.removeItem(at: directory)
        }
        index.active[id] = nil
        index.previous[id] = nil
        index.pending[id] = nil
        if index.appliedID == id { index.appliedID = nil }
        try save(index)
    }

    /// Beside the root, not inside it, so it survives a half-finished purge.
    var purgeMarker: URL {
        root.deletingLastPathComponent()
            .appendingPathComponent(root.lastPathComponent + ".purge-pending")
    }

    /// Account change. The marker lands first: while it exists no theme
    /// runs and no index is read or written, so a delete that fails cannot
    /// resurrect the departing identity's themes at the next launch. The
    /// failure throws to the caller; calling purge again retries, and the
    /// marker only goes once the bytes are actually gone. This is also the
    /// person's way out of a corrupt index — it reads no index at all.
    func purge() throws {
        // A marker that cannot be written must not stop the delete itself;
        // it only matters when the delete then fails too, and that failure
        // is the one thrown.
        do {
            try FileManager.default.createDirectory(at: root.deletingLastPathComponent(),
                                                    withIntermediateDirectories: true)
            if !FileManager.default.fileExists(atPath: purgeMarker.path) {
                try Data().write(to: purgeMarker, options: .atomic)
            }
        } catch {}
        if FileManager.default.fileExists(atPath: root.path) {
            try FileManager.default.removeItem(at: root)
        }
        if FileManager.default.fileExists(atPath: purgeMarker.path) {
            try FileManager.default.removeItem(at: purgeMarker)
        }
    }

    private func load(_ release: Release) -> DownloadedTheme? {
        guard let data = try? Data(contentsOf: directory(for: release).appendingPathComponent("theme.json")),
              Self.sha256(data) == release.sha256,
              let theme = try? DownloadedThemeValidator.decode(data),
              theme.id == release.id, theme.version == release.version else { return nil }
        return theme
    }

    private func directory(for release: Release) -> URL {
        root.appendingPathComponent(Self.sha256(Data(release.id.utf8)), isDirectory: true)
            .appendingPathComponent(release.sha256, isDirectory: true)
    }

    private func revocationKey(id: String, sha256: String) -> String { "\(id)@\(sha256)" }

    /// Absent is empty; present but unreadable is corrupt and throws, so no
    /// later save can silently drop the revocation list it failed to read.
    private func loadIndex() throws -> Index {
        guard !FileManager.default.fileExists(atPath: purgeMarker.path) else {
            throw DownloadedThemeError.purgePending
        }
        let file = root.appendingPathComponent("index.json")
        guard FileManager.default.fileExists(atPath: file.path) else { return Index() }
        guard let data = try? Data(contentsOf: file),
              let index = try? JSONDecoder().decode(Index.self, from: data) else {
            throw DownloadedThemeError.corruptIndex
        }
        return index
    }

    private func save(_ index: Index) throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try JSONEncoder().encode(index).write(to: root.appendingPathComponent("index.json"), options: .atomic)
    }
}
