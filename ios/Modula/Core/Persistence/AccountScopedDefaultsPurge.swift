import Foundation

/// Central purge of account-derived UserDefaults keys and loose on-disk
/// directories, run on every account change (account-isolation fix programme,
/// PR 3). The classification is findings-persistence.md §2a (LEAKS — purged
/// here) vs §2b (DEVICE — must survive). When a key was ambiguous it was left
/// out of these lists and noted in the PR, not guessed.
///
/// The lists are inspectable constants on purpose: the pinning test
/// (`AccountScopedDefaultsPurgeTests`) iterates `accountKeys`,
/// `accountKeyPrefixes` and `widgetKeys` directly, so a key added here is
/// automatically covered by the test.
enum AccountScopedDefaultsPurge {

    // MARK: Exact keys in UserDefaults.standard (findings-persistence §2a)

    static let accountKeys: [String] = [
        // Messaging family (MessagingStore / MessagingExtras / inbox tools)
        "messages.drafts.v1",
        "messages.pinned.v1",
        "messages.pinnedMessages.v1",
        "messages.scheduled.v1",
        "messages.quickReplies.v1",
        "messages.manualUnread.v1",
        "messages.lastReaction.v1",
        "messages.recentTokens.v1",
        "messages.archivedSnapshots.v1",
        "messages.starred.v1",
        "messages.lockedChats.v1",
        "messages.voice.played.v1",
        "messages.quickReactions.v1",
        "messages.quickReactions.perChat.v1",
        // Also cleared by MessagingStore.resetForAccountChange(); listed so
        // this purge is self-contained.
        "messages.inbox.previewLines.v1",

        // Search
        "search.recentPeople.v1",
        "search.saved.v1",

        // Discover / social suggestions
        "discover.search.recents.v1",
        "discover.topics.preferences.v1",
        "discover.people.hidden.v1",
        "social.suggestions.dismissed",

        // Calls (CallManager.Keys.pushDevice is "push.registeredDeviceID")
        "calls.favourites.v1",
        "calls.recentDials.v1",
        "calls.personal.v1",
        "calls.notes.v1",
        "modula.number.v1",
        "calls.recents.hidden.v1",
        "calls.contacts.hidden.v1",
        "calls.favourites.kind.v1",
        "push.registeredDeviceID",

        // Push registration (route-dependent before: sessionInvalidated missed it)
        "push.registeredToken",

        // Profile showcase / highlights (profile.edit.draft.* is a prefix below)
        "profile.showcase.moliboos",
        "profile.highlightSeen.v1",
        "profile.highlightOrder.v1",
        "profile.strength.dismissed.v1",

        // Article drafts (modula.article.reading.* is a prefix below)
        "modula.article.drafts",
        // Lab30Keys.drafts — the Lab30 draft tray
        "lab30.draftTray.items",

        // Board (per-day / streak keys are prefixes below)
        "board.layout.v1",
        "board.water.v1",
        "board.habit.v1",
        "board.checklist.v1",
        "board.stopwatch.v1",
        "board.mood.v1",
        "board.tally.v1",
        "board.photoFrame.v1",
        "board.lastPage",

        // Moliboo cards (care / life are per-kind prefixes below)
        "moliboo.feelings.v1",
        "moliboo.cards.owned.v1",
        "moliboo.cards.packsOpened.v1",
        // ModulaMascotSettings.kindKey — selected-Moliboo mascot kind, written
        // from the previous account's ownership by applyServerCharacter().
        "composer.mascot.kind",

        // Spatial recents + dock pins (SpatialRecents.clear() is also called
        // by the wiring, to drop its in-memory cache)
        "spatial.recentDestinations",
        "spatial.dock.pinned",

        // Product Hub
        "productHub.recentModules",
        "productHub.recentModules.openedAt",
        "productHub.savedModules",

        // Saved / home / safety / mail / onboarding
        "saved.folders.v1",
        "home.quickActions",
        "home.sections.v1",
        "home.sections.options.v1",
        "safety.mutedWords.v1",
        "inmail.pinnedThreadIDs",
        "onboarding.answers.v1",

        // Live age gate — the previous account's date of birth (sensitive PII)
        "live.birthdate",
        "live.birthdateConfirmed",

        // Video playback positions. The modula.video.lastMuted / .rate /
        // .captions keys are device playback preferences (findings §2a lists
        // only positions as the leak), so they are deliberately NOT here.
        "video.positions.v1",

        // Settings-area recents (content, not preferences)
        "settings.search.recent",
        "settings.recentRoutes",
        "communication.missedCalls.seen.v1",
        "n4d.people.recents",

        // Quiet Hours mirror (seeded finding b): cached account state written
        // from the previous account's server settings and read behaviourally
        // by ModulaFocusFilter. Explicit exception to the §2b rule that
        // settings.* preferences survive.
        "settings.quietHours.enabled",
        "settings.quietHours.start",
        "settings.quietHours.end",
        "settings.quietHours.manualActive",
        "settings.quietHours.manualUntil",
        "settings.quietHours.timezone",
        // Legacy device-global digest toggles (audit S03): the page
        // is account-bound now, and the old copy must not survive.
        "settings.digests.weekly",
        "settings.digests.morning",

        // Browser content (the settings.links.keepBrowsingData toggle itself
        // is a §2b device preference and survives; the data it enabled does not)
        "browser.history.v1",
        "browser.readingPositions.v1",
        "browser.siteZoom.v1",
        "browser.reader.autoDomains",
        "browser.extensions.installed",
        "browser.extensions.sites",
    ]

    // MARK: Prefix families (scanned via dictionaryRepresentation)

    static let accountKeyPrefixes: [String] = [
        // One entry per identity that ever signed in (coexistence families)
        "modula.native.firstRun.completed.v1.",
        "modula.creation.lastAudience.",
        // Profile edit autosaves, one slot per profile ID
        "profile.edit.draft.",
        // Comment composer drafts, one slot per acting actor + post
        // (company-pages §3.3 per-actor keying)
        "comments.draft.",
        // Moliboo care / life, one slot per character kind ID
        "moliboo.care.v1.",
        "moliboo.life.v1.",
        // Article reading positions, one slot per article
        "modula.article.reading.",
        // Board streak + per-day activity
        "board.streak.",
        "board.activity.",
    ]

    // MARK: Widget App-Group suite (Lab30WidgetSnapshot.appGroup)

    static let widgetSuiteName = "group.digital.modula.app.native"
    static let widgetKeys: [String] = [
        "widget.unread",
        "widget.streak",
        "widget.headline",
        "widget.updated",
    ]

    // MARK: Loose on-disk directories whose contents are account content

    /// Directories (relative to the search-path directory they live in) whose
    /// *contents* are deleted. The directories themselves are kept, matching
    /// how the owning stores recreate/expect them.
    static func defaultDiskDirectories(fileManager: FileManager = .default) -> [URL] {
        var directories: [URL] = []
        if let appSupport = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first {
            directories.append(appSupport.appendingPathComponent("BoardPhotos", isDirectory: true))
            directories.append(appSupport.appendingPathComponent("ChatWallpapers", isDirectory: true))
        }
        if let caches = fileManager.urls(for: .cachesDirectory, in: .userDomainMask).first {
            directories.append(caches.appendingPathComponent("VoiceTranscripts", isDirectory: true))
            directories.append(caches.appendingPathComponent("article-drafts", isDirectory: true))
        }
        return directories
    }

    // MARK: Purge

    static func purge(
        defaults: UserDefaults = .standard,
        widgetDefaults: UserDefaults? = UserDefaults(suiteName: widgetSuiteName),
        diskDirectories: [URL] = defaultDiskDirectories(),
        fileManager: FileManager = .default
    ) {
        for key in accountKeys {
            defaults.removeObject(forKey: key)
        }
        // Prefix families: scan what is actually stored, so per-account /
        // per-profile / per-kind slots from ANY past identity are removed,
        // not just the departing one.
        let storedKeys = defaults.dictionaryRepresentation().keys
        for key in storedKeys where accountKeyPrefixes.contains(where: { key.hasPrefix($0) }) {
            defaults.removeObject(forKey: key)
        }
        if let widgetDefaults {
            for key in widgetKeys {
                widgetDefaults.removeObject(forKey: key)
            }
        }
        for directory in diskDirectories {
            guard let contents = try? fileManager.contentsOfDirectory(
                at: directory, includingPropertiesForKeys: nil
            ) else { continue }
            for item in contents {
                try? fileManager.removeItem(at: item)
            }
        }
    }
}
