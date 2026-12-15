import ActivityKit
import Foundation

/// Find 31: the one Live Activity Modula ships, for the Board Focus timer.
///
/// This file is compiled into both the app and the ModulaLiveActivities
/// widget extension, so ActivityKit sees exactly the same type on both
/// sides. It deliberately carries nothing personal: a local Board widget
/// identifier (so two Focus widgets never share an activity) and the
/// timer's own dates. No identity, no chat or E2EE content, no Finance,
/// no module data ever reaches the Lock Screen through this type.
struct FocusLiveActivityAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        /// Full length of this Focus session, in seconds (1 to 120 minutes).
        var totalSeconds: TimeInterval
        /// When the running timer really ends. Nil while paused.
        var endsAt: Date?
        /// Exact remaining time while paused. Nil while running.
        var pausedRemaining: TimeInterval?
    }

    var widgetID: String
}
