import Foundation
import XCTest
@testable import Modula

/// Account-isolation file purge (findings 7, 31–35 + the UserDefaults keys
/// PR #511 left unclassified): after ANY account change, nothing from the
/// previous account remains on the device — files deleted for every
/// account in the domain, and the owning stores' in-memory state cleared
/// so a later persist cannot resurrect what the purge deleted.
final class AccountIsolationFilePurgeTests: XCTestCase {

    // MARK: - PrivateFileStore.removeAllFiles

    func testRemoveAllFilesEmptiesEveryAccountSubfolder() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store = PrivateFileStore(domain: .drafts, rootURL: root)
        try store.saveData(Data("a".utf8), filename: "accounts/account-a/draft-index.json")
        try store.saveData(Data("b".utf8), filename: "accounts/account-b/draft-index.json")
        try store.saveData(Data("legacy".utf8), filename: "draft-index.json")
        XCTAssertTrue(store.fileExists(filename: "accounts/account-a/draft-index.json"))
        XCTAssertTrue(store.fileExists(filename: "accounts/account-b/draft-index.json"))

        try store.removeAllFiles()

        XCTAssertFalse(store.fileExists(filename: "accounts/account-a/draft-index.json"))
        XCTAssertFalse(store.fileExists(filename: "accounts/account-b/draft-index.json"))
        XCTAssertFalse(store.fileExists(filename: "draft-index.json"))
        let remaining = try FileManager.default.contentsOfDirectory(at: store.directoryURL, includingPropertiesForKeys: nil)
        XCTAssertTrue(remaining.isEmpty)
    }

    func testRemoveAllFilesIsNoOpWhenDomainDirectoryDoesNotExist() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store = PrivateFileStore(domain: .collections, rootURL: root)
        XCTAssertNoThrow(try store.removeAllFiles())
        XCTAssertFalse(FileManager.default.fileExists(atPath: store.directoryURL.path))
    }

    // MARK: - ModuleArtifactStore.purgeAllAccounts

    func testPurgeAllAccountsRemovesEveryAccountDirectoryButKeepsSharedRuntimes() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store = ModuleArtifactStore(root: root)
        let fm = FileManager.default
        for account in ["account-a", "account-b"] {
            let dir = store.moduleRoot(accountID: account, moduleId: "digital.modula.sample")
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
            try Data("bytes".utf8).write(to: dir.appendingPathComponent("index.json"))
        }
        let shared = root.appendingPathComponent("SharedWebRuntimes", isDirectory: true)
        try fm.createDirectory(at: shared, withIntermediateDirectories: true)
        try Data("runtime".utf8).write(to: shared.appendingPathComponent("runtime.bin"))

        try store.purgeAllAccounts()

        XCTAssertFalse(fm.fileExists(atPath: root.appendingPathComponent("account-a").path))
        XCTAssertFalse(fm.fileExists(atPath: root.appendingPathComponent("account-b").path))
        XCTAssertTrue(fm.fileExists(atPath: shared.appendingPathComponent("runtime.bin").path))
    }

    func testPurgeAllAccountsIsNoOpWhenRootDoesNotExist() {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store = ModuleArtifactStore(root: root)
        XCTAssertNoThrow(try store.purgeAllAccounts())
    }

    // MARK: - MessagingStore reset clears the four per-conversation keys

    @MainActor
    func testMessagingResetClearsFoldersNicknamesMutesAndWallpapers() {
        let defaults = UserDefaults.standard
        let keys = ["messages.folders.v1", "messages.nicknames.v1", "messages.muteUntil.v1", "messages.wallpapers.v1"]
        for key in keys { defaults.removeObject(forKey: key) }
        // Seed a timed mute before the store loads its in-memory copy.
        defaults.set(["convo-1": Date().timeIntervalSince1970 + 3_600], forKey: "messages.muteUntil.v1")

        let store = MessagingStore(client: GreenfieldClient(baseURL: URL(string: "https://api.modula.digital")))
        store.setNickname("Old Nick", for: "convo-1")
        store.setFolder("Old Folder", for: "convo-1")
        store.setWallpaper(.graphite, for: "convo-1")
        XCTAssertEqual(store.folder(for: "convo-1"), "Old Folder")
        XCTAssertNotNil(store.muteUntilDate(for: "convo-1"))
        XCTAssertEqual(store.wallpaperOverride(for: "convo-1"), .graphite)
        for key in keys { XCTAssertNotNil(defaults.object(forKey: key), "seeded \(key)") }

        store.resetForAccountChange()

        XCTAssertNil(store.folder(for: "convo-1"))
        XCTAssertTrue(store.nicknames.isEmpty)
        XCTAssertTrue(store.wallpapers.isEmpty)
        XCTAssertNil(store.muteUntilDate(for: "convo-1"))
        XCTAssertNil(store.wallpaperOverride(for: "convo-1"))
        for key in keys {
            XCTAssertNil(defaults.object(forKey: key), "\(key) must be removed, not just emptied in memory")
        }
    }

    // MARK: - Draft / Collection in-memory resets

    @MainActor
    func testDraftStoreResetDropsInMemoryDrafts() {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store = DraftStore(
            capabilities: DraftBackendCapabilities(),
            fileStore: PrivateFileStore(domain: .drafts, rootURL: root),
            autosaveMilliseconds: 1
        )
        store.setAccountID("account-a")
        store.upsertPost(PostDraft(
            id: "post-1", accountID: "account-a", text: "Previous account draft",
            mediaReferences: [], lastEdited: Date()
        ), debounce: false)
        _ = store.flush()
        XCTAssertFalse(store.posts.isEmpty)

        store.resetForAccountChange()

        XCTAssertTrue(store.posts.isEmpty)
        XCTAssertTrue(store.inMails.isEmpty)
        XCTAssertTrue(store.stories.isEmpty)
        XCTAssertNil(store.postDraft(id: "post-1"))
    }

    @MainActor
    func testCollectionStoreResetDropsInMemoryCollectionsAndMutations() {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        var flagOff = CollectionBackendCapabilities()
        flagOff.serverCollections = false
        let store = CollectionStore(
            capabilities: flagOff,
            fileStore: PrivateFileStore(domain: .collections, rootURL: root)
        )
        store.setAccountID("account-a")
        XCTAssertNotNil(store.create(name: "Previous account collection"))
        XCTAssertFalse(store.userCollections.isEmpty)

        store.resetForAccountChange()

        XCTAssertTrue(store.userCollections.isEmpty)
        XCTAssertTrue(store.pendingMutations.isEmpty)
        // The store's normal empty state: only the local "Saved" default.
        XCTAssertEqual(store.collections.count, 1)
        XCTAssertEqual(store.collections.first?.isDefault, true)
    }

    // MARK: - Genesis completion-flag family + camera-effects selections

    func testGenesisCompletionPurgeRemovesWholePrefixFamily() {
        let name = "genesis.purge.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        let store = MolibooGenesisCompletionStore(defaults: defaults)
        store.markComplete(accountID: "account-a")
        store.markComplete(accountID: "account-b")
        defaults.set(true, forKey: "unrelated.key")
        XCTAssertTrue(store.isComplete(accountID: "account-a"))
        XCTAssertTrue(store.isComplete(accountID: "account-b"))

        store.removeAllCompletions()

        XCTAssertFalse(store.isComplete(accountID: "account-a"))
        XCTAssertFalse(store.isComplete(accountID: "account-b"))
        XCTAssertTrue(defaults.bool(forKey: "unrelated.key"))
        defaults.removePersistentDomain(forName: name)
    }

    @MainActor
    func testCameraEffectSelectionsPurgeRemovesBothKeys() {
        let name = "camera.effects.purge.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        defaults.set(["effect-1"], forKey: "modula.cameraEffects.favourites.v1")
        defaults.set(["effect-2"], forKey: "modula.cameraEffects.recent.v1")

        CameraEffectStore.removeSavedSelectionsForAccountChange(defaults: defaults)

        XCTAssertNil(defaults.object(forKey: "modula.cameraEffects.favourites.v1"))
        XCTAssertNil(defaults.object(forKey: "modula.cameraEffects.recent.v1"))
        defaults.removePersistentDomain(forName: name)
    }
}

// MARK: - H7 backup policy (per-domain exclusion, Nodus opt-out)

final class PrivateFileStoreBackupPolicyTests: XCTestCase {

    private func makeDefaults() -> UserDefaults {
        UserDefaults(suiteName: "tests.backup-policy.\(UUID().uuidString)")!
    }

    private func exclusionFlag(of store: PrivateFileStore) throws -> Bool? {
        try store.directoryURL.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup
    }

    func testPolicyMappingIsPerDomain() {
        for domain: PrivateFileStore.Domain in [.commands, .collections, .molibooOwnership, .share, .spotlight, .attachmentDownloads] {
            XCTAssertEqual(domain.backupPolicy, .excludedFromBackup, "\(domain.rawValue) should stay excluded")
        }
        for domain: PrivateFileStore.Domain in [.drafts, .draftMedia] {
            XCTAssertEqual(domain.backupPolicy, .includedInBackup, "\(domain.rawValue) has no other copy and must be backed up")
        }
        for domain in PrivateFileStore.nodusDomains {
            XCTAssertEqual(domain.backupPolicy, .nodusUserChoice, "\(domain.rawValue) is user-controlled")
        }
    }

    func testNodusPreferenceDefaultsToIncluded() {
        let defaults = makeDefaults()
        XCTAssertTrue(NodusBackupPreference.isIncluded(defaults: defaults))
        XCTAssertFalse(PrivateFileStore.Domain.nodusMemory.isExcludedFromBackup(defaults: defaults))
        XCTAssertFalse(PrivateFileStore.Domain.nodusConversations.isExcludedFromBackup(defaults: defaults))
    }

    func testNodusOptOutResolvesToExcluded() {
        let defaults = makeDefaults()
        defaults.set(false, forKey: NodusBackupPreference.defaultsKey)
        XCTAssertFalse(NodusBackupPreference.isIncluded(defaults: defaults))
        for domain in PrivateFileStore.nodusDomains {
            XCTAssertTrue(domain.isExcludedFromBackup(defaults: defaults), "\(domain.rawValue) must be excluded after opt-out")
        }
        // Non-Nodus domains are unaffected by the toggle.
        XCTAssertFalse(PrivateFileStore.Domain.drafts.isExcludedFromBackup(defaults: defaults))
        XCTAssertTrue(PrivateFileStore.Domain.collections.isExcludedFromBackup(defaults: defaults))
    }

    func testEnsureDirectoryAppliesTheResolvedFlag() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let defaults = makeDefaults()

        let memory = PrivateFileStore(domain: .nodusMemory, rootURL: root, defaults: defaults)
        try memory.saveData(Data("m".utf8), filename: "memory.json")
        XCTAssertEqual(try exclusionFlag(of: memory), false, "Nodus memory is backed up by default")

        let collections = PrivateFileStore(domain: .collections, rootURL: root, defaults: defaults)
        try collections.saveData(Data("c".utf8), filename: "collections.json")
        XCTAssertEqual(try exclusionFlag(of: collections), true, "Server-synced collections stay excluded")

        let drafts = PrivateFileStore(domain: .drafts, rootURL: root, defaults: defaults)
        try drafts.saveData(Data("d".utf8), filename: "draft.json")
        XCTAssertEqual(try exclusionFlag(of: drafts), false, "Unsynced draft work product is backed up")
    }

    func testApplyBackupPolicyFollowsAPreferenceChangeOnExistingDirectories() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let defaults = makeDefaults()
        let memory = PrivateFileStore(domain: .nodusMemory, rootURL: root, defaults: defaults)
        try memory.saveData(Data("m".utf8), filename: "memory.json")
        XCTAssertEqual(try exclusionFlag(of: memory), false)

        defaults.set(false, forKey: NodusBackupPreference.defaultsKey)
        try memory.applyBackupPolicy()
        XCTAssertEqual(try exclusionFlag(of: memory), true, "Opt-out re-excludes directories that already exist")

        defaults.set(true, forKey: NodusBackupPreference.defaultsKey)
        try memory.applyBackupPolicy()
        XCTAssertEqual(try exclusionFlag(of: memory), false, "Opting back in re-includes them")
    }

    // MARK: - S10 verified backup flags

    private func flag(of url: URL) throws -> Bool? {
        var mutable = url
        mutable.removeCachedResourceValue(forKey: .isExcludedFromBackupKey)
        return try mutable.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup
    }

    func testSaveVerifiesTheFileAndItsSubdirectoriesNotOnlyTheDirectory() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store = PrivateFileStore(domain: .collections, rootURL: root, defaults: makeDefaults())
        try store.saveData(Data("c".utf8), filename: "nested/deeper/collections.json")
        let file = store.url(filename: "nested/deeper/collections.json")
        XCTAssertEqual(try flag(of: store.directoryURL), true)
        XCTAssertEqual(try flag(of: file.deletingLastPathComponent()), true)
        XCTAssertEqual(try flag(of: file.deletingLastPathComponent().deletingLastPathComponent()), true)
        XCTAssertEqual(try flag(of: file), true, "The written file carries the excluded flag itself")
    }

    func testToggleMovesExistingNestedFilesAndReadsThemBack() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let defaults = makeDefaults()
        let memory = PrivateFileStore(domain: .nodusMemory, rootURL: root, defaults: defaults)
        try memory.saveData(Data("m".utf8), filename: "episodes/one.json")
        let file = memory.url(filename: "episodes/one.json")
        XCTAssertEqual(try flag(of: file), false)

        try NodusBackupPreference.setIncluded(false, defaults: defaults, rootURL: root)
        XCTAssertEqual(try flag(of: memory.directoryURL), true)
        XCTAssertEqual(try flag(of: file.deletingLastPathComponent()), true)
        XCTAssertEqual(try flag(of: file), true, "Opt-out reaches files written before the toggle")

        try NodusBackupPreference.setIncluded(true, defaults: defaults, rootURL: root)
        XCTAssertEqual(try flag(of: file), false, "Opting back in clears the file flag too")
    }

    func testAFailedFlagWriteThrowsInsteadOfBeingSwallowed() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let defaults = makeDefaults()
        try PrivateFileStore(domain: .collections, rootURL: root, defaults: defaults)
            .saveData(Data("c".utf8), filename: "collections.json")
        struct WriteFailed: Error {}
        let failing = PrivateFileStore(
            domain: .collections, rootURL: root, defaults: defaults,
            backupFlagAccess: .init(write: { _, _ in throw WriteFailed() }, read: { _ in nil })
        )
        XCTAssertThrowsError(try failing.applyBackupPolicy())
    }

    func testAFlagThatDoesNotReadBackAsWrittenThrows() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let defaults = makeDefaults()
        try PrivateFileStore(domain: .collections, rootURL: root, defaults: defaults)
            .saveData(Data("c".utf8), filename: "collections.json")
        let lying = PrivateFileStore(
            domain: .collections, rootURL: root, defaults: defaults,
            backupFlagAccess: .init(write: { _, _ in }, read: { _ in false })
        )
        XCTAssertThrowsError(try lying.applyBackupPolicy()) { error in
            XCTAssertEqual(
                error as? PrivateFileStore.BackupPolicyError,
                .verificationFailed(domain: "collections", expectedExcluded: true, actualExcluded: false)
            )
        }
        let missing = PrivateFileStore(
            domain: .collections, rootURL: root, defaults: defaults,
            backupFlagAccess: .init(write: { _, _ in }, read: { _ in nil })
        )
        XCTAssertThrowsError(try missing.applyBackupPolicy(), "An absent flag is not a verified flag")
    }

    func testAFailedToggleKeepsTheRecordedPreference() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let defaults = makeDefaults()
        try PrivateFileStore(domain: .nodusMemory, rootURL: root, defaults: defaults)
            .saveData(Data("m".utf8), filename: "memory.json")
        struct WriteFailed: Error {}
        XCTAssertThrowsError(try NodusBackupPreference.setIncluded(
            false, defaults: defaults, rootURL: root,
            backupFlagAccess: .init(write: { _, _ in throw WriteFailed() }, read: { _ in nil })
        ))
        XCTAssertTrue(NodusBackupPreference.isIncluded(defaults: defaults),
                      "A change the filesystem never verified is not recorded")
    }

    func testApplyOnAMissingDirectoryIsStillANoOp() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store = PrivateFileStore(domain: .nodusLearning, rootURL: root, defaults: makeDefaults())
        try store.applyBackupPolicy(includingExistingContents: true)
        XCTAssertFalse(FileManager.default.fileExists(atPath: store.directoryURL.path))
    }
}

/// Cluster 4 (communications): the in-memory and iOS-held copies the
/// central defaults purge could not reach -- mail pins, chat locks,
/// played voice notes, call favourites/recents, and local message
/// reminders, which also ignored the server-backed preview choice.
final class CommunicationAccountIsolationTests: XCTestCase {

    func testReminderPreviewChoiceIsFailClosedUntilPrivacyLoads() {
        XCTAssertEqual(MessageReminderPlanner.effectivePreview(
            controlsAvailable: true, loaded: false, setting: .full), .none)
        XCTAssertEqual(MessageReminderPlanner.effectivePreview(
            controlsAvailable: true, loaded: true, setting: .nameOnly), .nameOnly)
        XCTAssertEqual(MessageReminderPlanner.effectivePreview(
            controlsAvailable: false, loaded: false, setting: .none), .full,
            "no privacy controls on the server means no choice was offered")
    }

    func testReminderContentHonoursPreviewAndEncrypted() {
        let full = MessageReminderPlanner.content(
            messageText: "Bring the keys", senderName: "Sam Lee",
            chatTitle: "Sam Lee", conversationID: "c1", preview: .full)
        XCTAssertEqual(full.title, "Reminder: Sam Lee")
        XCTAssertTrue(full.body.contains("Bring the keys"))

        let nameOnly = MessageReminderPlanner.content(
            messageText: "Bring the keys", senderName: "Sam Lee",
            chatTitle: "Sam Lee", conversationID: "c1", preview: .nameOnly)
        XCTAssertFalse(nameOnly.body.contains("keys"))

        for content in [
            MessageReminderPlanner.content(
                messageText: "Bring the keys", senderName: "Sam Lee",
                chatTitle: "Sam Lee", conversationID: "c1", preview: .none),
            MessageReminderPlanner.content(
                messageText: "Bring the keys", senderName: "Sam Lee",
                chatTitle: "Sam Lee", conversationID: "c1", preview: .full, encrypted: true),
        ] {
            XCTAssertEqual(content.title, "Reminder")
            XCTAssertFalse(content.body.contains("Sam"))
            XCTAssertFalse(content.body.contains("keys"))
        }
    }

    func testReminderPurgeFamiliesCoverBothPathsAndNothingElse() {
        XCTAssertTrue(MessageReminderPlanner.isReminderIdentifier(
            MessageReminderPlanner.identifier(for: "m1")))
        XCTAssertTrue(MessageReminderPlanner.isReminderIdentifier("reminder.m1"))
        XCTAssertFalse(MessageReminderPlanner.isReminderIdentifier("break-reminder.1"))
        XCTAssertFalse(MessageReminderPlanner.isReminderIdentifier("messages.scheduled.m1"))
    }

    @MainActor
    func testInMailResetDropsPinsSoTheNextToggleCannotResurrectThem() {
        let defaults = UserDefaults.standard
        defaults.removeObject(forKey: "inmail.pinnedThreadIDs")
        let store = InMailStore(client: GreenfieldClient(
            baseURL: URL(string: "https://api.modula.digital")))
        store.togglePin("old-thread")
        XCTAssertTrue(store.isPinned("old-thread"))

        store.resetForAccountChange()

        XCTAssertFalse(store.isPinned("old-thread"))
        XCTAssertNil(defaults.object(forKey: "inmail.pinnedThreadIDs"))
        store.togglePin("new-thread")
        XCTAssertEqual(defaults.stringArray(forKey: "inmail.pinnedThreadIDs"), ["new-thread"])
        defaults.removeObject(forKey: "inmail.pinnedThreadIDs")
    }

    @MainActor
    func testVoicePlayedResetDropsMemoryAndKey() {
        let name = "cluster04.voice.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        let store = MessageVoicePlayedStore(defaults: defaults)
        store.markPlayed("old-attachment")
        store.resetForAccountChange()
        XCTAssertFalse(store.isPlayed("old-attachment"))
        store.markPlayed("new-attachment")
        XCTAssertEqual(defaults.stringArray(forKey: MessageVoicePlayedStore.defaultsKey),
                       ["new-attachment"])
    }

    @MainActor
    func testChatLockAndCallResetsDropTheDepartingAccount() async {
        let locks = ChatLockStore.shared
        locks.resetForAccountChange()
        _ = await locks.setLocked(true, "old-chat")
        XCTAssertTrue(locks.isLocked("old-chat"))
        locks.resetForAccountChange()
        XCTAssertFalse(locks.isLocked("old-chat"))
        XCTAssertNil(UserDefaults.standard.object(forKey: "messages.lockedChats.v1"))

        let calls = CallManager.shared
        calls.resetForAccountChange()
        calls.toggleFavourite("old-chat")
        calls.hideRecents(["old-call"])
        XCTAssertTrue(calls.isFavourite("old-chat"))
        calls.resetForAccountChange()
        XCTAssertTrue(calls.favourites.isEmpty)
        XCTAssertTrue(calls.recents.isEmpty)
        XCTAssertNil(calls.myCallID)
        XCTAssertNil(UserDefaults.standard.object(forKey: "calls.favourites.v1"))
        XCTAssertNil(UserDefaults.standard.object(forKey: "calls.recents.hidden.v1"))
        calls.toggleFavourite("new-chat")
        XCTAssertEqual(UserDefaults.standard.stringArray(forKey: "calls.favourites.v1"),
                       ["new-chat"], "the next save must not resurrect the old ids")
        calls.resetForAccountChange()
    }
}
