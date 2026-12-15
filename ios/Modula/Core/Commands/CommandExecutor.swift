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
        return perform(command.action, navigation: navigation, ownIdentity: ownIdentity, present: present)
    }

    static func perform(
        _ action: CommandAction,
        navigation: NavigationCoordinator,
        ownIdentity: SharePayload? = nil,
        present: (AppPresentation) -> Void
    ) -> Outcome {
        switch action {
        case .routeOpen(let route):
            // Every route a command opens waits out a sheet that is up
            // (Create picker -> Story/In-Mail/Message pushed underneath
            // it and ghosted); with no sheet this opens immediately.
            navigation.openWhenPresentationClears(route)
            return .executed
        case .moduleOpen(let moduleID, let localPath):
            // Native ModuleHost only — never grants shell privileges to module code.
            navigation.openWhenPresentationClears(.module(moduleID, localPath: localPath))
            return .executed
        case .composeStart(let route):
            present(.composer(route))
            return .executed
        case .searchStart(let query):
            navigation.openWhenPresentationClears(.search(.root(query)))
            return .executed
        case .shareStart(let ref):
            present(.universalShare(SharePayload.from(ref, ownIdentity: ownIdentity)))
            return .executed
        case .settingsOpen(let route):
            navigation.openWhenPresentationClears(.settings(route))
            return .executed
        case .collectionOpen(let id):
            if let id {
                navigation.openWhenPresentationClears(.collections(.collection(id)))
            } else {
                navigation.openWhenPresentationClears(.collections(.root))
            }
            return .executed
        case .createPicker:
            present(.createPicker)
            return .executed
        case .presentCommand:
            present(.commandCenter)
            return .executed
        case .presentIntelligenceChat:
            present(.intelligenceChat)
            return .executed
        case .functionInvoke:
            // Reserved for future module action architecture. Disabled in N4D.
            return .unsupported
        }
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
