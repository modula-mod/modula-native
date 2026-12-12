import SwiftUI

// Round 16: two new Board widgets, both on-device only (no server, no WidgetKit).
//  • Mood — tap a face to log how today feels; medium/large show the last 7 days as a strip.
//  • Tally — a counter for anything (glasses, laps, pages): tap +, long-press to reset.

// MARK: - Mood

enum BoardMood: String, CaseIterable, Identifiable, Sendable {
    case great, good, okay, low, rough
    var id: String { rawValue }
    var emoji: String {
        switch self {
        case .great: "😄"
        case .good: "🙂"
        case .okay: "😐"
        case .low: "😕"
        case .rough: "😣"
        }
    }
    var title: String {
        switch self {
        case .great: "Great"
        case .good: "Good"
        case .okay: "Okay"
        case .low: "Low"
        case .rough: "Rough"
        }
    }

    /// Your Moliboo (2D) mirrors the mood you log.
    var mascotMood: MascotMood {
        switch self {
        case .great: .celebrate
        case .good: .happy
        case .okay: .curious
        case .low, .rough: .sad
        }
    }

    var companionLine: String {
        switch self {
        case .great: "Let’s go!"
        case .good: "Nice one"
        case .okay: "One step at a time"
        case .low: "I’m here"
        case .rough: "Sending a hug"
        }
    }
}

/// "yyyy-MM-dd=<mood>;…", newest last, at most 31 days kept.
enum BoardMoodLog {
    static let storageKey = "board.mood.v1"
    static let keepDays = 31

    static func dayKey(_ date: Date, calendar: Calendar = .current) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    static func decode(_ raw: String) -> [String: BoardMood] {
        var result: [String: BoardMood] = [:]
        for entry in raw.split(separator: ";") {
            let parts = entry.split(separator: "=", maxSplits: 1)
            if parts.count == 2, let mood = BoardMood(rawValue: String(parts[1])) { result[String(parts[0])] = mood }
        }
        return result
    }

    static func encode(_ log: [String: BoardMood]) -> String {
        log.keys.sorted().suffix(keepDays).compactMap { key in log[key].map { "\(key)=\($0.rawValue)" } }.joined(separator: ";")
    }

    /// Sets (or clears, when tapping the same mood again) the mood for `date`.
    static func setting(_ mood: BoardMood, on date: Date, in raw: String, calendar: Calendar = .current) -> String {
        var log = decode(raw)
        let key = dayKey(date, calendar: calendar)
        log[key] = log[key] == mood ? nil : mood
        return encode(log)
    }

    /// The last `count` days ending today, oldest first (nil = nothing logged).
    static func week(_ raw: String, endingOn date: Date, count: Int = 7, calendar: Calendar = .current) -> [(day: Date, mood: BoardMood?)] {
        let log = decode(raw)
        return (0..<count).reversed().compactMap { offset in
            guard let day = calendar.date(byAdding: .day, value: -offset, to: date) else { return nil }
            return (day, log[dayKey(day, calendar: calendar)])
        }
    }
}

struct BoardMoodFace: View {
    let size: BoardWidgetSize
    @AppStorage(BoardMoodLog.storageKey) private var raw = ""
    @AppStorage(ModulaMascotSettings.kindKey) private var mascotRaw = ModulaMascotKind.pip.rawValue
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var popped: BoardMood?

    var body: some View {
        // The day is an input, not a render-time accident: without a
        // timeline a Board left open over midnight kept yesterday's
        // mood labelled "Today" until some unrelated state changed.
        TimelineView(.everyMinute) { context in content(now: context.date) }
    }

    private func content(now: Date) -> some View {
        let today = BoardMoodLog.decode(raw)[BoardMoodLog.dayKey(now)]
        return Group {
            switch BoardFamily(size) {
            case .inline, .round:
                Menu {
                    ForEach(BoardMood.allCases) { mood in
                        Button("\(mood.emoji) \(mood.title)") { log(mood) }
                    }
                } label: {
                    VStack(spacing: 2) {
                        Text(today?.emoji ?? "🫥").font(.system(size: 34))
                        Text(today?.title ?? "Mood").font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            case .square:
                VStack(spacing: 6) {
                    Text(today == nil ? "How’s today?" : "Today")
                        .font(.system(size: 13, weight: .semibold)).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(today?.emoji ?? "🫥")
                        .font(.system(size: 44))
                        .scaleEffect(popped != nil && popped == today && !reduceMotion ? 1.18 : 1)
                    picker(today: today, compact: true)
                }
                .padding(BoardMetrics.padding)
            default:
                VStack(alignment: .leading, spacing: 8) {
                    BoardFaceHeader(title: "Mood", symbol: "face.smiling", trailing: today.map { "Today: \($0.title)" })
                    picker(today: today, compact: false)
                    HStack(alignment: .bottom, spacing: 8) {
                        weekStrip(now: now)
                        companion(today)
                    }
                    Spacer(minLength: 0)
                }
                .padding(BoardMetrics.padding)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(today.map { "Mood today: \($0.title)" } ?? "Mood, not logged today")
    }

    private func picker(today: BoardMood?, compact: Bool) -> some View {
        HStack(spacing: compact ? 0 : 4) {
            // Every size offers every mood. The small tile used to show
            // three, so Good/Low could neither be chosen nor cleared
            // from it, and a Good logged elsewhere showed no selection.
            ForEach(BoardMood.allCases) { mood in
                Button { log(mood) } label: {
                    Text(mood.emoji)
                        .font(.system(size: compact ? 19 : 26))
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background {
                            if today == mood {
                                Circle().fill(Color.primary.opacity(0.12))
                            }
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(ModulaPressStyle(scale: 0.85, haptic: nil))
                .accessibilityLabel(mood.title)
                .accessibilityAddTraits(today == mood ? .isSelected : [])
            }
        }
    }

    /// Your Moliboo (2D only) reacts to today's mood with a matching face and a short line.
    @ViewBuilder private func companion(_ today: BoardMood?) -> some View {
        if mascotRaw != ModulaMascotSettings.off, let kind = ModulaMascotKind(rawValue: mascotRaw) ?? ModulaMascotKind(rawValue: ModulaMascotKind.pip.rawValue) {
            VStack(spacing: 2) {
                if let today {
                    Text(today.companionLine)
                        .font(.system(size: 11, weight: .bold, design: .rounded))
                        .foregroundStyle(.primary)
                        .fixedSize()
                        .padding(.horizontal, 8).padding(.vertical, 3)
                        .modulaGlass(in: Capsule(), interactive: false)
                        .transition(reduceMotion ? AnyTransition.opacity : AnyTransition.scale(scale: 0.6, anchor: .bottom).combined(with: .opacity))
                        .id(today)
                }
                ModulaMascotFigure(kind: kind, pose: .still(today?.mascotMood ?? .idle), size: 18)
                    .frame(width: ModulaMascotFigure.canvas(18).width, height: ModulaMascotFigure.canvas(18).height)
                    .scaleEffect(popped != nil && !reduceMotion ? 1.12 : 1, anchor: .bottom)
            }
            .accessibilityHidden(true)
        }
    }

    private func weekStrip(now: Date) -> some View {
        let days = BoardMoodLog.week(raw, endingOn: now)
        return HStack(spacing: 4) {
            ForEach(Array(days.enumerated()), id: \.offset) { _, entry in
                VStack(spacing: 2) {
                    Text(entry.mood?.emoji ?? "·")
                        .font(.system(size: 16))
                        .frame(height: 20)
                    Text(entry.day.formatted(.dateTime.weekday(.narrow)))
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Last 7 days: " + days.map { entry in
            entry.day.formatted(.dateTime.weekday(.wide)) + ", " + (entry.mood?.title ?? "not logged")
        }.joined(separator: "; "))
    }

    private func log(_ mood: BoardMood) {
        let animation: Animation? = reduceMotion ? nil : .spring(response: 0.3, dampingFraction: 0.5)
        withAnimation(animation) {
            raw = BoardMoodLog.setting(mood, on: Date(), in: raw)
            popped = mood
        }
        HapticEngine.shared.play(.selection)
        Task {
            try? await Task.sleep(for: .milliseconds(260))
            withAnimation(animation) { popped = nil }
        }
    }
}

// MARK: - Tally

/// "<widgetID>=<count>;…" so several Tally widgets keep their own numbers.
enum BoardTallyStore {
    static let storageKey = "board.tally.v1"

    static func count(_ widgetID: String, in raw: String) -> Int {
        for entry in raw.split(separator: ";") {
            let parts = entry.split(separator: "=", maxSplits: 1)
            if parts.count == 2, parts[0] == widgetID { return Int(parts[1]) ?? 0 }
        }
        return 0
    }

    static func setting(_ widgetID: String, to value: Int, in raw: String) -> String {
        var entries = raw.split(separator: ";").map(String.init).filter { !$0.hasPrefix("\(widgetID)=") }
        if value > 0 { entries.append("\(widgetID)=\(min(value, 999_999))") }
        return entries.joined(separator: ";")
    }
}

struct BoardTallyFace: View {
    let size: BoardWidgetSize
    let widgetID: String
    let title: String
    @AppStorage(BoardTallyStore.storageKey) private var raw = ""
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var bump = 0

    var body: some View {
        let n = BoardTallyStore.count(widgetID, in: raw)
        Group {
            switch BoardFamily(size) {
            case .inline:
                HStack(spacing: 12) {
                    Text(title).font(.system(size: 15, weight: .semibold)).fixedSize()
                    Spacer(minLength: 4)
                    number(n, size: 26)
                    plusButton(32)
                }
                .padding(.horizontal, 20)
            default:
                VStack(spacing: 6) {
                    if size == .medium { BoardFaceHeader(title: title, symbol: "plus.forwardslash.minus", trailing: n > 0 ? "Hold to reset" : nil) }
                    else {
                        Text(title).font(.system(size: 13, weight: .semibold)).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    number(n, size: size == .circle ? 30 : 40)
                        .frame(maxHeight: .infinity)
                    HStack(spacing: 8) {
                        if size != .circle {
                            Button { set(n - 1) } label: {
                                Image(systemName: "minus").font(.system(size: 15, weight: .bold))
                                    .frame(width: 36, height: 36)
                                    .modulaGlass(in: Circle(), interactive: true)
                                    .frame(width: 44, height: 44)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(ModulaPressStyle(scale: 0.88, haptic: nil))
                            .disabled(n == 0)
                            .accessibilityLabel("Minus one")
                        }
                        plusButton(36)
                    }
                }
                .padding(BoardMetrics.padding)
            }
        }
        .contentShape(Rectangle())
        .onLongPressGesture(minimumDuration: 0.6) {
            guard n > 0 else { return }
            set(0)
            HapticEngine.shared.play(.warning)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(title): \(n)")
        .accessibilityAction(named: "Add one") { set(n + 1) }
        .accessibilityAction(named: "Reset") { set(0) }
    }

    private func number(_ n: Int, size: CGFloat) -> some View {
        Text("\(n)")
            .font(.system(size: size, weight: .bold, design: .rounded))
            .monospacedDigit()
            .contentTransition(.numericText(value: Double(n)))
            .scaleEffect(bump > 0 && !reduceMotion ? 1.08 : 1)
            .animation(reduceMotion ? nil : .spring(response: 0.25, dampingFraction: 0.55), value: bump)
    }

    private func plusButton(_ side: CGFloat) -> some View {
        Button { set(BoardTallyStore.count(widgetID, in: raw) + 1) } label: {
            Image(systemName: "plus").font(.system(size: 16, weight: .bold))
                .foregroundStyle(Color(uiColor: .systemBackground))
                .frame(width: side, height: side)
                .background(Color.primary, in: Circle())
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(ModulaPressStyle(scale: 0.88, haptic: nil))
        .accessibilityLabel("Add one")
    }

    private func set(_ value: Int) {
        let animation: Animation? = reduceMotion ? nil : .snappy(duration: 0.2)
        withAnimation(animation) { raw = BoardTallyStore.setting(widgetID, to: max(0, value), in: raw) }
        bump += 1
        HapticEngine.shared.play(.selection)
        Task {
            try? await Task.sleep(for: .milliseconds(180))
            bump = 0
        }
    }
}
