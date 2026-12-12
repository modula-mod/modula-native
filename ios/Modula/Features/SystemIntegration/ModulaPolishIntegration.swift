import AppIntents
import CoreSpotlight
import SwiftUI

// Enhancements-50: system-integration polish kept in one new file.
// - Intent inbox so Siri / Shortcuts / Spotlight intents actually land on their route.
// - Extra App Intents (Saved, Drafts, Activity, Settings) — open-only, never publish.
// - iPad hardware-keyboard shortcuts for tabs, sidebar destinations and scroll-to-top.
// - Spotlight entries for sidebar destinations (navigation only; no private content).

// MARK: - Intent inbox

@MainActor
enum ModulaIntentInbox {
    static let notification = Notification.Name("modula.intent.route")
    /// Long enough to unlock App Lock or finish a cold launch, short enough
    /// that a route invoked hours ago (a search query included) never fires
    /// on some later, unrelated open.
    static let lifetime: TimeInterval = 300
    private(set) static var pending: AppRoute?
    private static var deliveredAt: Date?

    static func deliver(_ route: AppRoute, now: Date = Date()) {
        pending = route
        deliveredAt = now
        NotificationCenter.default.post(name: notification, object: nil)
    }

    static func take(now: Date = Date()) -> AppRoute? {
        defer { clear() }
        guard let deliveredAt, now.timeIntervalSince(deliveredAt) <= lifetime,
              now.timeIntervalSince(deliveredAt) >= 0 else { return nil }
        return pending
    }

    /// Sign-out / identity switch: a route the previous account invoked
    /// (above all a search query) must not open under the next account.
    static func clear() {
        pending = nil
        deliveredAt = nil
    }
}

private struct IntentInboxConsumer: ViewModifier {
    @Environment(AppEnvironment.self) private var app
    @Environment(\.scenePhase) private var scenePhase

    func body(content: Content) -> some View {
        content
            .onAppear(perform: consume)
            .onChange(of: scenePhase) { _, phase in if phase == .active { consume() } }
            .onReceive(NotificationCenter.default.publisher(for: ModulaIntentInbox.notification)) { _ in consume() }
    }

    private func consume() {
        guard app.gate.state == .ready, let route = ModulaIntentInbox.take() else { return }
        if case .module(let id, _) = route,
           !ModulaAppIntentBridge.canOpenModule(id: id, installed: app.catalogue.installedIDs, signedIn: app.auth.isSignedIn) {
            app.navigation.flash("Install that module to open it.", symbol: "shippingbox")
            return
        }
        app.openRouted(route)
    }
}

extension View {
    func modulaConsumesIntentRoutes() -> some View { modifier(IntentInboxConsumer()) }
}

// MARK: - More App Intents

@available(iOS 16.0, *)
struct OpenSavedIntent: AppIntent {
    static var title: LocalizedStringResource { "Open Saved" }
    static var description: IntentDescription { IntentDescription("Opens your saved posts in Modula.") }
    static var openAppWhenRun: Bool { true }
    static var authenticationPolicy: IntentAuthenticationPolicy { .requiresAuthentication }
    @MainActor func perform() async throws -> some IntentResult {
        ModulaIntentInbox.deliver(.saved(.root)); return .result()
    }
}

@available(iOS 16.0, *)
struct OpenDraftsIntent: AppIntent {
    static var title: LocalizedStringResource { "Open Drafts" }
    static var description: IntentDescription { IntentDescription("Opens your unfinished drafts in Modula.") }
    static var openAppWhenRun: Bool { true }
    static var authenticationPolicy: IntentAuthenticationPolicy { .requiresAuthentication }
    @MainActor func perform() async throws -> some IntentResult {
        ModulaIntentInbox.deliver(.drafts(.root)); return .result()
    }
}

@available(iOS 16.0, *)
struct OpenActivityIntent: AppIntent {
    static var title: LocalizedStringResource { "Open Activity" }
    static var description: IntentDescription { IntentDescription("Opens your Modula activity.") }
    static var openAppWhenRun: Bool { true }
    static var authenticationPolicy: IntentAuthenticationPolicy { .requiresAuthentication }
    @MainActor func perform() async throws -> some IntentResult {
        ModulaIntentInbox.deliver(.activity(.all)); return .result()
    }
}

@available(iOS 16.0, *)
struct OpenSettingsIntent: AppIntent {
    static var title: LocalizedStringResource { "Open Modula Settings" }
    static var description: IntentDescription { IntentDescription("Opens Modula Settings.") }
    static var openAppWhenRun: Bool { true }
    static var authenticationPolicy: IntentAuthenticationPolicy { .requiresAuthentication }
    @MainActor func perform() async throws -> some IntentResult {
        ModulaIntentInbox.deliver(.settings(.root)); return .result()
    }
}

// MARK: - iPad keyboard shortcuts

struct ModulaPolishKeyboardCommands: Commands {
    var environment: AppEnvironment

    var body: some Commands {
        // Find 247: every chord and title comes from the one registry,
        // and a chord under a registered context claim is not attached here.
        let active = ModulaKeyboardContextStore.shared.activeScopes
        CommandMenu("Go") {
            ForEach(Array(environment.navigation.visibleTabs.enumerated()), id: \.element) { index, tab in
                if let entry = ModulaShortcutRegistry.tab(index: index, title: tab.title) {
                    Button(entry.title) { go { environment.navigation.select(tab) } }
                        .modulaShortcut(entry, activeScopes: active)
                } else {
                    // Past the ninth tab there is no single-digit chord;
                    // the menu item stays, without one.
                    Button(tab.title) { go { environment.navigation.select(tab) } }
                }
            }
            Button(ModulaShortcutRegistry.profile.title) { go { environment.navigation.select(.profile) } }
                .modulaShortcut(ModulaShortcutRegistry.profile, activeScopes: active)
            Divider()
            Button(ModulaShortcutRegistry.scrollToTop.title) { go { ModulaTabReselect.post(environment.navigation.selectedTab) } }
                .modulaShortcut(ModulaShortcutRegistry.scrollToTop, activeScopes: active)
            Button(ModulaShortcutRegistry.saved.title) { go { environment.openRouted(.saved(.root)) } }
                .modulaShortcut(ModulaShortcutRegistry.saved, activeScopes: active)
            Button(ModulaShortcutRegistry.drafts.title) { go { environment.openRouted(.drafts(.root)) } }
                .modulaShortcut(ModulaShortcutRegistry.drafts, activeScopes: active)
            Button(ModulaShortcutRegistry.messages.title) { go { environment.openRouted(.messages(.inbox)) } }
                .modulaShortcut(ModulaShortcutRegistry.messages, activeScopes: active)
            Button(ModulaShortcutRegistry.settings.title) { go { environment.openRouted(.settings(.root)) } }
                .modulaShortcut(ModulaShortcutRegistry.settings, activeScopes: active)
            Button(ModulaShortcutRegistry.toggleSidebar.title) { go { environment.navigation.sidebarPresented.toggle() } }
                .modulaShortcut(ModulaShortcutRegistry.toggleSidebar, activeScopes: active)
        }
    }

    private func go(_ action: () -> Void) {
        guard environment.gate.state == .ready else { return }
        action()
        HapticEngine.shared.play(.navigation)
    }
}

// MARK: - Spotlight destinations

enum ModulaSpotlightDestinations {
    static let domain = "digital.modula.spotlight.destinations"
    static let entries: [(id: String, title: String, keywords: [String], route: AppRoute)] = [
        ("saved", "Saved", ["saved", "bookmarks"], .saved(.root)),
        ("collections", "Collections", ["collections", "boards"], .collections(.root)),
        ("drafts", "Drafts", ["drafts", "unfinished"], .drafts(.root)),
        ("messages", "Messages", ["messages", "dm", "inbox"], .messages(.inbox)),
        ("activity", "Activity", ["activity", "mentions", "notifications"], .activity(.all))
    ]

    static func refresh() {
        let items = entries.map { entry -> CSSearchableItem in
            let attributes = CSSearchableItemAttributeSet(contentType: .content)
            attributes.title = entry.title
            attributes.contentDescription = "Open \(entry.title) in Modula"
            attributes.keywords = ["modula"] + entry.keywords
            return CSSearchableItem(uniqueIdentifier: "destination:\(entry.id)", domainIdentifier: domain, attributeSet: attributes)
        }
        let index = CSSearchableIndex.default()
        index.deleteSearchableItems(withDomainIdentifiers: [domain]) { _ in index.indexSearchableItems(items) { _ in } }
    }

    static func route(for identifier: String) -> AppRoute? {
        guard identifier.hasPrefix("destination:") else { return nil }
        let id = String(identifier.dropFirst("destination:".count))
        return entries.first { $0.id == id }?.route
    }
}
