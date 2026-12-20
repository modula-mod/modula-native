import SwiftUI

// Round 40: two new Board widgets, both on device (no permissions, no server).
// - Month: a mini calendar for this month with today ringed in the accent colour.
// - Weekend: how far through the working week you are and how long until the weekend.

// MARK: - Month

enum BoardMonth {
    struct Cell: Hashable, Sendable {
        let day: Int?      // nil = padding before the 1st
        let isToday: Bool
        let isWeekend: Bool
    }

    struct Grid: Sendable {
        let title: String
        let weekdaySymbols: [String]
        let cells: [Cell]
        var weeks: Int { cells.count / 7 }
    }

    /// Speed: the grid depends only on the day, so it is built once per day and shared by every
    /// Month tile (and every size of it), instead of re-running Calendar maths on each body pass.
    @MainActor private static var cache: (key: String, grid: Grid)?

    @MainActor
    static func grid(for date: Date, calendar: Calendar = .current) -> Grid {
        let comps = calendar.dateComponents([.year, .month, .day], from: date)
        let key = "\(comps.year ?? 0)-\(comps.month ?? 0)-\(comps.day ?? 0)-\(calendar.firstWeekday)"
        if let cache, cache.key == key { return cache.grid }
        let grid = build(for: date, calendar: calendar)
        cache = (key, grid)
        return grid
    }

    static func build(for date: Date, calendar: Calendar = .current) -> Grid {
        let start = calendar.dateInterval(of: .month, for: date)?.start ?? date
        let days = calendar.range(of: .day, in: .month, for: start)?.count ?? 30
        let firstWeekday = calendar.component(.weekday, from: start)
        let lead = (firstWeekday - calendar.firstWeekday + 7) % 7
        let today = calendar.component(.day, from: date)
        var cells: [Cell] = Array(repeating: Cell(day: nil, isToday: false, isWeekend: false), count: lead)
        for day in 1...days {
            let weekdayIndex = (lead + day - 1) % 7
            let weekday = (weekdayIndex + calendar.firstWeekday - 1) % 7 + 1
            cells.append(Cell(day: day, isToday: day == today, isWeekend: weekday == 1 || weekday == 7))
        }
        while cells.count % 7 != 0 { cells.append(Cell(day: nil, isToday: false, isWeekend: false)) }
        let symbols = calendar.veryShortStandaloneWeekdaySymbols
        let ordered = (0..<7).map { symbols[($0 + calendar.firstWeekday - 1) % 7] }
        return Grid(title: BoardMonthFormatterCache.title(for: start, calendar: calendar), weekdaySymbols: ordered, cells: cells)
    }
}

/// Speed: the month grid rebuilt an ICU-backed `DateFormatter` and
/// re-applied its localised template on every render. One shared
/// formatter; only its calendar is reassigned per call.
private enum BoardMonthFormatterCache {
    nonisolated(unsafe) static let month: DateFormatter = {
        let formatter = DateFormatter()
        formatter.setLocalizedDateFormatFromTemplate("MMMM")
        return formatter
    }()

    static func title(for date: Date, calendar: Calendar) -> String {
        month.calendar = calendar
        return month.string(from: date)
    }
}

struct BoardMonthFace: View {
    let size: BoardWidgetSize
    @Environment(AppEnvironment.self) private var app: AppEnvironment?

    private var accent: Color { app?.appearance.liveAccent ?? .accentColor }
    private var family: BoardFamily { BoardFamily(size) }

    var body: some View {
        // The date only changes at midnight; a 15-minute tick keeps it right without per-second work.
        TimelineView(.periodic(from: .now, by: 900)) { context in
            let grid = BoardMonth.grid(for: context.date)
            let day = Calendar.current.component(.day, from: context.date)
            Group {
                switch family {
                case .inline:
                    HStack(spacing: 10) {
                        Image(systemName: "calendar").font(.system(size: 14, weight: .bold)).foregroundStyle(accent)
                        Text(context.date, format: .dateTime.weekday(.wide).day().month(.wide))
                            .font(.system(size: 15, weight: .semibold))
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 20)
                case .round:
                    VStack(spacing: 0) {
                        Text(context.date, format: .dateTime.weekday(.abbreviated))
                            .font(.system(size: 12, weight: .bold)).foregroundStyle(accent).textCase(.uppercase)
                        Text(verbatim: "\(day)").font(.system(size: 30, weight: .bold, design: .rounded)).monospacedDigit()
                    }
                case .square:
                    VStack(alignment: .leading, spacing: 2) {
                        Text(context.date, format: .dateTime.weekday(.wide))
                            .font(.system(size: 13, weight: .bold)).foregroundStyle(accent).textCase(.uppercase)
                            .fixedSize(horizontal: false, vertical: true)
                        Text(verbatim: "\(day)").font(.system(size: 44, weight: .bold, design: .rounded)).monospacedDigit()
                        Spacer(minLength: 0)
                        Text(grid.title).font(.system(size: 13, weight: .semibold)).foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(BoardMetrics.padding)
                default:
                    VStack(alignment: .leading, spacing: 6) {
                        BoardFaceHeader(title: grid.title, symbol: "calendar")
                        if family == .wide {
                            Spacer(minLength: 0)
                            weekStrip(grid)
                        } else {
                            monthGrid(grid)
                        }
                    }
                    .padding(BoardMetrics.padding)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(context.date, format: .dateTime.weekday(.wide).day().month(.wide).year()))
        }
    }

    @ViewBuilder
    private func monthGrid(_ grid: BoardMonth.Grid) -> some View {
        let columns = Array(repeating: GridItem(.flexible(), spacing: 2), count: 7)
        let font: CGFloat = 12
        LazyVGrid(columns: columns, spacing: 4) {
            ForEach(Array(grid.weekdaySymbols.enumerated()), id: \.offset) { _, symbol in
                Text(symbol).font(.system(size: font - 1, weight: .bold)).foregroundStyle(.secondary)
            }
            ForEach(Array(grid.cells.enumerated()), id: \.offset) { _, cell in
                if let d = cell.day {
                    Text(verbatim: "\(d)")
                        .font(.system(size: font, weight: cell.isToday ? .bold : .medium, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(cell.isToday ? Color.white : (cell.isWeekend ? Color.secondary : Color.primary))
                        .frame(width: font * 1.9, height: font * 1.9)
                        .background { if cell.isToday { Circle().fill(accent) } }
                } else {
                    Color.clear.frame(height: font * 1.9)
                }
            }
        }
    }
}

extension BoardMonthFace {
    /// Wide tile: just this week, one column per day, today filled with the accent.
    fileprivate func weekStrip(_ grid: BoardMonth.Grid) -> some View {
        let week = BoardMonth.currentWeek(in: grid)
        return HStack(spacing: 4) {
            ForEach(Array(week.enumerated()), id: \.offset) { index, cell in
                VStack(spacing: 4) {
                    Text(grid.weekdaySymbols[index]).font(.system(size: 11, weight: .bold)).foregroundStyle(.secondary)
                    Text(verbatim: cell.day.map(String.init) ?? " ")
                        .font(.system(size: 17, weight: cell.isToday ? .bold : .semibold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(cell.isToday ? Color.white : (cell.isWeekend ? Color.secondary : Color.primary))
                        .frame(maxWidth: .infinity, minHeight: 34)
                        .background {
                            if cell.isToday { RoundedRectangle(cornerRadius: 10, style: .continuous).fill(accent) }
                        }
                }
            }
        }
    }
}

extension BoardMonth {
    /// The row of the grid that holds today (the first row if today isn't in it).
    static func currentWeek(in grid: Grid) -> [Cell] {
        let index = grid.cells.firstIndex(where: \.isToday) ?? 0
        let start = (index / 7) * 7
        return Array(grid.cells[start..<min(start + 7, grid.cells.count)])
    }
}

// MARK: - Weekend

enum BoardWeekend {
    /// Fraction of Monday 00:00 → Saturday 00:00 that has passed (1 during the weekend),
    /// and the seconds left until Saturday 00:00 (0 during the weekend).
    static func progress(at date: Date, calendar: Calendar = .current) -> (fraction: Double, remaining: TimeInterval, isWeekend: Bool) {
        let weekday = calendar.component(.weekday, from: date) // 1 = Sunday … 7 = Saturday
        if weekday == 1 || weekday == 7 { return (1, 0, true) }
        let startOfDay = calendar.startOfDay(for: date)
        let monday = calendar.date(byAdding: .day, value: -(weekday - 2), to: startOfDay) ?? startOfDay
        let saturday = calendar.date(byAdding: .day, value: 5, to: monday) ?? startOfDay
        let total = saturday.timeIntervalSince(monday)
        let done = date.timeIntervalSince(monday)
        return (min(max(done / max(total, 1), 0), 1), max(saturday.timeIntervalSince(date), 0), false)
    }

    static func remainingText(_ seconds: TimeInterval) -> String {
        let hours = Int(seconds / 3600)
        if hours >= 24 {
            let days = hours / 24, rest = hours % 24
            return rest == 0 ? "\(days)d" : "\(days)d \(rest)h"
        }
        if hours >= 1 { return "\(hours)h" }
        return "\(max(Int(seconds / 60), 1))m"
    }
}

struct BoardWeekendFace: View {
    let size: BoardWidgetSize
    @Environment(AppEnvironment.self) private var app: AppEnvironment?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var accent: Color { app?.appearance.liveAccent ?? .accentColor }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 300)) { context in
            let p = BoardWeekend.progress(at: context.date)
            let headline = p.isWeekend ? "It's the weekend" : "\(BoardWeekend.remainingText(p.remaining)) to the weekend"
            let percent = Int((p.fraction * 100).rounded())
            Group {
                switch BoardFamily(size) {
                case .inline:
                    HStack(spacing: 10) {
                        Image(systemName: p.isWeekend ? "sun.max.fill" : "briefcase.fill").foregroundStyle(accent)
                        Text(headline).font(.system(size: 15, weight: .semibold)).fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 20)
                case .round:
                    ring(p.fraction, line: 7)
                        .overlay {
                            Image(systemName: p.isWeekend ? "sun.max.fill" : "briefcase.fill")
                                .font(.system(size: 20, weight: .bold))
                                .symbolEffect(.bounce, value: ModulaEffectGate.reduceMotion(reduceMotion) ? false : p.isWeekend)
                        }
                        .padding(14)
                default:
                    VStack(alignment: .leading, spacing: 8) {
                        BoardFaceHeader(title: "Weekend", symbol: "sun.max", trailing: p.isWeekend ? nil : "\(percent)%")
                        Spacer(minLength: 0)
                        Text(headline)
                            .font(.system(size: BoardFamily(size) == .square ? 17 : 20, weight: .bold, design: .rounded))
                            .fixedSize(horizontal: false, vertical: true)
                        weekBar(p.fraction, isWeekend: p.isWeekend)
                    }
                    .padding(BoardMetrics.padding)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(p.isWeekend ? "It's the weekend" : "\(headline). The week is \(percent) percent done.")
        }
    }

    private func ring(_ fraction: Double, line: CGFloat) -> some View {
        ZStack {
            Circle().stroke(Color.primary.opacity(0.12), lineWidth: line)
            Circle().trim(from: 0, to: fraction)
                .stroke(accent, style: StrokeStyle(lineWidth: line, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .animation(reduceMotion ? nil : .smooth, value: fraction)
        }
    }

    /// Five segments, one per working day; filled up to now.
    private func weekBar(_ fraction: Double, isWeekend: Bool) -> some View {
        HStack(spacing: 4) {
            ForEach(0..<5, id: \.self) { index in
                let segment = min(max(fraction * 5 - Double(index), 0), 1)
                GeometryReader { proxy in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.primary.opacity(0.12))
                        Capsule().fill(accent).frame(width: proxy.size.width * segment)
                    }
                }
                .frame(height: 6)
            }
        }
        .accessibilityHidden(true)
    }
}
