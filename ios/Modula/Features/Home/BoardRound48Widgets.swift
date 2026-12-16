import SwiftUI

// Round 48: two more on-device Board widgets (no permissions, no server).
// - Checklist: up to five things for today; tap one to tick it. Optionally clears each morning.
// - Day: how much of *your* day is left, between the wake and wind-down hours you pick.

// MARK: - Checklist

enum BoardChecklistStore {
    static let storageKey = "board.checklist.v1"
    static let maxItems = 5

    /// Ticks per widget: `widgetID=yyyy-mm-dd|0,2;…` (the day is when the ticks were made).
    struct Record: Equatable, Sendable {
        var day: String
        var done: Set<Int>
    }

    /// Items come from the widget's "items" setting, one per line; blanks dropped, capped at five.
    static func items(from setting: String) -> [String] {
        setting.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .prefix(maxItems)
            .map { String($0) }
    }

    static func dayKey(_ date: Date, calendar: Calendar = .current) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    /// Speed: every Checklist tile (and each body pass) used to re-split the whole storage
    /// string. Decoded once per distinct raw value, on the main actor.
    @MainActor private static var memo: (raw: String, records: [String: Record])?

    @MainActor
    static func decode(_ raw: String) -> [String: Record] {
        if let memo, memo.raw == raw { return memo.records }
        var out: [String: Record] = [:]
        for entry in raw.split(separator: ";") {
            let parts = entry.split(separator: "=", maxSplits: 1)
            guard parts.count == 2 else { continue }
            let body = parts[1].split(separator: "|", maxSplits: 1, omittingEmptySubsequences: false)
            guard body.count == 2 else { continue }
            let done = Set(body[1].split(separator: ",").compactMap { Int($0) })
            out[String(parts[0])] = Record(day: String(body[0]), done: done)
        }
        memo = (raw, out)
        return out
    }

    static func encode(_ records: [String: Record]) -> String {
        records.keys.sorted().compactMap { id in
            guard let r = records[id], !r.done.isEmpty else { return nil }
            return "\(id)=\(r.day)|\(r.done.sorted().map(String.init).joined(separator: ","))"
        }.joined(separator: ";")
    }

    /// Ticked indices for today. With `daily`, ticks from an earlier day don't count.
    @MainActor
    static func done(_ widgetID: String, in raw: String, daily: Bool, now: Date = .now) -> Set<Int> {
        guard let record = decode(raw)[widgetID] else { return [] }
        if daily && record.day != dayKey(now) { return [] }
        return record.done
    }

    /// Which rows a tile with room for `limit` shows. Unticked first, in
    /// the order they were written, then ticked ones if room is left:
    /// a small tile used to show the first three lines for ever, so the
    /// fourth and fifth things could never be seen or ticked from it.
    static func visibleIndices(itemCount: Int, done: Set<Int>, limit: Int) -> [Int] {
        let all = Array(0..<max(itemCount, 0))
        guard limit < all.count else { return all }
        return Array((all.filter { !done.contains($0) } + all.filter { done.contains($0) }).prefix(max(limit, 0)))
    }

    @MainActor
    static func toggling(_ index: Int, for widgetID: String, in raw: String, daily: Bool, now: Date = .now) -> String {
        var records = decode(raw)
        var current = done(widgetID, in: raw, daily: daily, now: now)
        if current.contains(index) { current.remove(index) } else { current.insert(index) }
        records[widgetID] = Record(day: dayKey(now), done: current)
        return encode(records)
    }
}

struct BoardChecklistFace: View {
    let size: BoardWidgetSize
    let widgetID: String
    let itemsSetting: String
    let daily: Bool
    @AppStorage(BoardChecklistStore.storageKey) private var raw = ""
    @Environment(AppEnvironment.self) private var app: AppEnvironment?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var accent: Color { app?.appearance.liveAccent ?? .accentColor }

    var body: some View {
        let items = BoardChecklistStore.items(from: itemsSetting)
        let done = BoardChecklistStore.done(widgetID, in: raw, daily: daily)
        let count = items.indices.filter { done.contains($0) }.count
        Group {
            if items.isEmpty {
                VStack(spacing: 6) {
                    Image(systemName: "checklist").font(.system(size: 22, weight: .semibold)).foregroundStyle(accent)
                    Text("Tap to add things to do").font(.system(size: 13, weight: .semibold)).foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(BoardMetrics.padding)
            } else {
                switch BoardFamily(size) {
                case .inline:
                    HStack(spacing: 10) {
                        // The pill can finish the next thing where it
                        // stands; it used to be a read-only label whose
                        // only tap opened widget settings.
                        if let next = items.indices.first(where: { !done.contains($0) }) {
                            Button {
                                HapticEngine.shared.play(.success)
                                withAnimation(reduceMotion ? nil : .snappy) {
                                    raw = BoardChecklistStore.toggling(next, for: widgetID, in: raw, daily: daily)
                                }
                            } label: {
                                Image(systemName: "circle")
                                    .font(.system(size: 20, weight: .semibold))
                                    .foregroundStyle(accent)
                                    .frame(width: 44, height: 44)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Tick off \(items[next])")
                        } else {
                            Image(systemName: "checkmark.circle.fill").foregroundStyle(accent)
                        }
                        Text(nextUp(items, done) ?? "All done").font(.system(size: 15, weight: .semibold))
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                        Text(verbatim: "\(count)/\(items.count)").font(.system(size: 14, weight: .bold, design: .rounded)).monospacedDigit()
                    }
                    .padding(.horizontal, 12)
                case .round:
                    ZStack {
                        Circle().stroke(Color.primary.opacity(0.12), lineWidth: 7)
                        Circle().trim(from: 0, to: Double(count) / Double(max(items.count, 1)))
                            .stroke(accent, style: StrokeStyle(lineWidth: 7, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                            .animation(reduceMotion ? nil : .smooth, value: count)
                        Text(verbatim: "\(count)/\(items.count)").font(.system(size: 20, weight: .bold, design: .rounded)).monospacedDigit()
                    }
                    .padding(14)
                default:
                    VStack(alignment: .leading, spacing: 6) {
                        BoardFaceHeader(title: "Checklist", symbol: "checklist", trailing: "\(count)/\(items.count)")
                        ForEach(BoardChecklistStore.visibleIndices(itemCount: items.count, done: done, limit: visibleRows), id: \.self) { index in
                            row(items[index], index: index, ticked: done.contains(index))
                        }
                        if items.count > visibleRows {
                            Text("\(items.count - count) to do · \(count) done")
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(.secondary)
                                .accessibilityHidden(true)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(BoardMetrics.padding)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: BoardFamily(size) == .round ? .ignore : .contain)
        .accessibilityLabel(items.isEmpty ? "Checklist, empty" : "Checklist, \(count) of \(items.count) done")
    }

    /// Small tiles show three rows; bigger ones all five.
    private var visibleRows: Int { BoardFamily(size) == .square ? 3 : BoardChecklistStore.maxItems }

    private func nextUp(_ items: [String], _ done: Set<Int>) -> String? {
        items.indices.first { !done.contains($0) }.map { items[$0] }
    }

    private func row(_ title: String, index: Int, ticked: Bool) -> some View {
        Button {
            HapticEngine.shared.play(ticked ? .selection : .success)
            withAnimation(reduceMotion ? nil : .snappy) {
                raw = BoardChecklistStore.toggling(index, for: widgetID, in: raw, daily: daily)
            }
        } label: {
            HStack(spacing: 8) {
                Image(systemName: ticked ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(ticked ? accent : Color.secondary)
                    .contentTransition(ModulaEffectGate.reduceMotion(reduceMotion) ? .identity : .symbolEffect(.replace))
                Text(title)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(ticked ? Color.secondary : Color.primary)
                    .strikethrough(ticked, color: .secondary)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityValue(ticked ? "Done" : "Not done")
        .accessibilityAddTraits(ticked ? .isSelected : [])
    }
}

// MARK: - Day

enum BoardDayLeft {
    /// Progress through the day window `start…end` hours (end may be 24). Before the window: 0 and
    /// not started; after it: 1 and finished.
    static func progress(at date: Date, startHour: Int, endHour: Int, calendar: Calendar = .current)
        -> (fraction: Double, remaining: TimeInterval, phase: Phase) {
        let start = min(max(startHour, 0), 23)
        let end = min(max(endHour, start + 1), 24)
        let midnight = calendar.startOfDay(for: date)
        let from = midnight.addingTimeInterval(TimeInterval(start) * 3600)
        let to = midnight.addingTimeInterval(TimeInterval(end) * 3600)
        if date < from { return (0, to.timeIntervalSince(from), .before) }
        if date >= to { return (1, 0, .after) }
        let total = to.timeIntervalSince(from)
        return (date.timeIntervalSince(from) / total, to.timeIntervalSince(date), .during)
    }

    enum Phase: Sendable { case before, during, after }

    static func remainingText(_ seconds: TimeInterval) -> String {
        let minutes = Int(seconds / 60)
        let h = minutes / 60, m = minutes % 60
        if h == 0 { return "\(max(m, 1))m" }
        return m == 0 ? "\(h)h" : "\(h)h \(m)m"
    }
}

struct BoardDayLeftFace: View {
    let size: BoardWidgetSize
    let startHour: Int
    let endHour: Int
    @Environment(AppEnvironment.self) private var app: AppEnvironment?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var accent: Color { app?.appearance.liveAccent ?? .accentColor }

    var body: some View {
        // Minute precision is all the face shows, so tick once a minute.
        TimelineView(.periodic(from: .now, by: 60)) { context in
            let p = BoardDayLeft.progress(at: context.date, startHour: startHour, endHour: endHour)
            let headline: String = switch p.phase {
            case .before: "Your day starts at \(hourText(startHour))"
            case .during: "\(BoardDayLeft.remainingText(p.remaining)) left today"
            case .after: "Day done. Rest up"
            }
            let percent = Int((p.fraction * 100).rounded())
            Group {
                switch BoardFamily(size) {
                case .inline:
                    HStack(spacing: 10) {
                        Image(systemName: symbol(p.phase)).foregroundStyle(accent)
                        Text(headline).font(.system(size: 15, weight: .semibold)).fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 20)
                case .round:
                    ring(p.fraction, line: 7)
                        .overlay {
                            Text(verbatim: "\(percent)%").font(.system(size: 18, weight: .bold, design: .rounded)).monospacedDigit()
                        }
                        .padding(14)
                default:
                    VStack(alignment: .leading, spacing: 8) {
                        BoardFaceHeader(title: "Day", symbol: "sun.horizon", trailing: "\(hourText(startHour))–\(hourText(endHour))")
                        Spacer(minLength: 0)
                        Text(headline)
                            .font(.system(size: BoardFamily(size) == .square ? 17 : 20, weight: .bold, design: .rounded))
                            .monospacedDigit()
                            .fixedSize(horizontal: false, vertical: true)
                        bar(p.fraction)
                    }
                    .padding(BoardMetrics.padding)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(headline). \(percent) percent of your day has passed.")
        }
    }

    private func symbol(_ phase: BoardDayLeft.Phase) -> String {
        switch phase {
        case .before: "sunrise.fill"
        case .during: "sun.max.fill"
        case .after: "moon.stars.fill"
        }
    }

    private func hourText(_ hour: Int) -> String {
        let date = Calendar.current.startOfDay(for: .now).addingTimeInterval(TimeInterval(min(hour, 24) % 24) * 3600)
        return date.formatted(.dateTime.hour())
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

    private func bar(_ fraction: Double) -> some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.primary.opacity(0.12))
                Capsule().fill(accent).frame(width: proxy.size.width * fraction)
            }
        }
        .frame(height: 6)
        .accessibilityHidden(true)
    }
}
