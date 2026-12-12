import ActivityKit
import SwiftUI
import WidgetKit

/// Find 31: Modula's widget extension exists for one thing — the Board
/// Focus timer's Live Activity. There are no Home Screen widgets here yet,
/// so Settings still says widgets are not available, and no other activity
/// type is declared until a real bounded task can drive it.
///
/// Every presentation shows one key value (the time left, or that the
/// session finished), links to the Board the timer lives on, and carries
/// nothing personal. There is no animation of our own to reduce: the only
/// motion is the system's own countdown, which honours the person's
/// system settings. Pause and reset stay in the app, one tap away, rather
/// than as Lock Screen buttons that would need an app-group write path.
@main
struct ModulaLiveActivitiesBundle: WidgetBundle {
    var body: some Widget {
        FocusLiveActivityWidget()
    }
}

struct FocusLiveActivityWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: FocusLiveActivityAttributes.self) { context in
            FocusLockScreenView(state: context.state, isStale: context.isStale)
                .activityBackgroundTint(Color.black.opacity(0.88))
                .activitySystemActionForegroundColor(.white)
                .widgetURL(FocusActivityLink.board)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Label("Focus", systemImage: "timer")
                        .font(.headline)
                        .foregroundStyle(.white)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    FocusTimeText(state: context.state, isStale: context.isStale)
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(.white)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    FocusProgress(state: context.state, isStale: context.isStale)
                }
            } compactLeading: {
                Image(systemName: "timer")
                    .foregroundStyle(.white)
                    .accessibilityLabel("Focus timer")
            } compactTrailing: {
                FocusTimeText(state: context.state, isStale: context.isStale)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white)
                    .frame(maxWidth: 52)
            } minimal: {
                Image(systemName: context.isStale ? "checkmark.circle.fill" : "timer")
                    .foregroundStyle(.white)
                    .accessibilityLabel(context.isStale ? "Focus finished" : "Focus timer")
            }
            .widgetURL(FocusActivityLink.board)
            .keylineTint(.white)
        }
    }
}

enum FocusActivityLink {
    /// The Board route the app's own parser already accepts
    /// (`modula://board`); the timer widget lives there.
    static let board = URL(string: "modula://board")
}

struct FocusLockScreenView: View {
    let state: FocusLiveActivityAttributes.ContentState
    let isStale: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Label("Focus", systemImage: "timer")
                    .font(.headline)
                Spacer(minLength: 12)
                FocusTimeText(state: state, isStale: isStale)
                    .font(.title2.weight(.semibold))
            }
            FocusProgress(state: state, isStale: isStale)
            Text(caption)
                .font(.caption)
                .foregroundStyle(.white.opacity(0.72))
        }
        .foregroundStyle(.white)
        .padding(16)
    }

    private var caption: String {
        if isStale { return "Finished. Open Modula to start another." }
        if state.pausedRemaining != nil { return "Paused. Open Modula to resume." }
        return "Stay with it."
    }
}

/// The one key value. Running uses the system's timer text against the
/// real end date, so it stays true while Modula is closed; paused shows
/// the exact remaining time; stale (the end date has passed) says so
/// instead of freezing at 0:00.
struct FocusTimeText: View {
    let state: FocusLiveActivityAttributes.ContentState
    let isStale: Bool

    var body: some View {
        Group {
            if isStale {
                Text("Done")
            } else if let endsAt = state.endsAt {
                Text(timerInterval: endsAt.addingTimeInterval(-state.totalSeconds)...endsAt,
                     countsDown: true)
            } else {
                Text(Self.format(state.pausedRemaining ?? 0))
            }
        }
        .monospacedDigit()
        .lineLimit(1)
        .minimumScaleFactor(0.7)
    }

    static func format(_ interval: TimeInterval) -> String {
        let seconds = max(0, Int(interval.rounded(.up)))
        return String(format: "%d:%02d", seconds / 60, seconds % 60)
    }
}

struct FocusProgress: View {
    let state: FocusLiveActivityAttributes.ContentState
    let isStale: Bool

    var body: some View {
        Group {
            if isStale {
                ProgressView(value: 1)
            } else if let endsAt = state.endsAt {
                ProgressView(timerInterval: endsAt.addingTimeInterval(-state.totalSeconds)...endsAt,
                             countsDown: false) {
                    EmptyView()
                } currentValueLabel: {
                    EmptyView()
                }
            } else {
                ProgressView(value: pausedFraction)
            }
        }
        .tint(.white)
        .accessibilityHidden(true)
    }

    private var pausedFraction: Double {
        guard state.totalSeconds > 0 else { return 0 }
        let used = state.totalSeconds - (state.pausedRemaining ?? state.totalSeconds)
        return min(1, max(0, used / state.totalSeconds))
    }
}
