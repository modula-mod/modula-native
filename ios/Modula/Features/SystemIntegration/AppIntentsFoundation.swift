import AppIntents
import Foundation

/// App Intents foundation. Opens routes via typed commands — never publishes content silently,
/// never bypasses authentication or ModuleHost permissions.
@available(iOS 16.0, *)
enum ModulaAppIntentBridge {
    static func route(for intentIdentifier: String, parameter: String?) -> AppRoute? {
        switch intentIdentifier {
        case "open.modula":
            return .home("following")
        case "open.messages":
            return .messages(.inbox)
        case "create.post":
            return .compose(.post)
        case "search.modula":
            return .search(.root(normalizedSearchQuery(parameter)))
        case "open.module":
            guard let parameter, RouteParser.validID(parameter) else { return nil }
            return .module(parameter, localPath: nil)
        case "open.command":
            return .command
        case "open.product-hub":
            return .productHub(.featured)
        case "open.installed-modules":
            return .productHub(.collection(.installed))
        case "open.moliboo-world":
            return MolibooWorldEntry.route
        case "open.in-mail":
            return .messages(.inMail(.inbox))
        default:
            return nil
        }
    }

    /// A Shortcuts parameter is untrusted text, not a search the user typed
    /// in the app: trim it, drop an empty one and cap it, so a pasted essay
    /// cannot land whole in the search field (or in a pending route).
    static func normalizedSearchQuery(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        return String(trimmed.prefix(200))
    }

    /// Module open only when installed. Host still enforces N1 ModuleHost rules.
    static func canOpenModule(id: String, installed: Set<String>, signedIn: Bool) -> Bool {
        signedIn && installed.contains(id) && RouteParser.validID(id)
    }
}

@available(iOS 16.0, *)
struct OpenModulaIntent: AppIntent {
    static var title: LocalizedStringResource { "Open Modula" }
    static var description: IntentDescription { IntentDescription("Opens the Modula app.") }
    static var openAppWhenRun: Bool { true }

    func perform() async throws -> some IntentResult {
        .result()
    }
}

@available(iOS 16.0, *)
struct CreatePostIntent: AppIntent {
    static var title: LocalizedStringResource { "Create Post" }
    static var description: IntentDescription { IntentDescription("Opens the Modula post composer. Does not publish.") }
    static var openAppWhenRun: Bool { true }
    static var authenticationPolicy: IntentAuthenticationPolicy { .requiresAuthentication }

    // Enhancements-50: actually route instead of only opening the app.
    @MainActor func perform() async throws -> some IntentResult {
        ModulaIntentInbox.deliver(.compose(.post))
        return .result()
    }
}

@available(iOS 16.0, *)
struct SearchModulaIntent: AppIntent {
    static var title: LocalizedStringResource { "Search Modula" }
    static var description: IntentDescription { IntentDescription("Opens Modula Search.") }
    static var openAppWhenRun: Bool { true }
    static var authenticationPolicy: IntentAuthenticationPolicy { .requiresAuthentication }

    @Parameter(title: "Query")
    var query: String?

    // Enhancements-50: actually route instead of only opening the app.
    @MainActor func perform() async throws -> some IntentResult {
        ModulaIntentInbox.deliver(.search(.root(ModulaAppIntentBridge.normalizedSearchQuery(query))))
        return .result()
    }
}

@available(iOS 16.0, *)
struct OpenMessagesIntent: AppIntent {
    static var title: LocalizedStringResource { "Open Messages" }
    static var description: IntentDescription { IntentDescription("Opens Modula Messages.") }
    static var openAppWhenRun: Bool { true }
    static var authenticationPolicy: IntentAuthenticationPolicy { .requiresAuthentication }

    // Enhancements-50: actually route instead of only opening the app.
    @MainActor func perform() async throws -> some IntentResult {
        ModulaIntentInbox.deliver(.messages(.inbox))
        return .result()
    }
}

@available(iOS 16.0, *)
struct OpenVaultNotesIntent: AppIntent {
    static var title: LocalizedStringResource { "Open Vault Notes" }
    static var description: IntentDescription { IntentDescription("Opens the installed Vault Notes module via ModuleHost.") }
    static var openAppWhenRun: Bool { true }
    static var authenticationPolicy: IntentAuthenticationPolicy { .requiresAuthentication }

    // Enhancements-50: actually route instead of only opening the app.
    @MainActor func perform() async throws -> some IntentResult {
        ModulaIntentInbox.deliver(.module("digital.modula.vault-notes", localPath: nil))
        return .result()
    }
}

// Find 51: open-only verbs for destinations that already exist. No entities
// are exposed, so Siri/Spotlight/Shortcuts never see a chat, note, draft or
// identity; no intent sends, publishes, captures or changes Focus (presence
// is a server write owned by the identity panel, and a note/task capture
// would need a real native store, which Modula does not have today). Every
// private intent requires device authentication, and the route still waits
// for the launch gate, so App Lock is never bypassed. GUBIC is deliberately
// absent: its route does not check the GUBIC feature flag, so an intent
// would be a way around it.

@available(iOS 16.0, *)
struct OpenProductHubIntent: AppIntent {
    static var title: LocalizedStringResource { "Open Product Hub" }
    static var description: IntentDescription { IntentDescription("Opens the Modula Product Hub.") }
    static var openAppWhenRun: Bool { true }
    static var authenticationPolicy: IntentAuthenticationPolicy { .requiresAuthentication }

    @MainActor func perform() async throws -> some IntentResult {
        ModulaIntentInbox.deliver(.productHub(.featured))
        return .result()
    }
}

@available(iOS 16.0, *)
struct OpenInstalledModulesIntent: AppIntent {
    static var title: LocalizedStringResource { "Open Installed Modules" }
    static var description: IntentDescription { IntentDescription("Opens your installed modules in Modula.") }
    static var openAppWhenRun: Bool { true }
    static var authenticationPolicy: IntentAuthenticationPolicy { .requiresAuthentication }

    @MainActor func perform() async throws -> some IntentResult {
        ModulaIntentInbox.deliver(.productHub(.collection(.installed)))
        return .result()
    }
}

@available(iOS 16.0, *)
struct OpenMolibooWorldIntent: AppIntent {
    static var title: LocalizedStringResource { "Open Moliboo World" }
    static var description: IntentDescription { IntentDescription("Opens your Moliboo's home in Modula. Sends nothing.") }
    static var openAppWhenRun: Bool { true }
    static var authenticationPolicy: IntentAuthenticationPolicy { .requiresAuthentication }

    @MainActor func perform() async throws -> some IntentResult {
        ModulaIntentInbox.deliver(MolibooWorldEntry.route)
        return .result()
    }
}

@available(iOS 16.0, *)
struct OpenInMailIntent: AppIntent {
    static var title: LocalizedStringResource { "Open In-Mail" }
    static var description: IntentDescription { IntentDescription("Opens your Modula In-Mail inbox.") }
    static var openAppWhenRun: Bool { true }
    static var authenticationPolicy: IntentAuthenticationPolicy { .requiresAuthentication }

    @MainActor func perform() async throws -> some IntentResult {
        ModulaIntentInbox.deliver(.messages(.inMail(.inbox)))
        return .result()
    }
}

@available(iOS 16.0, *)
struct ModulaAppShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: OpenModulaIntent(),
            phrases: ["Open \(.applicationName)", "Launch \(.applicationName)"],
            shortTitle: "Open Modula",
            systemImageName: "m.circle"
        )
        AppShortcut(
            intent: CreatePostIntent(),
            phrases: ["Create a post in \(.applicationName)", "New post in \(.applicationName)"],
            shortTitle: "Create Post",
            systemImageName: "square.and.pencil"
        )
        AppShortcut(
            intent: SearchModulaIntent(),
            phrases: ["Search \(.applicationName)", "Find in \(.applicationName)"],
            shortTitle: "Search",
            systemImageName: "magnifyingglass"
        )
        AppShortcut(
            intent: OpenMessagesIntent(),
            phrases: ["Open messages in \(.applicationName)"],
            shortTitle: "Messages",
            systemImageName: "bubble.left.and.bubble.right"
        )
        AppShortcut(
            intent: OpenVaultNotesIntent(),
            phrases: ["Open Vault Notes in \(.applicationName)"],
            shortTitle: "Vault Notes",
            systemImageName: "lock.doc"
        )
        AppShortcut(
            intent: OpenProductHubIntent(),
            phrases: ["Open the Product Hub in \(.applicationName)", "Open \(.applicationName) modules"],
            shortTitle: "Product Hub",
            systemImageName: "shippingbox"
        )
        AppShortcut(
            intent: OpenMolibooWorldIntent(),
            phrases: ["Open Moliboo World in \(.applicationName)", "Open my Moliboo in \(.applicationName)"],
            shortTitle: "Moliboo World",
            systemImageName: "pawprint.fill"
        )
        AppShortcut(
            intent: OpenInMailIntent(),
            phrases: ["Open In-Mail in \(.applicationName)"],
            shortTitle: "In-Mail",
            systemImageName: "envelope"
        )
    }
}
