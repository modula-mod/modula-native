import Foundation

/// The user's opt-out for Nodus backup inclusion (H7, Option 3).
///
/// Nodus domains (conversations, memory, knowledge, learning) have no
/// server copy: the on-device store is the only copy. They are therefore
/// included in the user's own device backup BY DEFAULT, so a Moliboo's
/// memory survives a lost or replaced phone. The data only ever leaves
/// the device inside the user's own backup (for example iCloud Backup);
/// it is never sent to Modula servers. A user who wants the strict
/// device-only stance turns the Settings toggle off, which records
/// `false` here and re-excludes the Nodus directories immediately.
enum NodusBackupPreference {
    static let defaultsKey = "nodus.backup.includeInDeviceBackups.v1"

    static func isIncluded(defaults: UserDefaults = .standard) -> Bool {
        // Absent key = the default: included in device backups.
        guard defaults.object(forKey: defaultsKey) != nil else { return true }
        return defaults.bool(forKey: defaultsKey)
    }

    /// Records the choice only if every existing Nodus directory and
    /// file can be moved to the new flag AND read back with that flag
    /// (S10). On any failure the previous preference is restored and
    /// re-applied best-effort, then the error is thrown so Settings can
    /// say the change did not happen instead of showing a toggle the
    /// filesystem never agreed to. Directories created later pick the
    /// current value up in ensureDirectory().
    static func setIncluded(
        _ included: Bool,
        defaults: UserDefaults = .standard,
        rootURL: URL? = nil,
        backupFlagAccess: PrivateFileStore.BackupFlagAccess = .live
    ) throws {
        let previous = defaults.object(forKey: defaultsKey)
        defaults.set(included, forKey: defaultsKey)
        do {
            try PrivateFileStore.refreshNodusBackupExclusion(
                defaults: defaults, rootURL: rootURL, backupFlagAccess: backupFlagAccess
            )
        } catch {
            if let previous {
                defaults.set(previous, forKey: defaultsKey)
            } else {
                defaults.removeObject(forKey: defaultsKey)
            }
            // Best-effort: put back any domain that did move. The thrown
            // error is the original failure either way.
            try? PrivateFileStore.refreshNodusBackupExclusion(
                defaults: defaults, rootURL: rootURL, backupFlagAccess: backupFlagAccess
            )
            throw error
        }
    }
}

/// Application Support persistence with CompletenessUntilFirstUserAuthentication.
/// Prefer this over Documents for private drafts, command history, and local collections.
///
/// Backup policy (H7): exclusion is a PER-DOMAIN declaration
/// (`Domain.backupPolicy`), not a blanket flag. Domains with a live
/// server copy or re-derivable cache stay excluded; domains holding
/// work product with no other copy (drafts, draft media) are included;
/// the Nodus domains are included by default under the user's control
/// (`NodusBackupPreference`). Account isolation composes with this:
/// the account-change purge deletes Nodus files outright, so a backup
/// restored after a sign-out never resurrects a previous account's data
/// from the live store.
struct PrivateFileStore: Sendable {
    enum Domain: String, Sendable {
        case commands = "commands"
        case drafts = "drafts"
        case draftMedia = "draft-media"
        case collections = "collections"
        case molibooOwnership = "moliboo/ownership"
        case share = "share"
        case spotlight = "spotlight"
        case nodusConversations = "nodus/conversations"
        case nodusKnowledge = "nodus/knowledge"
        case nodusMemory = "nodus/memory"
        case nodusLearning = "nodus/learning"
        case attachmentDownloads = "content/attachments"

        /// How this domain is treated by the device backup.
        enum BackupPolicy: Sendable {
            /// Never backed up: a server copy exists, or the contents
            /// are transient or re-derivable cache.
            case excludedFromBackup
            /// Backed up: no other copy exists anywhere.
            case includedInBackup
            /// Backed up by default; the user can opt out in Settings
            /// (see `NodusBackupPreference`).
            case nodusUserChoice
        }

        var backupPolicy: BackupPolicy {
            switch self {
            case .commands, .collections, .molibooOwnership, .share, .spotlight, .attachmentDownloads:
                // Server-synced (collections, ownership), transient
                // staging (share, spotlight), or re-derivable
                // (commands recents, downloaded attachments).
                return .excludedFromBackup
            case .drafts, .draftMedia:
                // Drafts include In-Mail and Story drafts, which have
                // no server contract at all, plus the pre-sync window
                // of synced drafts; draft media has no guaranteed
                // server copy. Losing work product silently is not
                // acceptable, so both are backed up.
                return .includedInBackup
            case .nodusConversations, .nodusKnowledge, .nodusMemory, .nodusLearning:
                return .nodusUserChoice
            }
        }

        /// The exclusion flag this domain resolves to right now.
        func isExcludedFromBackup(defaults: UserDefaults = .standard) -> Bool {
            switch backupPolicy {
            case .excludedFromBackup:
                return true
            case .includedInBackup:
                return false
            case .nodusUserChoice:
                return !NodusBackupPreference.isIncluded(defaults: defaults)
            }
        }
    }

    /// The domains whose backup treatment the user controls.
    static let nodusDomains: [Domain] = [.nodusConversations, .nodusKnowledge, .nodusMemory, .nodusLearning]

    /// How the exclusion flag is written and read back. A seam only so
    /// tests can prove a failed or unverifiable write surfaces instead
    /// of being swallowed; production always uses `.live`.
    struct BackupFlagAccess: Sendable {
        let write: @Sendable (URL, Bool) throws -> Void
        let read: @Sendable (URL) throws -> Bool?

        static let live = BackupFlagAccess(
            write: { url, excluded in
                var values = URLResourceValues()
                values.isExcludedFromBackup = excluded
                var mutable = url
                try mutable.setResourceValues(values)
            },
            read: { url in
                var mutable = url
                mutable.removeCachedResourceValue(forKey: .isExcludedFromBackupKey)
                return try mutable.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup
            }
        )
    }

    enum BackupPolicyError: Error, Equatable {
        /// The flag read back from the filesystem is not the flag the
        /// policy resolved to. Domain only, never a file path.
        case verificationFailed(domain: String, expectedExcluded: Bool, actualExcluded: Bool?)
    }

    /// Re-applies the current Nodus backup preference to every Nodus
    /// directory that already exists on this device, including the
    /// files already inside it. Every domain is attempted even when
    /// one fails; the first failure is then thrown.
    static func refreshNodusBackupExclusion(
        defaults: UserDefaults = .standard,
        rootURL: URL? = nil,
        backupFlagAccess: BackupFlagAccess = .live
    ) throws {
        var firstError: Error?
        for domain in nodusDomains {
            do {
                try PrivateFileStore(
                    domain: domain, rootURL: rootURL, defaults: defaults,
                    backupFlagAccess: backupFlagAccess
                ).applyBackupPolicy(includingExistingContents: true)
            } catch {
                if firstError == nil { firstError = error }
            }
        }
        if let firstError { throw firstError }
    }

    private let domain: Domain
    private let rootURL: URL?
    nonisolated(unsafe) private let defaults: UserDefaults
    nonisolated(unsafe) private let fileManager: FileManager
    private let backupFlagAccess: BackupFlagAccess

    init(domain: Domain, fileManager: FileManager = .default, rootURL: URL? = nil, defaults: UserDefaults = .standard, backupFlagAccess: BackupFlagAccess = .live) {
        self.domain = domain
        self.fileManager = fileManager
        self.rootURL = rootURL
        self.defaults = defaults
        self.backupFlagAccess = backupFlagAccess
    }

    var directoryURL: URL {
        let root = rootURL ?? fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? fileManager.temporaryDirectory
        return root
            .appendingPathComponent("digital.modula.app", isDirectory: true)
            .appendingPathComponent(domain.rawValue, isDirectory: true)
    }

    func ensureDirectory() throws {
        try fileManager.createDirectory(at: directoryURL, withIntermediateDirectories: true)
        try applyBackupPolicy()
    }

    /// Sets the directory's backup-exclusion flag to the value the
    /// domain's policy currently resolves to and reads it back; a write
    /// that fails, or a flag that does not read back as written, throws
    /// (S10 — this used to be a silent `try?`). No-op when the directory
    /// does not exist yet (ensureDirectory applies it on creation).
    ///
    /// The directory flag is what iOS backup honours for the contents,
    /// so the per-save path verifies the directory plus the item just
    /// written. `includingExistingContents` additionally walks every
    /// existing file and subdirectory; the Settings toggle uses it so
    /// no already-written file keeps a stale flag of its own.
    func applyBackupPolicy(includingExistingContents: Bool = false) throws {
        guard fileManager.fileExists(atPath: directoryURL.path) else { return }
        let excluded = domain.isExcludedFromBackup(defaults: defaults)
        try applyBackupFlag(excluded, to: directoryURL)
        guard includingExistingContents else { return }
        for item in try existingContents(of: directoryURL) {
            // A file removed by a concurrent purge mid-walk is gone,
            // not a verification failure.
            guard fileManager.fileExists(atPath: item.path) else { continue }
            try applyBackupFlag(excluded, to: item)
        }
    }

    private func applyBackupFlag(_ excluded: Bool, to url: URL) throws {
        try backupFlagAccess.write(url, excluded)
        let actual = try backupFlagAccess.read(url)
        guard actual == excluded else {
            throw BackupPolicyError.verificationFailed(
                domain: domain.rawValue, expectedExcluded: excluded, actualExcluded: actual
            )
        }
    }

    /// Every file and subdirectory under `directory`, recursively.
    /// Symbolic links are skipped: setting resource values through one
    /// could flag a target outside this store, and this store never
    /// creates links.
    private func existingContents(of directory: URL) throws -> [URL] {
        var result: [URL] = []
        for item in try fileManager.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.isSymbolicLinkKey, .isDirectoryKey]) {
            let values = try item.resourceValues(forKeys: [.isSymbolicLinkKey, .isDirectoryKey])
            if values.isSymbolicLink == true { continue }
            result.append(item)
            if values.isDirectory == true {
                result += try existingContents(of: item)
            }
        }
        return result
    }

    /// Verifies a just-written item and any subdirectories between it
    /// and the domain directory carry the domain's flag themselves.
    private func verifyWrittenItem(_ file: URL) throws {
        let excluded = domain.isExcludedFromBackup(defaults: defaults)
        var parents: [URL] = []
        var parent = file.deletingLastPathComponent()
        while parent.path.hasPrefix(directoryURL.path + "/") {
            parents.append(parent)
            parent = parent.deletingLastPathComponent()
        }
        for url in Array(parents.reversed()) + [file] {
            try applyBackupFlag(excluded, to: url)
        }
    }

    func url(filename: String) -> URL {
        let parts = filename.split(separator: "/").map(String.init)
        guard let last = parts.last else { return directoryURL }
        var url = directoryURL
        for part in parts.dropLast() {
            url = url.appendingPathComponent(part, isDirectory: true)
        }
        return url.appendingPathComponent(last, isDirectory: false)
    }

    func loadData(filename: String) throws -> Data? {
        let file = url(filename: filename)
        guard fileManager.fileExists(atPath: file.path) else { return nil }
        return try Data(contentsOf: file)
    }

    func saveData(_ data: Data, filename: String) throws {
        try ensureDirectory()
        let file = url(filename: filename)
        try fileManager.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        // The verified directory flag already governs backup; if the
        // file's own flag cannot be verified the save still surfaces
        // the failure rather than claiming a clean write.
        try verifyWrittenItem(file)
    }

    func saveFile(at sourceURL: URL, filename: String) throws -> URL {
        try ensureDirectory()
        let destination = url(filename: filename)
        try fileManager.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        if fileManager.fileExists(atPath: destination.path) {
            try fileManager.removeItem(at: destination)
        }
        try fileManager.copyItem(at: sourceURL, to: destination)
        try fileManager.setAttributes(
            [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication],
            ofItemAtPath: destination.path
        )
        try verifyWrittenItem(destination)
        return destination
    }

    func fileExists(filename: String) -> Bool {
        fileManager.fileExists(atPath: url(filename: filename).path)
    }

    func remove(filename: String) throws {
        let file = url(filename: filename)
        guard fileManager.fileExists(atPath: file.path) else { return }
        try fileManager.removeItem(at: file)
    }

    /// Deletes every file inside the domain directory (the directory itself
    /// is recreated on the next save). Used by account-change purges for
    /// domains whose entire contents belong to one account.
    func removeAllFiles() throws {
        guard fileManager.fileExists(atPath: directoryURL.path) else { return }
        for item in try fileManager.contentsOfDirectory(at: directoryURL, includingPropertiesForKeys: nil) {
            try fileManager.removeItem(at: item)
        }
    }
}
