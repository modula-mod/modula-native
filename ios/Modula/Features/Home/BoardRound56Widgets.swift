import SwiftUI

// Round 56: two more on-device Board widgets (no permissions, no server, no stored state).
// - Week: ISO week number, which day of the week it is and weeks left this year.
// - Since: days since a date you pick (quit something, started something, a streak).

// MARK: - Week

enum BoardWeekInfo {
    struct Info: Equatable, Sendable {
        let week: Int
        let dayOfWeek: Int
        let weeksLeft: Int
        let year: Int
    }

    /// ISO 8601 week (Monday first), so "week 49" matches work calendars.
    static func info(for date: Date, timeZone: TimeZone = .current) -> Info {
        var iso = Calendar(identifier: .iso8601)
        iso.timeZone = timeZone
        let week = iso.component(.weekOfYear, from: date)
        let year = iso.component(.yearForWeekOfYear, from: date)
        let weekday = iso.component(.weekday, from: date)          // 1 = Sunday … 7 = Saturday
        let dayOfWeek = (weekday + 5) % 7 + 1                       // 1 = Monday … 7 = Sunday
        let lastWeek = weeksInYear(year, calendar: iso)
        return Info(week: week, dayOfWeek: dayOfWeek, weeksLeft: max(0, lastWeek - week), year: year)
    }

    /// 52 or 53: the ISO week containing 28 December is always the year's last.
    static func weeksInYear(_ year: Int, calendar: Calendar) -> Int {
        guard let dec28 = calendar.date(from: DateComponents(year: year, month: 12, day: 28)) else { return 52 }
        return calendar.component(.weekOfYear, from: dec28)
    }
}

struct BoardWeekFace: View {
    let size: BoardWidgetSize
    @Environment(AppEnvironment.self) private var app: AppEnvironment?

    private var accent: Color { app?.appearance.liveAccent ?? .accentColor }

    var body: some View {
        TimelineView(.everyMinute) { ctx in
            let info = BoardWeekInfo.info(for: ctx.date)
            Group {
                switch BoardFamily(size) {
                case .inline:
                    HStack(spacing: 10) {
                        Image(systemName: "calendar.badge.clock").foregroundStyle(accent)
                        Text("Week \(info.week)").font(.system(size: 17, weight: .semibold))
                        Spacer(minLength: 4)
                        Text("Day \(info.dayOfWeek) of 7").font(.system(size: 14, weight: .medium)).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.horizontal, 20)
                case .round:
                    VStack(spacing: 0) {
                        Text("WEEK").font(.system(size: 11, weight: .bold)).foregroundStyle(.secondary)
                        Text(verbatim: "\(info.week)").font(.system(size: 46, weight: .bold, design: .rounded)).monospacedDigit()
                            .contentTransition(.numericText())
                    }
                default:
                    VStack(alignment: .leading, spacing: 6) {
                        BoardFaceHeader(title: "Week", symbol: "calendar.badge.clock", trailing: String(info.year))
                        Spacer(minLength: 0)
                        Text(verbatim: "\(info.week)").font(.system(size: size == .small ? 52 : 64, weight: .bold, design: .rounded))
                            .monospacedDigit()
                            .contentTransition(.numericText())
                        HStack(spacing: 4) {
                            ForEach(1...7, id: \.self) { day in
                                Capsule()
                                    .fill(day <= info.dayOfWeek ? accent : Color.primary.opacity(0.12))
                                    .frame(height: 5)
                            }
                        }
                        .accessibilityHidden(true)
                        Text("\(info.weeksLeft) week\(info.weeksLeft == 1 ? "" : "s") left this year")
                            .font(.system(size: 13, weight: .medium)).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(BoardMetrics.padding)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Week \(info.week), day \(info.dayOfWeek) of 7, \(info.weeksLeft) weeks left this year")
        }
    }
}

// MARK: - Since

enum BoardDaysSince {
    /// Whole calendar days from `start` to `now` (0 on the day itself, never negative).
    static func days(since start: Date, now: Date = .now, calendar: Calendar = .current) -> Int {
        max(0, calendar.dateComponents([.day], from: calendar.startOfDay(for: start), to: calendar.startOfDay(for: now)).day ?? 0)
    }
}

struct BoardSinceFace: View {
    let size: BoardWidgetSize
    let title: String
    let start: String
    @Environment(AppEnvironment.self) private var app: AppEnvironment?

    private var accent: Color { app?.appearance.liveAccent ?? .accentColor }

    var body: some View {
        TimelineView(.everyMinute) { ctx in
            let startDate = BoardISO.date(start)
            let days = startDate.map { BoardDaysSince.days(since: $0, now: ctx.date) } ?? 0
            let unit = days == 1 ? "day" : "days"
            Group {
                if startDate == nil {
                    VStack(spacing: 6) {
                        Image(systemName: "calendar.badge.checkmark").font(.system(size: 22, weight: .semibold)).foregroundStyle(accent)
                        Text("Tap to pick a start date").font(.system(size: 13, weight: .semibold)).foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(BoardMetrics.padding)
                } else {
                    switch BoardFamily(size) {
                    case .inline:
                        HStack(spacing: 10) {
                            Image(systemName: "calendar.badge.checkmark").foregroundStyle(accent)
                            Text(title).font(.system(size: 16, weight: .semibold)).fixedSize(horizontal: false, vertical: true)
                            Spacer(minLength: 4)
                            Text(verbatim: "\(days)").font(.system(size: 24, weight: .bold, design: .rounded)).monospacedDigit()
                            Text(unit).font(.system(size: 14, weight: .medium)).foregroundStyle(.secondary)
                        }
                        .padding(.horizontal, 20)
                    case .round:
                        VStack(spacing: 0) {
                            Text(verbatim: "\(days)").font(.system(size: 46, weight: .bold, design: .rounded)).monospacedDigit()
                                .contentTransition(.numericText())
                            Text(unit).font(.system(size: 13, weight: .semibold)).foregroundStyle(.secondary)
                        }
                    default:
                        VStack(alignment: .leading, spacing: 2) {
                            BoardFaceHeader(title: title, symbol: "calendar.badge.checkmark")
                            Spacer(minLength: 0)
                            Text(verbatim: "\(days)").font(.system(size: size == .small ? 52 : 64, weight: .bold, design: .rounded))
                                .monospacedDigit()
                                .contentTransition(.numericText())
                            Text("\(unit) since").font(.system(size: 15, weight: .semibold)).foregroundStyle(.secondary)
                            if let startDate {
                                Text(startDate, format: .dateTime.day().month(.wide).year())
                                    .font(.system(size: 13)).foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        .padding(BoardMetrics.padding)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(startDate == nil ? "\(title), no start date yet" : "\(title): \(days) \(unit)")
        }
    }
}
