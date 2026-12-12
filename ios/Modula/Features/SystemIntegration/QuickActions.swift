import SwiftUI
import TipKit
import UIKit

/// Home Screen Quick Actions map into typed Modula commands — no second deep-link parser.
enum QuickActionID: String, CaseIterable, Sendable {
    case createPost = "digital.modula.shortcut.create-post"
    case messages = "digital.modula.shortcut.messages"
    case search = "digital.modula.shortcut.search"
    case vaultNotes = "digital.modula.shortcut.vault-notes"
    case command = "digital.modula.shortcut.command"
}

enum QuickActionMapper {
    static func commandID(forShortcutType type: String) -> CommandID? {
        switch QuickActionID(rawValue: type) {
        case .createPost: CommandID(rawValue: "create.post")
        case .messages: CommandID(rawValue: "open.messages")
        case .search: CommandID(rawValue: "search.modula")
        case .vaultNotes: CommandID(rawValue: "module.vault-notes.open")
        case .command: CommandID(rawValue: "present.command")
        case .none: nil
        }
    }

    static func shortcutItems(capabilities: CommandCapabilitySnapshot) -> [UIApplicationShortcutItem] {
        var items: [UIApplicationShortcutItem] = [
            UIApplicationShortcutItem(
                type: QuickActionID.createPost.rawValue,
                localizedTitle: "Create Post",
                localizedSubtitle: nil,
                icon: UIApplicationShortcutIcon(systemImageName: "square.and.pencil"),
                userInfo: nil
            ),
            UIApplicationShortcutItem(
                type: QuickActionID.search.rawValue,
                localizedTitle: "Search Modula",
                localizedSubtitle: nil,
                icon: UIApplicationShortcutIcon(systemImageName: "magnifyingglass"),
                userInfo: nil
            ),
            UIApplicationShortcutItem(
                type: QuickActionID.command.rawValue,
                localizedTitle: "Command Centre",
                localizedSubtitle: nil,
                icon: UIApplicationShortcutIcon(systemImageName: "command"),
                userInfo: nil
            )
        ]
        if capabilities.messagingInbox {
            items.insert(
                UIApplicationShortcutItem(
                    type: QuickActionID.messages.rawValue,
                    localizedTitle: "Messages",
                    localizedSubtitle: nil,
                    icon: UIApplicationShortcutIcon(systemImageName: "bubble.left.and.bubble.right"),
                    userInfo: nil
                ),
                at: 1
            )
        }
        if capabilities.installedModuleIDs.contains("digital.modula.vault-notes") {
            items.append(
                UIApplicationShortcutItem(
                    type: QuickActionID.vaultNotes.rawValue,
                    localizedTitle: "Open Vault Notes",
                    localizedSubtitle: nil,
                    icon: UIApplicationShortcutIcon(systemImageName: "lock.doc"),
                    userInfo: nil
                )
            )
        }
        return items
    }
}

@MainActor
enum QuickActionRouter {
    /// Returns false for unknown shortcut types (fails safely).
    static func handle(
        _ shortcut: UIApplicationShortcutItem,
        navigation: NavigationCoordinator,
        signedIn: Bool,
        capabilities: CommandCapabilitySnapshot,
        present: (AppPresentation) -> Void
    ) -> Bool {
        guard let commandID = QuickActionMapper.commandID(forShortcutType: shortcut.type) else {
            return false
        }
        if commandID.rawValue == "present.command" {
            present(.commandCenter)
            return true
        }
        let commands = CommandRegistry.commands(capabilities: capabilities)
        guard let command = commands.first(where: { $0.id == commandID }) else {
            return false
        }
        switch CommandExecutor.execute(command, navigation: navigation, signedIn: signedIn, present: present) {
        case .executed, .requiresSignIn:
            return true
        case .unavailable, .unsupported:
            return false
        }
    }
}

// MARK: - Find 60: eligibility-ruled contextual tips (TipKit)
//
// Apple HIG "Offering help": tips teach one simple feature, in context,
// at a restrained cadence, and retire when the person does the thing.
// Modula's budget is TipKit's own: at most one tip a day across the app
// (.daily), each tip at most three displays, no ads, and no tip in a
// call, a composer, a security flow or a comment thread being read.
//
// Identity scope: TipKit has one app-wide datastore and resetDatastore()
// only takes effect before configure(), so a per-identity store cannot
// be swapped mid-session. Instead an account change (the central purge)
// and Help -> Replay tips both request a reset: tips are suppressed for
// the rest of that launch, and the next launch wipes the datastore
// before configuring. One identity lives on one phone, so no tip state
// (visits, dismissals, parameters) is ever read under another identity;
// the cost is that a fresh identity sees no tips until the next launch.

enum ModulaTips {
    static let resetPendingKey = "modula.tips.resetPending.v1"
    /// Set when a reset was requested after configure(): nothing may show
    /// or be recorded until the next launch applies it.
    nonisolated(unsafe) static var suppressedThisLaunch = false

    /// Once, at app init, before any tip can render.
    static func configureAtLaunch(defaults: UserDefaults = .standard) {
        if consumeResetPending(defaults: defaults) {
            try? Tips.resetDatastore()
        }
        try? Tips.configure([
            .displayFrequency(.daily),
            .datastoreLocation(.applicationDefault)
        ])
    }

    static func consumeResetPending(defaults: UserDefaults = .standard) -> Bool {
        let pending = defaults.bool(forKey: resetPendingKey)
        if pending { defaults.removeObject(forKey: resetPendingKey) }
        return pending
    }

    /// Account change or Replay tips. The wipe itself happens at the next
    /// launch (see above); until then tips neither show nor record.
    static func requestReset(defaults: UserDefaults = .standard) {
        defaults.set(true, forKey: resetPendingKey)
        suppressedThisLaunch = true
    }

    // Real-behaviour signals. Each is a no-op while suppressed, so a
    // departing identity's datastore never gains the next one's visits.

    static func settingsOpened() {
        guard !suppressedThisLaunch else { return }
        Task { await SettingsSearchTip.opened.donate() }
    }

    static func settingsSearched() {
        guard !suppressedThisLaunch, !SettingsSearchTip.hasSearched else { return }
        SettingsSearchTip.hasSearched = true
        SettingsSearchTip().invalidate(reason: .actionPerformed)
    }

    static func savedObserved(postCount: Int, hasFolder: Bool) {
        guard !suppressedThisLaunch else { return }
        SavedFoldersTip.savedPostCount = postCount
        if hasFolder { savedFolderCreated() }
    }

    static func savedFolderCreated() {
        guard !suppressedThisLaunch, !SavedFoldersTip.hasFolder else { return }
        SavedFoldersTip.hasFolder = true
        SavedFoldersTip().invalidate(reason: .actionPerformed)
    }
}

// TipKit.Tip is qualified throughout: the app has its own Tip
// (MonetisationModels), which shadows the protocol unqualified.
/// Search Settings by the task, not the page name. Eligible only after
/// three real Settings visits without ever searching; searching retires it.
struct SettingsSearchTip: TipKit.Tip {
    static let opened = Event(id: "modula.tips.settings-opened")
    @Parameter static var hasSearched: Bool = false

    var title: Text { Text("Search by what you want to do") }
    var message: Text? {
        Text("Try “dark”, “quiet hours” or “export” in the search above. Results say where a setting lives and what it is set to now.")
    }
    var image: Image? { Image(systemName: "magnifyingglass") }
    var rules: [Rule] {
        #Rule(Self.opened) { $0.donations.count >= 3 }
        #Rule(Self.$hasSearched) { $0 == false }
    }
    var options: [any TipOption] { MaxDisplayCount(3) }
}

/// Saved folders, only once Saved is actually filling up and no folder
/// exists. Creating one (or already having one) retires it.
struct SavedFoldersTip: TipKit.Tip {
    @Parameter static var savedPostCount: Int = 0
    @Parameter static var hasFolder: Bool = false

    var title: Text { Text("Sort Saved into folders") }
    var message: Text? {
        Text("New Folder keeps posts together on this iPhone. Long-press a saved post to move it.")
    }
    var image: Image? { Image(systemName: "folder.badge.plus") }
    var rules: [Rule] {
        #Rule(Self.$savedPostCount) { $0 >= 5 }
        #Rule(Self.$hasFolder) { $0 == false }
    }
    var options: [any TipOption] { MaxDisplayCount(3) }
}

/// The one way a tip is shown, so the reset suppression above cannot be
/// bypassed by a surface reaching for TipView directly.
struct ModulaTipView<T: TipKit.Tip>: View {
    let tip: T
    var body: some View {
        if !ModulaTips.suppressedThisLaunch {
            TipView(tip)
        }
    }
}
