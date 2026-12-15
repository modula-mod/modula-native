import Foundation

/// Executes typed command actions through NavigationCoordinator. No arbitrary code paths.
@MainActor
enum CommandExecutor {
    enum Outcome: Equatable {
        case executed
        case requiresSignIn(AppRoute)
        case unavailable
        case unsupported
    }

    static func execute(
        _ command: ModulaCommand,
        navigation: NavigationCoordinator,
        signedIn: Bool,
        ownIdentity: SharePayload? = nil,
        beforeOpeningRoute: () -> Void = {},
        present: (AppPresentation) -> Void
    ) -> Outcome {
        switch command.availability {
        case .unavailable:
            return .unavailable
        case .requiresSignIn where !signedIn:
            return .requiresSignIn(routeForSignInReturn(command.action) ?? .command)
        case .developerOnly, .available, .requiresSignIn:
            break
        }
        return perform(command.action, navigation: navigation, ownIdentity: ownIdentity,
                       beforeOpeningRoute: beforeOpeningRoute, present: present)
    }

    /// `beforeOpeningRoute` runs only for a route destination, just
    /// before it opens, never for a presentation or an unsupported
    /// action: a pushed Command Centre takes itself off the stack
    /// there, while a sheet it presents leaves it underneath and an
    /// action that cannot run leaves it on screen.
    static func perform(
        _ action: CommandAction,
        navigation: NavigationCoordinator,
        ownIdentity: SharePayload? = nil,
        beforeOpeningRoute: () -> Void = {},
        present: (AppPresentation) -> Void
    ) -> Outcome {
        enum Destination {
            case route(AppRoute)
            case presentation(AppPresentation)
        }
        let destination: Destination
        switch action {
        case .routeOpen(let route):
            destination = .route(route)
        case .moduleOpen(let moduleID, let localPath):
            // Native ModuleHost only — never grants shell privileges to module code.
            destination = .route(.module(moduleID, localPath: localPath))
        case .composeStart(let route):
            destination = .presentation(.composer(route))
        case .searchStart(let query):
            destination = .route(.search(.root(query)))
        case .shareStart(let ref):
            destination = .presentation(.universalShare(SharePayload.from(ref, ownIdentity: ownIdentity)))
        case .settingsOpen(let route):
            destination = .route(.settings(route))
        case .collectionOpen(let id):
            destination = .route(id.map { .collections(.collection($0)) } ?? .collections(.root))
        case .createPicker:
            destination = .presentation(.createPicker)
        case .presentCommand:
            destination = .presentation(.commandCenter)
        case .presentIntelligenceChat:
            destination = .presentation(.intelligenceChat)
        case .functionInvoke:
            // Reserved for future module action architecture. Disabled in N4D.
            return .unsupported
        }
        switch destination {
        case .route(let route):
            beforeOpeningRoute()
            // Every route a command opens waits out a sheet that is up
            // (Create picker -> Story/In-Mail/Message pushed underneath
            // it and ghosted); with no sheet this opens immediately.
            navigation.openWhenPresentationClears(route)
        case .presentation(let presentation):
            present(presentation)
        }
        return .executed
    }

    private static func routeForSignInReturn(_ action: CommandAction) -> AppRoute? {
        switch action {
        case .routeOpen(let route): route
        case .composeStart(let route): .compose(route)
        case .settingsOpen(let route): .settings(route)
        case .moduleOpen(let id, let path): .module(id, localPath: path)
        case .searchStart(let q): .search(.root(q))
        case .collectionOpen(let id):
            id.map { .collections(.collection($0)) } ?? .collections(.root)
        default: .command
        }
    }
}
