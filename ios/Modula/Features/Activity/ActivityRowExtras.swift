import SwiftUI

// Round 34: Activity rows.
// - Unread rows sit on a soft wash (on top of the dot) so new items read at a glance.
// - Long mention/comment previews no longer cut off at three lines: "More" expands them in place.
// - Long-press a row with a preview for "Copy Text".
// - Speed: the timeline's bucketing + clustering is memoised per (events, new IDs, day), so expanding
//   a row, folding a section or a busy spinner no longer re-clusters the whole feed.

@MainActor
enum ActivitySectionsCache {
    typealias Sections = [(section: ActivityTimelineSection, clusters: [ActivityCluster])]
    private static var last: (events: [ActivityEvent], newIDs: Set<ActivityEventID>, day: Date, value: Sections)?
    private(set) static var builds = 0

    static func sections(events: [ActivityEvent], newIDs: Set<ActivityEventID>, now: Date = Date(), build: () -> Sections) -> Sections {
        let day = Calendar.current.startOfDay(for: now)
        if let last, last.day == day, last.newIDs == newIDs, last.events == events { return last.value }
        let value = build()
        builds += 1
        last = (events, newIDs, day, value)
        return value
    }

    static func reset() { last = nil }
}

/// Round 49: the grouped-by-type view's buckets, memoised per events array (main actor only).
@MainActor
enum ActivityTypeGroupsCache {
    private static var last: (events: [ActivityEvent], value: [ActivityTypeGroup])?
    private(set) static var builds = 0

    static func groups(events: [ActivityEvent], build: () -> [ActivityTypeGroup]) -> [ActivityTypeGroup] {
        if let last, last.events == events { return last.value }
        let value = build()
        builds += 1
        last = (events, value)
        return value
    }

    static func reset() { last = nil }
}

enum ActivityPreviewLength {
    static let collapsedLines = 3
    /// Rough "would wrap past three lines" check without measuring.
    static func isLong(_ text: String) -> Bool {
        text.count > 140 || text.split(separator: "\n", omittingEmptySubsequences: false).count > collapsedLines
    }
}

/// Mention / comment preview bubble with in-place "More" / "Less".
struct ActivityPreviewText: View {
    let text: String
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var expanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(text)
                .font(.subheadline)
                .foregroundStyle(Color.primary.opacity(0.88))
                .lineLimit(expanded ? nil : ActivityPreviewLength.collapsedLines)
                .fixedSize(horizontal: false, vertical: true)
            if ActivityPreviewLength.isLong(text) {
                Button(expanded ? "Less" : "More") {
                    withAnimation(reduceMotion ? nil : .snappy(duration: 0.25)) { expanded.toggle() }
                    HapticEngine.shared.play(.selection)
                }
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.primary)
                .buttonStyle(.plain)
                .accessibilityIdentifier("activity.preview.more")
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.primary.opacity(0.05)))
    }
}

/// Soft wash behind an unread row (extends a little past the row edges).
struct ActivityUnreadWash: View {
    var body: some View {
        RoundedRectangle(cornerRadius: 18, style: .continuous)
            .fill(Color.primary.opacity(0.045))
            .padding(.horizontal, -10)
            .padding(.vertical, 2)
            .accessibilityHidden(true)
    }
}
