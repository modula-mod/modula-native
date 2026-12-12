import SwiftUI

/// Counts shown on the in-app tab bar (Activity, Drafts, Chats). Computed once
/// per render so the Activity feed is not walked once per tab.
struct ModulaTabBarCounts: Equatable, Sendable {
    var activity: Int
    var drafts: Int
    var chats: Int

    static let empty = ModulaTabBarCounts(activity: 0, drafts: 0, chats: 0)

    static func count(for tab: AppTab, activity: Int, drafts: Int, chats: Int) -> Int {
        switch tab {
        case .activity: activity
        case .drafts: drafts
        case .messages: chats
        default: 0
        }
    }

    func count(for tab: AppTab) -> Int {
        Self.count(for: tab, activity: activity, drafts: drafts, chats: chats)
    }

    @MainActor
    static func snapshot(app: AppEnvironment) -> Self {
        let state = app.activity.state(for: .all)
        let events = state.events
        let unread = state.unreadCount ?? events.filter { !$0.isRead }.count
        let mentions = events.reduce(into: 0) { if !$1.isRead && $1.kind.isMention { $0 += 1 } }
        return ModulaTabBarCounts(
            activity: ModulaFocusState.activityBadge(unread: unread, unreadMentions: mentions),
            drafts: app.drafts.posts.count + app.drafts.stories.count,
            chats: ModulaFocusState.chatsBadge(unread: app.messaging.accountUnreadCount ?? 0)
        )
    }
}

enum ModulaTabBarBadgeKind: Equatable, Sendable {
    case none
    case count(Int)
    case dot

    static func kind(count: Int, style: TabBadgeStyle) -> Self {
        guard count > 0 else { return .none }
        switch style {
        case .count: return .count(count)
        case .dot: return .dot
        case .off: return .none
        }
    }

    /// Pulse when a badge appears or the count goes up — not when it drops or is dismissed.
    static func shouldPulse(from old: Self, to new: Self) -> Bool {
        switch (old, new) {
        case (.none, .count), (.none, .dot), (.dot, .count):
            return true
        case (.count(let a), .count(let b)) where b > a:
            return true
        default:
            return false
        }
    }
}

/// Tab-bar badge that pops when the count increases. Frozen under Reduce Motion.
/// Reuses the shared `ModulaTabBadge` so there is still one badge component.
struct ModulaTabBarBadge: View {
    var kind: ModulaTabBarBadgeKind
    var selected = false

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var scale: CGFloat = 1

    var body: some View {
        Group {
            switch kind {
            case .none:
                EmptyView()
            case .count(let value):
                ModulaTabBadge(count: value, selected: selected)
            case .dot:
                ModulaTabBadge(showsNotificationDot: true, selected: selected)
            }
        }
        .scaleEffect(scale)
        .onChange(of: kind) { old, new in
            guard ModulaTabBarBadgeKind.shouldPulse(from: old, to: new) else { return }
            guard !ModulaEffectGate.reduceMotion(reduceMotion) else { return }
            scale = 1.22
            withAnimation(.spring(response: 0.32, dampingFraction: 0.55)) { scale = 1 }
        }
        .accessibilityHidden(kind == .none)
    }
}
