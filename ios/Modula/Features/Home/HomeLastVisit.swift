import SwiftUI
import UIKit

// Round 42: "Since your last visit" in the Home feed.
// When you come back, a glass divider sits between the posts that are new since you last left the
// app and the ones you could already have seen. On device: one timestamp in UserDefaults, written
// when the app goes to the background.

enum HomeLastVisit {
    static let key = "home.lastVisit.leftAt"

    /// Installs the background observer once (first read), so the stamp is kept up to date without
    /// any per-frame or per-row work. Round 46: main-actor state instead of a nonisolated global.
    @MainActor private static var observer: NSObjectProtocol?

    @MainActor
    static func installObserverIfNeeded() {
        guard observer == nil else { return }
        observer = NotificationCenter.default.addObserver(
            forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main
        ) { _ in
            UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: HomeLastVisit.key)
        }
    }

    /// When you last left the app (nil on first launch or after 14 days: too old to be useful).
    @MainActor
    static func previous(defaults: UserDefaults = .standard, now: Date = .now) -> Date? {
        installObserverIfNeeded()
        let stamp = defaults.double(forKey: key)
        guard stamp > 0 else { return nil }
        let date = Date(timeIntervalSince1970: stamp)
        guard now.timeIntervalSince(date) < 14 * 86_400 else { return nil }
        return date
    }

    /// The first post that is at or before the cutoff, but only when at least one newer post sits
    /// above it (otherwise there is nothing "new" to separate). Posts are in feed order.
    static func dividerID<ID>(in posts: [(id: ID, createdAt: Date)], cutoff: Date?) -> ID? {
        guard let cutoff, let first = posts.first, first.createdAt > cutoff else { return nil }
        return posts.first(where: { $0.createdAt <= cutoff })?.id
    }

    /// Round 46 speed: one formatter, not one per divider render.
    @MainActor private static let relativeFormatter: RelativeDateTimeFormatter = {
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .short
        return formatter
    }()

    @MainActor
    static func detail(since cutoff: Date, now: Date = .now) -> String {
        relativeFormatter.localizedString(for: cutoff, relativeTo: now)
    }
}

/// The divider row itself: the shared ModulaLabeledDivider with the feed's side insets.
struct HomeLastVisitDivider: View {
    let since: Date

    var body: some View {
        ModulaLabeledDivider(
            title: "Since your last visit",
            symbol: "clock.arrow.circlepath",
            detail: HomeLastVisit.detail(since: since),
            accessibilityText: "Posts above are new since your last visit"
        )
        .padding(.horizontal, ModulaLayout.contentInset)
        .padding(.vertical, ModulaSpacing.xs)
        .accessibilityIdentifier("home.lastVisitDivider")
    }
}
