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
        // Find 262A: the sidebar's own recent searches are content too.
        // This key was missing, so the terms survived an identity switch
        // while every other recent-search key was purged.
        "shell.sidebar.recentSearches",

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
        // A0: legacy resident-adjacent device state (singletons reset
        // in memory first in AppEnvironment).
        "composer.mascot.outfit",
        "composer.mascot.outfitPresets",
        "composer.mascot.birthdayOutfitDay",
        "composer.mascot.progress",
        "composer.mascot.customs",
        "composer.mascot.lastCelebration",
        "composer.mascot.profile.show",
        "composer.mascot.profile.asAvatar",
        "moliboo.modes.homeDefault",
        "moliboo.modes.pendingStagePreSelection",
        "moliboo.greeting.lastWorldArrival",
        "moliboo.onboarded.v1",
        // Doors: the departing account's server-confirmed policy. It
        // must never govern -- or open -- the next account's companion;
        // absent reads closed until the server confirms new states.
        MolibooDoorsCache.defaultsKey,

        // Spatial recents + dock pins (SpatialRecents.clear() is also called
        // by the wiring, to drop its in-memory cache)
        "spatial.recentDestinations",
        "spatial.dock.pinned",

        // Product Hub
        "productHub.recentModules",
        "productHub.recentModules.openedAt",
        "productHub.savedModules",
        // Modules Dock layout: pin structure, custom order and folder
        // names are the previous account's (sort is a device preference
        // and stays). Missing here until the icon-launcher audit.
        "modules.dock.pinned.v1",
        "modules.dock.order.v1",
        "modules.dock.folders.v1",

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
        "settings.quietHours.timezone",
        // Legacy device-global digest toggles (audit S03): the page
        // is account-bound now, and the old copy must not survive.
        "settings.digests.weekly",
        "settings.digests.morning",

        // Browser content (the settings.links.keepBrowsingData toggle itself
        // is a §2b device preference and survives; the data it enabled does not)
        "browser.history.v1",
        "browser.readingPositions.v1",
        "browser.reader.positions.v1",
        "browser.siteZoom.v1",
        "browser.reader.autoDomains",
        "browser.extensions.installed",
        "browser.extensions.sites",

        // Settings audit S01 (2026-12-10): account content the switch used to leave behind.
        // The messaging, activity and reel stores also drop their in-memory copies in their
        // account-change resets, so a later save cannot rewrite these.
        "messages.hidden.v1",
        "messages.hiddenPriorLevels.v1",
        "messages.archived.v1",
        "messages.lastRead.v1",
        "messages.outgoingColor.v1",
        "activity.dismissed.v1",
        "reels.remix.drafts.v1",
        "reels.series.v1",
        "reels.retention.v1",
        // Community local settings carry the previous account's blocked words and names.
        "community.local.settings",
        // Assistant context is personal notes (name, birthday, bio); enabled, kind,
        // rules and auto-send are the previous account's choices and must not act
        // for the next one. MascotAssistantStore.shared is also reset in memory
        // before this purge, or the live singleton could still auto-send.
        "composer.mascot.assistant.context",
        "composer.mascot.assistant.rules",
        "composer.mascot.assistant.autoSend",
        "composer.mascot.assistant.enabled",
        "composer.mascot.assistant.kind",
        "moliboo.modes.conversations",
        // Alive teasing option: the previous account's choice, not the next one's.
        "moliboo.alive.teasing",
        // Manual Quiet Hours / DND mirror, alongside the scheduled window above.
        "settings.quietHours.manualActive",
        "settings.quietHours.manualUntil",
        // Settings audit S09: the pending data-export record (idempotency
        // key and request id for the departing identity). The downloaded
        // temporary files are swept in purge() below.
        "account.dataExport.pending.v1",
        // Composer dock layouts (slice A): per-identity post/company
        // favourites, hidden tools and layout version are the departing
        // account's. The blob names its account, but account-keying is
        // not a purge -- it goes here, on the switch itself, not whenever
        // a composer next opens. ComposerDockStore is reset in memory
        // first in AppEnvironment, so a later save cannot rewrite it.
        "composer.dock.v1",
        // modula keyboard learned words: the departing account's words,
        // per identity inside one blob. Purged whole on the switch.
        "keyboard.learnedWords.v1",
        // Find 403: the pre-403 global comment order, now only a
        // one-way inheritance for the primary identity.
        "comments.sort",
        // Find 352: named Appearance looks. The dials are device
        // preferences, but the names are the departing person's words;
        // AppearanceStore also drops its in-memory copy on the switch.
        "modula.native.appearance.namedLooks.v1",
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
        // The reply/quote half of those drafts (I04), deliberately outside
        // the draft-text family above so text export never includes the
        // quoted excerpt; purged with the account all the same.
        "comments.draft-context.",
        // Find 403: per-identity comment order; the key carries the
        // acting actor id, so it goes with the account.
        "comments.sort.v1.",
        // Moliboo care / life, one slot per character kind ID
        "moliboo.care.v1.",
        "moliboo.life.v1.",
        // Treat Catch and Memory Match keep local scores on this phone.
        "moliboo.game.best.",
        "moliboo.greeting.shown.",
        "moliboo.genesis.completed.v1.",
        // Birth journey answers + hand-ticked starter plan, one slot per
        // account ID (MolibooBirthJourneyStore): the key names the
        // departed account and its choices, so it goes on the switch.
        "moliboo.birth.journey.v1.",
        // Resident wardrobe look, one slot per account ID: the key carries
        // the departed identity, so account-keying alone is not a purge.
        "moliboo.resident.wearables.v1.",
        // The Moliboo Room, one slot per account ID: the departing
        // account's room goes with them, like the look above.
        "moliboo.room.v1.",
        // Moliboo voice volume and off, one slot per account ID.
        "moliboo.voice.settings.v1.",
        // Outfit-of-the-day, one slot per day/kind (A0 review blocker 8)
        "composer.mascot.ootd.",
        // Article reading positions, one slot per article
        "modula.article.reading.",
        // Board streak + per-day activity
        "board.streak.",
        "board.activity.",
        // Converter unit choices, one slot per widget id and category
        // (`BoardConverterFace.unitsKey`). The widget ids are the
        // departing account's Board, so the family goes with it.
        "board.converter.",
        // Finance device preferences, one slot per account ID (the key itself
        // carries the previous account id plus its Face ID / hide-amounts
        // choices, so account-keying alone is not a purge)
        "finance.devicePreferences.v1.",
        // Product Hub spine hint, one slot per account ID
        // (ProductHubSpineHintStore): the key carries the departed
        // identity, so it goes with the account like the rest.
        "productHub.spine.hintSeen.v1.",
        // Identity shelf choices (find 399), one slot per account
        // handle and visited identity: the keys themselves name the
        // departing account and every identity it browsed.
        "identity.shelf-choice.v1.",
        // Identity tab layouts, one slot per account handle, visited
        // identity and tab: the keys name the departing account and
        // every identity it rearranged.
        "identity.tab-layout.v1.",
        // Identity widget order and hidden set, one slot per account
        // handle and identity: the keys name the departing account.
        "identity.widgets.v1.",
        // Identity layout and transparent mode, one slot per account
        // handle and identity: the keys name the departing account.
        "identity.surface.v1.",
        // Identity tab submenu choices, one slot per account
        // handle, identity and tab: the keys name the departing
        // account and every identity it arranged.
        "identity.tab-submenu.v1.",
        // Find 548: saved legal-document section, one slot per document.
        "settings.legal.readingPlace.v1.",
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
        temporaryDirectory: URL = FileManager.default.temporaryDirectory,
        fileManager: FileManager = .default,
        spotlightPurge: () -> Void = SpotlightIndexPreparation.purgeAccountModules,
        dimonWalletPurge: () -> Void = DimonWalletStore.purgeAll
    ) {
        // Find 229: iOS Search holds the departing identity's installed-
        // module names in the system index, outside every store below.
        // Purge it first, here in the central purge, so sign-out and switch
        // alike leave nothing behind; the purge also invalidates any
        // Spotlight refresh still in flight from before the change.
        spotlightPurge()
        // The Dimon test wallet key is account content in the Keychain:
        // sign-out and switch alike delete it, for every account.
        dimonWalletPurge()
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
        // A downloaded account export is a complete copy of the departing
        // identity: its temporary directory and any legacy export files go
        // on every account change (Settings audit S09).
        AccountExportTemporaryFiles.sweep(in: temporaryDirectory, fileManager: fileManager)
        for directory in diskDirectories {
            guard let contents = try? fileManager.contentsOfDirectory(
                at: directory, includingPropertiesForKeys: nil
            ) else { continue }
            for item in contents {
                try? fileManager.removeItem(at: item)
            }
        }
        // Find 60: TipKit's datastore is app-wide and can only be wiped
        // before configure(), so the departing identity's tip visits,
        // dismissals and parameters are queued for deletion at the next
        // launch and tips are suppressed until then (ModulaTips).
        ModulaTips.requestReset(defaults: defaults)
    }
}

/// Temporary files for a downloaded account data export (Settings audit
/// S09). An export is a complete copy of the account, so its temporary file
/// gets the strictest policy on the device: a one-off directory per download
/// (never a minute-stamped name two exports, or two identities, could
/// collide on), complete file protection, no account identifier in any name,
/// deletion as soon as the share sheet finishes or the page is left, a sweep
/// whenever the export page opens, and removal by the account-switch purge
/// above — including the legacy minute-stamped files the old exporter left
/// in the temporary directory and never deleted.
enum AccountExportTemporaryFiles {
    static let directoryName = "ModulaDataExports"
    /// The old exporter's files: `Modula-data-export-yyyyMMdd-HHmm.json`
    /// directly in the temporary directory.
    static let legacyPrefix = "Modula-data-export-"

    static func write(
        _ data: Data,
        in temporaryDirectory: URL = FileManager.default.temporaryDirectory,
        now: Date = .now,
        unique: String = UUID().uuidString,
        fileManager: FileManager = .default
    ) throws -> URL {
        let directory = temporaryDirectory
            .appendingPathComponent(directoryName, isDirectory: true)
            .appendingPathComponent(unique, isDirectory: true)
        try fileManager.createDirectory(
            at: directory,
            withIntermediateDirectories: true,
            attributes: [.protectionKey: FileProtectionType.complete]
        )
        let url = directory.appendingPathComponent("Modula-data-export-\(fileStamp(now)).json")
        do {
            try data.write(to: url, options: [.atomic, .completeFileProtection])
        } catch {
            try? fileManager.removeItem(at: directory)
            throw error
        }
        return url
    }

    /// Delete one download's one-off directory. A URL that is not inside the
    /// export directory is left alone, so this can never become a general
    /// delete.
    static func discard(_ url: URL, fileManager: FileManager = .default) {
        let directory = url.deletingLastPathComponent()
        guard directory.deletingLastPathComponent().lastPathComponent == directoryName else { return }
        try? fileManager.removeItem(at: directory)
    }

    /// Remove every export temporary file: the whole export directory and any
    /// legacy minute-stamped files. Nothing else in the temporary directory
    /// is touched.
    static func sweep(
        in temporaryDirectory: URL = FileManager.default.temporaryDirectory,
        fileManager: FileManager = .default
    ) {
        try? fileManager.removeItem(at: temporaryDirectory.appendingPathComponent(directoryName, isDirectory: true))
        guard let contents = try? fileManager.contentsOfDirectory(at: temporaryDirectory, includingPropertiesForKeys: nil) else { return }
        for item in contents where isLegacyExportFile(item.lastPathComponent) {
            try? fileManager.removeItem(at: item)
        }
    }

    static func isLegacyExportFile(_ name: String) -> Bool {
        name.hasPrefix(legacyPrefix) && name.hasSuffix(".json")
    }

    private static func fileStamp(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        formatter.locale = Locale(identifier: "en_US_POSIX")
        return formatter.string(from: date)
    }
}
