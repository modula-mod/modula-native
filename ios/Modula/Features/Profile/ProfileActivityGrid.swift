import SwiftUI

// Round 43: a posting-activity heatmap on profiles.
// Twelve weeks of days, one square per day, filled in the accent colour by how many posts went out
// that day — from the posts already loaded for the profile (no new endpoint). Shown once there are
// at least three posts in the window. Tapping a day says how many posts were made.

enum ProfileActivity {
    static let weeks = 12

    struct Grid: Equatable, Sendable {
        /// Column-major: weeks × 7 days, oldest first. Each value is a post count.
        let counts: [[Int]]
        let total: Int
        let maxPerDay: Int
        let activeDays: Int
        let start: Date

        /// Bounds-safe cell lookup (0 outside the grid).
        func count(week: Int, day: Int) -> Int {
            guard counts.indices.contains(week), counts[week].indices.contains(day) else { return 0 }
            return counts[week][day]
        }

        /// Find 904: one ordered total per drawn week, for the truthful
        /// accessibility representation. Derived only from the same counts.
        var weekTotals: [Int] { counts.map { $0.reduce(0, +) } }
    }

    /// Builds the grid for the window ending today (the current week is the last column).
    static func build(dates: [Date], now: Date = .now, calendar: Calendar = .current) -> Grid {
        let today = calendar.startOfDay(for: now)
        let weekday = calendar.component(.weekday, from: today)
        let offset = (weekday - calendar.firstWeekday + 7) % 7
        let thisWeekStart = calendar.date(byAdding: .day, value: -offset, to: today) ?? today
        let start = calendar.date(byAdding: .day, value: -7 * (weeks - 1), to: thisWeekStart) ?? thisWeekStart
        var counts = Array(repeating: Array(repeating: 0, count: 7), count: weeks)
        var total = 0
        for date in dates {
            let day = calendar.startOfDay(for: date)
            guard day >= start, day <= today,
                  let index = calendar.dateComponents([.day], from: start, to: day).day,
                  index >= 0, index < weeks * 7 else { continue }
            counts[index / 7][index % 7] += 1
            total += 1
        }
        let flat = counts.flatMap { $0 }
        return Grid(counts: counts, total: total, maxPerDay: flat.max() ?? 0, activeDays: flat.filter { $0 > 0 }.count, start: start)
    }

    /// 0…4 intensity bucket for a day's count.
    static func level(_ count: Int, max: Int) -> Int {
        guard count > 0, max > 0 else { return 0 }
        return min(4, Int((Double(count) / Double(max) * 4).rounded(.up)))
    }

    /// Speed: the grid is memoised per profile and post list (ids + dates), so scrolling the
    /// profile doesn't regroup every post on every body pass.
    @MainActor private static var memo: [String: (signature: Int, grid: Grid)] = [:]

    @MainActor
    static func grid(for profileID: String, posts: [(id: String, createdAt: Date)], now: Date = .now) -> Grid {
        // Round 46 speed: a cheap signature (day, count, first and last post) instead of hashing every post.
        var hasher = Hasher()
        hasher.combine(Calendar.current.startOfDay(for: now))
        hasher.combine(posts.count)
        hasher.combine(posts.first?.id)
        hasher.combine(posts.first?.createdAt)
        hasher.combine(posts.last?.id)
        hasher.combine(posts.last?.createdAt)
        let signature = hasher.finalize()
        if let hit = memo[profileID], hit.signature == signature { return hit.grid }
        let grid = build(dates: posts.map(\.createdAt), now: now)
        if memo.count > 24 { memo.removeAll() }
        memo[profileID] = (signature, grid)
        return grid
    }
}

struct ProfileActivityGridView: View {
    let grid: ProfileActivity.Grid
    @Environment(AppEnvironment.self) private var app
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var selected: (week: Int, day: Int)?
    @State private var shown = false

    private var accent: Color { app.appearance.liveAccent }

    var body: some View {
        VStack(alignment: .leading, spacing: ModulaSpacing.sm) {
            ModulaSectionHeader(
                title: "Posting activity",
                subtitle: subtitle,
                symbol: "square.grid.3x3.fill",
                style: .compact
            )
            // Flexible square cells share the whole card width.
            // The old 22 pt cap left the grid left-aligned in a
            // wider card with dead space beside it (2026-12-15).
            HStack(alignment: .top, spacing: 4) {
                ForEach(0..<ProfileActivity.weeks, id: \.self) { week in
                    VStack(spacing: 4) {
                        ForEach(0..<7, id: \.self) { day in
                            cell(week: week, day: day)
                        }
                    }
                    .frame(maxWidth: .infinity)
                }
            }
            HStack(spacing: 6) {
                Text(selectedText ?? "Less")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .contentTransition(.opacity)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 8)
                if selectedText == nil {
                    ForEach(0..<5, id: \.self) { level in
                        RoundedRectangle(cornerRadius: 3, style: .continuous)
                            .fill(fill(level))
                            .frame(width: 10, height: 10)
                    }
                    Text("More").font(.caption).foregroundStyle(.secondary)
                }
            }
            .accessibilityHidden(selectedText == nil)
        }
        .padding(ModulaSpacing.md)
        .modulaGlass(in: RoundedRectangle(cornerRadius: ModulaRadius.card, style: .continuous), interactive: false)
        .onAppear {
            guard !shown else { return }
            withAnimation(reduceMotion ? nil : .smooth(duration: 0.6)) { shown = true }
        }
        // Find 904: the drawing borrows ordered text records on the same
        // counts, instead of one combined label that hid when activity
        // happened. Twelve week totals, never 84 day cells to swipe past.
        .accessibilityRepresentation {
            VStack(alignment: .leading) {
                Text("Posting activity: \(grid.total) posts on \(grid.activeDays) days in the last \(ProfileActivity.weeks) weeks")
                ForEach(Array(grid.weekTotals.enumerated()), id: \.offset) { week, total in
                    Text(weekLabel(week: week, total: total))
                }
            }
        }
        .accessibilityIdentifier("profile.activityGrid")
    }

    private func weekLabel(week: Int, total: Int) -> String {
        let start = Calendar.current.date(byAdding: .day, value: week * 7, to: grid.start) ?? grid.start
        let day = start.formatted(.dateTime.day().month(.abbreviated))
        return "Week of \(day): \(total) post\(total == 1 ? "" : "s")"
    }

    private var subtitle: String {
        // Window first: this is the loaded posts inside twelve
        // weeks, never the header's all-time count.
        "Last \(ProfileActivity.weeks) weeks · \(grid.total) post\(grid.total == 1 ? "" : "s") · \(grid.activeDays) active day\(grid.activeDays == 1 ? "" : "s")"
    }

    private var selectedText: String? {
        guard let selected else { return nil }
        let count = grid.count(week: selected.week, day: selected.day)
        let date = Calendar.current.date(byAdding: .day, value: selected.week * 7 + selected.day, to: grid.start) ?? grid.start
        let day = date.formatted(.dateTime.weekday(.wide).day().month(.abbreviated))
        return count == 0 ? "No posts on \(day)" : "\(count) post\(count == 1 ? "" : "s") on \(day)"
    }

    private func fill(_ level: Int) -> Color {
        level == 0 ? Color.primary.opacity(0.08) : accent.opacity(0.25 + 0.25 * Double(level - 1))
    }

    private func cell(week: Int, day: Int) -> some View {
        let count = grid.count(week: week, day: day)
        let isFuture = (Calendar.current.date(byAdding: .day, value: week * 7 + day, to: grid.start) ?? grid.start) > .now
        let isSelected = selected?.week == week && selected?.day == day
        return RoundedRectangle(cornerRadius: 4, style: .continuous)
            .fill(isFuture ? Color.clear : fill(shown ? ProfileActivity.level(count, max: grid.maxPerDay) : 0))
            .overlay {
                if isSelected {
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .strokeBorder(Color.primary, lineWidth: 1.5)
                }
            }
            .aspectRatio(1, contentMode: .fit)
            .contentShape(Rectangle())
            .onTapGesture {
                guard !isFuture else { return }
                HapticEngine.shared.play(.selection)
                if isSelected {
                    selected = nil
                } else {
                    selected = (week: week, day: day)
                }
            }
    }
}
