import ActivityKit
import Foundation

/// Find 31 — Live Activities for bounded tasks only.
///
/// The Board Focus timer is the one task in Modula today that honestly
/// earns a Live Activity: the person starts it, it has a defined length
/// (1 to 120 minutes since find 465, far inside Apple's eight-hour bound), its state
/// is real and local, and it ends. Calls already have CallKit's system
/// UI, uploads are short and foreground, module installs have no real
/// download progress feed yet, and there is no Forge build or game
/// challenge clock — so none of those get an activity rather than a
/// dressed-up guess. There is no permanent Moliboo billboard.
///
/// Rules kept here:
/// - An activity is created only by the person's explicit Start/Resume
///   tap, and only while iOS says Live Activities are enabled for Modula.
///   Reconciling (view appearing, length changing, the clock running out)
///   can update or end an existing activity, never resurrect one the
///   person dismissed from the Lock Screen.
/// - Running state is the real end date, so the system counts down without
///   the app waking up; the stale date is that same end date, so a session
///   that finishes while Modula is closed reads as finished, not as a
///   timer frozen at a wrong value.
/// - Pause updates the exact remaining time; reset, finishing, removing
///   the widget, resetting the Board and changing account all end it.
enum FocusLiveActivityPlan: Equatable, Sendable {
    case running(endsAt: Date, total: TimeInterval)
    case paused(remaining: TimeInterval, total: TimeInterval)
    case ended

    /// Apple's bound: a Live Activity may stay active for up to eight hours.
    static let maximumDuration: TimeInterval = 8 * 60 * 60

    static func make(started: Date?, elapsed: TimeInterval, length: TimeInterval, now: Date) -> FocusLiveActivityPlan {
        guard length > 0, length <= maximumDuration else { return .ended }
        let used = max(0, elapsed)
        if let started {
            let endsAt = started.addingTimeInterval(length - used)
            guard endsAt > now, endsAt.timeIntervalSince(now) <= maximumDuration else { return .ended }
            return .running(endsAt: endsAt, total: length)
        }
        guard used > 0, used < length else { return .ended }
        return .paused(remaining: length - used, total: length)
    }
}

@MainActor
enum FocusLiveActivityController {

    /// Brings this widget's activity in line with the timer's real state.
    /// `createIfMissing` is true only for the explicit Start/Resume tap.
    static func sync(widgetID: String, state: BoardStopwatchState, length: TimeInterval,
                     createIfMissing: Bool, now: Date = Date()) {
        let existing = Activity<FocusLiveActivityAttributes>.activities
            .filter { $0.attributes.widgetID == widgetID }
        switch FocusLiveActivityPlan.make(started: state.started, elapsed: state.elapsed, length: length, now: now) {
        case .ended:
            end(existing)
        case .running(let endsAt, let total):
            let content = ActivityContent(
                state: FocusLiveActivityAttributes.ContentState(totalSeconds: total, endsAt: endsAt, pausedRemaining: nil),
                staleDate: endsAt)
            if let activity = existing.first {
                end(Array(existing.dropFirst()))
                update(id: activity.id, content: content)
            } else if createIfMissing, ActivityAuthorizationInfo().areActivitiesEnabled {
                // Foreground-only by construction (a tap in the Board), no
                // push type: the end date is known, so no server update
                // budget is spent on a local timer.
                _ = try? Activity.request(
                    attributes: FocusLiveActivityAttributes(widgetID: widgetID),
                    content: content,
                    pushType: nil)
            }
        case .paused(let remaining, let total):
            // A pause never creates an activity: if the person dismissed
            // it, pausing in the app must not bring it back.
            guard let activity = existing.first else { return }
            end(Array(existing.dropFirst()))
            let content = ActivityContent(
                state: FocusLiveActivityAttributes.ContentState(totalSeconds: total, endsAt: nil, pausedRemaining: remaining),
                staleDate: nil)
            update(id: activity.id, content: content)
        }
    }

    static func end(widgetID: String) {
        end(Activity<FocusLiveActivityAttributes>.activities
            .filter { $0.attributes.widgetID == widgetID })
    }

    /// Board reset and the account-change purge both come through here, so
    /// one identity's timer can never sit on the Lock Screen for the next.
    static func endAll() {
        end(Activity<FocusLiveActivityAttributes>.activities)
    }

    // Activity is not Sendable, so only its identifier crosses into the
    // detached task and the activity is looked up again there.
    private static func update(id: String, content: ActivityContent<FocusLiveActivityAttributes.ContentState>) {
        Task.detached {
            for activity in Activity<FocusLiveActivityAttributes>.activities where activity.id == id {
                await activity.update(content)
            }
        }
    }

    private static func end(_ activities: [Activity<FocusLiveActivityAttributes>]) {
        let ids = Set(activities.map(\.id))
        guard !ids.isEmpty else { return }
        Task.detached {
            for activity in Activity<FocusLiveActivityAttributes>.activities where ids.contains(activity.id) {
                await activity.end(nil, dismissalPolicy: .immediate)
            }
        }
    }
}
