import Foundation

/// Signed-out onboarding steps (after the landing). Not globally navigable URLs.
/// The notification primer is skipped when it isn't offerable (see `OnboardingView`).
enum OnboardingStep: Int, CaseIterable, Hashable, Sendable {
    /// What Modula is, in one breath.
    case intro = 1
    /// Name only ("Let's get to know you"). The age-range question that used
    /// to sit here was dropped (C-D1): its answer never left the device.
    case you
    /// Pick your first Moliboo (endowment effect: a companion you chose is one you care about).
    case moliboo
    /// Notification primer with a mock lock screen. Never on launch.
    case notifications
    /// Create an account or sign in.
    case finale

    var number: Int { rawValue }
    static var count: Int { allCases.count }

    var progressLabel: String { "\(number) / \(Self.count)" }
    var accessibilityProgress: String { "Step \(number) of \(Self.count)" }

    var title: String {
        switch self {
        case .intro: "Your digital world, your way"
        case .you: "Let’s get to know you"
        case .moliboo: "Pick your first Moliboo"
        case .notifications: "Stay in the loop"
        case .finale: "You’re all set"
        }
    }

    var body: String {
        switch self {
        case .intro: "One app built from modules: people, notes, tasks, music and more. Add only what you need."
        case .you: "Just the basics. It stays on this device until you create your account."
        case .moliboo: "Your Moliboo keeps you company across Modula. You can change it any time in Settings."
        case .notifications: "Don’t miss out on what your friends are up to."
        case .finale: "Create your account to save your world, or sign in if you already have one."
        }
    }

    var points: [(symbol: String, title: String)] {
        switch self {
        case .intro:
            [("square.stack.3d.up", "Modular by design"), ("person.2", "Social and productive"), ("lock.shield", "You’re in control")]
        default:
            []
        }
    }

    var next: OnboardingStep? {
        OnboardingStep(rawValue: rawValue + 1)
    }
}

/// Answers collected during onboarding. There is no backend route for them, so
/// they stay on this device (UserDefaults). The name pre-fills Create Account.
///
/// C-D1: the age-range and "where did you hear about us" questions were
/// removed. Their answers were stored only in UserDefaults — no server call,
/// no consumer — while the source step's copy claimed "It helps us reach
/// more people like you", a purpose nothing fulfilled. Asking only what is
/// actually used is the honest default; if attribution is ever wired to a
/// real destination, the questions can return with copy that is true.
/// Stored answers saved by older builds still decode: unknown keys are
/// ignored, and the dropped fields are simply gone.
struct OnboardingAnswers: Codable, Equatable, Sendable {
    var name: String?

    private static let key = "onboarding.answers.v1"

    static func load(_ defaults: UserDefaults = .standard) -> OnboardingAnswers {
        guard let data = defaults.data(forKey: key),
              let answers = try? JSONDecoder().decode(OnboardingAnswers.self, from: data) else { return OnboardingAnswers() }
        return answers
    }

    func save(_ defaults: UserDefaults = .standard) {
        if let data = try? JSONEncoder().encode(self) { defaults.set(data, forKey: Self.key) }
    }
}
