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

    static func setIncluded(_ included: Bool, defaults: UserDefaults = .standard) {
        defaults.set(included, forKey: defaultsKey)
        // Apply at once to the directories that already exist; directories
        // created later pick the current value up in ensureDirectory().
        PrivateFileStore.refreshNodusBackupExclusion(defaults: defaults)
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

    /// Re-applies the current Nodus backup preference to every Nodus
    /// directory that already exists on this device.
    static func refreshNodusBackupExclusion(defaults: UserDefaults = .standard) {
        for domain in nodusDomains {
            PrivateFileStore(domain: domain, defaults: defaults).applyBackupPolicy()
        }
    }

    private let domain: Domain
    private let rootURL: URL?
    nonisolated(unsafe) private let defaults: UserDefaults
    nonisolated(unsafe) private let fileManager: FileManager

    init(domain: Domain, fileManager: FileManager = .default, rootURL: URL? = nil, defaults: UserDefaults = .standard) {
        self.domain = domain
        self.fileManager = fileManager
        self.rootURL = rootURL
        self.defaults = defaults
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
        applyBackupPolicy()
    }

    /// Sets the directory's backup-exclusion flag to the value the
    /// domain's policy currently resolves to. No-op when the directory
    /// does not exist yet (ensureDirectory applies it on creation).
    func applyBackupPolicy() {
        guard fileManager.fileExists(atPath: directoryURL.path) else { return }
        var values = URLResourceValues()
        values.isExcludedFromBackup = domain.isExcludedFromBackup(defaults: defaults)
        var url = directoryURL
        try? url.setResourceValues(values)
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
